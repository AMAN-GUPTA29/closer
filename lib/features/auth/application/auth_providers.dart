import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../../core/config/app_config.dart';
import '../../../core/errors/app_failure.dart';
import '../data/auth_repository.dart';
import '../domain/auth_models.dart';

/// The installed version, e.g. `1.0.0+1` (read in `main.dart`).
final appVersionProvider = Provider<String>((ref) => '0.0.0');

final appConfigProvider = Provider<AppConfig>(
  (ref) => AppConfig.fromEnvironment(),
);

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final config = ref.watch(appConfigProvider);
  if (!config.isSupabaseConfigured) return const UnconfiguredAuthRepository();
  return SupabaseAuthRepository(sb.Supabase.instance.client.auth, config);
});

/// Whether the debug-only preview mode may be offered: only in debug builds
/// and only when no backend is configured.
final previewModeAvailableProvider = Provider<bool>(
  (ref) => kDebugMode && !ref.watch(authRepositoryProvider).isConfigured,
);

/// Work that must finish while the user is still signed in, such as
/// unregistering this phone from push. Registered by AppSync.
class SignOutHooks {
  final _hooks = <Future<void> Function()>{};

  void add(Future<void> Function() hook) => _hooks.add(hook);
  void remove(Future<void> Function() hook) => _hooks.remove(hook);

  /// Runs every hook; a slow or failing one never blocks signing out.
  Future<void> run() async {
    for (final hook in _hooks.toList()) {
      try {
        await hook().timeout(const Duration(seconds: 5));
      } catch (_) {
        // Signing out must always succeed.
      }
    }
  }
}

final signOutHooksProvider = Provider<SignOutHooks>((ref) => SignOutHooks());

/// A one-off message about sign-in (e.g. an expired email link), shown as a
/// snackbar by [AuthNoticeListener].
final authNoticeProvider = NotifierProvider<AuthNotice, String?>(
  AuthNotice.new,
);

class AuthNotice extends Notifier<String?> {
  @override
  String? build() => null;

  void show(String message) => state = message;

  void clear() => state = null;
}

final authControllerProvider = NotifierProvider<AuthController, AuthStatus>(
  AuthController.new,
);

class AuthController extends Notifier<AuthStatus> {
  @override
  AuthStatus build() {
    final repo = ref.watch(authRepositoryProvider);
    final sub = repo.events.listen(_onEvent, onError: _onError);
    ref.onDispose(sub.cancel);
    final user = repo.currentUser;
    return user == null ? const SignedOut() : SignedIn(user);
  }

  void _onEvent(AuthEvent event) {
    final user = event.user;
    final AuthStatus next;
    if (user == null) {
      next = const SignedOut();
    } else if (event.isPasswordRecovery) {
      next = PasswordRecovery(user);
    } else if (state is PasswordRecovery) {
      // Stay in recovery until the new password is saved.
      next = PasswordRecovery(user);
    } else {
      next = SignedIn(user);
    }
    // Token refreshes repeat the same user: nothing to rebuild.
    if (next != state) state = next;
  }

  /// A broken or expired email link. The user stays as they were.
  void _onError(Object error) {
    ref
        .read(authNoticeProvider.notifier)
        .show(
          error is AppFailure
              ? error.message
              : 'That link didn’t work. Request a new one.',
        );
  }

  void enterPreview() {
    if (ref.read(previewModeAvailableProvider)) {
      state = const PreviewSession();
    }
  }

  Future<void> refresh() async {
    final user = await ref.read(authRepositoryProvider).refreshUser();
    if (user != null && state is SignedIn) state = SignedIn(user);
  }

  /// Called after the new password was saved during recovery.
  void completePasswordRecovery() {
    final current = state;
    if (current is PasswordRecovery) state = SignedIn(current.user);
  }

  Future<void> signOut() async {
    // Before the session ends: afterwards the server can't tell whose
    // phone this is, and its notifications would keep arriving.
    await ref.read(signOutHooksProvider).run();
    if (state is! PreviewSession) {
      await ref.read(authRepositoryProvider).signOut();
    }
    state = const SignedOut();
  }
}
