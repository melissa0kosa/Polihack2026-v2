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
  app/               root widget, theme; routing and shell (#6)
  core/              shared code: config, database, API clients, services
  features/<name>/   one folder per feature: shell, courses, lectures, notes,
                     flashcards, quiz, study_plan, sources, settings
test/                unit and widget tests
```

Packages: `flutter_riverpod` (state), Material 3 via `material_ui` (UI), `drift` + `drift_flutter` (local SQLite), `supabase_flutter` (auth/sync), `dio` (worker API), `file_picker`, `watcher` (folder watching), `flutter_local_notifications`, `path_provider`. Dev: `drift_dev`, `build_runner` (`dart run build_runner build` for drift code).
