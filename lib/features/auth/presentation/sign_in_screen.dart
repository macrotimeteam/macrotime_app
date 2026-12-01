import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/macro_time_mark.dart';
import 'package:macro_time/features/auth/presentation/sign_in_welcome.dart';

enum _Mode { welcome, signIn, create, reset, phone, code }

final _googleSignIn = GoogleSignIn();

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key, required this.auth});
  final FirebaseAuth auth;

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _phone = TextEditingController();
  final _code = TextEditingController();
  final _form = GlobalKey<FormState>();
  _Mode _mode = _Mode.welcome;
  bool _busy = false;
  bool _hidePassword = true;
  bool _verifyingCode = false;
  int _phoneRequest = 0;
  String? _verificationId;
  int? _resendToken;
  String? _error, _status;

  bool get _phoneFlow => _mode == _Mode.phone || _mode == _Mode.code;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  void _show(_Mode mode) {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    _password.clear();
    _code.clear();
    _phoneRequest++;
    _verificationId = null;
    _resendToken = null;
    setState(() {
      _mode = mode;
      _error = null;
      _status = null;
      _hidePassword = true;
    });
  }

  void _back() => _show(switch (_mode) {
        _Mode.reset => _Mode.signIn,
        _Mode.code => _Mode.phone,
        _ => _Mode.welcome,
      });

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

  Future<void> _signInWithGoogle() => _run(() async {
        // Open the account chooser again after someone signs out of MacroTime.
        await _googleSignIn.signOut();
        final account = await _googleSignIn.signIn();
        if (account == null) return;
        final tokens = await account.authentication;
        final idToken = tokens.idToken;
        if (idToken == null) {
          throw FirebaseAuthException(code: 'google-token-unavailable');
        }
        await widget.auth.signInWithCredential(
          GoogleAuthProvider.credential(idToken: idToken),
        );
      });

  Future<void> _signInWithApple() => _run(() async {
        final apple = AppleAuthProvider()
          ..addScope('name')
          ..addScope('email');
        await widget.auth.signInWithProvider(apple);
      });

  String get _phoneNumber {
    final number = _phone.text.replaceAll(RegExp(r'[\s().-]'), '');
    if (RegExp(r'^\d{10}$').hasMatch(number)) return '+1$number';
    if (RegExp(r'^1\d{10}$').hasMatch(number)) return '+$number';
    return number;
  }

  Future<void> _requestCode() async {
    if (_busy) return;
    final request = ++_phoneRequest;
    bool isCurrent() => mounted && _phoneRequest == request;

    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });

    void codeSent(String verificationId, int? resendToken) {
      if (!isCurrent()) return;
      _code.clear();
      setState(() {
        _verificationId = verificationId;
        _resendToken = resendToken;
        _mode = _Mode.code;
        if (!_verifyingCode) _busy = false;
      });
    }

    void failed(String message) {
      if (!isCurrent() || _verifyingCode) return;
      _phoneRequest++;
      setState(() {
        _error = message;
        _busy = false;
      });
    }

    try {
      await widget.auth.verifyPhoneNumber(
        phoneNumber: _phoneNumber,
        forceResendingToken: _resendToken,
        verificationCompleted: (credential) {
          if (!isCurrent() || _verifyingCode) return;
          unawaited(_verifyCode(credential, automatic: true));
        },
        verificationFailed: (error) => failed(_authError(error)),
        codeSent: codeSent,
        codeAutoRetrievalTimeout: (verificationId) {
          if (isCurrent() && _busy && !_verifyingCode) {
            codeSent(verificationId, null);
          }
        },
      );
    } on FirebaseAuthException catch (error) {
      failed(_authError(error));
    } catch (_) {
      failed('Could not send a verification code. Try again.');
    }
  }

  Future<void> _verifyCode(PhoneAuthCredential credential,
      {bool automatic = false}) async {
    _verifyingCode = true;
    try {
      await _run(() async {
        await widget.auth.signInWithCredential(credential);
        _phoneRequest++;
      }, allowBusy: automatic);
    } finally {
      _verifyingCode = false;
    }
  }

  String _authError(FirebaseAuthException error) => switch (error.code) {
        'invalid-credential' ||
        'wrong-password' ||
        'user-not-found' =>
          _mode == _Mode.signIn
              ? 'Check your email and password, then try again.'
              : 'Could not verify your sign-in. Try again.',
        'account-exists-with-different-credential' ||
        'email-already-in-use' =>
          'An account already uses that email. Sign in with your original method.',
        'weak-password' => 'Choose a stronger password.',
        'network-request-failed' =>
          'Check your internet connection and try again.',
        'too-many-requests' ||
        'quota-exceeded' =>
          'Too many attempts. Wait a moment and try again.',
        'invalid-phone-number' => 'Check the phone number and country code.',
        'invalid-verification-code' =>
          'That code didn’t match. Check it and try again.',
        'session-expired' ||
        'code-expired' =>
          'That code expired. Send a new code to continue.',
        'web-context-cancelled' =>
          'Verification was canceled. Send a new code to try again.',
        'operation-not-allowed' =>
          'This sign-in method is currently unavailable.',
        _ => 'Could not complete that request. Try again.',
      };

  Future<void> _run(Future<void> Function() action,
      {bool allowBusy = false}) async {
    if (_busy && !allowBusy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      await action();
    } on FirebaseAuthException catch (error) {
      if (!mounted || error.code == 'canceled') return;
      setState(() => _error = _authError(error));
    } on PlatformException catch (error) {
      if (!mounted || error.code == GoogleSignIn.kSignInCanceledError) return;
      setState(() => _error = 'Could not complete that request. Try again.');
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not complete that request. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy || _form.currentState?.validate() != true) return;
    if (_mode == _Mode.phone) return _requestCode();
    if (_mode == _Mode.code) {
      return _verifyCode(PhoneAuthProvider.credential(
        verificationId: _verificationId!,
        smsCode: _code.text,
      ));
    }
    final email = _email.text.trim();
    await _run(() async {
      switch (_mode) {
        case _Mode.welcome:
        case _Mode.phone:
        case _Mode.code:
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
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_mode == _Mode.welcome) {
      final platform = Theme.of(context).platform;
      final apple = !kIsWeb && platform == TargetPlatform.iOS;
      final mobile = apple || (!kIsWeb && platform == TargetPlatform.android);
      return Scaffold(
        backgroundColor: AppColors.ivory,
        body: SafeArea(
          child: SignInWelcome(
            continueWithGoogle: mobile ? _signInWithGoogle : null,
            continueWithApple: apple ? _signInWithApple : null,
            continueWithPhone: mobile ? () => _show(_Mode.phone) : null,
            continueWithEmail: () => _show(_Mode.signIn),
            createAccount: () => _show(_Mode.create),
            busy: _busy,
            error: _error,
          ),
        ),
      );
    }
    final action = switch (_mode) {
      _Mode.welcome => 'Continue with email',
      _Mode.signIn => 'Sign in',
      _Mode.create => 'Create account',
      _Mode.reset => 'Send reset link',
      _Mode.phone => 'Text me a code',
      _Mode.code => 'Verify and sign in',
    };
    final heading = switch (_mode) {
      _Mode.welcome => 'MacroTime',
      _Mode.signIn => 'Sign in to MacroTime',
      _Mode.create => 'Create your account',
      _Mode.reset => 'Reset your password',
      _Mode.phone => 'Sign in with phone',
      _Mode.code => 'Enter your verification code',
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
                  if (_phoneFlow) ...[
                    const SizedBox(height: 8),
                    Text(_mode == _Mode.phone
                        ? 'We’ll text a one-time code to your U.S. number. '
                            'Google processes your number to verify sign-in '
                            'and prevent abuse.'
                        : 'We sent a six-digit code to $_phoneNumber.'),
                  ],
                  const SizedBox(height: 24),
                  Form(
                    key: _form,
                    child: AutofillGroup(
                      child: Column(
                        children: _phoneFlow
                            ? [
                                TextFormField(
                                  key: ValueKey(_mode),
                                  controller:
                                      _mode == _Mode.phone ? _phone : _code,
                                  enabled: !_busy,
                                  keyboardType: _mode == _Mode.phone
                                      ? TextInputType.phone
                                      : TextInputType.number,
                                  autofillHints: [
                                    _mode == _Mode.phone
                                        ? AutofillHints.telephoneNumber
                                        : AutofillHints.oneTimeCode,
                                  ],
                                  textInputAction: TextInputAction.done,
                                  inputFormatters: _mode == _Mode.code
                                      ? [
                                          FilteringTextInputFormatter
                                              .digitsOnly,
                                          LengthLimitingTextInputFormatter(6),
                                        ]
                                      : null,
                                  decoration: _field(_mode == _Mode.phone
                                      ? 'Phone number'
                                      : 'Verification code'),
                                  validator: (value) {
                                    if (_mode == _Mode.code) {
                                      return value?.length == 6
                                          ? null
                                          : 'Enter the six-digit code.';
                                    }
                                    return RegExp(r'^\+[1-9]\d{7,14}$')
                                            .hasMatch(_phoneNumber)
                                        ? null
                                        : 'Enter a valid number with its country code.';
                                  },
                                  onFieldSubmitted: (_) => _submit(),
                                ),
                              ]
                            : [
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
                                  onFieldSubmitted: _mode == _Mode.reset
                                      ? (_) => _submit()
                                      : null,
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
                                        onPressed: () => setState(() =>
                                            _hidePassword = !_hidePassword),
                                        icon: Icon(_hidePassword
                                            ? Icons.visibility_outlined
                                            : Icons.visibility_off_outlined),
                                      ),
                                    ),
                                    validator: (value) {
                                      if (value == null || value.isEmpty) {
                                        return 'Enter your password.';
                                      }
                                      if (_mode == _Mode.create &&
                                          value.length < 8) {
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
                  ] else if (_mode == _Mode.code) ...[
                    TextButton(
                      onPressed: _busy ? null : _requestCode,
                      child: const Text('Send a new code'),
                    ),
                    TextButton(
                      onPressed: _busy ? null : _back,
                      child: const Text('Change phone number'),
                    ),
                  ] else if (!_phoneFlow)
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
