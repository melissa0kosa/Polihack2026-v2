import 'package:material_ui/material_ui.dart';

/// Chat with a course's lectures, or one lecture (#73).
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, required this.courseId, this.lectureId});

  final String courseId;
  final String? lectureId;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ask your lectures')),
    body: const Center(child: Text('Coming soon')),
  );
}
