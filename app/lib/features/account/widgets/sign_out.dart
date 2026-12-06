import 'package:material_ui/material_ui.dart';

import '../data/account_service.dart';

/// Signs out after asking, as Settings and the profile menu both do.
///
/// Signing out removes this device's courses, notes and progress, so it is
/// confirmed; with unsynced changes it offers "Sync, then sign out" first.
/// [onStart] runs once the user has chosen, before the work starts.
/// Returns null when signed out or cancelled, otherwise a message to show.
Future<String?> confirmSignOut(
  BuildContext context,
  AccountService service, {
  VoidCallback? onStart,
}) async {
  final int unsynced;
  try {
    unsynced = await service.unsyncedChanges();
  } catch (_) {
    return 'Could not check for unsynced changes.';
  }
  if (!context.mounted) return null;
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sign out?'),
      content: Text(
        unsynced == 0
            ? 'Your courses, notes and progress are removed from this '
                  'device. They stay in your account.'
            : '$unsynced ${unsynced == 1 ? 'change has' : 'changes have'} '
                  'not been synced yet and would be lost. Your courses, '
                  'notes and progress are removed from this device.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (unsynced > 0)
          TextButton(
            onPressed: () => Navigator.pop(context, 'anyway'),
            child: const Text('Sign out anyway'),
          ),
        FilledButton(
          onPressed: () =>
              Navigator.pop(context, unsynced > 0 ? 'sync' : 'anyway'),
          child: Text(unsynced > 0 ? 'Sync, then sign out' : 'Sign out'),
        ),
      ],
    ),
  );
  if (choice == null) return null;
  onStart?.call();
  try {
    if (choice == 'sync') {
      const stillUnsynced =
          'Some changes could not be synced, so you are still signed in. '
          'Check your connection and try again.';
      try {
        await service.syncNow();
      } catch (_) {
        return stillUnsynced;
      }
      if (await service.unsyncedChanges() > 0) return stillUnsynced;
    }
    await service.signOut();
    return null;
  } on AccountException catch (e) {
    return e.message;
  } catch (_) {
    return const AccountException(AccountErrorCode.unknown).message;
  }
}
