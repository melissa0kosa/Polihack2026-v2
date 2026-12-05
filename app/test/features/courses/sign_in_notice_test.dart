import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/account/data/account_providers.dart';
import 'package:study_app/features/account/data/account_service.dart';
import 'package:study_app/features/courses/widgets/sign_in_notice.dart';

class _Accounts implements AccountService {
  _Accounts(this.user);

  final AccountUser? user;

  @override
  Stream<AccountUser?> watchUser() => Stream.value(user);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Lecture _lecture(String id, LectureStatus status) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 's$id',
  title: '$id.pdf',
  orderIndex: 0,
  status: status,
  outputLanguage: 'en',
);

void main() {
  Future<void> pump(
    WidgetTester tester,
    AccountService accounts,
    List<Lecture> lectures,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [accountServiceProvider.overrideWithValue(accounts)],
        child: MaterialApp(
          home: Scaffold(body: SignInToProcessNotice(lectures: lectures)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  final waiting = [
    _lecture('a', LectureStatus.pending),
    _lecture('b', LectureStatus.pending),
    _lecture('c', LectureStatus.ready),
  ];

  testWidgets('signed out with waiting lectures: asks to sign in', (
    tester,
  ) async {
    await pump(tester, _Accounts(null), waiting);
    expect(find.text('Sign in to process your lectures'), findsOneWidget);
    expect(find.textContaining('2 lectures are waiting'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsOneWidget);
  });

  testWidgets('signed in: nothing', (tester) async {
    await pump(tester, _Accounts(const AccountUser(email: 'a@b.c')), waiting);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('nothing waiting: nothing', (tester) async {
    await pump(tester, _Accounts(null), [_lecture('c', LectureStatus.ready)]);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('local-only build: explains, no sign-in button', (tester) async {
    await pump(tester, const UnavailableAccountService(), waiting);
    expect(
      find.text('Lectures can’t be processed in this build'),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'Sign in'), findsNothing);
  });
}
