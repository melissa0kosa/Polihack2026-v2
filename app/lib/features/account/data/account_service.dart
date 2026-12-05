import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

/// The signed-in account.
class AccountUser {
  const AccountUser({required this.email});

  final String email;
}

enum AccountErrorCode {
  invalidCredentials,
  emailNotConfirmed,
  invalidCode,
  emailTaken,
  weakPassword,
  invalidEmail,
  rateLimited,
  signupDisabled,
  network,
  unknown,
}

class AccountException implements Exception {
  const AccountException(this.code);

  final AccountErrorCode code;

  String get message => switch (code) {
    AccountErrorCode.invalidCredentials => 'Wrong email or password.',
    AccountErrorCode.emailNotConfirmed =>
      'Confirm your email first: enter the code we sent you.',
    AccountErrorCode.invalidCode =>
      'This code is wrong or has expired. Check the email, or send a new code.',
    AccountErrorCode.emailTaken =>
      'There is already an account with this email. Sign in instead.',
    AccountErrorCode.weakPassword =>
      'Choose a stronger password (at least 8 characters).',
    AccountErrorCode.invalidEmail => 'This email address is not valid.',
    AccountErrorCode.rateLimited =>
      'Too many attempts. Wait a minute and try again.',
    AccountErrorCode.signupDisabled =>
      'New accounts cannot be created right now.',
    AccountErrorCode.network =>
      'No connection. Check your internet and try again.',
    AccountErrorCode.unknown => 'Something went wrong. Try again.',
  };

  @override
  String toString() => 'AccountException($code)';
}

/// Maps Supabase Auth errors (https://supabase.com/docs/guides/auth/debugging/error-codes)
/// to [AccountErrorCode]s.
AccountErrorCode accountErrorFor(Object error) {
  if (error is AuthRetryableFetchException ||
      error is SocketException ||
      error is TimeoutException) {
    return AccountErrorCode.network;
  }
  if (error is AuthWeakPasswordException) return AccountErrorCode.weakPassword;
  if (error is AuthException) {
    return switch (error.code) {
      'invalid_credentials' => AccountErrorCode.invalidCredentials,
      'email_not_confirmed' => AccountErrorCode.emailNotConfirmed,
      'otp_expired' || 'otp_disabled' => AccountErrorCode.invalidCode,
      'user_already_exists' || 'email_exists' => AccountErrorCode.emailTaken,
      'weak_password' => AccountErrorCode.weakPassword,
      'email_address_invalid' ||
      'validation_failed' => AccountErrorCode.invalidEmail,
      'over_email_send_rate_limit' ||
      'over_request_rate_limit' => AccountErrorCode.rateLimited,
      'signup_disabled' ||
      'email_provider_disabled' => AccountErrorCode.signupDisabled,
      _ => AccountErrorCode.unknown,
    };
  }
  return AccountErrorCode.unknown;
}

/// Email + password accounts (#63). Throws [AccountException].
abstract interface class AccountService {
  /// False in a local-only build (no Supabase settings).
  bool get isAvailable;

  /// The signed-in user, now and after each change.
  Stream<AccountUser?> watchUser();

  Future<void> signIn({required String email, required String password});

  /// Creates the account. Returns true when the email must be confirmed
  /// before signing in.
  Future<bool> signUp({required String email, required String password});

  /// Confirms a new account with the code from the email, and signs in (#196). A code, not a
  /// link: email link scanners opened links and confirmed accounts without the student.
  Future<void> confirmSignUp({required String email, required String code});

  Future<void> resendConfirmation(String email);

  /// Local changes not synced yet; they are lost by signing out.
  Future<int> unsyncedChanges();

  /// Runs a sync round now (before signing out).
  Future<void> syncNow();

  /// Signs out and removes this account's data from this device.
  Future<void> signOut();
}

/// No Supabase settings: accounts are not available.
class UnavailableAccountService implements AccountService {
  const UnavailableAccountService();

  @override
  bool get isAvailable => false;

  @override
  Stream<AccountUser?> watchUser() => Stream.value(null);

  @override
  Future<void> signIn({required String email, required String password}) =>
      throw const AccountException(AccountErrorCode.unknown);

  @override
  Future<bool> signUp({required String email, required String password}) =>
      throw const AccountException(AccountErrorCode.unknown);

  @override
  Future<void> confirmSignUp({required String email, required String code}) =>
      throw const AccountException(AccountErrorCode.unknown);

  @override
  Future<void> resendConfirmation(String email) async {}

  @override
  Future<int> unsyncedChanges() async => 0;

  @override
  Future<void> syncNow() async {}

  @override
  Future<void> signOut() async {}
}

/// [AccountService] on Supabase Auth, with the local data wipe (#89).
class SupabaseAccountService implements AccountService {
  SupabaseAccountService(
    this.auth, {
    required this.countUnsynced,
    required this.sync,
    required this.clearLocalData,
  });

  final GoTrueClient auth;
  final Future<int> Function() countUnsynced;
  final Future<void> Function() sync;
  final Future<void> Function() clearLocalData;

  static AccountUser? _user(User? user) {
    final email = user?.email;
    return email == null ? null : AccountUser(email: email);
  }

  @override
  bool get isAvailable => true;

  @override
  Stream<AccountUser?> watchUser() async* {
    yield _user(auth.currentUser);
    yield* auth.onAuthStateChange.map((s) => _user(s.session?.user));
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AccountException {
      rethrow;
    } catch (e) {
      throw AccountException(accountErrorFor(e));
    }
  }

  @override
  Future<void> signIn({required String email, required String password}) =>
      _guard(() => auth.signInWithPassword(email: email, password: password));

  @override
  Future<bool> signUp({required String email, required String password}) =>
      _guard(() async {
        final response = await auth.signUp(email: email, password: password);
        // With email confirmation on, an existing address gets a user with
        // no identities instead of an error.
        final identities = response.user?.identities;
        if (identities != null && identities.isEmpty) {
          throw const AccountException(AccountErrorCode.emailTaken);
        }
        return response.session == null;
      });

  @override
  Future<void> confirmSignUp({required String email, required String code}) =>
      _guard(() async {
        final response = await auth.verifyOTP(
          type: OtpType.signup,
          email: email,
          token: code,
        );
        if (response.session == null) {
          throw const AccountException(AccountErrorCode.invalidCode);
        }
      });

  @override
  Future<void> resendConfirmation(String email) =>
      _guard(() => auth.resend(type: OtpType.signup, email: email));

  @override
  Future<int> unsyncedChanges() => countUnsynced();

  @override
  Future<void> syncNow() => sync();

  @override
  Future<void> signOut() => _guard(() async {
    // Sign out first, so no new sync round starts, then wipe (#89). A
    // failed server call (offline) still ends the local session, and then
    // the wipe must still run.
    try {
      await auth.signOut();
    } finally {
      if (auth.currentUser == null) await clearLocalData();
    }
  });
}
