import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

import 'kitchen_repository_test.dart' show MemoryKitchenStore;

void main() {
  late KitchenRepository repository;
  setUp(() => repository = KitchenRepository(MemoryKitchenStore()));
  tearDown(() => repository.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: KitchenScreen(repository: repository))));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
  }

  testWidgets('repository created in setup loads before any writes',
      (tester) async {
    // setUp constructs the repository outside the widget test's fake clock.
    await open(tester);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Your kitchen is ready'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull);
  });

  testWidgets('add, edit/move, search and remove an inventory item',
      (tester) async {
    await open(tester);
    expect(find.text('Your kitchen is ready'), findsOneWidget);
    await tester.tap(find.text('Add food').first);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Food name'), 'Eggs');
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '6');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Eggs'), findsOneWidget);
    expect(find.text('6 count · Pantry'), findsOneWidget);

    await tester.tap(find.byTooltip('Actions for Eggs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit / move'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantity'), '4');
    await tester.tap(find.byType(DropdownButtonFormField<StorageArea>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fridge').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('4 count · Fridge'), findsOneWidget);

    await tester.enterText(
        find.widgetWithText(TextField, 'Search inventory'), 'rice');
    await tester.pumpAndSettle();
    expect(find.text('No matching foods'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Search inventory'), ' eGg ');
    await tester.pumpAndSettle();
    expect(find.text('Eggs'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions for Eggs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect((await repository.readSnapshot()).items, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid quantity stays in editor and does not save',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Add food'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Food name'), 'Eggs');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'), '-1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a quantity greater than zero'), findsOneWidget);
    expect((await repository.readSnapshot()).items, isEmpty);
  });

  testWidgets('loading and read failure can recover without overwriting data',
      (tester) async {
    final store = _DelayedStore();
    final delayedRepository = KitchenRepository(store);
    addTearDown(delayedRepository.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: KitchenScreen(repository: delayedRepository))));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    store.pending.completeError(StateError('Storage not available'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Could not load your inventory. Saved data has not been replaced.'),
        findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    store.pending = Completer<String?>()..complete(null);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Your kitchen is ready'), findsOneWidget);
  });

  testWidgets('storage filters isolate foods and survive enlarged text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await repository.add(
        name: 'Eggs',
        quantity: 6,
        unit: KitchenUnit.count,
        area: StorageArea.fridge);
    await repository.add(
        name: 'Rice',
        quantity: 500,
        unit: KitchenUnit.grams,
        area: StorageArea.pantry);
    await open(tester);
    final fridge = find.widgetWithText(ChoiceChip, 'Fridge');
    final scrollable = find
        .descendant(
          of: find.byType(KitchenScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(fridge, 120, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(fridge.hitTestable(), findsOneWidget);
    await tester.tap(fridge);
    await tester.pumpAndSettle();
    expect(find.text('Rice'), findsNothing);
    await tester.scrollUntilVisible(find.text('Eggs'), 120,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(find.text('Eggs').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _DelayedStore implements KitchenStore {
  Completer<String?> pending = Completer<String?>();
  @override
  Future<String?> read() => pending.future;
  @override
  Future<void> write(String value) async =>
      throw StateError('Unexpected write');
}
