import 'package:material_ui/material_ui.dart';

/// Multiple-choice quiz for one lecture, or for a whole course when
/// [lectureId] is null. Built in #11.
class QuizScreen extends StatelessWidget {
  const QuizScreen({super.key, required this.courseId, this.lectureId});

  final String courseId;
  final String? lectureId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Quiz')),
    body: const Center(child: Text('Coming soon')),
  );
}
