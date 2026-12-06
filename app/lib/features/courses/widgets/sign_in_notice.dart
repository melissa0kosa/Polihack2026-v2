import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/config.dart';
import '../../../core/models/lecture.dart';
import '../../account/data/account_providers.dart';
import '../../account/data/account_service.dart';

/// Says why lectures stay pending (#178): the upload queue only sends files
/// when signed in. Shown when some of [lectures] are waiting and nobody is
/// signed in; nothing otherwise.
class SignInToProcessNotice extends ConsumerWidget {
  const SignInToProcessNotice({super.key, required this.lectures});

  final List<Lecture> lectures;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (AppConfig.fromEnvironment().demoData) return const SizedBox.shrink();
    final waiting = lectures
        .where((l) => l.status == LectureStatus.pending)
        .length;
    if (waiting == 0) return const SizedBox.shrink();
    final localOnly =
        ref.watch(accountServiceProvider) is UnavailableAccountService;
    final signedOut =
        localOnly ||
        switch (ref.watch(accountUserProvider)) {
          AsyncData(value: null) => true,
          _ => false,
        };
    if (!signedOut) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final lectureWord = waiting == 1 ? 'lecture is' : 'lectures are';
    return Card(
      color: theme.colorScheme.secondaryContainer,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(
              Icons.account_circle_outlined,
              color: theme.colorScheme.onSecondaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    localOnly
                        ? 'Lectures can’t be processed in this build'
                        : 'Sign in to process your lectures',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    localOnly
                        ? '$waiting $lectureWord waiting. This build has no '
                              'account connection, and notes are made in the '
                              'cloud.'
                        : '$waiting $lectureWord waiting. Notes, flashcards '
                              'and quizzes are made in the cloud, so you need '
                              'to be signed in.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            if (!localOnly) ...[
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => context.go('/settings/account'),
                child: const Text('Sign in'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
