import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/macro_time_mark.dart';

class SignInWelcome extends StatefulWidget {
  const SignInWelcome({
    super.key,
    this.continueWithGoogle,
    this.continueWithApple,
    this.continueWithPhone,
    required this.continueWithEmail,
    required this.createAccount,
    this.busy = false,
    this.error,
  });

  final VoidCallback? continueWithGoogle;
  final VoidCallback? continueWithApple;
  final VoidCallback? continueWithPhone;
  final VoidCallback continueWithEmail;
  final VoidCallback createAccount;
  final bool busy;
  final String? error;

  @override
  State<SignInWelcome> createState() => _SignInWelcomeState();
}

class _SignInWelcomeState extends State<SignInWelcome>
    with SingleTickerProviderStateMixin {
  late final _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1050),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (_intro.isDismissed) {
      _intro.forward();
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    super.dispose();
  }

  Widget _reveal(Widget child, {required double start, required double end}) {
    final eased = _intro.drive(
      CurveTween(curve: Interval(start, end, curve: Curves.easeOutCubic)),
    );
    return FadeTransition(
      opacity: eased,
      child: SlideTransition(
        position:
            eased.drive(Tween(begin: const Offset(0, .08), end: Offset.zero)),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buttonText = theme.textTheme.labelLarge
        ?.copyWith(fontSize: 16, fontWeight: FontWeight.w600);
    final buttonStyle = OutlinedButton.styleFrom(
      foregroundColor: AppColors.pine,
      backgroundColor: Colors.white,
      minimumSize: const Size.fromHeight(50),
      textStyle: buttonText,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      side: const BorderSide(color: Color(0xFFA0B1A2)),
      shape: const StadiumBorder(),
    );
    final providers = [
      if (widget.continueWithGoogle case final google?)
        (
          'Continue with Google',
          Image.asset('assets/auth/google-g.png', width: 20, height: 20),
          google,
        ),
      if (widget.continueWithApple case final apple?)
        ('Sign in with Apple', const Icon(Icons.apple, size: 22), apple),
      if (widget.continueWithPhone case final phone?)
        (
          'Continue with phone',
          const Icon(Icons.phone_iphone_rounded, size: 21),
          phone,
        ),
      (
        'Continue with email',
        const Icon(Icons.mail_outline_rounded, size: 21),
        widget.continueWithEmail,
      ),
    ];
    return LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 460,
              minHeight: (viewport.maxHeight - 32).clamp(0.0, double.infinity),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  constraints: BoxConstraints(
                    minHeight: (viewport.maxHeight * .52).clamp(300.0, 470.0),
                  ),
                  padding: const EdgeInsets.fromLTRB(24, 30, 24, 32),
                  decoration: const BoxDecoration(
                    borderRadius: BorderRadius.all(Radius.circular(34)),
                    gradient: RadialGradient(
                      center: Alignment(0, -.64),
                      radius: 1.22,
                      colors: [Color(0xFF365B43), Color(0xFF173628)],
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _reveal(
                        SizedBox.square(
                          dimension:
                              (viewport.maxHeight * .25).clamp(134.0, 215.0),
                          child: MacroTimeMark(reveal: _intro),
                        ),
                        start: 0,
                        end: .54,
                      ),
                      const SizedBox(height: 19),
                      _reveal(
                        Column(
                          children: [
                            Semantics(
                              header: true,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'MacroTime',
                                  style: theme.textTheme.displayLarge?.copyWith(
                                    fontSize: 65,
                                    fontWeight: FontWeight.w700,
                                    height: 1.08,
                                    letterSpacing: -4,
                                    color: AppColors.ivory,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Plan meals around your nutrition goals.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                color: const Color(0xFFD8E5D4),
                              ),
                            ),
                          ],
                        ),
                        start: .12,
                        end: .7,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, (label, icon, onPressed))
                          in providers.indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _reveal(
                            OutlinedButton(
                              onPressed: widget.busy ? null : onPressed,
                              style: label == 'Continue with Google'
                                  ? buttonStyle.copyWith(
                                      foregroundColor:
                                          const WidgetStatePropertyAll(
                                              Color(0xFF1F1F1F)))
                                  : buttonStyle,
                              child: Row(
                                children: [
                                  SizedBox(
                                      width: 22, child: Center(child: icon)),
                                  const SizedBox(width: 12),
                                  Expanded(child: Text(label)),
                                ],
                              ),
                            ),
                            start: .27 + index * .04,
                            end: .82 + index * .05,
                          ),
                        ),
                      _reveal(
                        TextButton(
                          onPressed: widget.busy ? null : widget.createAccount,
                          child: const Text('Create an account'),
                        ),
                        start: .44,
                        end: 1,
                      ),
                      if (widget.busy)
                        const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: LinearProgressIndicator(
                            semanticsLabel: 'Signing in',
                          ),
                        ),
                      if (widget.error case final error?)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: theme.colorScheme.error),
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
    );
  }
}
