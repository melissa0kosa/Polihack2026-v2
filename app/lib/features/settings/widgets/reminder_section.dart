import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/notifications/reminder_settings.dart';

String _time(int hour, int minute) =>
    '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

/// The daily study reminder (#18): on or off, and at what time. Saving
/// reschedules the reminders.
class ReminderSection extends ConsumerWidget {
  const ReminderSection({super.key});

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    ReminderSettings settings,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(reminderSettingsStoreProvider).save(settings);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save the reminder setting.')),
      );
    }
  }

  Future<void> _pickTime(
    BuildContext context,
    WidgetRef ref,
    ReminderSettings settings,
  ) async {
    final picked = await showTimePicker(
      context: context,
      helpText: 'Reminder time',
      initialTime: TimeOfDay(hour: settings.hour, minute: settings.minute),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !context.mounted) return;
    await _save(
      context,
      ref,
      settings.copyWith(hour: picked.hour, minute: picked.minute),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(reminderSettingsProvider);
    return switch (settings) {
      AsyncData(value: final s) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: Icon(
              s.enabled
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined,
            ),
            title: const Text('Daily study reminder'),
            subtitle: Text(
              s.enabled
                  ? "At ${_time(s.hour, s.minute)}, with today's tasks and "
                        'the cards due. Shown even when the app is closed.'
                  : 'Off. Turn it on to get a reminder every day.',
            ),
            value: s.enabled,
            onChanged: (on) => _save(context, ref, s.copyWith(enabled: on)),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            enabled: s.enabled,
            leading: const Icon(Icons.schedule),
            title: const Text('Reminder time'),
            trailing: OutlinedButton(
              onPressed: s.enabled ? () => _pickTime(context, ref, s) : null,
              child: Text(_time(s.hour, s.minute)),
            ),
          ),
        ],
      ),
      AsyncError() => const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.error_outline),
        title: Text('Reminder settings could not be read.'),
      ),
      // Reading the small settings file is instant: no spinner.
      _ => const SizedBox.shrink(),
    };
  }
}
