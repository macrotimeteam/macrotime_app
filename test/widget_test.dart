import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/app/home_shell.dart';
import 'package:macro_time/app/macro_time_app.dart';
import 'package:macro_time/features/ai_coach/presentation/ai_coach_screen.dart';
import 'package:macro_time/features/dashboard/presentation/dashboard_screen.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_screen.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';
import 'package:macro_time/main.dart' as app;
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'support/empty_preferences.dart';
import 'support/load_app_fonts.dart';
import 'support/meal_log_directory.dart';

const _labels = ['Dashboard', 'AI Coach', 'Meal Log', 'Kitchen', 'Profile'];

const _messages = [
  'Your nutrition, at a glance.',
  'How can I help?',
  'Daily nutrition',
  'Your kitchen is ready',
  'Food Preferences',
];

const _screenTypes = [
  DashboardScreen,
  AiCoachScreen,
  MealLogScreen,
  KitchenScreen,
  ProfileScreen,
];

Finder _destination(int index) => find.byWidgetPredicate(
      (widget) =>
          widget is NavigationDestination && widget.label == _labels[index],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = EmptyPreferences());

  setUp(() async {
    final cleanup = await useTestMealLogDirectory();
    addTearDown(cleanup);
  });

  testWidgets('startup opens the five-tab shell directly in portrait',
      (tester) async {
    final platformCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      platformCalls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await app.main();
    await tester.pump();
    await settleNativeMeals(tester);

    expect(find.byType(MacroTimeApp), findsOneWidget);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text(_messages.first), findsOneWidget);
    expect(
      tester
          .widgetList<NavigationDestination>(find.byType(NavigationDestination))
          .map((destination) => destination.label),
      orderedEquals(_labels),
    );
    expect(
      platformCalls
          .where(
            (call) => call.method == 'SystemChrome.setPreferredOrientations',
          )
          .single
          .arguments,
      ['DeviceOrientation.portraitUp'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('tabs show their content and retain their screens', (
    tester,
  ) async {
    await tester.pumpWidget(const MacroTimeApp());
    await settleNativeMeals(tester);
    final originalElements = [
      for (final screenType in _screenTypes)
        tester.element(find.byType(screenType, skipOffstage: false)),
    ];

    for (final index in [0, 1, 2, 3, 4, 0]) {
      await tester.tap(_destination(index));
      await tester.pumpAndSettle();

      if (index == 2) {
        expect(find.text('Daily nutrition'), findsOneWidget);
      } else {
        expect(find.text(_messages[index]), findsOneWidget);
      }
      expect(
        find.descendant(
          of: find.byType(_screenTypes[index]),
          matching: find.text(_labels[index]),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        index,
      );
      expect(
        tester
            .widget<AiCoachScreen>(
                find.byType(AiCoachScreen, skipOffstage: false))
            .active,
        index == 1,
      );
      for (var other = 0; other < _screenTypes.length; other++) {
        expect(
          tester.element(find.byType(_screenTypes[other], skipOffstage: false)),
          same(originalElements[other]),
        );
        if (other != index) {
          expect(
            find.text(_messages[other], skipOffstage: true),
            findsNothing,
          );
        }
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'Dashboard shortcuts open each destination and update Coach activity',
      (tester) async {
    await tester.pumpWidget(const MacroTimeApp());
    await settleNativeMeals(tester);
    for (final index in [2, 1, 3]) {
      final shortcut = find.descendant(
        of: find.byType(DashboardScreen),
        matching: find.text(_labels[index]),
      );
      await tester.ensureVisible(shortcut);
      await tester.tap(shortcut);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .selectedIndex,
          index);
      expect(find.byType(_screenTypes[index]), findsOneWidget);
      expect(
          tester
              .widget<AiCoachScreen>(
                  find.byType(AiCoachScreen, skipOffstage: false))
              .active,
          index == 1);
      await tester.tap(_destination(0));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<AiCoachScreen>(
                  find.byType(AiCoachScreen, skipOffstage: false))
              .active,
          isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('all tabs fit a narrow portrait screen at ${scale}x text', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(const MacroTimeApp());
      await settleNativeMeals(tester);
      if (scale == 1.0) {
        final dashboardLabel = find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Dashboard'),
        );
        // A long one-word label should not split its last letter onto a new line.
        expect(tester.getSize(dashboardLabel).height, lessThan(20));
      }
      for (var index = 0; index < _labels.length; index++) {
        await tester.tap(_destination(index));
        await tester.pumpAndSettle();

        final message = find.text(_messages[index]);
        if (index == 4) {
          expect(find.byType(ProfileScreen), findsOneWidget);
          expect(find.byType(SingleChildScrollView), findsWidgets);
        }
        if (index == 3) {
          await tester.scrollUntilVisible(
            message,
            120,
            scrollable: find
                .descendant(
                  of: find.byType(KitchenScreen),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
        } else {
          await tester.ensureVisible(message);
        }

        await tester.pumpAndSettle();

        expect(message.hitTestable(), findsOneWidget);
        final bounds = tester.getRect(message);
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(320));
        expect(
          bounds.bottom,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(NavigationBar)).dy),
        );
        expect(tester.takeException(), isNull);
      }
    });
  }
}
