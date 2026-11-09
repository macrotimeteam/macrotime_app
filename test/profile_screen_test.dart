import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/load_app_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadAppFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('profile screen shows all sections', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const ProfileScreen(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Food Preferences'), findsOneWidget);
    expect(find.text('Daily Nutrition Goals'), findsOneWidget);
    expect(find.text('Integrations'), findsOneWidget);
    expect(find.text('Apple Health'), findsOneWidget);
    expect(find.text('Calendar'), findsOneWidget);
    expect(find.text('App Permissions'), findsOneWidget);
  });

  testWidgets('profile can save food preferences and goals', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const ProfileScreen(),
      ),
    );

    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Allergies'),
      'Peanuts, Milk',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Dietary Preferences'),
      'High Protein',
    );

    await tester.ensureVisible(
      find.widgetWithText(TextField, 'Calories (kcal)'),
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Calories (kcal)'),
      '2200',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Protein (g)'),
      '180',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Carbs (g)'),
      '220',
    );

    await tester.enterText(
      find.widgetWithText(TextField, 'Fat (g)'),
      '70',
    );

    await tester.ensureVisible(find.text('Save Profile'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save Profile'));
    await tester.pumpAndSettle();

    expect(find.text('Profile saved'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();

    expect(
      prefs.getString('macrotime_profile_demo_user'),
      isNotNull,
    );

    expect(
      prefs.getString('macrotime_goals_demo_user'),
      isNotNull,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('profile fits on a small screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);

    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const ProfileScreen(),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byType(SafeArea), findsWidgets);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
