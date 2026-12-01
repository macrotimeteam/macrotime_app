import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/macro_time_mark.dart';
import 'package:macro_time/features/auth/presentation/sign_in_welcome.dart';

enum _Mode { welcome, signIn, create, reset }

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.auth});
  final FirebaseAuth auth;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  _Mode _mode = _Mode.welcome;
  bool _busy = false;
  bool _hidePassword = true;
  String? _error, _status;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _show(_Mode mode) {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _password.clear();
    setState(() {
      _mode = mode;
      _error = null;
      _status = null;
      _hidePassword = true;
    });
  }

  void _back() => _show(_mode == _Mode.reset ? _Mode.signIn : _Mode.welcome);

  InputDecoration _field(String label, {Widget? action}) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        suffixIcon: action,
      );

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_busy || _form.currentState?.validate() != true) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    final email = _email.text.trim();
    try {
      switch (_mode) {
        case _Mode.welcome:
          return;
        case _Mode.signIn:
          await widget.auth.signInWithEmailAndPassword(
              email: email, password: _password.text);
          break;
        case _Mode.create:
          await widget.auth.createUserWithEmailAndPassword(
              email: email, password: _password.text);
          break;
        case _Mode.reset:
          await widget.auth.sendPasswordResetEmail(email: email);
          if (mounted) {
            setState(() {
              _mode = _Mode.signIn;
              _status = 'Check your inbox for a password reset email.';
            });
          }
          break;
      }
    } on FirebaseAuthException catch (error) {
      if (!mounted) return;
      setState(() => _error = switch (error.code) {
            'invalid-credential' ||
            'wrong-password' ||
            'user-not-found' =>
              'Check your email and password, then try again.',
            'email-already-in-use' =>
              'An account already uses that email. Try signing in.',
            'weak-password' => 'Choose a stronger password.',
            'network-request-failed' =>
              'Check your internet connection and try again.',
            'too-many-requests' =>
              'Too many attempts. Wait a moment and try again.',
            _ => 'Could not complete that request. Try again.',
          });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not complete that request. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_mode == _Mode.welcome) {
      return Scaffold(
        backgroundColor: AppColors.ivory,
        body: SafeArea(
          child: SignInWelcome(
            continueWithEmail: () => _show(_Mode.signIn),
            createAccount: () => _show(_Mode.create),
          ),
        ),
      );
    }
    final action = switch (_mode) {
      _Mode.welcome => 'Continue with email',
      _Mode.signIn => 'Sign in',
      _Mode.create => 'Create account',
      _Mode.reset => 'Send reset link',
    };
    final heading = switch (_mode) {
      _Mode.welcome => 'MacroTime',
      _Mode.signIn => 'Sign in to MacroTime',
      _Mode.create => 'Create your account',
      _Mode.reset => 'Reset your password',
    };
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(
          backgroundColor: AppColors.ivory,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Back',
            onPressed: _busy ? null : _back,
          ),
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: ListView(
                key: ValueKey(_mode),
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                shrinkWrap: true,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppColors.pine,
                        borderRadius: BorderRadius.all(Radius.circular(16)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.all(6),
                        child: SizedBox.square(
                          dimension: 40,
                          child: MacroTimeMark(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Semantics(
                    header: true,
                    child: Text(
                      heading,
                      style:
                          Theme.of(context).textTheme.headlineLarge?.copyWith(
                                color: AppColors.pine,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -1,
                              ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(
                        children: [
                          TextFormField(
                            controller: _email,
                            enabled: !_busy,
                            autofillHints: const [AutofillHints.email],
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: _mode == _Mode.reset
                                ? TextInputAction.done
                                : TextInputAction.next,
                            autocorrect: false,
                            decoration: _field('Email'),
                            validator: _validateEmail,
                            onFieldSubmitted:
                                _mode == _Mode.reset ? (_) => _submit() : null,
                          ),
                          if (_mode != _Mode.reset) ...[
                            const SizedBox(height: 12),
                            TextFormField(
                              controller: _password,
                              enabled: !_busy,
                              obscureText: _hidePassword,
                              autocorrect: false,
                              enableSuggestions: false,
                              autofillHints: [
                                _mode == _Mode.create
                                    ? AutofillHints.newPassword
                                    : AutofillHints.password
                              ],
                              decoration: _field(
                                'Password',
                                action: IconButton(
                                  tooltip: _hidePassword
                                      ? 'Show password'
                                      : 'Hide password',
                                  onPressed: () => setState(
                                      () => _hidePassword = !_hidePassword),
                                  icon: Icon(_hidePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined),
                                ),
                              ),
                              validator: (value) {
                                if (value == null || value.isEmpty) {
                                  return 'Enter your password.';
                                }
                                if (_mode == _Mode.create && value.length < 8) {
                                  return 'Use at least eight characters.';
                                }
                                return null;
                              },
                              onFieldSubmitted: (_) => _submit(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_error != null || _status != null) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: Text(_error ?? _status!,
                          style: TextStyle(
                              color: _error == null
                                  ? AppColors.pine
                                  : Theme.of(context).colorScheme.error)),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(56),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(18)),
                    ),
                    child: Text(_busy ? 'Please wait…' : action),
                  ),
                  if (_mode == _Mode.signIn) ...[
                    TextButton(
                      onPressed: _busy ? null : () => _show(_Mode.reset),
                      child: const Text('Forgot password?'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _show(_Mode.create),
                      child: const Text('Create an account'),
                    ),
                  ] else
                    TextButton(
                      onPressed: _busy ? null : () => _show(_Mode.signIn),
                      child: const Text('Back to sign in'),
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
