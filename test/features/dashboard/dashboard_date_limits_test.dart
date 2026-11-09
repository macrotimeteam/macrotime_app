import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';

void main() {
  for (final first in [true, false]) {
    testWidgets(
        'calendar remains usable at the ${first ? "first" : "last"} supported date',
        (tester) async {
      final date = first ? DateTime(2020) : DateTime(2100);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: DashboardScreen(initialDate: date)),
      ));
      await tester.pumpAndSettle();
      final blocked = find.byWidgetPredicate((widget) =>
          widget is IconButton &&
          widget.tooltip == (first ? 'Previous day' : 'Next day'));
      expect(tester.widget<IconButton>(blocked).onPressed, isNull);
      final inward = find.byTooltip(first ? 'Next day' : 'Previous day');
      await tester.tap(inward);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(blocked).onPressed, isNotNull);
      await tester.tap(blocked);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(blocked).onPressed, isNull);
      await tester.tap(find.byIcon(Icons.calendar_today_outlined));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
