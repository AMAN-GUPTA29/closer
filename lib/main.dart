import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/app.dart';
import 'core/config/app_config.dart';
import 'core/theme/appearance.dart';
import 'features/auth/application/auth_providers.dart';
import 'features/groups/application/group_providers.dart';
import 'features/notifications/push/push_service.dart';
import 'features/widgets/background_refresh.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );
  // The bundled fonts are under the SIL Open Font License.
  LicenseRegistry.addLicense(() async* {
    for (final (name, file) in [
      ('Plus Jakarta Sans', 'OFL-PlusJakartaSans.txt'),
      ('Fraunces', 'Fraunces-OFL.txt'),
    ]) {
      yield LicenseEntryWithLineBreaks([
        name,
      ], await rootBundle.loadString('assets/fonts/$file'));
    }
  });
  final config = AppConfig.fromEnvironment();
  // Read before the first frame so the chosen theme never flashes.
  final prefs = await SharedPreferences.getInstance();
  var appVersion = '0.0.0';
  try {
    final info = await PackageInfo.fromPlatform();
    appVersion = '${info.version}+${info.buildNumber}';
  } catch (_) {
    // Only used to label push registrations.
  }

  if (config.isSupabaseConfigured) {
    await Supabase.initialize(
      url: config.supabaseUrl,
      publishableKey: config.supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.pkce,
      ),
    );
  }

  if (FirebaseConfig.isConfigured) {
    // Must be registered before runApp; refreshes widgets for pushes that
    // arrive while the app is in the background.
    FirebaseMessaging.onBackgroundMessage(closerBackgroundMessage);
    await _startCrashReporting();
  }

  runApp(
    ProviderScope(
      // Screens show explicit retry buttons; never retry silently.
      retry: (_, _) => null,
      overrides: [
        appConfigProvider.overrideWithValue(config),
        appVersionProvider.overrideWithValue(appVersion),
        appearanceStoreProvider.overrideWithValue(PrefsAppearanceStore(prefs)),
        pendingInviteStoreProvider.overrideWithValue(
          PrefsPendingInviteStore(prefs),
        ),
      ],
      child: const CloserApp(),
    ),
  );
}

/// Sends crashes and uncaught errors to Firebase Crashlytics, in release
/// builds only. No user id, email or content is attached.
Future<void> _startCrashReporting() async {
  try {
    await FirebasePushService.ensureFirebase();
    final crashlytics = FirebaseCrashlytics.instance;
    await crashlytics.setCrashlyticsCollectionEnabled(kReleaseMode);
    if (!kReleaseMode) return;
    FlutterError.onError = crashlytics.recordFlutterFatalError;
    PlatformDispatcher.instance.onError = (error, stack) {
      crashlytics.recordError(error, stack, fatal: true);
      return true;
    };
  } catch (_) {
    // The app works without crash reporting.
  }
}
