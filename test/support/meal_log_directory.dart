import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The approved path_provider plugin exposes its test seam in this dependency.
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class TestMealLogDirectory extends PathProviderPlatform {
  TestMealLogDirectory(this.directory);

  final Directory directory;
  bool failLookup = false;

  @override
  Future<String?> getApplicationSupportPath() async {
    if (failLookup) throw const FileSystemException('Test lookup failure');
    return directory.path;
  }
}

/// Overrides only the directory plugin; tests never touch real app data.
Future<void Function()> useTestMealLogDirectory() async {
  final previous = PathProviderPlatform.instance;
  final directory = await Directory.systemTemp.createTemp('meal_log_widget_');
  PathProviderPlatform.instance = TestMealLogDirectory(directory);
  return () async {
    PathProviderPlatform.instance = previous;
    await directory.delete(recursive: true);
  };
}

/// Real file I/O must complete outside the widget test's fake clock.
Future<void> settleNativeMeals(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 200; attempt++) {
      await tester.pump();
      if (find
          .byWidgetPredicate(
              (widget) =>
                  widget is CircularProgressIndicator && widget.value == null,
              skipOffstage: false)
          .evaluate()
          .isEmpty) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  expect(
      find.byWidgetPredicate(
          (widget) =>
              widget is CircularProgressIndicator && widget.value == null,
          skipOffstage: false),
      findsNothing);
  await tester.pumpAndSettle();
}
