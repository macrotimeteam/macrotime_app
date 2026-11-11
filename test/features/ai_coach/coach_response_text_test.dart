import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';
import '../../support/load_app_fonts.dart';
import 'coach_test.dart' show ConversationFixture, FakeClient, tick;

String displayed(String source) =>
    TextSpan(children: coachResponseSpans(source)).toPlainText();

Widget host(Widget child) =>
    MaterialApp(theme: AppTheme.light, home: Scaffold(body: child));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  test('bold text retains words and has emphasis without formatting markers',
      () {
    final spans = coachResponseSpans('About **31 grams** of protein.');
    expect(
        TextSpan(children: spans).toPlainText(), 'About 31 grams of protein.');
    expect(
        spans.singleWhere((span) => span.text == '31 grams').style!.fontWeight,
        FontWeight.w700);
    expect(spans.first.style, isNull);
  });
  test('plain paragraphs, line breaks and numbered lines retain readable order',
      () {
    expect(displayed('31g protein\n\nPer 100g cooked chicken.\nRaw: 23g.'),
        '31g protein\n\nPer 100g cooked chicken.\nRaw: 23g.');
    expect(displayed('1. Choose a portion\n2) Check its weight'),
        '1. Choose a portion\n2. Check its weight');
    expect(displayed('First\r\nSecond'), 'First\nSecond');
  });
  test('simple bullets are readable and keep inline emphasis', () {
    expect(displayed('- **Chicken**\n* Lentils\n+ Yogurt'),
        '• Chicken\n• Lentils\n• Yogurt');
    expect(
        coachResponseSpans('- **Chicken**').any((span) =>
            span.text == 'Chicken' &&
            span.style?.fontWeight == FontWeight.w700),
        isTrue);
  });
  test('headings and code fences never appear as markup', () {
    expect(displayed('## Protein\n```text\n31g protein\n```\nPer `100g`.'),
        'Protein\n31g protein\nPer 100g.');
    expect(displayed('##'), isEmpty);
    expect(displayed('```'), isEmpty);
  });
  test('streamed unfinished bold tokens do not leak double markers', () {
    for (final text in [
      '**',
      '**31',
      '**31g**',
      'About **31g',
      'About **31g** protein',
      '***31g***'
    ]) {
      expect(displayed(text), isNot(contains('**')));
    }
    expect(displayed('**31g'), '31g');
    expect(displayed('**31g** protein'), '31g protein');
  });
  test('HTML and links are inert text with no recognizers or embedded widgets',
      () {
    const text = '<script>alert(1)</script> [source](https://example.com)';
    final spans = coachResponseSpans(text);
    expect(TextSpan(children: spans).toPlainText(), text);
    expect(
        spans.every((span) => span.recognizer == null && span.children == null),
        isTrue);
  });
  testWidgets('assistant text stays selectable and uses rich spans',
      (tester) async {
    await tester.pumpWidget(
        host(const CoachResponseText('**31g protein**\n\nPer 100g.')));
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, isNull);
    expect(text.textSpan!.toPlainText(), '31g protein\n\nPer 100g.');
    expect(text.enableInteractiveSelection, isTrue);
  });
  test('cooking answer keeps ingredients and numbered steps readable', () {
    const answer =
        '**Chicken bowl**\nIngredients:\n- 150 g chicken\n- 100 g rice\nInstructions:\n1. Cook chicken thoroughly.\n2. Serve with rice.';
    final shown = TextSpan(children: coachResponseSpans(answer)).toPlainText();
    expect(shown, startsWith('Chicken bowl\nIngredients:'));
    expect(shown, contains('• 150 g chicken'));
    expect(shown, contains('1. Cook chicken thoroughly.'));
    expect(shown, contains('2. Serve with rice.'));
  });
  testWidgets(
      'user text is exact and never parsed, even with malformed failed state',
      (tester) async {
    const source = '**my text**\n## heading\n```';
    final controller = ConversationFixture(const [
      CoachMessage(
          id: 0,
          role: CoachRole.user,
          text: source,
          state: CoachMessageState.failed),
      CoachMessage(
          id: 1,
          role: CoachRole.assistant,
          text: '**Partial answer**',
          state: CoachMessageState.failed),
    ]);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    final user = find.byWidgetPredicate(
        (widget) => widget is SelectableText && widget.data == source);
    expect(user, findsOneWidget);
    expect(find.byType(CoachResponseText), findsOneWidget);
    expect(find.text('Response incomplete'), findsOneWidget);
    final userBubble =
        find.ancestor(of: user, matching: find.byType(Column)).first;
    expect(
        find.descendant(
            of: userBubble, matching: find.text('Response incomplete')),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
      'Ask something else clears blocking error and keeps submitted user complete',
      (tester) async {
    final client = FakeClient();
    final controller = CoachController(client);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    await tester.enterText(find.byType(TextField), 'My **exact** question');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    client.streams.single.addError(const CoachFailure('Try again'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ask something else'));
    await tester.tap(find.text('Ask something else'));
    await tester.pumpAndSettle();
    expect(controller.error, isNull);
    expect(controller.messages.first.state, CoachMessageState.complete);
    expect(controller.messages.last.state, CoachMessageState.failed);
    expect(find.text('My **exact** question'), findsOneWidget);
    expect(find.text('Response incomplete'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'New question');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(client.prompts, ['My **exact** question', 'New question']);
    expect(client.histories.last, isEmpty);
    expect(
        controller.messages
            .where((message) => message.role == CoachRole.user)
            .every((message) => message.state == CoachMessageState.complete),
        isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  test(
      'history excludes only dismissed exchanges and keeps earlier successful context',
      () async {
    final client = FakeClient();
    final controller = CoachController(client);
    addTearDown(controller.dispose);
    controller.send('Successful question');
    await tick();
    client.streams.first
        .add(const CoachEvent(CoachEventKind.answer, 'Successful answer'));
    await tick();
    controller.send('Failed question');
    await tick();
    client.streams.last.addError(const CoachFailure('Try again'));
    await tick();
    controller.dismissFailure();
    controller.send('Next question');
    await tick();
    expect(client.histories.last.map((message) => message.text),
        ['Successful question', 'Successful answer']);
    expect(
        controller.messages
            .where((message) => message.role == CoachRole.user)
            .every((message) => message.state == CoachMessageState.complete),
        isTrue);
    expect(controller.messages.map((message) => message.text),
        contains('Failed question'));
  });
  testWidgets(
      'retry reuses the user and replaces assistant text with formatted streamed answer',
      (tester) async {
    final client = FakeClient();
    final controller = CoachController(client);
    addTearDown(controller.dispose);
    await tester.pumpWidget(host(AiCoachScreen(controller: controller)));
    controller.send('Protein?');
    await tester.pump();
    client.streams.single.addError(const CoachFailure('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    client.streams.last.add(const CoachEvent(CoachEventKind.delta, '**31g'));
    await tester.pump();
    expect(find.text('31g'), findsOneWidget);
    client.streams.last.add(const CoachEvent(
        CoachEventKind.answer, '**31g protein** per 100g cooked chicken.'));
    await tester.pumpAndSettle();
    expect(find.text('31g protein per 100g cooked chicken.'), findsOneWidget);
    expect(find.text('Protein?'), findsOneWidget);
    expect(controller.messages.length, 2);
    expect(controller.messages.first.state, CoachMessageState.complete);
    expect(controller.messages.last.state, CoachMessageState.complete);
    expect(find.text('Response incomplete'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('formatted responses fit at 320px and ${scale}x text',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(host(const SingleChildScrollView(
          padding: EdgeInsets.all(32),
          child: CoachResponseText(
              '**31g protein**\n\nPer 100g cooked chicken breast.\n- Weigh the portion.\n- Raw values differ.\n1. Check the label.\n2. Match cooked or raw.'))));
      expect(tester.takeException(), isNull);
      await tester.drag(
          find.byType(SingleChildScrollView), const Offset(0, -250));
      await tester.pumpAndSettle();
      final content = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!
          .toPlainText();
      expect(content, contains('• Weigh the portion.'));
      expect(content, contains('2. Match cooked or raw.'));
      expect(content, isNot(contains('**')));
      expect(tester.takeException(), isNull);
    });
  }
}
