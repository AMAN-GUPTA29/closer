import 'dart:async';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../features/auth/application/auth_providers.dart';
import '../../features/auth/domain/auth_models.dart';
import '../../features/groups/application/group_providers.dart';
import '../../features/groups/domain/group_models.dart';
import '../../features/journal/application/content_providers.dart';
import '../../features/love_notes/application/love_note_providers.dart';
import '../../features/love_notes/love_note_alerts.dart';
import '../../features/love_notes/love_note_sync.dart';
import '../../features/notifications/presentation/in_app_banner.dart';
import '../../features/notifications/push/push_service.dart';
import '../../features/photos/application/photo_providers.dart';
import '../../features/widgets/widget_sync.dart';
import '../models/group_type.dart';
import '../routing/app_router.dart';
import '../routing/routes.dart';
import 'content_refresh.dart';
import 'realtime_feed.dart';

final pushServiceProvider = Provider<PushService>((ref) {
  if (!FirebaseConfig.isConfigured ||
      !ref.watch(authRepositoryProvider).isConfigured) {
    return const NoopPushService();
  }
  return FirebasePushService(
    SupabaseDeviceRegistry(sb.Supabase.instance.client),
    appVersion: ref.watch(appVersionProvider),
  );
});

final realtimeFeedProvider = Provider<RealtimeFeed>((ref) {
  if (!ref.watch(authRepositoryProvider).isConfigured) {
    return const NoopRealtimeFeed();
  }
  return SupabaseRealtimeFeed(sb.Supabase.instance.client);
});

final widgetSyncProvider = Provider<WidgetSync>(
  (ref) => WidgetSync(HomeWidgetPlatform()),
);

/// Keeps everything fresh while the app runs:
///   * push: registers the device; foreground pushes refresh data; tapped
///     pushes open the group;
///   * realtime: refreshes affected screens and that group's widgets;
///   * resume: refetches groups and notifications;
///   * widgets: re-synced whenever the group list changes, wiped on sign-out.
/// Pushes and realtime are signals only — data always comes from queries.
class AppSync extends ConsumerStatefulWidget {
  const AppSync({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppSync> createState() => _AppSyncState();
}

class _AppSyncState extends ConsumerState<AppSync> with WidgetsBindingObserver {
  final _subs = <StreamSubscription<Object?>>[];
  String? _activeUser;
  BannerContent? _banner;
  Timer? _bannerTimer;

  late final SignOutHooks _signOutHooks;

  Future<void> _stopPush() => ref.read(pushServiceProvider).stop();

  @override
  void initState() {
    super.initState();
    _signOutHooks = ref.read(signOutHooksProvider)..add(_stopPush);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onAuth(ref.read(authControllerProvider));
    });
  }

  @override
  void dispose() {
    _signOutHooks.remove(_stopPush);
    WidgetsBinding.instance.removeObserver(this);
    _bannerTimer?.cancel();
    _stopStreams();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _activeUser != null) {
      // Realtime pauses in the background, so anything that changed while
      // away (new photos, renames, being removed) is fetched again.
      refreshAllContent(ref.invalidate);
      unawaited(_guard(_syncLoveNoteWidget));
      // Picks up notifications allowed in Settings, or a token that wasn't
      // ready at launch. Does nothing when push is already running.
      if (ref.read(authControllerProvider) is SignedIn) {
        unawaited(ref.read(pushServiceProvider).start());
      }
    }
  }

  void _stopStreams() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
  }

  Future<void> _onAuth(AuthStatus status) async {
    final userId = switch (status) {
      SignedIn(:final user) => user.id,
      PreviewSession() => PreviewSession.user.id,
      _ => null,
    };
    if (userId == _activeUser) return;
    _stopStreams();
    if (userId == null) {
      _activeUser = null;
      _hideBanner();
      unawaited(ref.read(pushServiceProvider).stop());
      unawaited(ref.read(realtimeFeedProvider).stop());
      unawaited(_guard(() => ref.read(widgetSyncProvider).clear()));
      unawaited(_guard(LoveNoteAlerts.clear));
      unawaited(_guard(_clearPhotoCache));
      return;
    }
    _activeUser = userId;
    final push = ref.read(pushServiceProvider);
    _subs
      ..add(push.foreground.listen((e) => _refresh(e.groupId, notify: true)))
      ..add(
        push.foreground.where((e) => e.type == 'love_note').listen(_onLoveNote),
      )
      ..add(push.opened.listen(_openGroup))
      ..add(
        ref.read(realtimeFeedProvider).start(userId).listen((c) {
          // This user left or was removed: drop the group everywhere.
          if (c.table == 'user_events') {
            refreshAllContent(ref.invalidate);
            // Out of the couple: their note leaves the lock screen too.
            unawaited(_guard(LoveNoteAlerts.clear));
            return;
          }
          if (c.table == 'love_notes') {
            final id = c.groupId;
            if (id != null) ref.invalidate(loveNotesProvider(id));
            unawaited(_guard(_syncLoveNoteWidget));
            return;
          }
          _refresh(c.groupId, notify: c.table == 'notifications');
          if (c.table == 'notifications') unawaited(_announce(c.rowId));
        }),
      );
    if (status is SignedIn) unawaited(push.start());
    if (status is SignedIn) unawaited(_guard(_startLoveNotes));
    if (status is SignedIn) unawaited(_recoverLostPhoto());
  }

  /// Tapping a pinned love note opens the couple's group, also when the tap
  /// launched the app.
  Future<void> _startLoveNotes() async {
    void open(String groupId) =>
        ref.read(routerProvider).push(Routes.group(groupId));
    await LoveNoteAlerts.init(onOpen: open);
    final launched = await LoveNoteAlerts.launchedFromGroup();
    if (launched != null && mounted) open(launched);
    await _syncLoveNoteWidget();
  }

  /// A love-note push while the app is open: show it in the group and pin it
  /// to the lock screen.
  void _onLoveNote(PushEvent e) {
    final id = e.groupId;
    if (id == null) return;
    ref.invalidate(loveNotesProvider(id));
    unawaited(
      _guard(
        () => showPartnerNote(
          ref.read(loveNotesBackendProvider),
          id,
          _activeUser,
        ),
      ),
    );
  }

  /// iPhone: keeps the lock-screen widget on the partner's latest note.
  /// (Android's pinned note is only posted when a note arrives, so a note
  /// the user swiped away doesn't come back.)
  Future<void> _syncLoveNoteWidget() async {
    if (!Platform.isIOS || _activeUser == null) return;
    final groups = await ref.read(myGroupsProvider.future);
    for (final g in groups.where((g) => g.type == GroupType.couple)) {
      final note = await partnerNote(
        ref.read(loveNotesBackendProvider),
        g.id,
        _activeUser,
      );
      if (note != null) await LoveNoteAlerts.present(note);
    }
  }

  /// A photo taken just before Android stopped the app goes straight back
  /// into the share screen.
  Future<void> _recoverLostPhoto() async {
    try {
      final bytes = await ref.read(lostPhotoRecoveryProvider)();
      if (bytes == null || bytes.isEmpty || !mounted) return;
      ref.read(recoveredPhotoProvider.notifier).set(bytes);
      ref.read(routerProvider).push(Routes.share);
    } catch (_) {
      // Nothing to recover.
    }
  }

  /// Shows a new notification as an in-app banner. Driven by realtime, so it
  /// works without push and never shows twice when a push arrives as well.
  Future<void> _announce(int? id) async {
    try {
      final latest = await ref
          .read(contentBackendProvider)
          .notifications(limit: 5);
      final n = id == null
          ? latest.where((n) => n.isUnread).firstOrNull
          : latest.where((n) => n.id == id).firstOrNull;
      if (n == null || !mounted || _activeUser == null) return;
      final groups = await ref.read(myGroupsProvider.future);
      final name = groups
          .where((g) => g.id == n.groupId)
          .map((g) => g.name)
          .firstOrNull;
      if (!mounted) return;
      _bannerTimer?.cancel();
      setState(
        () => _banner = BannerContent(
          id: n.id,
          message: n.message(name ?? 'your group'),
          groupId: n.groupId,
        ),
      );
      _bannerTimer = Timer(const Duration(seconds: 5), _hideBanner);
    } catch (_) {
      // The Notifications tab still shows it; a banner is a bonus.
    }
  }

  void _hideBanner() {
    _bannerTimer?.cancel();
    if (mounted && _banner != null) setState(() => _banner = null);
  }

  void _openBanner() {
    final b = _banner;
    _hideBanner();
    if (b == null) return;
    unawaited(
      ref
          .read(contentBackendProvider)
          .markNotificationsRead([b.id])
          .then((_) => ref.invalidate(notificationsProvider))
          .catchError((Object _) {}),
    );
    ref.read(routerProvider).push(Routes.group(b.groupId));
  }

  void _openGroup(PushEvent e) {
    final id = e.groupId;
    if (id == null) return;
    ref.read(routerProvider).push(Routes.group(id));
  }

  void _refresh(String? groupId, {bool notify = false}) {
    ref.invalidate(myGroupsProvider);
    ref.invalidate(journalProvider(null));
    if (notify) ref.invalidate(notificationsProvider);
    if (groupId != null) refreshGroupContent(ref.invalidate, groupId);
  }

  /// Photos and avatars cached on this phone belong to the signed-in user.
  static Future<void> _clearPhotoCache() async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    await DefaultCacheManager().emptyCache();
  }

  Future<void> _syncWidgets(List<Group> groups) async {
    final photos = ref.read(photosBackendProvider);
    await ref
        .read(widgetSyncProvider)
        .syncAll(
          groups,
          coverBytes: (g) async {
            final path = g.latestThumbPath;
            if (path == null) return null;
            return Uint8List.fromList(await photos.thumbnailBytes(path));
          },
        );
  }

  static Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {
      // Widgets are best effort (e.g. platform without widget support).
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (_, next) => _onAuth(next));
    ref.listen(myGroupsProvider, (_, next) {
      final groups = next.value;
      if (groups != null && _activeUser != null) {
        unawaited(_guard(() => _syncWidgets(groups)));
      }
    });
    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: InAppNotificationBanner(
            content: _banner,
            onTap: _openBanner,
            onDismiss: _hideBanner,
          ),
        ),
      ],
    );
  }
}
