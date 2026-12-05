import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Supabase Auth errors map to account errors', () {
    AccountErrorCode code(String c) =>
        accountErrorFor(AuthApiException('x', code: c));
    expect(code('invalid_credentials'), AccountErrorCode.invalidCredentials);
    expect(code('email_not_confirmed'), AccountErrorCode.emailNotConfirmed);
    expect(code('otp_expired'), AccountErrorCode.invalidCode);
    expect(code('user_already_exists'), AccountErrorCode.emailTaken);
    expect(code('email_exists'), AccountErrorCode.emailTaken);
    expect(code('weak_password'), AccountErrorCode.weakPassword);
    expect(code('email_address_invalid'), AccountErrorCode.invalidEmail);
    expect(code('over_email_send_rate_limit'), AccountErrorCode.rateLimited);
    expect(code('signup_disabled'), AccountErrorCode.signupDisabled);
    expect(code('something_new'), AccountErrorCode.unknown);
    expect(
      accountErrorFor(
        AuthWeakPasswordException(
          message: 'weak',
          statusCode: '422',
          reasons: const ['length'],
        ),
      ),
      AccountErrorCode.weakPassword,
    );
    expect(
      accountErrorFor(AuthRetryableFetchException()),
      AccountErrorCode.network,
    );
    expect(
      accountErrorFor(const SocketException('down')),
      AccountErrorCode.network,
    );
    expect(accountErrorFor(TimeoutException('slow')), AccountErrorCode.network);
    expect(accountErrorFor(StateError('?')), AccountErrorCode.unknown);
  });

  test('every error has a message', () {
    for (final c in AccountErrorCode.values) {
      expect(AccountException(c).message, isNotEmpty);
    }
  });

  test('a local-only build has no accounts', () async {
    const s = UnavailableAccountService();
    expect(s.isAvailable, isFalse);
    expect(await s.watchUser().first, isNull);
  });
}
