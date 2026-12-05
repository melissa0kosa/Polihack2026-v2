import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account_providers.dart';
import '../data/account_service.dart';

enum _Mode { signIn, signUp, confirm }

/// Sign in, create an account, or sign out (#63). Signing in starts sync.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _codeForm = GlobalKey<FormState>();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  AccountService get _service => ref.read(accountServiceProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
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

  void _submit() {
    if (_busy || !_form.currentState!.validate()) return;
    final email = _email.text.trim();
    final password = _password.text;
    _run(() async {
      if (_mode == _Mode.signUp) {
        final mustConfirm = await _service.signUp(
          email: email,
          password: password,
        );
        if (mustConfirm && mounted) setState(() => _mode = _Mode.confirm);
      } else {
        try {
          await _service.signIn(email: email, password: password);
        } on AccountException catch (e) {
          // Signed up earlier but never entered the code: ask for it here.
          if (e.code != AccountErrorCode.emailNotConfirmed) rethrow;
          if (mounted) setState(() => _mode = _Mode.confirm);
          rethrow;
        }
      }
      if (mounted) _password.clear();
    });
  }

  void _confirmCode() {
    if (_busy || !_codeForm.currentState!.validate()) return;
    _run(() async {
      await _service.confirmSignUp(
        email: _email.text.trim(),
        code: _code.text.trim(),
      );
      if (mounted) {
        _code.clear();
        setState(() => _mode = _Mode.signIn);
      }
    });
  }

  void _resend() => _run(() async {
    await _service.resendConfirmation(_email.text.trim());
    if (mounted) setState(() => _info = 'New code sent. Check your inbox.');
  });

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
      if (mounted) setState(() => _mode = _Mode.signIn);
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
      AsyncData() => switch (_mode) {
        _Mode.confirm => _confirm(),
        _ => _signInForm(),
      },
      AsyncError() => const Text('Could not read the account.'),
      _ => const LinearProgressIndicator(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        body,
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_info case final info?)
          Padding(padding: const EdgeInsets.only(top: 12), child: Text(info)),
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

  Widget _confirm() => Align(
    alignment: AlignmentDirectional.centerStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Form(
        key: _codeForm,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.mark_email_unread_outlined),
              title: const Text('Confirm your email'),
              subtitle: Text(
                'We sent a code to ${_email.text.trim()}. Enter it here.',
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _code,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              onFieldSubmitted: (_) => _confirmCode(),
              decoration: const InputDecoration(
                labelText: 'Code',
                border: OutlineInputBorder(),
              ),
              validator: (v) {
                final code = v?.trim() ?? '';
                if (code.isEmpty) return 'Enter the code from the email';
                return RegExp(r'^\d{6,10}$').hasMatch(code)
                    ? null
                    : 'The code is the 6 digits in the email';
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _busy ? null : _confirmCode,
                  child: const Text('Confirm'),
                ),
                TextButton(
                  onPressed: _busy ? null : _resend,
                  child: const Text('Send a new code'),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _mode = _Mode.signIn;
                          _error = null;
                          _info = null;
                          _code.clear();
                        }),
                  child: const Text('Back to sign in'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  Widget _signInForm() {
    final signUp = _mode == _Mode.signUp;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                signUp
                    ? 'Create an account to sync your courses and progress.'
                    : 'Sign in to sync your courses and progress.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _email,
                enabled: !_busy,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Email',
                  border: OutlineInputBorder(),
                ),
                validator: (v) {
                  final email = v?.trim() ?? '';
                  if (email.isEmpty) return 'Enter your email';
                  final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                      .hasMatch(email);
                  return ok ? null : 'This email address is not valid';
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _password,
                enabled: !_busy,
                obscureText: !_showPassword,
                autofillHints: [
                  signUp ? AutofillHints.newPassword : AutofillHints.password,
                ],
                onFieldSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: 'Password',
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
                validator: (v) {
                  final password = v ?? '';
                  if (password.isEmpty) return 'Enter your password';
                  if (signUp && password.length < 8) {
                    return 'Use at least 8 characters';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(signUp ? 'Create account' : 'Sign in'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _mode = signUp ? _Mode.signIn : _Mode.signUp;
                            _error = null;
                            _form.currentState?.reset();
                          }),
                    child: Text(
                      signUp
                          ? 'I have an account: sign in'
                          : 'New here? Create an account',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StillUnsynced implements Exception {
  const _StillUnsynced();
}
