import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../account/data/account_providers.dart';
import '../account/widgets/sign_out.dart';

/// "Profile" at the bottom of the sidebar: who is signed in, and a way to
/// a menu of the account pages. Shows the name (or "Profile"), the email and an
/// initial when signed in; a person icon and "Not signed in" otherwise.
class ProfileButton extends ConsumerWidget {
  const ProfileButton({super.key, required this.extended});

  /// The labelled sidebar; the narrow rail shows only the avatar.
  final bool extended;

  /// The menu that opens from the button (#299).
  static const items = [
    (label: 'Settings', icon: Icons.settings_outlined, path: '/settings'),
    (
      label: 'Account',
      icon: Icons.manage_accounts_outlined,
      path: '/settings?section=profile',
    ),
    (
      label: 'Preferences',
      icon: Icons.tune,
      path: '/settings?section=preferences',
    ),
    (
      label: 'Manage subscription',
      icon: Icons.workspace_premium_outlined,
      path: '/settings/subscriptions',
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final user = ref.watch(accountUserProvider).value;
    final name = switch (user?.name?.trim()) {
      final n? when n.isNotEmpty => n,
      _ => null,
    };
    final email = user?.email;
    // The name when one was given (#299), with the email below it.
    final title = name ?? 'Profile';
    final detail = email ?? 'Not signed in';
    final initialFrom = name ?? email;
    final initial = initialFrom == null || initialFrom.isEmpty
        ? null
        : initialFrom.characters.first.toUpperCase();
    final palette = AppPalette.of(context);
    final avatar = Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.surface,
        shape: BoxShape.circle,
        border: Border.all(color: palette.border),
      ),
      child: initial == null
          ? Icon(Icons.person_outline, size: 18, color: palette.ink)
          : Text(
              initial,
              style: theme.textTheme.labelLarge?.copyWith(
                color: palette.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
    return Padding(
      padding: extended
          ? const EdgeInsets.fromLTRB(16, 8, 8, 16)
          : const EdgeInsets.only(bottom: 16),
      child: MenuAnchor(
        alignmentOffset: const Offset(0, 4),
        menuChildren: [
          for (final item in items)
            MenuItemButton(
              leadingIcon: Icon(item.icon),
              onPressed: () => context.go(item.path),
              child: Text(item.label),
            ),
          if (user != null &&
              ref.watch(accountServiceProvider).isAvailable) ...[
            const Divider(height: 8),
            MenuItemButton(
              leadingIcon: const Icon(Icons.logout),
              onPressed: () => _logOut(context, ref),
              child: const Text('Log out'),
            ),
          ],
        ],
        builder: (context, controller, _) => _button(
          context,
          open: () =>
              controller.isOpen ? controller.close() : controller.open(),
          avatar: avatar,
          name: name,
          title: title,
          detail: detail,
        ),
      ),
    );
  }

  /// The same confirmed sign-out as Settings; a failure shows as a snackbar.
  static Future<void> _logOut(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final error = await confirmSignOut(
      context,
      ref.read(accountServiceProvider),
    );
    if (error != null) messenger?.showSnackBar(SnackBar(content: Text(error)));
  }

  Widget _button(
    BuildContext context, {
    required VoidCallback open,
    required Widget avatar,
    required String? name,
    required String title,
    required String detail,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (!extended) {
      return IconButton(
        tooltip: name == null ? 'Profile · $detail' : '$name · $detail',
        onPressed: open,
        icon: avatar,
      );
    }
    return SizedBox(
      width: 232,
      child: Semantics(
        button: true,
        label: name == null ? 'Profile, $detail' : 'Profile, $name, $detail',
        excludeSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: open,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                children: [
                  avatar,
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
