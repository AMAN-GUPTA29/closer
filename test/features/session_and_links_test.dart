import 'package:closer/core/errors/app_failure.dart';
import 'package:closer/features/auth/application/auth_providers.dart';
import 'package:closer/features/auth/data/auth_repository.dart';
import 'package:closer/features/auth/domain/auth_models.dart';
import 'package:closer/features/groups/application/group_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../helpers/fakes.dart';

void main() {
  group('auth events', () {
    test('a token refresh for the same user changes nothing', () async {
      final auth = FakeAuthRepository(initialUser: testUser);
      addTearDown(auth.dispose);
      final c = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(auth)],
      );
      addTearDown(c.dispose);
      var changes = 0;
      c.listen(authControllerProvider, (_, _) => changes++);

      auth.emit(const AuthEvent(user: testUser));
      auth.emit(const AuthEvent(user: testUser));
      await pumpEventQueue();
      expect(changes, 0);

      auth.emit(
        const AuthEvent(
          user: AuthUser(
            id: 'u1',
            email: 'alex@example.com',
            emailConfirmed: true,
            displayName: 'Alex K',
          ),
        ),
      );
      await pumpEventQueue();
      expect(changes, 1, reason: 'a real change still comes through');
    });

    test('an expired email link becomes a message', () async {
      final auth = FakeAuthRepository();
      addTearDown(auth.dispose);
      final c = ProviderContainer(
        overrides: [authRepositoryProvider.overrideWithValue(auth)],
      );
      addTearDown(c.dispose);
      c.read(authControllerProvider);
      auth.emitError(
        authLinkFailure(
          const sb.AuthException(
            'Email link is invalid or has expired',
            code: 'otp_expired',
          ),
        ),
      );
      await pumpEventQueue();
      expect(c.read(authNoticeProvider), contains('expired'));
      expect(c.read(authControllerProvider), isA<SignedOut>());
    });

    test('unknown link errors get a friendly message', () {
      expect(authLinkFailure(Exception('x')), isA<AuthFailure>());
      expect(
        authLinkFailure(const sb.AuthException('bad', code: 'weird')).message,
        contains('Request a new one'),
      );
    });
  });

  group('pending invite', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('survives an app restart and is cleared once used', () async {
      final prefs = await SharedPreferences.getInstance();
      ProviderContainer app() => ProviderContainer(
        overrides: [
          pendingInviteStoreProvider.overrideWithValue(
            PrefsPendingInviteStore(prefs),
          ),
        ],
      );

      final first = app();
      first.read(pendingInviteProvider.notifier).set('secret-1');
      await pumpEventQueue();
      first.dispose();

      final restarted = app();
      expect(restarted.read(pendingInviteProvider), 'secret-1');
      restarted.read(pendingInviteProvider.notifier).clear();
      await pumpEventQueue();
      restarted.dispose();

      final again = app();
      addTearDown(again.dispose);
      expect(again.read(pendingInviteProvider), isNull);
    });

    test('an invite older than 7 days is dropped', () async {
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime(2026, 11, 1);
      final store = PrefsPendingInviteStore(prefs, clock: () => now);
      await store.write('old');
      now = now.add(const Duration(days: 8));
      expect(store.read(), isNull);
    });
  });
}
