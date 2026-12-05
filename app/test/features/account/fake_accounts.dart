import 'dart:async';

import 'package:study_app/features/account/data/account_service.dart';

/// An [AccountService] in memory that records its calls.
class FakeAccounts implements AccountService {
  final _user = StreamController<AccountUser?>.broadcast();
  AccountUser? current;
  AccountErrorCode? signInError;
  AccountErrorCode? signUpError;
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
  Future<void> signUp({
    required String email,
    required String password,
    required String name,
  }) async {
    calls.add('signUp $email $name');
    if (signUpError case final e?) throw AccountException(e);
    _set(AccountUser(email: email, name: name));
  }

  AccountErrorCode? updateNameError;

  @override
  Future<void> updateName(String name) async {
    calls.add('updateName $name');
    if (updateNameError case final e?) throw AccountException(e);
    _set(AccountUser(email: current!.email, name: name));
  }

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
