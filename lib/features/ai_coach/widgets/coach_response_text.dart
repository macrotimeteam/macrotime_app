import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';

/// Selectable assistant text with a deliberately small formatting vocabulary.
/// No HTML parsing, link recognizers, embedded widgets, or script execution.
class CoachResponseText extends StatelessWidget {
  const CoachResponseText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => SelectableText.rich(TextSpan(
        style: AppFonts.body.copyWith(color: AppColors.charcoal),
        children: coachResponseSpans(text),
      ));
}

/// Tolerates incomplete emphasis tokens while a response is still streaming.
List<TextSpan> coachResponseSpans(String text) {
  final spans = <TextSpan>[];
  var bold = false;
  var emittedLine = false;
  for (var line in text.replaceAll('\r\n', '\n').split('\n')) {
    // Fence/language labels are formatting, while enclosed content stays text.
    if (RegExp(r'^\s*(?:`{3,}|~{3,})').hasMatch(line)) continue;
    final heading = RegExp(r'^ {0,3}#{1,6}(?:[ \t]+|$)').hasMatch(line);
    line = line.replaceFirst(RegExp(r'^ {0,3}#{1,6}(?:[ \t]+|$)'), '');
    line = line.replaceFirstMapped(
        RegExp(r'^(\s*)[-*+]\s+'), (match) => '${match[1]}• ');
    line = line.replaceFirstMapped(
        RegExp(r'^(\s*)(\d+)[.)]\s+'), (match) => '${match[1]}${match[2]}. ');
    line = line.replaceAll('`', '');
    if (emittedLine) spans.add(const TextSpan(text: '\n'));
    emittedLine = true;
    var offset = 0;
    for (final marker in RegExp(r'\*{2,}|_{2,}').allMatches(line)) {
      if (marker.start > offset) {
        spans.add(TextSpan(
            text: line.substring(offset, marker.start),
            style: bold || heading
                ? const TextStyle(fontWeight: FontWeight.w700)
                : null));
      }
      bold = !bold;
      offset = marker.end;
    }
    if (offset < line.length) {
      spans.add(TextSpan(
          text: line.substring(offset),
          style: bold || heading
              ? const TextStyle(fontWeight: FontWeight.w700)
              : null));
    }
  }
  return spans;
}
