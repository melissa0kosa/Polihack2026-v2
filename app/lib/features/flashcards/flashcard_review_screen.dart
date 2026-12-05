import 'package:material_ui/material_ui.dart';

/// Flashcard review for one course (#10).
class FlashcardReviewScreen extends StatelessWidget {
  const FlashcardReviewScreen({super.key, required this.courseId});

  final String courseId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Review cards')),
    body: const Center(child: Text('Coming soon')),
  );
}
