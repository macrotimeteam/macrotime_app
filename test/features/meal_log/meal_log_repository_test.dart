import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:macro_time/features/meal_log/models/nutrition_values.dart';
import 'package:macro_time/features/meal_log/repositories/file_meal_log_storage.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';
import 'package:macro_time/features/meal_log/services/nutrition_calculator.dart';

class _FailingStorage implements MealLogStorage {
  _FailingStorage(this.key);

  @override
  final String key;
  String? snapshot;
  bool failRead = false;
  bool failWrite = false;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failRead) throw const FileSystemException('Simulated read failure');
    return snapshot;
  }

  @override
  Future<void> write(String value) async {
    if (failWrite) throw const FileSystemException('Simulated write failure');
    snapshot = value;
    writes++;
  }
}

void main() {
  final day = DateTime(2026, 10, 11);
  late Directory directory;
  late File file;
  late MealLogRepository repository;

  MealEntry entry(String id, {DateTime? date}) => MealEntry(
        id: id,
        date: date ?? day,
        category: MealCategory.breakfast,
        foodName: 'Oats 🥣',
        servingLabel: '1 cup',
        servings: 0.5,
        nutritionPerServing: NutritionValues(
            calories: 123.45, protein: 7.5, carbs: 12.25, fat: 3.1),
      );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('meal_log_test_');
    file = File('${directory.path}${Platform.pathSeparator}meals.json');
    repository = MealLogRepository(FileMealLogStorage(file));
  });

  tearDown(() async {
    // Delete only this test's freshly created temporary directory.
    await directory.delete(recursive: true);
  });

  test('missing store loads an empty day without creating a file', () async {
    expect(await repository.loadForDate(day), isEmpty);
    expect(await file.exists(), isFalse);
  });

  test('add survives a new repository and retains every field', () async {
    await repository.add(entry('stable-id'));
    final reopened = MealLogRepository(FileMealLogStorage(File(file.path)));
    final saved = (await reopened.loadForDate(day)).single;
    expect(saved.id, 'stable-id');
    expect(saved.date, day);
    expect(saved.category, MealCategory.breakfast);
    expect(saved.foodName, 'Oats 🥣');
    expect(saved.servingLabel, '1 cup');
    expect(saved.servings, 0.5);
    expect(saved.nutritionPerServing.calories, 123.45);
    expect(saved.nutritionPerServing.protein, 7.5);
    expect(saved.nutritionPerServing.carbs, 12.25);
    expect(saved.nutritionPerServing.fat, 3.1);
    final summary = const NutritionCalculator().forDay(day, [saved]);
    expect(summary.calories, closeTo(61.725, 1e-10));
    expect(summary.protein, 3.75);
    expect(summary.carbs, 6.125);
    expect(summary.fat, closeTo(1.55, 1e-10));
  });

  test('load filters calendar dates including UTC input without conversion',
      () async {
    await repository.add(entry('today', date: DateTime.utc(2026, 10, 11, 23)));
    await repository.add(entry('tomorrow', date: DateTime(2026, 10, 12)));
    await repository.add(entry('other-month', date: DateTime(2026, 9, 11)));
    await repository.add(entry('other-year', date: DateTime(2025, 10, 11)));
    expect(
        (await repository.loadForDate(DateTime.utc(2026, 10, 11, 1)))
            .map((e) => e.id),
        ['today']);
  });

  test('duplicate ID on another date fails without changing the file',
      () async {
    await repository.add(entry('same-id'));
    final before = await file.readAsBytes();
    await expectLater(
        repository.add(entry('same-id', date: DateTime(2026, 10, 12))),
        throwsArgumentError);
    expect(await file.readAsBytes(), before);
  });

  test('edit preserves identity and changes only the target after reload',
      () async {
    final original = entry('target');
    await repository.add(original);
    await repository.add(entry('other'));
    await repository.update(original.copyWith(
      foodName: 'Edited',
      servings: 2,
      servingLabel: '1 bowl',
      category: MealCategory.dinner,
      nutritionPerServing:
          NutritionValues(calories: 200, protein: 10, carbs: 20, fat: 5),
    ));
    final saved =
        await MealLogRepository(FileMealLogStorage(file)).loadForDate(day);
    expect(saved.map((e) => e.id), ['target', 'other']);
    expect(saved.first.foodName, 'Edited');
    expect(saved.first.servings, 2);
    expect(saved.first.servingLabel, '1 bowl');
    expect(saved.first.category, MealCategory.dinner);
    expect(saved.first.nutritionPerServing.calories, 200);
    expect(saved.last.foodName, original.foodName);
    expect(saved.last.servings, original.servings);
  });

  test('explicit date edit moves only the identified entry', () async {
    final target = entry('target');
    await repository.add(target);
    await repository.add(entry('other'));
    final tomorrow = DateTime(2026, 10, 12);
    await repository.update(target.copyWith(date: tomorrow));
    expect((await repository.loadForDate(day)).single.id, 'other');
    expect((await repository.loadForDate(tomorrow)).single.id, 'target');
  });

  test('unknown edit fails rather than adding or replacing another meal',
      () async {
    await repository.add(entry('existing'));
    final before = await file.readAsBytes();
    await expectLater(repository.update(entry('unknown')), throwsStateError);
    expect(await file.readAsBytes(), before);
  });

  test('delete identical-looking entry by ID and persist survivors', () async {
    await repository.add(entry('first'));
    await repository.add(entry('target'));
    await repository.add(entry('last'));
    final tomorrow = DateTime(2026, 10, 12);
    await repository.add(entry('other-date', date: tomorrow));
    expect(await repository.delete('target'), isTrue);
    final reopened = MealLogRepository(FileMealLogStorage(file));
    expect(
        (await reopened.loadForDate(day)).map((e) => e.id), ['first', 'last']);
    expect((await reopened.loadForDate(tomorrow)).single.id, 'other-date');
    final before = await file.readAsBytes();
    expect(await reopened.delete('target'), isFalse);
    expect(await file.readAsBytes(), before);
  });

  test('deleting after an earlier deletion never uses stale list positions',
      () async {
    for (final id in ['a', 'b', 'c']) {
      await repository.add(entry(id));
    }
    await repository.delete('a');
    await repository.delete('b');
    expect((await repository.loadForDate(day)).single.id, 'c');
  });

  test('deleting last entry saves a reloadable empty log', () async {
    await repository.add(entry('only'));
    expect(await repository.delete('only'), isTrue);
    expect(await file.exists(), isTrue);
    expect(await MealLogRepository(FileMealLogStorage(file)).loadForDate(day),
        isEmpty);
  });

  test('blank delete ID is rejected and returned lists cannot be changed',
      () async {
    await repository.add(entry('a'));
    await expectLater(repository.delete(' '), throwsArgumentError);
    final result = await repository.loadForDate(day);
    expect(() => result.clear(), throwsUnsupportedError);
  });

  test('overlapping operations across repositories cannot lose additions',
      () async {
    final second = MealLogRepository(FileMealLogStorage(File(file.path)));
    await Future.wait([
      for (var i = 0; i < 12; i++)
        (i.isEven ? repository : second).add(entry('id-$i')),
    ]);
    final saved = await repository.loadForDate(day);
    expect(
        saved.map((e) => e.id).toSet(), {for (var i = 0; i < 12; i++) 'id-$i'});
    await Future.wait([
      repository.delete('id-0'),
      second.update(entry('id-1').copyWith(servings: 3)),
      second.add(entry('extra'))
    ]);
    final after = await repository.loadForDate(day);
    expect(after.length, 12);
    expect(after.any((e) => e.id == 'id-0'), isFalse);
    expect(after.singleWhere((e) => e.id == 'id-1').servings, 3);
    expect(after.any((e) => e.id == 'extra'), isTrue);
  });

  test('failed duplicate operation does not poison queued operations',
      () async {
    await repository.add(entry('a'));
    final failure =
        expectLater(repository.add(entry('a')), throwsArgumentError);
    final success = repository.add(entry('b'));
    await failure;
    await success;
    expect((await repository.loadForDate(day)).map((e) => e.id), ['a', 'b']);
  });

  test('overflowing entry is rejected before a file is created', () async {
    final invalid = entry('a').copyWith(
        servings: 2,
        nutritionPerServing: NutritionValues(
            calories: double.maxFinite, protein: 0, carbs: 0, fat: 0));
    await expectLater(repository.add(invalid), throwsArgumentError);
    expect(await file.exists(), isFalse);
  });

  test('corrupt file blocks load and all mutations without changing bytes',
      () async {
    await file.writeAsString('{broken');
    final before = await file.readAsBytes();
    await expectLater(
        repository.loadForDate(day), throwsA(isA<MealLogStorageException>()));
    await expectLater(
        repository.add(entry('new')), throwsA(isA<MealLogStorageException>()));
    await expectLater(repository.update(entry('existing')),
        throwsA(isA<MealLogStorageException>()));
    await expectLater(
        repository.delete('existing'), throwsA(isA<MealLogStorageException>()));
    expect(await file.readAsBytes(), before);
  });

  test('unsupported version and duplicate IDs preserve the original file',
      () async {
    await repository.add(entry('a'));
    final root = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    for (final value in [
      {...root, 'version': 2},
      {
        ...root,
        'entries': [...root['entries'] as List, ...root['entries'] as List]
      },
    ]) {
      await file.writeAsString(jsonEncode(value));
      final before = await file.readAsBytes();
      await expectLater(
          repository.delete('a'), throwsA(isA<MealLogStorageException>()));
      expect(await file.readAsBytes(), before);
    }
  });

  test('read failures are surfaced and do not cause writes', () async {
    final storage = _FailingStorage(file.path);
    final repo = MealLogRepository(storage);
    await repo.add(entry('a'));
    final before = storage.snapshot;
    storage.failRead = true;
    await expectLater(
        repo.loadForDate(day), throwsA(isA<MealLogStorageException>()));
    await expectLater(
        repo.add(entry('b')), throwsA(isA<MealLogStorageException>()));
    await expectLater(
        repo.update(entry('a')), throwsA(isA<MealLogStorageException>()));
    await expectLater(
        repo.delete('a'), throwsA(isA<MealLogStorageException>()));
    expect(storage.snapshot, before);
    expect(storage.writes, 1);
    storage.failRead = false;
    expect((await repo.loadForDate(day)).single.id, 'a');
  });

  test('failed add edit and delete preserve snapshot and allow retry',
      () async {
    final storage = _FailingStorage(file.path);
    final repo = MealLogRepository(storage);
    await repo.add(entry('a'));
    final before = storage.snapshot;
    storage.failWrite = true;
    for (final operation in <Future<void> Function()>[
      () => repo.add(entry('b')),
      () => repo.update(entry('a').copyWith(servings: 3)),
      () async {
        await repo.delete('a');
      },
    ]) {
      await expectLater(operation(), throwsA(isA<MealLogStorageException>()));
      expect(storage.snapshot, before);
      expect((await repo.loadForDate(day)).single.servings, 0.5);
    }
    storage.failWrite = false;
    await repo.add(entry('b'));
    expect(await repo.delete('a'), isTrue);
    expect((await repo.loadForDate(day)).single.id, 'b');
  });

  test('missing deletion never writes even if writes would fail', () async {
    final storage = _FailingStorage(file.path)..failWrite = true;
    expect(await MealLogRepository(storage).delete('absent'), isFalse);
    expect(storage.writes, 0);
  });

  test('invalid UTF-8 is surfaced and bytes are preserved', () async {
    await file.writeAsBytes([0xff, 0xfe, 0xff]);
    await expectLater(
        repository.add(entry('a')), throwsA(isA<MealLogStorageException>()));
    expect(await file.readAsBytes(), [0xff, 0xfe, 0xff]);
  });

  test('directory at storage path is an error rather than empty data',
      () async {
    await Directory(file.path).create();
    await expectLater(
        repository.loadForDate(day), throwsA(isA<MealLogStorageException>()));
  });

  test('real rename failure preserves destination and cleans temporary file',
      () async {
    final destination = Directory(file.path);
    await destination.create();
    final marker = File('${destination.path}${Platform.pathSeparator}marker');
    await marker.writeAsString('preserve');
    await expectLater(FileMealLogStorage(file).write('new snapshot'),
        throwsA(isA<MealLogStorageException>()));
    expect(await marker.readAsString(), 'preserve');
    expect((await directory.list().toList()).length, 1);
  });

  test('successful replacements leave no temporary snapshots', () async {
    await repository.add(entry('a'));
    await repository.update(entry('a').copyWith(servings: 2));
    await repository.delete('a');
    expect((await directory.list().toList()).map((entity) => entity.path),
        [file.path]);
  });
    test('weekly summary loads saved meals across seven days', () async {
    final start = DateTime(2026, 10, 12);

    // Save meals on the first and last days of the selected week.
    await repository.add(entry('monday', date: DateTime(2026, 10, 12)));
    await repository.add(entry('sunday', date: DateTime(2026, 10, 18)));

    // This meal falls outside the selected week.
    await repository.add(entry('outside', date: DateTime(2026, 10, 19)));

    // Load the weekly summary from the saved meal records.
    final summary = await repository.loadWeeklySummary(start);

    // Only the two meals inside the selected week should count.
    expect(summary.days.length, 7);
    expect(summary.entryCount, 2);
    expect(summary.calories, closeTo(123.45, 1e-10));
    expect(summary.protein, 7.5);
    expect(summary.carbs, 12.25);
    expect(summary.fat, closeTo(3.1, 1e-10));

    // Reading the summary should not modify saved meals.
    expect((await repository.loadForDate(DateTime(2026, 10, 19))).length, 1);
  });
}
