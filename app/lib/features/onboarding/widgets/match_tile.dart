import 'package:material_ui/material_ui.dart';

import '../../../core/onboarding/subject_matcher.dart';

/// One found course or folder, selectable.
class MatchTile extends StatelessWidget {
  const MatchTile({
    super.key,
    required this.match,
    required this.selected,
    required this.onTap,
  });

  final MatchCandidate match;
  final bool selected;
  final VoidCallback onTap;

  static String describe(MatchCandidate m) {
    final lectures = switch (m.lectureCount) {
      0 => null,
      1 => '1 lecture',
      final n => '$n lectures',
    };
    return [
      switch (m.source) {
        MatchSource.moodle => 'Moodle',
        MatchSource.folder => 'Watched folder',
        MatchSource.syncedFolder => 'Teams / OneDrive folder, not added yet',
      },
      if (m.code case final code? when code.isNotEmpty) code,
      ?lectures,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : Colors.transparent,
          width: 2,
        ),
      ),
      child: ListTile(
        onTap: onTap,
        selected: selected,
        leading: Icon(switch (match.source) {
          MatchSource.moodle => Icons.school_outlined,
          MatchSource.folder => Icons.folder_outlined,
          MatchSource.syncedFolder => Icons.cloud_sync_outlined,
        }),
        title: Text(match.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(describe(match)),
            if (match.source == MatchSource.syncedFolder && match.path != null)
              Text(
                match.path!,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        trailing: selected
            ? Icon(Icons.check_circle, color: scheme.primary)
            : const Icon(Icons.radio_button_unchecked),
      ),
    );
  }
}
