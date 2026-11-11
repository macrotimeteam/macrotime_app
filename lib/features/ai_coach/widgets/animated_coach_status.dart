import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

/// Shared waiting presentation. Copy comes from the controller or product UI.
class AnimatedCoachStatus extends StatefulWidget {
  const AnimatedCoachStatus(this.text, {super.key, this.singleMessage = false});
  final String text;
  final bool singleMessage;
  @override
  State<AnimatedCoachStatus> createState() => _AnimatedCoachStatusState();
}

class _AnimatedCoachStatusState extends State<AnimatedCoachStatus>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 700));
  late final Animation<double> _opacity = _pulse.drive(
      Tween<double>(begin: .65, end: 1)
          .chain(CurveTween(curve: Curves.easeInOut)));
  bool _reduceMotion = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context);
    if (_reduceMotion) {
      _pulse.stop();
      _pulse.value = 1;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
      liveRegion: true,
      child: FadeTransition(
          key: const ValueKey('planning-text-pulse'),
          opacity: _opacity,
          child: AnimatedSwitcher(
              duration: _reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              layoutBuilder: (child, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (!widget.singleMessage) ...previous,
                        if (child != null) child
                      ]),
              transitionBuilder: (child, animation) =>
                  FadeTransition(opacity: animation, child: child),
              child: Text(widget.text,
                  key: ValueKey(widget.text),
                  style: AppFonts.body.copyWith(color: AppColors.pine)))));
}
