import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/account_providers.dart';
import '../data/account_service.dart';
import '../data/remember_me.dart';

enum _Mode { signIn, signUp }

/// Log in, or create an account (name, email, password twice).
///
/// With [lockedEmail] ("Remember me" was off): that account is still signed
/// in and only its password is asked again, or the student switches account.
class AccountForm extends ConsumerStatefulWidget {
  const AccountForm({
    super.key,
    this.lockedEmail,
    this.onPasswordTyping,
    this.submitKey,
  });

  final String? lockedEmail;

  /// Called with true while a hidden password is being typed, false after.
  final ValueChanged<bool>? onPasswordTyping;

  /// Put on the main button, so the screen can line things up with it.
  final GlobalKey? submitKey;

  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _repeatPassword = TextEditingController();
  final _passwordFocus = FocusNode();
  final _repeatFocus = FocusNode();
  bool _passwordTyping = false;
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
    _passwordFocus.addListener(_reportPasswordTyping);
    _repeatFocus.addListener(_reportPasswordTyping);
  }

  /// Tells the listener whether a hidden password is being typed.
  void _reportPasswordTyping() {
    final typing =
        !_showPassword && (_passwordFocus.hasFocus || _repeatFocus.hasFocus);
    if (typing == _passwordTyping) return;
    _passwordTyping = typing;
    widget.onPasswordTyping?.call(typing);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _repeatPassword.dispose();
    _passwordFocus.dispose();
    _repeatFocus.dispose();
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
      if (mounted) {
        setState(() {
          _error = e.message;
          // The email has an account already: go to sign in, email kept.
          if (e.code == AccountErrorCode.emailTaken) _mode = _Mode.signIn;
        });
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
        await _service.signUp(
          email: email,
          password: password,
          name: _name.text.trim(),
        );
      } else if (widget.lockedEmail != null) {
        // Already signed in: open only once the password is right.
        await _service.signIn(email: email, password: password);
        await _keepChoice();
      } else {
        await _keepChoice();
        await _service.signIn(email: email, password: password);
      }
      if (mounted) {
        _password.clear();
        _repeatPassword.clear();
      }
    });
  }

  void _switchMode(_Mode mode) {
    setState(() {
      _mode = mode;
      _error = null;
      _info = null;
      _form.currentState?.reset();
    });
    // Fields come and go: check again what is focused once they settle.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportPasswordTyping();
    });
  }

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
    // Everything is in the account: nothing is lost, so no question.
    if (unsynced == 0) return _run(service.signOut);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'Lose $unsynced unsynced '
          '${unsynced == 1 ? 'change' : 'changes'}?',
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
    final title = switch (_mode) {
      _ when widget.lockedEmail != null => 'Welcome back',
      _Mode.signIn => 'Log in',
      _Mode.signUp => 'Create account',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: theme.textTheme.headlineMedium),
        ),
        const SizedBox(height: 24),
        _credentials(),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: TextStyle(color: theme.colorScheme.error),
              ),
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

  Widget _credentials() {
    final signUp = _mode == _Mode.signUp;
    final locked = widget.lockedEmail;
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (signUp) ...[
            TextFormField(
              // Keys keep each field's state (and focus) with that field
              // when switching between log in and create account.
              key: const ValueKey('name'),
              controller: _name,
              enabled: !_busy,
              autofocus: true,
              keyboardType: TextInputType.name,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.person_outline),
              ),
              validator: (v) =>
                  (v?.trim() ?? '').isEmpty ? 'Enter your name' : null,
            ),
            const SizedBox(height: 12),
          ],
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
              key: const ValueKey('email'),
              controller: _email,
              enabled: !_busy,
              autofocus: !signUp,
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
                return ok ? null : 'Not a valid email';
              },
            ),
          const SizedBox(height: 12),
          TextFormField(
            key: const ValueKey('password'),
            controller: _password,
            focusNode: _passwordFocus,
            enabled: !_busy,
            autofocus: locked != null,
            obscureText: !_showPassword,
            autofillHints: [
              signUp ? AutofillHints.newPassword : AutofillHints.password,
            ],
            textInputAction: signUp
                ? TextInputAction.next
                : TextInputAction.done,
            onFieldSubmitted: (_) {
              if (!signUp) _submit();
            },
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
                onPressed: () {
                  setState(() => _showPassword = !_showPassword);
                  // A shown password is not hidden typing any more.
                  _reportPasswordTyping();
                },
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
          if (signUp) ...[
            const SizedBox(height: 12),
            TextFormField(
              key: const ValueKey('repeat'),
              controller: _repeatPassword,
              focusNode: _repeatFocus,
              enabled: !_busy,
              obscureText: !_showPassword,
              autofillHints: const [AutofillHints.newPassword],
              onFieldSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: 'Confirm password',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.lock_outline),
              ),
              validator: (v) {
                if ((v ?? '').isEmpty) return 'Repeat your password';
                if (v != _password.text) return "Passwords don't match";
                return null;
              },
            ),
          ],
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
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: widget.submitKey,
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            child: _spinnerOr(signUp ? 'Create account' : 'Log in'),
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
                    ? 'Already have an account? Log in'
                    : 'New here? Create an account',
              ),
            ),
        ],
      ),
    );
  }
}
