import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

/// The signed-in account.
class AccountUser {
  const AccountUser({required this.email, this.name});

  final String email;

  /// The name given at sign-up (#226); null when none was given.
  final String? name;
}

enum AccountErrorCode {
  invalidCredentials,
  emailNotConfirmed,
  emailTaken,
  weakPassword,
  invalidEmail,
  invalidCode,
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
    AccountErrorCode.emailNotConfirmed => 'Email not confirmed yet.',
    AccountErrorCode.emailTaken => 'This email already has an account.',
    AccountErrorCode.weakPassword => 'Password too weak.',
    AccountErrorCode.invalidEmail => 'This email address is not valid.',
    AccountErrorCode.invalidCode => 'Wrong or expired code.',
    AccountErrorCode.rateLimited => 'Too many tries. Wait a minute.',
    AccountErrorCode.signupDisabled =>
      'New accounts cannot be created right now.',
    AccountErrorCode.network => 'No internet connection.',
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
      'user_already_exists' || 'email_exists' => AccountErrorCode.emailTaken,
      'weak_password' => AccountErrorCode.weakPassword,
      'otp_expired' || 'otp_disabled' => AccountErrorCode.invalidCode,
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

  /// Creates the account and signs in (no email confirmation step).
  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  });

  /// Changes the account's name (#299).
  Future<void> updateName(String name);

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
  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  }) => throw const AccountException(AccountErrorCode.unknown);

  @override
  Future<void> updateName(String name) =>
      throw const AccountException(AccountErrorCode.unknown);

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
    if (email == null) return null;
    final name = '${user?.userMetadata?['name'] ?? ''}'.trim();
    return AccountUser(email: email, name: name.isEmpty ? null : name);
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

  /// Saved in the user metadata, like at sign-up; the auth stream then
  /// reports the updated user.
  @override
  Future<void> updateName(String name) => _guard(
    () => auth.updateUser(UserAttributes(data: {'name': name.trim()})),
  );

  @override
  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  }) => _guard(() async {
    // The name is kept in the account's user metadata.
    final response = await auth.signUp(
      email: email,
      password: password,
      data: {'name': name},
    );
    // With email confirmation on, an existing address gets a user with
    // no identities instead of an error.
    final identities = response.user?.identities;
    if (identities != null && identities.isEmpty) {
      throw const AccountException(AccountErrorCode.emailTaken);
    }
    // No session: the Supabase project still has "Confirm email" turned on.
    if (response.session == null) {
      throw const AccountException(AccountErrorCode.emailNotConfirmed);
    }
  });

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
