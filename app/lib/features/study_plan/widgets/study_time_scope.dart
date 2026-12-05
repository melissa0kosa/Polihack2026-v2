import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/task_time_tracker.dart';

/// Measures active study time on [child] for the study plan (`actual_minutes`, #174 / #234).
///
/// Times from when it is shown until it is removed or the app goes to the background; every
/// click, scroll and key press inside the app counts as input. The core decides what counts
/// (no pauses over 5 minutes) and which plan task gets the time.
class StudyTimeScope extends ConsumerStatefulWidget {
  const StudyTimeScope({
    super.key,
    required this.activity,
    required this.courseId,
    this.lectureId,
    required this.child,
  });

  final StudyActivity activity;
  final String courseId;
  final String? lectureId;
  final Widget child;

  @override
  ConsumerState<StudyTimeScope> createState() => _StudyTimeScopeState();
}

class _StudyTimeScopeState extends ConsumerState<StudyTimeScope>
    with WidgetsBindingObserver {
  late StudyTimer _timer;

  @override
  void initState() {
    super.initState();
    _timer = _start();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  StudyTimer _start() => ref
      .read(taskTimeTrackerProvider)
      .start(
        widget.activity,
        courseId: widget.courseId,
        lectureId: widget.lectureId,
      );

  @override
  void didUpdateWidget(StudyTimeScope old) {
    super.didUpdateWidget(old);
    if (old.activity != widget.activity ||
        old.courseId != widget.courseId ||
        old.lectureId != widget.lectureId) {
      _timer.stop();
      _timer = _start();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _timer.touch();
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _timer.stop();
    }
  }

  bool _onKey(KeyEvent event) {
    _timer.touch();
    return false; // only listening
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    _timer.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) => _timer.touch(),
    onPointerSignal: (_) => _timer.touch(),
    onPointerPanZoomUpdate: (_) => _timer.touch(),
    child: widget.child,
  );
}
