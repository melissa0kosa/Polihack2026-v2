import 'package:flutter/foundation.dart' show Listenable;
import 'package:go_router/go_router.dart';

import '../features/courses/course_detail_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/concept_map/concept_map_screen.dart';
import '../features/courses/courses_screen.dart';
import '../features/flashcards/flashcard_review_screen.dart';
import '../features/notes/lecture_notes_screen.dart';
import '../features/onboarding/start_learning_screen.dart';
import '../features/quiz/quiz_screen.dart';
import '../features/settings/account_screen.dart';
import '../features/settings/preferences_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/subscriptions_screen.dart';
import '../features/settings/usage_screen.dart';
import '../features/sources/sources_screen.dart';
import '../features/study_plan/study_plan_screen.dart';
import '../features/today/today_screen.dart';
import '../features/today/today_tool_screens.dart';
import '../features/shell/app_shell.dart';
import '../features/shell/not_found_screen.dart';
import '../features/shell/placeholder_screen.dart';
import '../features/welcome/start_screen.dart';
import '../features/welcome/welcome_screen.dart';
import 'routes.dart';

/// Builds the app router. Each sidebar section is a branch with its own
/// navigation stack, so switching sections keeps where you were.
///
/// Feature issues replace the placeholder builders and add sub-routes, e.g.
/// `/courses/:courseId/lectures/:lectureId` (#8, #9).
///
/// [gate] may send any address elsewhere (the start and sign-in screens);
/// it is asked again whenever [refresh] changes.
GoRouter createRouter({
  String initialLocation = '/today',
  String? Function(String location)? gate,
  Listenable? refresh,
}) {
  return GoRouter(
    initialLocation: initialLocation,
    errorBuilder: (context, state) => const NotFoundScreen(),
    refreshListenable: refresh,
    redirect: gate == null ? null : (_, state) => gate(state.matchedLocation),
    routes: [
      GoRoute(
        path: StartScreen.path,
        builder: (context, state) => const StartScreen(),
      ),
      GoRoute(
        path: WelcomeScreen.path,
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(path: '/', redirect: (_, _) => '/today'),
      // Sources live inside Courses; old links still work.
      GoRoute(path: '/sources', redirect: (_, _) => '/courses/sources'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/today',
                builder: (context, state) => const TodayScreen(),
                routes: [
                  GoRoute(
                    path: 'plan',
                    builder: (context, state) => const TodayPlanScreen(),
                  ),
                  GoRoute(
                    path: 'summary',
                    builder: (context, state) => const TodaySummaryScreen(),
                  ),
                  GoRoute(
                    path: 'flashcards',
                    builder: (context, state) => const TodayFlashcardsScreen(),
                  ),
                  GoRoute(
                    path: 'quiz',
                    builder: (context, state) => const TodayQuizScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/courses',
                builder: (context, state) => const CoursesScreen(),
                routes: [
                  // Before ':courseId', so these are not taken as an id.
                  GoRoute(
                    path: 'start',
                    builder: (context, state) => const StartLearningScreen(),
                  ),
                  GoRoute(
                    path: 'sources',
                    builder: (context, state) => SourcesScreen(
                      only: SourceKind.parse(state.uri.queryParameters['show']),
                    ),
                  ),
                  GoRoute(
                    path: ':courseId',
                    builder: (context, state) => CourseDetailScreen(
                      courseId: state.pathParameters['courseId']!,
                    ),
                    routes: [
                      GoRoute(
                        path: 'quiz',
                        builder: (context, state) => QuizScreen(
                          courseId: state.pathParameters['courseId']!,
                        ),
                      ),
                      GoRoute(
                        // `?lecture=<id>` asks one lecture.
                        path: 'chat',
                        builder: (context, state) => ChatScreen(
                          courseId: state.pathParameters['courseId']!,
                          lectureId: state.uri.queryParameters['lecture'],
                        ),
                      ),
                      GoRoute(
                        path: 'concept-map',
                        builder: (context, state) => ConceptMapScreen(
                          courseId: state.pathParameters['courseId']!,
                        ),
                      ),
                      GoRoute(
                        path: 'review',
                        builder: (context, state) => FlashcardReviewScreen(
                          courseId: state.pathParameters['courseId']!,
                        ),
                      ),
                      GoRoute(
                        path: 'lectures/:lectureId',
                        builder: (context, state) => LectureNotesScreen(
                          courseId: state.pathParameters['courseId']!,
                          lectureId: state.pathParameters['lectureId']!,
                        ),
                        routes: [
                          GoRoute(
                            path: 'quiz',
                            builder: (context, state) => QuizScreen(
                              courseId: state.pathParameters['courseId']!,
                              lectureId: state.pathParameters['lectureId']!,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          for (final destination in appDestinations.skip(2))
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: destination.path,
                  builder: (context, state) => switch (destination.path) {
                    '/settings' => const SettingsScreen(),
                    '/plan' => const StudyPlanScreen(),
                    _ => PlaceholderScreen(destination: destination),
                  },
                  // The profile menu's pages (#299).
                  routes: [
                    if (destination.path == '/settings') ...[
                      GoRoute(
                        path: 'account',
                        builder: (context, state) => const AccountScreen(),
                      ),
                      GoRoute(
                        path: 'preferences',
                        builder: (context, state) => const PreferencesScreen(),
                      ),
                      GoRoute(
                        path: 'usage',
                        builder: (context, state) => const UsageScreen(),
                      ),
                      GoRoute(
                        path: 'subscriptions',
                        builder: (context, state) =>
                            const SubscriptionsScreen(),
                      ),
                    ],
                  ],
                ),
              ],
            ),
        ],
      ),
    ],
  );
}
