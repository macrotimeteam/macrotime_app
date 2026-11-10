import 'dart:async';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

/// Product status copy only; never model thoughts or a claim of server progress.
class PlanningStatus extends StatefulWidget {
  const PlanningStatus({super.key, this.recovery = 0});
  final int recovery;
  static const messages = [
    'Planning your meals…',
    'Choosing meal options…',
    'Balancing portions and macros…',
    'Building recipes and ingredients…',
    'Checking nutrition estimates…',
    'Finishing your meal plan…',
  ];
  @override
  State<PlanningStatus> createState() => _PlanningStatusState();
}

class _PlanningStatusState extends State<PlanningStatus>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
      lowerBound: .35,
      upperBound: 1);
  late final Timer _rotation;
  int _index = 0;
  bool _showRecovery = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _showRecovery = widget.recovery > 0;
    _rotation = Timer.periodic(const Duration(seconds: 5), (_) {
      setState(() {
        _index = (_index + 1).clamp(0, PlanningStatus.messages.length - 1);
        _showRecovery = false;
      });
    });
  }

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
  void didUpdateWidget(covariant PlanningStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recovery != widget.recovery && widget.recovery > 0) {
      _showRecovery = true;
    }
  }

  @override
  void dispose() {
    _rotation.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _showRecovery
        ? 'Refining your meal plan…'
        : PlanningStatus.messages[_index];
    return Semantics(
        liveRegion: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: AnimatedSwitcher(
                  duration: _reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  layoutBuilder: (child, previous) => Stack(
                      alignment: Alignment.centerLeft,
                      children: [...previous, if (child != null) child]),
                  transitionBuilder: (child, animation) =>
                      FadeTransition(opacity: animation, child: child),
                  child: Text(text,
                      key: ValueKey(text),
                      style: AppFonts.body.copyWith(color: AppColors.pine)))),
          const SizedBox(width: 8),
          ExcludeSemantics(
              child: FadeTransition(
                  opacity: _pulse,
                  child: const Text('•••',
                      style: TextStyle(color: AppColors.sage, fontSize: 13)))),
        ]));
  }
}
