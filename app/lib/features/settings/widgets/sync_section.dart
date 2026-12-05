import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../account/data/account_providers.dart';
import '../../account/data/account_service.dart';

/// Whether this device's work is saved to the account (#299): "All changes
/// saved" or "N changes waiting", with **Sync now**. Checked again every
/// [refreshEvery] and after each sync.
class SyncStatus extends ConsumerStatefulWidget {
  const SyncStatus({
    super.key,
    this.refreshEvery = const Duration(seconds: 30),
  });

  final Duration refreshEvery;

  @override
  ConsumerState<SyncStatus> createState() => _SyncStatusState();
}

class _SyncStatusState extends ConsumerState<SyncStatus> {
  Timer? _timer;
  int? _waiting;
  bool _checkFailed = false;
  bool _busy = false;
  bool _syncFailed = false;

  AccountService get _service => ref.read(accountServiceProvider);

  @override
  void initState() {
    super.initState();
    _check();
    _timer = Timer.periodic(widget.refreshEvery, (_) => _check());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final n = await _service.unsyncedChanges();
      if (mounted) {
        setState(() {
          _waiting = n;
          _checkFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checkFailed = true);
    }
  }

  Future<void> _syncNow() async {
    setState(() {
      _busy = true;
      _syncFailed = false;
    });
    try {
      await _service.syncNow();
    } catch (_) {
      if (mounted) setState(() => _syncFailed = true);
    }
    await _check();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final service = ref.watch(accountServiceProvider);
    final signedIn = ref.watch(accountUserProvider).value != null;
    if (!service.isAvailable || !signedIn) {
      return const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.cloud_off_outlined),
        title: Text('Not syncing'),
        subtitle: Text('Your work is saved on this computer only.'),
      );
    }
    final waiting = _waiting;
    final (icon, title) = switch ((_checkFailed, waiting)) {
      (true, _) => (Icons.cloud_off_outlined, 'Could not check sync'),
      (_, null) => (Icons.cloud_outlined, 'Checking…'),
      (_, 0) => (Icons.cloud_done_outlined, 'All changes saved'),
      (_, 1) => (Icons.cloud_upload_outlined, '1 change waiting to sync'),
      (_, final n?) => (
        Icons.cloud_upload_outlined,
        '$n changes waiting to sync',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(icon),
          title: Text(title),
          subtitle: const Text('To your account, for your other devices.'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _syncNow,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            label: const Text('Sync now'),
          ),
        ),
        if (_syncFailed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Could not sync. Check your connection.',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    );
  }
}
