import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/presentation/food_capture_screen.dart';
import 'package:macro_time/features/meal_log/presentation/quick_add_food.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';
import 'package:macro_time/features/profile/presentation/food_form_screen.dart';

enum _Mode {
  scan('Scan', Icons.qr_code_scanner_rounded),
  search('Search', Icons.search_rounded),
  ai('AI Photo', Icons.auto_awesome_outlined),
  quick('Quick Add', Icons.bolt_outlined),
  library('Library', Icons.bookmarks_outlined);

  const _Mode(this.label, this.icon);
  final String label;
  final IconData icon;
}

class FoodPicker extends StatefulWidget {
  const FoodPicker({
    super.key,
    required this.repository,
    required this.loadSavedFoods,
    required this.onLog,
    this.hour,
    this.calories,
    this.calorieGoal,
    this.searchPublicFoods,
  });

  final FoodRepository repository;
  final Future<void> Function() loadSavedFoods;
  final Future<bool?> Function(FoodLogSelection?) onLog;
  final int? hour;
  final double? calories;
  final double? calorieGoal;
  final Future<List<Map<String, dynamic>>> Function(String)? searchPublicFoods;

  @override
  State<FoodPicker> createState() => _FoodPickerState();
}

class _FoodPickerState extends State<FoodPicker> {
  final _query = TextEditingController();
  final _libraryFilter = TextEditingController();
  final _database = OpenFoodFactsService();
  final _converter = OpenFoodFactsConverter();
  _Mode _mode = _Mode.search;
  List<FoodRecord> _saved = [];
  List<FoodRecord> _public = [];
  Timer? _debounce;
  int _localRequest = 0;
  int _onlineRequest = 0;
  bool _loadingSaved = true;
  bool _savedFailed = false;
  bool _searching = false;
  bool _onlineFailed = false;
  String? _submitted;
  bool _openingEntry = false;
  bool _labelMode = false;
  bool _reviewingBarcode = false;

  bool get _canScan =>
      kIsWeb ||
      const {TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS}
          .contains(defaultTargetPlatform);
  bool get _canReadPhotos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSaved());
  }

  Future<void> _loadSaved() async {
    try {
      await widget.loadSavedFoods();
      if (mounted) await _searchSaved();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _savedFailed = true;
        _loadingSaved = false;
      });
    }
  }

  Future<void> _searchSaved() async {
    final request = ++_localRequest;
    final query = _mode == _Mode.library ? _libraryFilter.text : _query.text;
    try {
      final results = await widget.repository.searchFoods(query);
      if (!mounted || request != _localRequest) return;
      setState(() {
        _saved = results;
        _loadingSaved = false;
        _savedFailed = false;
      });
    } catch (_) {
      if (!mounted || request != _localRequest) return;
      setState(() {
        _loadingSaved = false;
        _savedFailed = true;
      });
    }
  }

  void _changeMode(_Mode mode) {
    if (_mode == mode || _openingEntry || _reviewingBarcode) return;
    FocusScope.of(context).unfocus();
    _debounce?.cancel();
    setState(() {
      _mode = mode;
      _loadingSaved = mode == _Mode.search || mode == _Mode.library;
    });
    if (_loadingSaved) unawaited(_searchSaved());
  }

  void _filterSaved(String value) {
    _localRequest++;
    _debounce?.cancel();
    setState(() {
      _loadingSaved = true;
      if (_mode == _Mode.search && value.trim() != _submitted) {
        _onlineRequest++;
        _searching = false;
        _onlineFailed = false;
        _submitted = null;
        _public = [];
      }
    });
    _debounce = Timer(const Duration(milliseconds: 180), _searchSaved);
  }

  Future<void> _searchOnline() async {
    final query = _query.text.trim();
    if (query.length < 2 || (_searching && query == _submitted)) return;
    FocusScope.of(context).unfocus();
    final request = ++_onlineRequest;
    setState(() {
      _submitted = query;
      _searching = true;
      _onlineFailed = false;
      _public = [];
    });
    try {
      final search = widget.searchPublicFoods ?? _database.searchProducts;
      final raw = await search(query);
      final seen = <String>{};
      final matches = <FoodRecord>[];
      for (final product in raw) {
        final food = _converter.convertProduct(product);
        if (food == null ||
            [food.calories, food.protein, food.fat, food.carbs]
                .any((value) => value == null) ||
            !seen.add(food.id)) {
          continue;
        }
        matches.add(food);
      }
      if (!mounted || request != _onlineRequest) return;
      setState(() => _public = matches);
    } catch (_) {
      if (!mounted || request != _onlineRequest) return;
      setState(() => _onlineFailed = true);
    } finally {
      if (mounted && request == _onlineRequest) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _log(FoodLogSelection? selection) async {
    if (_openingEntry) return;
    setState(() => _openingEntry = true);
    FocusScope.of(context).unfocus();
    try {
      final saved = await widget.onLog(selection);
      if (mounted && saved == true) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _openingEntry = false);
    }
  }

  Future<void> _reviewBarcode(String code) async {
    if (_reviewingBarcode) return;
    setState(() => _reviewingBarcode = true);
    try {
      final selection = await Navigator.of(context).push<FoodLogSelection>(
        MaterialPageRoute(builder: (_) => FoodCaptureScreen(barcode: code)),
      );
      if (mounted && selection != null) await _log(selection);
    } finally {
      if (mounted) setState(() => _reviewingBarcode = false);
    }
  }

  Future<void> _addSavedFood() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FoodFormScreen(repository: widget.repository),
      ),
    );
    if (mounted && saved == true) await _searchSaved();
  }

  @override
  Widget build(BuildContext context) {
    final hour = widget.hour;
    final time = hour == null
        ? null
        : MaterialLocalizations.of(context)
            .formatTimeOfDay(TimeOfDay(hour: hour, minute: 0));
    final calories = widget.calories;
    final goal = widget.calorieGoal;
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        backgroundColor: AppColors.ivory,
        title: const Text('Add food'),
        actions: [
          if (time != null)
            Chip(
                avatar: const Icon(Icons.schedule, size: 16),
                label:
                    Text(time, maxLines: 1, overflow: TextOverflow.ellipsis)),
          PopupMenuButton<bool>(
            tooltip: 'Other ways to add food',
            enabled: !_openingEntry,
            onSelected: (_) => _log(null),
            itemBuilder: (_) => const [
              PopupMenuItem(value: true, child: Text('Enter manually')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (calories != null && goal != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                child: Text('${calories.round()} / ${goal.round()} kcal logged',
                    style: Theme.of(context).textTheme.labelMedium),
              ),
            _modePicker(),
            Expanded(
              child: switch (_mode) {
                _Mode.search => _catalog(library: false),
                _Mode.scan => _scan(),
                _Mode.ai => _canReadPhotos
                    ? FoodCaptureScreen(embeddedOnSelected: _log)
                    : const Center(
                        child: Text(
                            'Meal photo analysis is available on iPhone.')),
                _Mode.quick =>
                  QuickAddFood(onReview: _openingEntry ? null : _log),
                _Mode.library => _catalog(library: true),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _modePicker() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
        final width = (constraints.maxWidth - 24) / _Mode.values.length;
        final tabWidth = width < 66 * scale ? 66 * scale : width;
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final mode in _Mode.values)
                SizedBox(
                  width: tabWidth,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Semantics(
                      selected: mode == _mode,
                      child: TextButton(
                        onPressed: () => _changeMode(mode),
                        style: TextButton.styleFrom(
                          foregroundColor:
                              mode == _mode ? Colors.white : AppColors.pine,
                          backgroundColor:
                              mode == _mode ? AppColors.pine : Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                          padding: const EdgeInsets.symmetric(
                              vertical: 8, horizontal: 2),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(mode.icon, size: 19),
                            const SizedBox(height: 3),
                            Text(mode.label,
                                style: const TextStyle(fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _scan() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                  value: false,
                  label: Text('Barcode'),
                  icon: Icon(Icons.qr_code_2)),
              ButtonSegment(
                  value: true,
                  label: Text('Label'),
                  icon: Icon(Icons.document_scanner_outlined)),
            ],
            selected: {_labelMode},
            onSelectionChanged: (value) =>
                setState(() => _labelMode = value.single),
          ),
        ),
        Expanded(
          child: _labelMode
              ? FoodCaptureScreen(
                  package: true,
                  embeddedOnSelected: _log,
                )
              : _reviewingBarcode
                  ? const Center(child: CircularProgressIndicator())
                  : BarcodeCamera(
                      onBarcode: _reviewBarcode, useCamera: _canScan),
        ),
      ],
    );
  }

  Widget _catalog({required bool library}) {
    final localBarcodes = _loadingSaved || _savedFailed
        ? const <String>{}
        : _saved.map((food) => food.barcode).nonNulls.toSet();
    final public =
        _public.where((food) => !localBarcodes.contains(food.barcode));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(library ? 'Food library' : 'Saved foods',
                        style: Theme.of(context).textTheme.titleLarge),
                  ),
                  if (library)
                    IconButton.filledTonal(
                      tooltip: 'Add to library',
                      onPressed: _addSavedFood,
                      icon: const Icon(Icons.add),
                    ),
                ],
              ),
              if (_loadingSaved)
                const LinearProgressIndicator()
              else if (_savedFailed)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _searchSaved,
                    child: const Text('Could not load saved foods. Retry'),
                  ),
                )
              else if (_saved.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No saved foods match.'),
                )
              else
                for (final food in _saved) _foodTile(food),
              if (!library) ...[
                const SizedBox(height: 16),
                Text('Open Food Facts',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 6),
                if (_searching)
                  const LinearProgressIndicator()
                else if (_onlineFailed)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _searchOnline,
                      child: const Text('Online search unavailable. Retry'),
                    ),
                  )
                else if (_submitted == null)
                  const Text(
                      'Enter a food or brand below and tap Find to look up packaged foods.')
                else if (public.isEmpty)
                  const Text(
                      'No additional foods with complete nutrition data found.')
                else
                  for (final food in public) _foodTile(food, online: true),
              ],
            ],
          ),
        ),
        Material(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              spacing: 8,
              children: [
                Expanded(
                  child: TextField(
                    controller: library ? _libraryFilter : _query,
                    onChanged: _filterSaved,
                    onSubmitted: library ? null : (_) => _searchOnline(),
                    textInputAction:
                        library ? TextInputAction.done : TextInputAction.search,
                    decoration: InputDecoration(
                      hintText:
                          library ? 'Filter saved foods' : 'Food name or brand',
                      prefixIcon:
                          Icon(library ? Icons.filter_list : Icons.search),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                if (!library)
                  FilledButton(
                    onPressed: _searching || _query.text.trim().length < 2
                        ? null
                        : _searchOnline,
                    child: const Text('Find'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _foodTile(FoodRecord food, {bool online = false}) {
    final selection = FoodLogSelection(food,
        reviewNote: online
            ? nutritionReviewNote(
                'Open Food Facts. Check the product and serving size.',
                food.calories,
                food.protein,
                food.carbs,
                food.fat)
            : null);
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 6),
      child: ListTile(
        enabled: !_openingEntry,
        onTap: () => _log(selection),
        leading: Icon(
            online ? Icons.inventory_2_outlined : Icons.restaurant_rounded,
            color: AppColors.sage),
        title: Text(food.name),
        subtitle: Text([
          if (food.brand != null) food.brand!,
          '${food.servingSize} ${food.servingUnit}',
          if (food.calories != null) '${food.calories!.round()} kcal',
          if (food.protein != null) '${food.protein!.toStringAsFixed(1)}P',
          if (food.fat != null) '${food.fat!.toStringAsFixed(1)}F',
          if (food.carbs != null) '${food.carbs!.toStringAsFixed(1)}C',
        ].join(' \u00b7 ')),
        trailing: const Icon(Icons.add_circle_outline, color: AppColors.pine),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _libraryFilter.dispose();
    super.dispose();
  }
}
