import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account_providers.dart';
import '../data/account_service.dart';
import '../data/remember_me.dart';

/// The signed-in account in Settings: who it is, "Remember me" and sign
/// out (#63). Signing in happens on the welcome screen before the app opens.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _busy = false;
  String? _error;

  AccountService get _service => ref.read(accountServiceProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on AccountException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on _StillUnsynced {
      if (mounted) {
        setState(
          () => _error =
              'Some changes could not be synced, so you are still signed '
              'in. Check your connection and try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = const AccountException(AccountErrorCode.unknown).message,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    final service = _service;
    final int unsynced;
    try {
      unsynced = await service.unsyncedChanges();
    } catch (_) {
      setState(() => _error = 'Could not check for unsynced changes.');
      return;
    }
    if (!mounted) return;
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
    if (choice == null || !mounted) return;
    await _run(() async {
      if (choice == 'sync') {
        try {
          await service.syncNow();
        } catch (_) {
          throw const _StillUnsynced();
        }
        if (await service.unsyncedChanges() > 0) throw const _StillUnsynced();
      }
      await service.signOut();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = ref.watch(accountServiceProvider);
    if (!service.isAvailable) {
      return const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.person_off_outlined),
        title: Text('Accounts are not available in this local-only build'),
      );
    }
    final user = ref.watch(accountUserProvider);
    final Widget body = switch (user) {
      AsyncData(value: final u?) => _signedIn(u),
      AsyncData() => const Text('Not signed in.'),
      AsyncError() => const Text('Could not read the account.'),
      _ => const LinearProgressIndicator(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        if (user.value != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Remember me'),
            subtitle: const Text(
              'Off: your password is asked each time the app starts.',
            ),
            value: ref.watch(rememberMeProvider).value ?? true,
            onChanged: (v) => ref.read(rememberMeProvider.notifier).set(v),
          ),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }

  Widget _signedIn(AccountUser user) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: CircleAvatar(
      child: Text(user.email.isEmpty ? '?' : user.email[0].toUpperCase()),
    ),
    title: Text(user.email),
    subtitle: const Text('Signed in · your study data syncs'),
    trailing: OutlinedButton(
      onPressed: _busy ? null : _signOut,
      child: _busy
          ? const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Text('Sign out'),
    ),
  );
}

class _StillUnsynced implements Exception {
  const _StillUnsynced();
}
