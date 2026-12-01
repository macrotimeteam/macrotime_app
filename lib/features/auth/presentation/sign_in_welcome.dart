import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/macro_time_mark.dart';

class SignInWelcome extends StatefulWidget {
  const SignInWelcome({
    super.key,
    required this.continueWithEmail,
    required this.createAccount,
  });

  final VoidCallback continueWithEmail;
  final VoidCallback createAccount;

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
    const corners = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(20)),
    );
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
                    minHeight: (viewport.maxHeight * .66).clamp(350.0, 510.0),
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
                              (viewport.maxWidth - 96).clamp(154.0, 238.0),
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
                  padding: const EdgeInsets.only(top: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _reveal(
                        FilledButton(
                          onPressed: widget.continueWithEmail,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(60),
                            textStyle: buttonText,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 14),
                            shape: corners,
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.mail_outline_rounded, size: 22),
                              SizedBox(width: 12),
                              Expanded(child: Text('Continue with email')),
                              Icon(Icons.arrow_forward_rounded, size: 20),
                            ],
                          ),
                        ),
                        start: .27,
                        end: .86,
                      ),
                      const SizedBox(height: 10),
                      _reveal(
                        OutlinedButton(
                          onPressed: widget.createAccount,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(56),
                            textStyle: buttonText,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            side: const BorderSide(color: Color(0xFFA0B1A2)),
                            shape: corners,
                          ),
                          child: const Text('Create an account'),
                        ),
                        start: .38,
                        end: 1,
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
