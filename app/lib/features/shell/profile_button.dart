import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../account/data/account_providers.dart';

/// "Profile" at the bottom of the sidebar: who is signed in, and a way to
/// the account settings. Shows the name (or "Profile"), the email and an
/// initial when signed in; a person icon and "Not signed in" otherwise.
class ProfileButton extends ConsumerWidget {
  const ProfileButton({super.key, required this.extended});

  /// The labelled sidebar; the narrow rail shows only the avatar.
  final bool extended;

  static const path = '/settings';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
    void open() => context.go(path);

    if (!extended) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: IconButton(
          tooltip: name == null ? 'Profile · $detail' : '$name · $detail',
          onPressed: open,
          icon: avatar,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 16),
      child: SizedBox(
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
      ),
    );
  }
}
