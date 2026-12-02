import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/widgets/food_icon.dart';
import 'package:macro_time/core/widgets/swipe_to_dismiss_keyboard.dart';
import 'package:macro_time/features/meal_log/presentation/food_capture_screen.dart';
import 'package:macro_time/features/meal_log/presentation/quick_add_food.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/meal_log/services/food_search_ranking.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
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
    required this.onLog,
    this.hour,
    this.calories,
    this.calorieGoal,
    this.searchPublicFoods,
    this.findBarcode,
    this.onSaveDirect,
    this.quickAdd = false,
    this.destinationControl,
    this.onLogMultiple,
  });

  final FoodRepository repository;
  final Future<bool?> Function(FoodLogSelection?) onLog;
  final Future<void> Function(FoodLogSelection)? onSaveDirect;
  final Future<Map<String, dynamic>?> Function(String)? findBarcode;
  final int? hour;
  final bool quickAdd;
  final Widget? destinationControl;
  final Future<bool?> Function()? onLogMultiple;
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
  Map<String, int> _publicPopularity = {};
  FoodDataCentral? _referenceFoods;
  List<FoodRecord> _additionalFoods = const [];
  Timer? _debounce;
  Timer? _onlineDebounce;
  DateTime? _lastOnlineSearch;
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
  FoodLogSelection? _barcodeRetry;

  bool get _canScan =>
      kIsWeb ||
      const {TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS}
          .contains(defaultTargetPlatform);
  bool get _canReadPhotos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    unawaited(_searchSaved());
    unawaited(_loadReferenceFoods());
  }

  Future<void> _loadReferenceFoods() async {
    try {
      final catalog = await FoodDataCentral.load();
      if (!mounted) return;
      setState(() => _referenceFoods = catalog);
      final additional = await FoodDataCentral.loadSearchFoods();
      if (mounted) setState(() => _additionalFoods = additional);
    } catch (_) {
      // Saved foods and live search still work when the asset cannot load.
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
    _onlineDebounce?.cancel();
    setState(() {
      _mode = mode;
      _loadingSaved = mode == _Mode.search || mode == _Mode.library;
    });
    if (_loadingSaved) unawaited(_searchSaved());
    if (_mode == _Mode.search && _submitted == null) _scheduleOnlineSearch();
  }

  void _filterSaved(String value) {
    _localRequest++;
    _debounce?.cancel();
    setState(() {
      if (_mode == _Mode.library) _loadingSaved = true;
      if (_mode == _Mode.search && value.trim() != _submitted) {
        _onlineRequest++;
        _searching = false;
        _onlineFailed = false;
        _submitted = null;
      }
    });
    if (_mode == _Mode.search) {
      unawaited(_searchSaved());
      _scheduleOnlineSearch();
    } else {
      _debounce = Timer(const Duration(milliseconds: 180), _searchSaved);
    }
  }

  void _scheduleOnlineSearch() {
    _onlineDebounce?.cancel();
    final query = _query.text.trim();
    if (query.length < 3 || query == _submitted) return;
    const idle = Duration(milliseconds: 1000);
    const interval = Duration(seconds: 6);
    final last = _lastOnlineSearch;
    final remaining = last == null
        ? Duration.zero
        : interval - DateTime.now().difference(last);
    _onlineDebounce = Timer(remaining > idle ? remaining : idle, () {
      unawaited(_searchOnline(dismissKeyboard: false));
    });
  }

  Future<void> _searchOnline({bool dismissKeyboard = true}) async {
    final query = _query.text.trim();
    if (query.length < 2) return;
    if (dismissKeyboard) FocusScope.of(context).unfocus();
    if (query == _submitted && !_onlineFailed) return;
    _onlineDebounce?.cancel();
    _lastOnlineSearch = DateTime.now();
    final request = ++_onlineRequest;
    setState(() {
      _submitted = query;
      _searching = true;
      _onlineFailed = false;
    });
    try {
      final search = widget.searchPublicFoods ?? _database.searchProducts;
      final raw = await search(query);
      final seen = <String>{};
      final matches = <FoodRecord>[];
      final popularity = <String, int>{};
      for (final product in raw) {
        final food = _converter.convertProduct(product);
        if (food == null ||
            [food.calories, food.protein, food.fat, food.carbs]
                .any((value) => value == null) ||
            !seen.add(food.id)) {
          continue;
        }
        matches.add(food);
        popularity[food.id] =
            int.tryParse(product['unique_scans_n'].toString()) ?? 0;
      }
      if (!mounted || request != _onlineRequest) return;
      setState(() {
        _public = matches;
        _publicPopularity = popularity;
      });
    } catch (_) {
      if (!mounted || request != _onlineRequest) return;
      setState(() => _onlineFailed = true);
    } finally {
      if (mounted && request == _onlineRequest) {
        setState(() => _searching = false);
      }
    }
  }

  Future<void> _log(FoodLogSelection? selection) =>
      _completeEntry(() => widget.onLog(selection));

  Future<void> _completeEntry(Future<bool?> Function() save) async {
    if (_openingEntry) return;
    setState(() => _openingEntry = true);
    FocusScope.of(context).unfocus();
    try {
      final saved = await save();
      if (mounted && saved == true) Navigator.pop(context, true);
    } finally {
      if (mounted) setState(() => _openingEntry = false);
    }
  }

  Future<void> _saveDirect(FoodLogSelection selection) async {
    final save = widget.onSaveDirect;
    if (save == null) {
      await _log(selection);
      return;
    }
    if (_openingEntry) return;
    setState(() => _openingEntry = true);
    try {
      await save(selection);
      if (!mounted) return;
      final message = ScaffoldMessenger.of(context);
      Navigator.pop(context, true);
      final estimate = selection.food.source == 'meal_photo_estimate';
      final suffix =
          estimate ? ' - ${selection.food.calories!.round()} kcal (est.)' : '';
      message.showSnackBar(
          SnackBar(content: Text('Logged ${selection.food.name}$suffix')));
    } catch (_) {
      if (!mounted) return;
      if (_reviewingBarcode) setState(() => _barcodeRetry = selection);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the food. Try again.')),
      );
    } finally {
      if (mounted) setState(() => _openingEntry = false);
    }
  }

  Future<void> _reviewBarcode(String code) async {
    if (_reviewingBarcode ||
        MealPlanningActivity.isPlanning(context, listen: false)) return;
    setState(() => _reviewingBarcode = true);
    try {
      FoodRecord? match;
      var lookupFailed = false;
      try {
        if (widget.findBarcode == null) {
          try {
            match = await widget.repository.getFoodByBarcode(code);
          } catch (_) {
            // The catalog remains available if the saved foods are offline.
          }
        }
        if (match == null || FoodLogSelection(match).nutrition == null) {
        final raw = await (widget.findBarcode ?? _database.getProduct)(code);
          if (raw != null) match = _converter.convertProduct(raw) ?? match;
        }
      } catch (_) {
        lookupFailed = true;
      }
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          MealPlanningActivity.isPlanning(context, listen: false)) return;
      if (match != null) {
        final selection = FoodLogSelection(match);
        if (selection.nutrition != null) {
          await _saveDirect(selection);
          return;
        }
      }
      final selection = await Navigator.of(context).push<FoodLogSelection>(
        MaterialPageRoute(
            builder: (_) => FoodCaptureScreen(
                  barcode: code,
                  barcodeMatch: match,
                  barcodeLookupFailed: lookupFailed,
                )),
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
    return PopScope(
      canPop: !_openingEntry,
      child: Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(
          backgroundColor: AppColors.ivory,
          title: Text(widget.quickAdd ? 'Quick Add' : 'Add food'),
          actions: [
            if (widget.destinationControl case final control?)
              IgnorePointer(ignoring: _openingEntry, child: control)
            else if (time != null)
              Chip(
                  avatar: const Icon(Icons.schedule, size: 16),
                  label:
                      Text(time, maxLines: 1, overflow: TextOverflow.ellipsis)),
            PopupMenuButton<bool>(
              tooltip: 'Other ways to add food',
              enabled: !_openingEntry,
              onSelected: (manual) =>
                  manual ? _log(null) : _completeEntry(widget.onLogMultiple!),
              itemBuilder: (_) => [
                const PopupMenuItem(value: true, child: Text('Enter manually')),
                if (widget.onLogMultiple != null)
                  const PopupMenuItem(
                      value: false, child: Text('Log Multiple Meals')),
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
                  child: Text(
                      '${calories.round()} / ${goal.round()} kcal logged',
                      style: Theme.of(context).textTheme.labelMedium),
                ),
              _modePicker(),
              Expanded(
                child: switch (_mode) {
                  _Mode.search => _catalog(library: false),
                  _Mode.scan => _scan(),
                  _Mode.ai => _canReadPhotos
                      ? FoodCaptureScreen(
                          embeddedOnSelected: _log,
                          onSaveEstimate: _saveDirect,
                          searchSavedFoods: widget.repository.searchFoods,
                          searchPublicFoods: widget.searchPublicFoods,
                        )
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
    final toggle = SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(value: false, label: Text('Barcode')),
        ButtonSegment(value: true, label: Text('Label')),
      ],
      selected: {_labelMode},
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? AppColors.pine
                : AppColors.ivory),
        foregroundColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected)
                ? Colors.white
                : AppColors.pine),
      ),
      onSelectionChanged: _reviewingBarcode
          ? null
          : (value) => setState(() => _labelMode = value.single),
    );
    if (_reviewingBarcode) {
      return const Center(child: CircularProgressIndicator());
    }
    final retry = _barcodeRetry;
    if (retry != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
                onPressed: _openingEntry ? null : () => _saveDirect(retry),
                child: const Text('Retry save')),
            TextButton(
                onPressed: _openingEntry
                    ? null
                    : () => setState(() => _barcodeRetry = null),
                child: const Text('Scan again')),
          ],
        ),
      );
    }
    return _labelMode
        ? FoodCaptureScreen(
            package: true, modeControl: toggle, embeddedOnSelected: _log)
        : BarcodeCamera(
            onBarcode: _reviewBarcode, useCamera: _canScan, toolbar: toggle);
  }

  Widget _catalog({required bool library}) {
    final local = _loadingSaved || _savedFailed ? const <FoodRecord>[] : _saved;
    final query = _query.text.trim();
    final hasQuery = query.isNotEmpty;
    final matches = library
        ? local
        : hasQuery
            ? rankFoodSearch(
                query,
                [
                  ...?_referenceFoods?.foods,
                  ...local,
                  ..._public,
                ],
                _publicPopularity,
                recommended: _referenceFoods?.recommendedIds ?? const {},
                additional: _additionalFoods)
            : _referenceFoods?.recommended ?? const <FoodRecord>[];
    final showSearchFirst = widget.quickAdd && !library;
    final searchBar = Material(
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
                  prefixIcon: Icon(library ? Icons.filter_list : Icons.search),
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
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showSearchFirst) searchBar,
        Expanded(
          child: SwipeDownToDismissKeyboard(
              child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              if (library)
                Row(
                  children: [
                    Expanded(
                      child: Text('Food library',
                          style: Theme.of(context).textTheme.titleLarge),
                    ),
                    IconButton.filledTonal(
                      tooltip: 'Add to library',
                      onPressed: _addSavedFood,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                )
              else if (!hasQuery && matches.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('Recommended',
                      style: Theme.of(context).textTheme.labelLarge),
                ),
              if (_loadingSaved || (!library && _searching))
                const LinearProgressIndicator(),
              if (_savedFailed)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _searchSaved,
                    child: const Text('Could not load saved foods. Retry'),
                  ),
                ),
              if (!library && _onlineFailed)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _searchOnline,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Could not look up more foods. Retry'),
                  ),
                ),
              for (final food in matches) _foodTile(food),
              if (matches.isEmpty &&
                  !_loadingSaved &&
                  !_savedFailed &&
                  (library ||
                      (!_searching && !_onlineFailed && _submitted != null)))
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No foods found.'),
                ),
            ],
          )),
        ),
        if (!showSearchFirst) searchBar,
      ],
    );
  }

  Widget _foodTile(FoodRecord food) {
    final database = switch (food.source) {
      'open_food_facts' => 'Open Food Facts',
      'usda_food_data_central' => 'USDA FoodData Central',
      _ => null,
    };
    final selection = FoodLogSelection(food,
        reviewNote: database != null
            ? nutritionReviewNote('$database. Check the serving size.',
                food.calories, food.protein, food.carbs, food.fat)
            : null);
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(top: 6),
      child: ListTile(
        enabled: !_openingEntry,
        onTap: () => _log(selection),
        leading: FoodIcon.named(food.name,
            ingredients: food.type == 'packaged' ? const [] : food.ingredients,
            packaged: food.type == 'packaged',
            size: 42),
        title: Text(food.name),
        subtitle: Text([
          if (food.brand != null) food.brand!,
          if (database != null) database,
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
    _onlineDebounce?.cancel();
    _query.dispose();
    _libraryFilter.dispose();
    super.dispose();
  }
}
