import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/auth_providers.dart';

/// Shows [authNoticeProvider] messages (such as an expired email link) as a
/// snackbar, whichever screen is open.
class AuthNoticeListener extends ConsumerWidget {
  const AuthNoticeListener({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(authNoticeProvider, (_, message) {
      if (message == null) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      ref.read(authNoticeProvider.notifier).clear();
    });
    return child;
  }
}
