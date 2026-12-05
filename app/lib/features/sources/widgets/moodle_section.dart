import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/moodle_auth.dart';
import '../data/moodle_url.dart';
import '../data/sources_providers.dart';

enum _LoginMode { password, key }

/// Moodle sign-in form, or the connected site with a disconnect button.
class MoodleSection extends ConsumerWidget {
  const MoodleSection({super.key, this.showTitle = true});

  /// False on Moodle's own page, whose title already says "Moodle".
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final connection = ref.watch(moodleConnectionProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitle) Text('Moodle', style: theme.textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          'Connect your university’s Moodle to get new course files by '
          'themselves.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        switch (connection) {
          AsyncData(value: final c?) => _Connected(connection: c),
          AsyncData() => const _MoodleForm(),
          AsyncError() => Row(
            children: [
              Icon(Icons.error_outline, color: theme.colorScheme.error),
              const SizedBox(width: 8),
              const Expanded(child: Text('Could not load the Moodle status.')),
              TextButton(
                onPressed: () => ref.invalidate(moodleConnectionProvider),
                child: const Text('Retry'),
              ),
            ],
          ),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

class _Connected extends ConsumerWidget {
  const _Connected({required this.connection});

  final MoodleConnection connection;

  Future<void> _disconnect(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect Moodle?'),
        content: const Text(
          'New files won’t be downloaded. Your lectures stay.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(moodleAuthServiceProvider).signOut();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Card(
      child: ListTile(
        leading: Icon(Icons.cloud_done, color: theme.colorScheme.primary),
        title: Text(
          'Connected to ${connection.siteName ?? connection.siteUrl}',
        ),
        subtitle: Text(
          [
            if (connection.userFullName != null)
              'Signed in as ${connection.userFullName}',
            connection.siteUrl,
          ].join('\n'),
        ),
        isThreeLine: connection.userFullName != null,
        trailing: TextButton(
          onPressed: () => _disconnect(context, ref),
          child: const Text('Disconnect'),
        ),
      ),
    );
  }
}

class _MoodleForm extends ConsumerStatefulWidget {
  const _MoodleForm();

  @override
  ConsumerState<_MoodleForm> createState() => _MoodleFormState();
}

class _MoodleFormState extends ConsumerState<_MoodleForm> {
  final _formKey = GlobalKey<FormState>();
  final _site = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _key = TextEditingController();
  _LoginMode _mode = _LoginMode.password;
  bool _busy = false;
  bool _showPassword = false;
  MoodleErrorCode? _error;

  @override
  void dispose() {
    _site.dispose();
    _username.dispose();
    _password.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    final siteUrl = normalizeMoodleUrl(_site.text)!;
    setState(() {
      _busy = true;
      _error = null;
    });
    final service = ref.read(moodleAuthServiceProvider);
    try {
      if (_mode == _LoginMode.password) {
        await service.signIn(
          siteUrl: siteUrl,
          username: _username.text.trim(),
          password: _password.text,
        );
      } else {
        await service.signInWithToken(
          siteUrl: siteUrl,
          token: _key.text.trim(),
        );
      }
      // Never keep the secrets around once signed in.
      _password.clear();
      _key.clear();
    } on MoodleAuthException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } catch (_) {
      if (mounted) setState(() => _error = MoodleErrorCode.unknown);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _required(String? value, String what) =>
      (value == null || value.trim().isEmpty) ? 'Enter your $what' : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = _error;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextFormField(
            controller: _site,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Moodle address',
              hintText: 'moodle.university.edu',
              prefixIcon: Icon(Icons.language),
              border: OutlineInputBorder(),
            ),
            validator: (value) => normalizeMoodleUrl(value ?? '') == null
                ? 'Enter your Moodle address, e.g. moodle.university.edu'
                : null,
          ),
          const SizedBox(height: 16),
          SegmentedButton<_LoginMode>(
            segments: const [
              ButtonSegment(
                value: _LoginMode.password,
                label: Text('Username and password'),
                icon: Icon(Icons.person_outline),
              ),
              ButtonSegment(
                value: _LoginMode.key,
                label: Text('Security key'),
                icon: Icon(Icons.key),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: _busy
                ? null
                : (s) => setState(() {
                    _mode = s.single;
                    _error = null;
                  }),
          ),
          const SizedBox(height: 16),
          if (_mode == _LoginMode.password) ...[
            TextFormField(
              controller: _username,
              enabled: !_busy,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Username',
                prefixIcon: Icon(Icons.person_outline),
                border: OutlineInputBorder(),
              ),
              validator: (v) => _required(v, 'username'),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              enabled: !_busy,
              obscureText: !_showPassword,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _showPassword ? 'Hide password' : 'Show password',
                  icon: Icon(
                    _showPassword ? Icons.visibility_off : Icons.visibility,
                  ),
                  onPressed: () =>
                      setState(() => _showPassword = !_showPassword),
                ),
              ),
              validator: (v) =>
                  (v == null || v.isEmpty) ? 'Enter your password' : null,
              onFieldSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 6),
            Text(
              'Your password goes only to your Moodle and is never saved.',
              style: theme.textTheme.bodySmall,
            ),
          ] else ...[
            TextFormField(
              controller: _key,
              enabled: !_busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Security key',
                prefixIcon: Icon(Icons.key),
                border: OutlineInputBorder(),
                helperText:
                    'In Moodle: Profile → Preferences → Security keys, '
                    'copy the "Moodle mobile web service" key.',
                helperMaxLines: 2,
              ),
              validator: (v) => _required(v, 'security key'),
              onFieldSubmitted: (_) => _submit(),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 12),
            Card(
              color: theme.colorScheme.errorContainer,
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: theme.colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        moodleErrorMessage(error),
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    if (error == MoodleErrorCode.ssoRequired &&
                        _mode == _LoginMode.password)
                      TextButton(
                        onPressed: () => setState(() {
                          _mode = _LoginMode.key;
                          _error = null;
                        }),
                        child: const Text('Use a security key'),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.login),
            label: Text(_busy ? 'Signing in…' : 'Sign in'),
          ),
        ],
      ),
    );
  }
}
