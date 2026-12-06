import 'package:material_ui/material_ui.dart';

import '../account/widgets/account_section.dart';
import '../courses/widgets/state_views.dart';
import 'widgets/settings_group.dart';
import 'widgets/sync_section.dart';
import 'widgets/upload_files_switch.dart';

/// Account: who you are, and keeping your work in sync (profile menu).
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  static const path = '/settings/account';

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Account')),
    body: MaxWidth(
      width: 760,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          SettingsGroup(title: 'Profile', children: [AccountSection()]),
          SettingsGroup(
            title: 'Sync',
            children: [SyncStatus(), UploadFilesSwitch()],
          ),
        ],
      ),
    ),
  );
}
