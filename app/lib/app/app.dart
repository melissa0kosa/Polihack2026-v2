import 'package:material_ui/material_ui.dart';

import '../core/config.dart';
import 'theme.dart';

/// Root widget. The sidebar and routing are added in #6 (app shell).
class StudyApp extends StatelessWidget {
  const StudyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Study App',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: const _PlaceholderHome(),
    );
  }
}

class _PlaceholderHome extends StatelessWidget {
  const _PlaceholderHome();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Study App', style: textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(
              AppConfig.fromEnvironment().hasSupabase
                  ? 'Supabase configured'
                  : 'Supabase not configured (see app/README.md)',
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}
