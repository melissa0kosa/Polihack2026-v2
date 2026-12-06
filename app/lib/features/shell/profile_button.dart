import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../account/data/account_providers.dart';
import '../account/widgets/sign_out.dart';

/// "Profile" in the navigation panel: who is signed in, and a way to a menu of
/// the account pages. Shows the name (or "Profile"), the email and an initial
/// when signed in; a person icon and "Not signed in" otherwise.
class ProfileButton extends ConsumerWidget {
  const ProfileButton({super.key, required this.extended, this.padding});

  /// The labelled button with name and email; otherwise only the avatar.
  final bool extended;

  /// Space around the button; null for the default.
  final EdgeInsetsGeometry? padding;

  /// The button's width in the labelled sidebar, and the menu's.
  static const buttonWidth = 232.0;

  /// The menu, grouped by what each page is for (#299).
  static const sections = [
    (
      title: 'Your account',
      items: [
        (
          label: 'Account',
          subtitle: 'Profile and sync',
          icon: Icons.manage_accounts_outlined,
          path: '/settings/account',
        ),
        (
          label: 'Manage subscription',
          subtitle: 'Your plan and usage',
          icon: Icons.workspace_premium_outlined,
          path: '/settings/subscriptions',
        ),
      ],
    ),
    (
      title: 'The app',
      items: [
        (
          label: 'Preferences',
          subtitle: 'Study plan and reminders',
          icon: Icons.tune,
          path: '/settings/preferences',
        ),
        (
          label: 'Settings',
          subtitle: 'Appearance and reading',
          icon: Icons.settings_outlined,
          path: '/settings',
        ),
      ],
    ),
  ];

  /// Every page in the menu, in order.
  static final items = [for (final s in sections) ...s.items];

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
      padding:
          padding ??
          (extended
              ? const EdgeInsets.fromLTRB(16, 8, 8, 16)
              : const EdgeInsets.only(bottom: 16)),
      child: MenuAnchor(
        alignmentOffset: const Offset(0, 6),
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(palette.raised),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(8),
          shadowColor: WidgetStatePropertyAll(
            Colors.black.withValues(alpha: 0.25),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 8),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: palette.border),
            ),
          ),
        ),
        menuChildren: [
          _MenuReveal(
            child: SizedBox(
              // The labelled sidebar: as wide as the button, so the menu
              // stays inside the sidebar. The narrow rail can't hold it.
              width: extended ? buttonWidth : 280,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The rail shows only the avatar: say who is signed in.
                  if (!extended) ...[
                    _MenuHeader(avatar: avatar, title: title, detail: detail),
                    const Divider(height: 9),
                  ],
                  for (final (i, section) in sections.indexed) ...[
                    if (i > 0) const Divider(height: 17),
                    _SectionLabel(section.title),
                    for (final item in section.items)
                      _MenuItem(
                        icon: item.icon,
                        label: item.label,
                        subtitle: item.subtitle,
                        onPressed: () => context.go(item.path),
                      ),
                  ],
                  if (user != null &&
                      ref.watch(accountServiceProvider).isAvailable) ...[
                    const Divider(height: 17),
                    _MenuItem(
                      icon: Icons.logout,
                      label: 'Log out',
                      onPressed: () => _logOut(context, ref),
                    ),
                  ],
                ],
              ),
            ),
          ),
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
      width: buttonWidth,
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

/// The menu fades in and rises a little from the button; instant with
/// Reduce motion.
class _MenuReveal extends StatelessWidget {
  const _MenuReveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
          child: Transform.scale(
            scale: 0.97 + 0.03 * t,
            alignment: Alignment.bottomLeft,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _MenuHeader extends StatelessWidget {
  const _MenuHeader({
    required this.avatar,
    required this.title,
    required this.detail,
  });

  final Widget avatar;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          avatar,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: AppPalette.of(context).muted, letterSpacing: 0.4),
      ),
    ),
  );
}

/// One menu entry: an icon in a soft chip, the page's name and, below it,
/// what you find there.
class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.subtitle,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return MenuItemButton(
      onPressed: onPressed,
      style: MenuItemButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        minimumSize: const Size.fromHeight(48),
      ),
      leadingIcon: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 18, color: p.ink),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: theme.textTheme.bodyLarge, softWrap: true),
            if (subtitle != null)
              Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(color: p.muted),
                softWrap: true,
              ),
          ],
        ),
      ),
    );
  }
}
