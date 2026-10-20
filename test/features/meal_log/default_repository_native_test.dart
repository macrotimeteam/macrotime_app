import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/default_repository_native.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';

void main() {
  test('native factory persists at the support path across recreation',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('meal_log_factory_');
    addTearDown(() => directory.delete(recursive: true));
    final day = DateTime(2026, 10, 12);
    final repository =
        await createRepository(resolveDirectory: () async => directory);
    await repository.add(MealEntry(
      id: 'stable-id',
      date: day,
      category: MealCategory.breakfast,
      foodName: 'Oats',
      servingLabel: 'cup',
      servings: 2,
      nutritionPerServing:
          NutritionValues(calories: 100, protein: 5, carbs: 15, fat: 2),
    ));
    final file = File.fromUri(directory.uri.resolve('meal_log/meals.json'));
    expect(await file.exists(), isTrue);
    final reopened =
        await createRepository(resolveDirectory: () async => directory);
    final saved = (await reopened.loadForDate(day)).single;
    expect(saved.id, 'stable-id');
    expect(saved.servings, 2);
    await reopened.update(saved.copyWith(foodName: 'Edited oats'));
    expect((await repository.loadForDate(day)).single.foodName, 'Edited oats');
    expect(await reopened.delete(saved.id), isTrue);
    expect(await repository.loadForDate(day), isEmpty);
  });

  test('lookup failure is sanitized and never yields a memory repository',
      () async {
    await expectLater(createRepository(resolveDirectory: () async {
      throw const FileSystemException('private path');
    }),
        throwsA(isA<MealLogStorageException>().having((e) => e.message,
            'message', 'Could not locate saved meal storage. Please retry.')));
    await expectLater(
        createRepository(resolveDirectory: () async => Directory('relative')),
        throwsA(isA<MealLogStorageException>()));
  });
}
