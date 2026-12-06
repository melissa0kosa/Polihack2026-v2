import 'package:material_ui/material_ui.dart';

import '../account/widgets/account_section.dart';
import '../shell/page_width.dart';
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
    body: ListView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      children: const [
        PageFrame(
          kind: PageKind.form,
          child: FormColumns(
            left: [
              SettingsGroup(title: 'Profile', children: [AccountSection()]),
            ],
            right: [
              SettingsGroup(
                title: 'Sync',
                children: [SyncStatus(), UploadFilesSwitch()],
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
