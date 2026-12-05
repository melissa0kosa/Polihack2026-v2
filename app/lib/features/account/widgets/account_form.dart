import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account_providers.dart';
import '../data/account_service.dart';
import '../data/remember_me.dart';

enum _Mode { signIn, signUp, confirm }

/// Sign in, create an account and confirm it with the emailed code (#196).
///
/// With [lockedEmail] ("Remember me" was off): that account is still signed
/// in and only its password is asked again, or the student switches account.
class AccountForm extends ConsumerStatefulWidget {
  const AccountForm({super.key, this.lockedEmail});

  final String? lockedEmail;

  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _showPassword = false;
  bool _remember = true;
  String? _error;
  String? _info;

  @override
  void initState() {
    super.initState();
    _remember = ref.read(rememberMeProvider).value ?? true;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  AccountService get _service => ref.read(accountServiceProvider);

  String get _emailText => widget.lockedEmail ?? _email.text.trim();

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

  /// Saves "Remember me" and lets the app open for this run. Called just
  /// before the account becomes signed in, so the app opens in one step.
  Future<void> _keepChoice() async {
    await ref.read(rememberMeProvider.notifier).set(_remember);
    ref.read(unlockedProvider.notifier).unlock();
  }

  void _submit() {
    if (_busy || !_form.currentState!.validate()) return;
    final email = _emailText;
    final password = _password.text;
    _run(() async {
      if (_mode == _Mode.signUp) {
        await _keepChoice();
        final mustConfirm = await _service.signUp(
          email: email,
          password: password,
        );
        if (mustConfirm && mounted) {
          setState(() => _mode = _Mode.confirm);
          _code.clear();
        }
      } else if (widget.lockedEmail != null) {
        // Already signed in: open only once the password is right.
        await _service.signIn(email: email, password: password);
        await _keepChoice();
      } else {
        await _keepChoice();
        await _service.signIn(email: email, password: password);
      }
      if (mounted) _password.clear();
    });
  }

  void _confirm() {
    final code = _code.text.trim();
    if (_busy) return;
    if (code.length != 6) {
      setState(() => _error = 'Type the 6-digit code from the email.');
      return;
    }
    _run(() => _service.confirmSignUp(email: _emailText, code: code));
  }

  void _resend() => _run(() async {
    await _service.resendConfirmation(_emailText);
    if (mounted) setState(() => _info = 'New code sent. Check your inbox.');
  });

  void _switchMode(_Mode mode) => setState(() {
    _mode = mode;
    _error = null;
    _info = null;
    _form.currentState?.reset();
  });

  /// "Remember me" was off and someone else wants to sign in: sign this
  /// account out (which clears its data from this device) after syncing.
  Future<void> _useAnotherAccount() async {
    final service = _service;
    var unsynced = 0;
    try {
      await service.syncNow();
      unsynced = await service.unsyncedChanges();
    } catch (_) {
      unsynced = await service.unsyncedChanges().catchError((_) => 1);
    }
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Sign out ${widget.lockedEmail}?'),
        content: Text(
          unsynced == 0
              ? 'Its courses and progress are removed from this device. '
                    'They stay in the account.'
              : '$unsynced ${unsynced == 1 ? 'change' : 'changes'} could not '
                    'be synced and will be lost. Its courses and progress '
                    'are removed from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(service.signOut);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (title, subtitle) = switch (_mode) {
      _ when widget.lockedEmail != null => (
        'Welcome back',
        'Type your password to continue.',
      ),
      _Mode.signIn => ('Sign in', 'You need an account to use the app.'),
      _Mode.signUp => (
        'Create your account',
        'Your courses and progress are saved to it.',
      ),
      _Mode.confirm => (
        'Check your email',
        'We sent a 6-digit code to $_emailText.',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: theme.textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        if (_mode == _Mode.confirm && widget.lockedEmail == null)
          _confirmStep()
        else
          _credentials(),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_info case final info?)
          Padding(padding: const EdgeInsets.only(top: 16), child: Text(info)),
      ],
    );
  }

  Widget _spinnerOr(String label) => _busy
      ? const SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        )
      : Text(label);

  Widget _confirmStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _code,
        enabled: !_busy,
        autofocus: true,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        onSubmitted: (_) => _confirm(),
        style: Theme.of(context).textTheme.headlineSmall
            ?.copyWith(letterSpacing: 8),
        decoration: const InputDecoration(
          labelText: '6-digit code',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 16),
      FilledButton(
        onPressed: _busy ? null : _confirm,
        child: _spinnerOr('Confirm'),
      ),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        children: [
          TextButton(
            onPressed: _busy ? null : _resend,
            child: const Text('Send a new code'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _switchMode(_Mode.signUp),
            child: const Text('Change email'),
          ),
        ],
      ),
    ],
  );

  Widget _credentials() {
    final signUp = _mode == _Mode.signUp;
    final locked = widget.lockedEmail;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (locked != null)
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.person_outline),
              ),
              child: Text(locked),
            )
          else
            TextFormField(
              controller: _email,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Email',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.mail_outline),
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
            autofocus: locked != null,
            obscureText: !_showPassword,
            autofillHints: [
              signUp ? AutofillHints.newPassword : AutofillHints.password,
            ],
            onFieldSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: signUp ? 'At least 8 characters' : null,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: _showPassword ? 'Hide password' : 'Show password',
                icon: Icon(
                  _showPassword ? Icons.visibility_off : Icons.visibility,
                ),
                onPressed: () => setState(() => _showPassword = !_showPassword),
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
          const SizedBox(height: 4),
          CheckboxListTile(
            value: _remember,
            onChanged: _busy
                ? null
                : (v) => setState(() => _remember = v ?? true),
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('Remember me'),
            subtitle: const Text('Stay signed in on this device'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            child: _spinnerOr(signUp ? 'Create account' : 'Sign in'),
          ),
          const SizedBox(height: 8),
          if (locked != null)
            TextButton(
              onPressed: _busy ? null : _useAnotherAccount,
              child: const Text('Use another account'),
            )
          else
            TextButton(
              onPressed: _busy
                  ? null
                  : () => _switchMode(signUp ? _Mode.signIn : _Mode.signUp),
              child: Text(
                signUp
                    ? 'Already have an account? Sign in'
                    : 'New here? Create an account',
              ),
            ),
        ],
      ),
    );
  }
}
