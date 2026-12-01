import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import '../../support/load_app_fonts.dart';

class FakeClient implements CoachClient {
  final streams = <StreamController<CoachEvent>>[];
  final histories = <List<CoachMessage>>[];
  final prompts = <String>[];
  @override
  Stream<CoachEvent> reply(
      String message, List<CoachMessage> history, CoachContext context) {
    prompts.add(message);
    histories.add(history);
    final stream = StreamController<CoachEvent>();
    streams.add(stream);
    return stream.stream;
  }
}

class MissingContext implements CoachContextProvider {
  @override
  Future<CoachContext> load() async => throw StateError('unavailable');
}

class FakeResult implements HttpsCallableResult<Object?> {
  FakeResult(this.data);
  @override
  final Object? data;
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

class ConversationFixture extends CoachController {
  ConversationFixture(this.fixture) : super(FakeClient());
  final List<CoachMessage> fixture;
  @override
  List<CoachMessage> get messages => fixture;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  testWidgets(
      'Reset chat clears the conversation and the next request starts fresh',
      (tester) async {
    final client = FakeClient();
    final coach = CoachController(client);
    addTearDown(coach.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: AiCoachScreen(controller: coach))));
    coach.send('Ask about lentils');
    await tester.pump();
    client.streams.single
        .add(const CoachEvent(CoachEventKind.answer, 'Lentils have fiber.'));
    await tester.pumpAndSettle();
    unawaited(client.streams.single.close());
    expect(find.text('Lentils have fiber.'), findsOneWidget);
    await tester.tap(find.byTooltip('Reset chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset chat'));
    await tester.pumpAndSettle();
    expect(coach.messages, isEmpty);
    expect(find.text('Lentils have fiber.'), findsNothing);
    coach.send('Ask about oats');
    await tester.pump();
    expect(client.histories.last, isEmpty);
    coach.cancel();
    unawaited(client.streams.last.close());
    await tester.pumpAndSettle();
  });

  for (final messageCount in [0, 1, 2, 24]) {
    final longConversation = messageCount == 24;
    testWidgets(
        'only downward finger drags dismiss keyboard ($messageCount messages)',
        (tester) async {
      final controller = ConversationFixture(List.generate(
          messageCount,
          (i) => CoachMessage(
              id: i,
              role: i.isEven ? CoachRole.user : CoachRole.assistant,
              text: 'Message $i with nutrition advice.')));
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: AiCoachScreen(controller: controller))));
      final list = find.byType(ListView);
      final position = tester
          .state<ScrollableState>(find
              .descendant(of: list, matching: find.byType(Scrollable))
              .first)
          .position;
      if (longConversation) position.jumpTo(position.maxScrollExtent / 2);
      if (!longConversation) expect(position.maxScrollExtent, 0);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      final focus = tester.widget<TextField>(find.byType(TextField)).focusNode!;
      expect(focus.hasFocus, true);
      expect(tester.testTextInput.isVisible, true);
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, 8));
      await tester.pump();
      expect(focus.hasFocus, true);
      await gesture.cancel();
      await tester.drag(list, const Offset(100, 10));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, true);
      final beforeUp = position.pixels;
      await tester.drag(list, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, true);
      expect(tester.testTextInput.isVisible, true);
      if (longConversation) expect(position.pixels, greaterThan(beforeUp));
      final beforeDown = position.pixels;
      await tester.drag(list, const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, false);
      expect(tester.testTextInput.isVisible, false);
      if (longConversation) expect(position.pixels, lessThan(beforeDown));
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.drag(list, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(focus.hasFocus, true);
      expect(tester.testTextInput.isVisible, true);
      await tester.enterText(find.byType(TextField), 'Still typing normally');
      expect(focus.hasFocus, true);
      expect(tester.testTextInput.isVisible, true);
      expect(find.text('Still typing normally'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
      'message bubbles retain content and alignment without sender labels',
      (tester) async {
    final fake = FakeClient();
    final controller = CoachController(fake);
    addTearDown(controller.dispose);
    controller.send('Lunch ideas?');
    await tester.pump();
    fake.streams.last
        .add(const CoachEvent(CoachEventKind.answer, 'Try a lentil bowl.'));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: AiCoachScreen(controller: controller))));
    expect(find.text('You'), findsNothing);
    expect(find.text('Coach'), findsNothing);
    for (final entry in {
      'Lunch ideas?': Alignment.centerRight,
      'Try a lentil bowl.': Alignment.centerLeft
    }.entries) {
      expect(find.text(entry.key), findsOneWidget);
      final alignment = tester.widget<Align>(find
          .ancestor(of: find.text(entry.key), matching: find.byType(Align))
          .first);
      expect(alignment.alignment, entry.value);
    }
    await tester.pumpWidget(const SizedBox());
  });
  test('empty and rapid sends are rejected; streaming replaces one response',
      () async {
    final fake = FakeClient();
    final controller = CoachController(fake);
    addTearDown(controller.dispose);
    expect(controller.send('  '), false);
    expect(controller.send('What is protein?'), true);
    expect(controller.send('duplicate'), false);
    await tick();
    fake.streams.single.add(const CoachEvent(CoachEventKind.delta, 'Pro'));
    await tick();
    expect(controller.messages.last.text, 'Pro');
    fake.streams.single.add(
        const CoachEvent(CoachEventKind.answer, 'Protein supports your body.'));
    fake.streams.single
        .add(const CoachEvent(CoachEventKind.answer, 'duplicate'));
    await tick();
    expect(controller.messages.length, 2);
    expect(controller.messages.last.text, 'Protein supports your body.');
    expect(controller.busy, false);
  });
  test('retry preserves user and response identity and excludes failed history',
      () async {
    final fake = FakeClient();
    final controller = CoachController(fake);
    addTearDown(controller.dispose);
    controller.send('Meal ideas?');
    await tick();
    final id = controller.messages.last.id;
    fake.streams.first.addError(const CoachFailure('Check your connection.'));
    await tick();
    expect(controller.error, 'Check your connection.');
    controller.retry();
    await tick();
    expect(fake.prompts, ['Meal ideas?', 'Meal ideas?']);
    expect(fake.histories.last, isEmpty);
    expect(controller.messages.length, 2);
    expect(controller.messages.last.id, id);
    fake.streams.last
        .add(const CoachEvent(CoachEventKind.answer, 'Try a bean bowl.'));
    await tick();
    controller.send('And breakfast?');
    await tick();
    expect(fake.histories.last.length, 2);
  });
  test('cancel, retry and dispose reject stale responses', () async {
    final fake = FakeClient();
    final controller = CoachController(fake);
    controller.send('Hello');
    await tick();
    controller.cancel();
    controller.retry();
    await tick();
    fake.streams.first.add(const CoachEvent(CoachEventKind.answer, 'stale'));
    fake.streams.last.add(const CoachEvent(CoachEventKind.delta, 'current'));
    await tick();
    expect(controller.messages.last.text, 'current');
    controller.dispose();
    fake.streams.last.add(const CoachEvent(CoachEventKind.answer, 'late'));
    await tick();
    expect(controller.messages.last.text, 'current');
  });
  test('overall timeout and missing optional context are safe', () async {
    final fake = FakeClient();
    final controller = CoachController(fake,
        contextProvider: MissingContext(),
        timeout: const Duration(milliseconds: 20));
    addTearDown(controller.dispose);
    controller.send('Hello');
    await tick();
    expect(fake.prompts, ['Hello']);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(controller.busy, false);
    expect(controller.error, contains('too long'));
  });
  test('history is bounded and excludes failed turns', () {
    final messages = List.generate(
        40,
        (i) => CoachMessage(
            id: i,
            role: i.isEven ? CoachRole.user : CoachRole.assistant,
            text: 'a' * 4000));
    final turns = coachHistory(messages);
    expect(turns.length, lessThanOrEqualTo(20));
    expect(turns.fold<int>(0, (total, turn) => total + turn['text']!.length),
        lessThanOrEqualTo(16000));
    expect(turns.first['role'], 'user');
    expect(const CoachContext().profile, isNull);
  });
  test('wire parsing accepts only answer text and approved status copy', () {
    expect(parseCoachAnswer({'message': 'Hello'}), 'Hello');
    expect(parseCoachAnswer({'reply': 'Compatible'}), 'Compatible');
    for (final value in [
      null,
      [],
      {'message': 42},
      {'message': ''}
    ]) {
      expect(() => parseCoachAnswer(value), throwsA(isA<CoachFailure>()));
    }
    expect(parseCoachChunk({'type': 'text_delta', 'text': 'Hi'})!.text, 'Hi');
    expect(
        parseCoachChunk({'type': 'thought_summary', 'text': 'private prose'}),
        isNull);
    expect(parseCoachChunk({'type': 'complete'}), isNull);
    expect(() => parseCoachChunk({'type': 'text_delta', 'text': 2}),
        throwsA(isA<CoachFailure>()));
  });
  test('client requires preparation and handles truncated streams', () async {
    var called = false;
    final unauthenticated = FirebaseCoachClient(prepare: () async {
      throw const CoachFailure('Sign in to MacroTime to use Coach.');
    }, transport: (_) {
      called = true;
      return const Stream.empty();
    });
    await expectLater(unauthenticated.reply('Hi', [], const CoachContext()),
        emitsError(isA<CoachFailure>()));
    expect(called, false);
    final truncated = FirebaseCoachClient(
        prepare: () async {},
        transport: (data) {
          expect(
              data.keys,
              unorderedEquals(
                  ['message', 'history', 'currentDate', 'selectedDate']));
          return Stream.value(Chunk<Object?, Object?>(
              {'type': 'text_delta', 'text': 'Partial'}));
        });
    await expectLater(truncated.reply('Hi', [], const CoachContext()),
        emitsInOrder([isA<CoachEvent>(), emitsError(isA<CoachFailure>())]));
  });
  test('callable errors become safe actionable failures', () async {
    for (final code in [
      'unavailable',
      'unauthenticated',
      'permission-denied',
      'deadline-exceeded',
      'failed-precondition',
      'internal'
    ]) {
      final client = FirebaseCoachClient(
          prepare: () async {},
          transport: (_) => Stream.error(FirebaseFunctionsException(
              code: code, message: 'private server detail')));
      await expectLater(
          client.reply('Hi', [], const CoachContext()),
          emitsError(isA<CoachFailure>().having(
              (e) => e.message.contains('private server detail'),
              'safe message',
              false)));
    }
  });
  test('real callable envelope yields deltas then one authoritative answer',
      () async {
    final client = FirebaseCoachClient(
        prepare: () async {},
        transport: (_) => Stream.fromIterable([
              Chunk<Object?, Object?>({'type': 'status', 'text': 'Thinking…'}),
              Chunk<Object?, Object?>({'type': 'text_delta', 'text': 'A bowl'}),
              Chunk<Object?, Object?>({'type': 'complete'}),
              Result<Object?, Object?>(
                  FakeResult({'message': 'A bowl of lentil soup.'})),
              Result<Object?, Object?>(FakeResult({'message': 'duplicate'})),
            ]));
    final events =
        await client.reply('Lunch?', [], const CoachContext()).toList();
    expect(events.map((event) => event.kind),
        [CoachEventKind.status, CoachEventKind.delta, CoachEventKind.answer]);
    expect(events.last.text, 'A bowl of lentil soup.');
  });
  testWidgets('chat sends, streams, fails and retries without duplicating user',
      (tester) async {
    final fake = FakeClient();
    final controller = CoachController(fake);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: AiCoachScreen(controller: controller))));
    expect(find.text('AI Coach coming soon'), findsNothing);
    expect(find.text('How can I help?'), findsOneWidget);
    await tester.tap(find.byTooltip('Send message'));
    expect(fake.prompts, isEmpty);
    await tester.enterText(find.byType(TextField), 'Lunch ideas?');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(find.text('Lunch ideas?'), findsOneWidget);
    expect(find.text('Thinking…'), findsOneWidget);
    fake.streams.first.add(const CoachEvent(CoachEventKind.delta, 'A lentil'));
    await tester.pump();
    expect(find.text('A lentil'), findsOneWidget);
    fake.streams.first.addError(const CoachFailure('Check your connection.'));
    await tester.pump();
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pump();
    fake.streams.last
        .add(const CoachEvent(CoachEventKind.answer, 'A lentil bowl.'));
    await tester.pump();
    expect(find.text('A lentil bowl.'), findsOneWidget);
    expect(find.text('Lunch ideas?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'narrow keyboard layout supports enlarged text and navigation cancellation',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.viewInsets = const FakeViewPadding(bottom: 220);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fake = FakeClient();
    final controller = CoachController(fake);
    addTearDown(controller.dispose);
    Widget app(bool active) => MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
            body: AiCoachScreen(controller: controller, active: active)));
    await tester.pumpWidget(app(true));
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.tap(find.byTooltip('Send message'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(app(false));
    expect(controller.busy, false);
    fake.streams.first.add(const CoachEvent(CoachEventKind.answer, 'late'));
    await tester.pump();
    expect(find.text('late'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
