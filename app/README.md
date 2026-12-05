# Study App (Flutter)

Desktop-first Flutter app (Windows + macOS now, Android/iOS later from the same code).

## Run

```bash
cd app
flutter pub get
flutter run -d windows        # or -d macos
```

On Windows, building with plugins needs **Developer Mode** (Settings → System → For developers), because Flutter uses symlinks for plugins.

Optional configuration, passed at build time:

```bash
flutter run -d windows \
  --dart-define=SUPABASE_URL=https://<ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<anon key> \
  --dart-define=WORKER_URL=http://localhost:8000
```

Without the Supabase values the app still starts (local only). `WORKER_URL` defaults to `http://localhost:8000`.

## Checks (same as CI)

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build windows --release
```

## Structure

```
lib/
  main.dart          entry point (ProviderScope)
  app/               root widget, theme, router (go_router), sidebar destinations
  core/              shared code: config, database, API clients, services
  features/<name>/   one folder per feature: shell, courses, lectures, notes,
                     flashcards, quiz, study_plan, sources, settings
test/                unit and widget tests
```

## Navigation

`lib/app/router.dart` has one `StatefulShellRoute` branch per sidebar section (`/courses`, `/plan`, `/sources`, `/settings`), so each section keeps its own stack. Feature screens replace the `PlaceholderScreen` builder for their section and add sub-routes under it, e.g. `/courses/:courseId`. The shell (`lib/features/shell/app_shell.dart`) shows a bottom bar below 640 px, a compact sidebar from 640 px and a sidebar with labels from 1100 px.

Packages: `flutter_riverpod` (state), Material 3 via `material_ui` (UI), `drift` + `drift_flutter` (local SQLite), `supabase_flutter` (auth/sync), `dio` (worker API), `file_picker`, `watcher` (folder watching), `flutter_local_notifications`, `path_provider`, `go_router`. Dev: `drift_dev`, `build_runner` (`dart run build_runner build` for drift code).
