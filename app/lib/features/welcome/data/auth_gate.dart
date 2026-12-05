import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/data/account_providers.dart';
import '../../account/data/remember_me.dart';

/// Whether the app may open: an account is required.
enum AuthGate {
  /// Still reading the saved session: show the loading screen.
  checking,

  /// Nobody signed in: sign in or create an account.
  signIn,

  /// Signed in, but "Remember me" is off: type the password again.
  unlock,

  /// Signed in (or a local-only build, which has no accounts).
  open,
}

final authGateProvider = Provider<AuthGate>((ref) {
  // Without Supabase settings there are no accounts to require.
  if (!ref.watch(accountServiceProvider).isAvailable) return AuthGate.open;
  final user = ref.watch(accountUserProvider);
  final remember = ref.watch(rememberMeProvider);
  if (user.isLoading && !user.hasValue) return AuthGate.checking;
  if (remember.isLoading && !remember.hasValue) return AuthGate.checking;
  if (user.value == null) return AuthGate.signIn;
  if ((remember.value ?? true) || ref.watch(unlockedProvider)) {
    return AuthGate.open;
  }
  return AuthGate.unlock;
});
