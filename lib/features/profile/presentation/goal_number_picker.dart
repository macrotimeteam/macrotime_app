import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';

Future<int?> showGoalNumberPicker(
  BuildContext context, {
  required String title,
  required String unit,
  required int initial,
  required int minimum,
  required int maximum,
  int partsPerUnit = 1,
  String? partUnit,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showModalBottomSheet<int>(
    context: context,
    backgroundColor: AppColors.ivory,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _GoalNumberPicker(
      title: title,
      unit: unit,
      initial: initial.clamp(minimum, maximum),
      minimum: minimum,
      maximum: maximum,
      partsPerUnit: partsPerUnit,
      partUnit: partUnit,
    ),
  );
}

class _GoalNumberPicker extends StatefulWidget {
  const _GoalNumberPicker({
    required this.title,
    required this.unit,
    required this.initial,
    required this.minimum,
    required this.maximum,
    required this.partsPerUnit,
    required this.partUnit,
  });

  final String title, unit;
  final int initial, minimum, maximum, partsPerUnit;
  final String? partUnit;

  @override
  State<_GoalNumberPicker> createState() => _GoalNumberPickerState();
}

class _GoalNumberPickerState extends State<_GoalNumberPicker> {
  late int _whole = widget.initial ~/ widget.partsPerUnit;
  late int _part = widget.initial % widget.partsPerUnit;

  int get _firstPart =>
      math.max(0, widget.minimum - _whole * widget.partsPerUnit);
  int get _lastPart => math.min(
      widget.partsPerUnit - 1, widget.maximum - _whole * widget.partsPerUnit);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _NumberWheel(
                    unit: widget.unit,
                    value: _whole,
                    first: widget.minimum ~/ widget.partsPerUnit,
                    last: widget.maximum ~/ widget.partsPerUnit,
                    onChange: (value) => setState(() {
                      _whole = value;
                      _part = _part.clamp(_firstPart, _lastPart);
                    }),
                  ),
                ),
                if (widget.partUnit case final unit?) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _NumberWheel(
                      key: ValueKey((_firstPart, _lastPart)),
                      unit: unit,
                      value: _part,
                      first: _firstPart,
                      last: _lastPart,
                      format: widget.partsPerUnit == 10
                          ? (value) => '.$value'
                          : null,
                      onChange: (value) => _part = value,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              child: const Text('Done'),
              onPressed: () => Navigator.of(context)
                  .pop(_whole * widget.partsPerUnit + _part),
            ),
          ],
        ),
      ),
    );
  }
}

class _NumberWheel extends StatefulWidget {
  const _NumberWheel({
    super.key,
    required this.unit,
    required this.value,
    required this.first,
    required this.last,
    required this.onChange,
    this.format,
  });

  final String unit;
  final int value, first, last;
  final ValueChanged<int> onChange;
  final String Function(int)? format;

  @override
  State<_NumberWheel> createState() => _NumberWheelState();
}

class _NumberWheelState extends State<_NumberWheel> {
  late final _controller =
      FixedExtentScrollController(initialItem: widget.value - widget.first);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Text(widget.unit, style: Theme.of(context).textTheme.labelLarge),
      SizedBox(
        height: 132,
        child: CupertinoPicker.builder(
          scrollController: _controller,
          itemExtent: 44,
          childCount: widget.last - widget.first + 1,
          selectionOverlay: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.pine.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onSelectedItemChanged: (index) =>
              widget.onChange(widget.first + index),
          itemBuilder: (context, index) {
            final value = widget.first + index;
            return Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(widget.format?.call(value) ?? '$value',
                    style: Theme.of(context).textTheme.titleLarge),
              ),
            );
          },
        ),
      ),
    ]);
  }
}
