import 'package:material_ui/material_ui.dart';

import 'brand.dart';

/// Shown while the app starts: logo, name, slogan and a small loading bar.
class StartScreen extends StatelessWidget {
  const StartScreen({super.key});

  static const path = '/start';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BrandBlock(logoSize: 88),
              const SizedBox(height: 40),
              SizedBox(
                width: 160,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: const LinearProgressIndicator(
                    minHeight: 4,
                    semanticsLabel: 'Loading',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
