import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/widgets/swipe_to_dismiss_keyboard.dart';

void main() {
  late FocusNode focus;
  setUp(() => focus = FocusNode());
  tearDown(() => focus.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          TextField(focusNode: focus),
          Expanded(
            child: SwipeDownToDismissKeyboard(
              // Too short to scroll, like a search with one result.
              child: ListView(children: const [Text('One result')]),
            ),
          ),
        ]),
      ),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  }

  testWidgets('swiping down closes the keyboard even when nothing scrolls',
      (tester) async {
    await open(tester);
    await tester.drag(find.text('One result'), const Offset(0, 120));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

  testWidgets('horizontal swipes and swiping up keep the keyboard open',
      (tester) async {
    await open(tester);
    await tester.drag(find.text('One result'), const Offset(140, 12));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.drag(find.text('One result'), const Offset(0, -120));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });
}
