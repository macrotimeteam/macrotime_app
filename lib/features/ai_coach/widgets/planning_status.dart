import 'dart:async';
import 'package:flutter/material.dart';
import 'package:macro_time/features/ai_coach/widgets/animated_coach_status.dart';

/// Product status copy only; never model thoughts or a claim of server progress.
class PlanningStatus extends StatefulWidget {
  const PlanningStatus(
      {super.key,
      this.recovery = 0,
      this.adjusting = false,
      this.scheduling = false});
  final int recovery;
  final bool adjusting;
  final bool scheduling;
  static const scheduleMessages = [
    'Adjusting your meal times…',
    'Checking your schedule…',
    'Timing meals around your day…',
    'Finishing your schedule update…',
  ];
  static const adjustmentMessages = [
    'Updating your meal plan…',
    'Finding a replacement…',
    'Rebalancing the changed meal…',
    'Checking the new nutrition…',
    'Finishing your update…',
  ];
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

class _PlanningStatusState extends State<PlanningStatus> {
  late final Timer _rotation;
  int _index = 0;
  bool _showRecovery = false;

  @override
  void initState() {
    super.initState();
    _showRecovery = widget.recovery > 0;
    _rotation = Timer.periodic(const Duration(seconds: 5), (_) {
      setState(() {
        _index = (_index + 1).clamp(0, _messages.length - 1);
        _showRecovery = false;
      });
    });
  }

  List<String> get _messages => widget.scheduling
      ? PlanningStatus.scheduleMessages
      : widget.adjusting
          ? PlanningStatus.adjustmentMessages
          : PlanningStatus.messages;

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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _showRecovery
        ? (widget.scheduling
            ? 'Refining your meal times…'
            : widget.adjusting
                ? 'Refining your meal update…'
                : 'Refining your meal plan…')
        : _messages[_index];
    return AnimatedCoachStatus(text);
  }
}
