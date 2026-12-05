import 'dart:async';

import 'package:study_app/features/account/data/account_service.dart';

/// An [AccountService] in memory that records its calls.
class FakeAccounts implements AccountService {
  final _user = StreamController<AccountUser?>.broadcast();
  AccountUser? current;
  bool mustConfirm = true;
  AccountErrorCode? signInError;
  int unsynced = 0;
  int unsyncedAfterSync = 0;
  final calls = <String>[];

  void _set(AccountUser? u) {
    current = u;
    _user.add(u);
  }

  @override
  bool get isAvailable => true;

  @override
  Stream<AccountUser?> watchUser() async* {
    yield current;
    yield* _user.stream;
  }

  @override
  Future<void> signIn({required String email, required String password}) async {
    calls.add('signIn $email');
    if (signInError case final e?) throw AccountException(e);
    _set(AccountUser(email: email));
  }

  @override
  Future<bool> signUp({required String email, required String password}) async {
    calls.add('signUp $email');
    if (!mustConfirm) _set(AccountUser(email: email));
    return mustConfirm;
  }

  /// The code [confirmSignUp] accepts.
  String code = '123456';

  @override
  Future<void> confirmSignUp({
    required String email,
    required String code,
  }) async {
    calls.add('confirm $email $code');
    if (code != this.code) {
      throw const AccountException(AccountErrorCode.invalidCode);
    }
    _set(AccountUser(email: email));
  }

  @override
  Future<void> resendConfirmation(String email) async =>
      calls.add('resend $email');

  @override
  Future<int> unsyncedChanges() async => unsynced;

  @override
  Future<void> syncNow() async {
    calls.add('sync');
    unsynced = unsyncedAfterSync;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    _set(null);
  }
}
