import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme_mode.dart';

/// What a block of the session is for; each maps to one Today tool.
enum BlockKind {
  flashcards(Icons.style_outlined, '/today/flashcards'),
  notes(Icons.notes_outlined, '/today/summary'),
  quiz(Icons.quiz_outlined, '/today/quiz'),
  rest(Icons.local_cafe_outlined, null);

  const BlockKind(this.icon, this.path);

  final IconData icon;

  /// The tool this block opens; null for a break.
  final String? path;
}

@immutable
class StudyBlock {
  const StudyBlock(this.kind, this.title, this.minutes, {this.done = false});

  final BlockKind kind;
  final String title;
  final int minutes;
  final bool done;

  StudyBlock copyWith({int? minutes, bool? done}) =>
      StudyBlock(kind, title, minutes ?? this.minutes, done: done ?? this.done);
}

/// The default plan for a session of [minutes].
List<StudyBlock> blocksFor(int minutes) => switch (minutes) {
  25 => const [
    StudyBlock(BlockKind.flashcards, 'Review flashcards', 10),
    StudyBlock(BlockKind.notes, 'Skim lecture summary', 10),
    StudyBlock(BlockKind.quiz, 'Quick quiz', 5),
  ],
  45 => const [
    StudyBlock(BlockKind.flashcards, 'Review flashcards', 15),
    StudyBlock(BlockKind.notes, 'Read lecture summary', 20),
    StudyBlock(BlockKind.quiz, 'Quick quiz', 10),
  ],
  _ => const [
    StudyBlock(BlockKind.flashcards, 'Review flashcards', 20),
    StudyBlock(BlockKind.notes, 'Read lecture summary', 30),
    StudyBlock(BlockKind.rest, 'Break', 10),
    StudyBlock(BlockKind.quiz, 'Quick quiz', 15),
    StudyBlock(BlockKind.flashcards, 'Flashcards again', 15),
  ],
};

/// Today's session: the plan and how far each tool got. Lives for the app
/// run, so leaving a tool and coming back keeps your progress.
@immutable
class TodaySession {
  const TodaySession({
    required this.length,
    required this.blocks,
    this.mastered = const {},
    this.notesRead = false,
    this.quizCorrect,
    this.quizTotal,
  });

  final int length;
  final List<StudyBlock> blocks;
  final Set<String> mastered;
  final bool notesRead;

  /// Last quick-quiz score; null until one is finished.
  final int? quizCorrect;
  final int? quizTotal;

  int get plannedMinutes => blocks.fold(0, (a, b) => a + b.minutes);
  int get doneMinutes =>
      blocks.where((b) => b.done).fold(0, (a, b) => a + b.minutes);

  /// The first block not done yet: the suggested next step.
  StudyBlock? get next => blocks.where((b) => !b.done).firstOrNull;

  TodaySession copyWith({
    int? length,
    List<StudyBlock>? blocks,
    Set<String>? mastered,
    bool? notesRead,
    int? quizCorrect,
    int? quizTotal,
  }) => TodaySession(
    length: length ?? this.length,
    blocks: blocks ?? this.blocks,
    mastered: mastered ?? this.mastered,
    notesRead: notesRead ?? this.notesRead,
    quizCorrect: quizCorrect ?? this.quizCorrect,
    quizTotal: quizTotal ?? this.quizTotal,
  );
}

final todaySessionProvider =
    NotifierProvider<TodaySessionNotifier, TodaySession>(
      TodaySessionNotifier.new,
    );

class TodaySessionNotifier extends Notifier<TodaySession> {
  @override
  TodaySession build() {
    // Starts at the default session length from Settings.
    final minutes = ref.read(userPrefsProvider).sessionMinutes;
    return TodaySession(length: minutes, blocks: blocksFor(minutes));
  }

  void pickLength(int minutes) =>
      state = state.copyWith(length: minutes, blocks: blocksFor(minutes));

  void adjust(int index, int delta) => _setBlock(
    index,
    (b) => b.copyWith(minutes: (b.minutes + delta).clamp(5, 120)),
  );

  void toggle(int index) => _setBlock(index, (b) => b.copyWith(done: !b.done));

  /// Ticks the first open block of [kind], e.g. after finishing a deck.
  void completeNext(BlockKind kind) {
    final i = state.blocks.indexWhere((b) => b.kind == kind && !b.done);
    if (i >= 0) _setBlock(i, (b) => b.copyWith(done: true));
  }

  void master(String cardId) =>
      state = state.copyWith(mastered: {...state.mastered, cardId});

  void resetCards() => state = state.copyWith(mastered: const {});

  void markNotesRead() {
    state = state.copyWith(notesRead: true);
    completeNext(BlockKind.notes);
  }

  void finishQuiz(int correct, int total) {
    state = state.copyWith(quizCorrect: correct, quizTotal: total);
    completeNext(BlockKind.quiz);
  }

  void _setBlock(int index, StudyBlock Function(StudyBlock) change) {
    final blocks = [...state.blocks];
    blocks[index] = change(blocks[index]);
    state = state.copyWith(blocks: blocks);
  }
}
