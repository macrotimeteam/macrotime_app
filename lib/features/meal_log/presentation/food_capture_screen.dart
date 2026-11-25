import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/presentation/food_photo_camera.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/meal_log/services/photo_food_text.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

class FoodCaptureScreen extends StatefulWidget {
  const FoodCaptureScreen({
    super.key,
    this.barcode,
    this.package = false,
    this.embeddedOnSelected,
    this.modeControl,
    this.barcodeMatch,
    this.barcodeLookupFailed = false,
    this.onSaveEstimate,
    this.searchSavedFoods,
    this.searchPublicFoods,
    this.photoService,
  });

  final String? barcode;
  final FoodRecord? barcodeMatch;
  final bool barcodeLookupFailed;
  final Future<void> Function(FoodLogSelection)? onSaveEstimate;
  final Future<List<FoodRecord>> Function(String)? searchSavedFoods;
  final Future<List<Map<String, dynamic>>> Function(String)? searchPublicFoods;
  final FoodPhotoService? photoService;
  final bool package;
  final Widget? modeControl;
  final Future<void> Function(FoodLogSelection)? embeddedOnSelected;

  @override
  State<FoodCaptureScreen> createState() => _FoodCaptureScreenState();
}

class _FoodCaptureScreenState extends State<FoodCaptureScreen> {
  final _database = OpenFoodFactsService();
  final _converter = OpenFoodFactsConverter();
  late final _photos = widget.photoService ?? FoodPhotoService();
  final _description = TextEditingController();
  PhotoEvidence? _front;
  PhotoEvidence? _label;
  PhotoEvidence? _meal;
  FoodRecord? get _barcodeMatch => widget.barcodeMatch;
  FoodLogSelection? _estimatedMeal;
  List<FoodRecord> _photoMatches = [];
  List<FoodRecord> _matches = [];
  bool _busy = false;
  bool _describe = false;
  late bool _packageCamera;
  bool _shootFront = true;
  String? _message;

  bool get _isPackage => widget.package || widget.barcode != null;
  bool get _canReadPhotos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    _packageCamera = widget.package && widget.barcode == null;
    if (widget.barcode != null) {
      final match = _barcodeMatch;
      _description.text = match?.name ?? '';
      _message = match != null
          ? 'The barcode match is missing some nutrition values. Scan the label to complete it.'
          : widget.barcodeLookupFailed
              ? 'Could not look up this barcode. You can still scan the package.'
              : 'No barcode match found. Scan the package or search by name.';
    }
  }

  Future<void> _run(Future<void> Function() action, String failure) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _message = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _takePhoto({
    bool front = false,
    XFile? image,
  }) =>
      _run(() async {
        final evidence = image == null
            ? await _photos.capture(
                classify: !_isPackage, source: ImageSource.gallery)
            : await _photos.inspect(image, classify: !_isPackage);
        if (!mounted || evidence == null) return;
        if (!_isPackage) {
          _meal = evidence;
          _describe = true;
          _estimatedMeal = null;
          _photoMatches = [];
        } else if (front) {
          _front = evidence;
          _shootFront = false;
          _packageCamera = _label == null;
          _matches = [];
          if (evidence.productQuery.isNotEmpty && _barcodeMatch == null) {
            _description.text = evidence.productQuery;
          } else if (evidence.productQuery.isEmpty) {
            _message =
                'No product name was readable. Retake the photo or enter the name and brand.';
          }
        } else {
          _label = evidence;
          _packageCamera = false;
        }
      }, 'Could not read the photo. Check photo access and try again.');

  bool _complete(FoodRecord food) =>
      food.calories != null &&
      food.protein != null &&
      food.carbs != null &&
      food.fat != null;

  void _selectMatch(FoodRecord food, {required bool barcode}) {
    final source = barcode
        ? 'Open Food Facts barcode match. Check the brand and serving against your package.'
        : 'Open Food Facts search result. Use it only if the name, brand and variant match your package.';
    _select(FoodLogSelection(food,
        reviewNote: nutritionReviewNote(
          source,
          food.calories,
          food.protein,
          food.carbs,
          food.fat,
        )));
  }

  Future<void> _searchOnline() => _run(() async {
        final results = await _database.searchProducts(_description.text);
        if (!mounted) return;
        final matches = <FoodRecord>[];
        for (final product in results) {
          try {
            final food = _converter.convertProduct(product);
            if (food != null && _complete(food)) matches.add(food);
          } on ArgumentError {
            // Skip invalid catalog records without hiding other results.
          }
        }
        _matches = matches;
        if (matches.isEmpty) {
          _message =
              'No usable match found. Try the exact name and brand or photograph the nutrition label.';
        }
      }, 'Online lookup is unavailable. Try again or photograph the label.');

  void _reviewLabel() {
    final selection = readNutritionLabel(
      lines: _label!.lines,
      name: _description.text,
      barcode: widget.barcode,
    );
    if (selection == null) {
      setState(() => _message =
          'Enter the product name and retake the label straight on, with all four macros in view.');
      return;
    }
    final match = _barcodeMatch;
    final values = selection.food;
    bool differs(double? first, double? second) =>
        first != null &&
        second != null &&
        (first - second).abs() > (second * .2 + 2);
    final disagreement = match != null &&
        (differs(values.calories, match.calories) ||
            differs(values.protein, match.protein) ||
            differs(values.carbs, match.carbs) ||
            differs(values.fat, match.fat));
    _select(FoodLogSelection(
      values,
      servingLabel: selection.servingLabel,
      reviewNote: disagreement
          ? '${selection.reviewNote} The barcode result differs. Check whether it uses a different serving.'
          : selection.reviewNote,
    ));
  }

  Future<void> _estimate() => _run(
        _analyzePhoto,
        'Could not analyze the photo. Try a clearer photo or search for the food.',
      );

  Future<void> _analyzePhoto() async {
    final meal = _meal!;
    final context = _description.text.trim();
    _estimatedMeal = null;
    _photoMatches = [];
    try {
      final estimate = await _photos.estimate(meal, context);
      if (!mounted) return;
      if (estimate != null) {
        _estimatedMeal = estimate;
        await (widget.onSaveEstimate ?? _select)(estimate);
        return;
      }
    } catch (_) {
      if (!mounted) return;
    }

    final printed = meal.foodText;
    final visual = photoFoodLabel(meal.labels);
    final query = context.isNotEmpty ? context : printed.searchQuery ?? visual;
    final identity = printed.searchName != null
        ? printed
        : PhotoFoodText([if (visual != null) visual]);
    bool matchesIdentity(FoodRecord food) =>
        context.isNotEmpty ||
        (identity.matchesName(food.name) &&
            !identity.contradictsMilk(food.name));
    if (query == null) {
      _message = 'Add the food name or restaurant to find nutrition matches.';
      return;
    }

    final matches = <FoodRecord>[];
    try {
      final local =
          await widget.searchSavedFoods?.call(query) ?? <FoodRecord>[];
      if (!mounted) return;
      matches.addAll(
          local.where((food) => _complete(food) && matchesIdentity(food)));
    } catch (_) {
      if (!mounted) return;
    }
    try {
      final products =
          await (widget.searchPublicFoods ?? _database.searchProducts)(query);
      if (!mounted) return;
      final ids = matches.map((food) => food.id).toSet();
      final barcodes = matches.map((food) => food.barcode).nonNulls.toSet();
      for (final product in products) {
        final food = _converter.convertProduct(product);
        if (food != null &&
            _complete(food) &&
            matchesIdentity(food) &&
            !barcodes.contains(food.barcode) &&
            ids.add(food.id)) {
          matches.add(food);
        }
        if (matches.length >= 6) break;
      }
    } catch (_) {
      if (!mounted) return;
      if (matches.isEmpty) {
        _message =
            'The food lookup is unavailable. Try again or search in the Search tab.';
      }
    }
    _photoMatches = matches.take(6).toList();
    _message ??= matches.isEmpty
        ? 'No nutrition match found. Try a shorter food name or retake the photo.'
        : printed.modifiers.isEmpty
            ? 'Choose a match only if it fits what you ate.'
            : 'Similar products. Check the serving and customizations before logging.';
  }

  Future<void> _select(FoodLogSelection selection) async {
    final onSelected = widget.embeddedOnSelected;
    if (onSelected != null) {
      await onSelected(selection);
    } else {
      Navigator.pop(context, selection);
    }
  }

  @override
  Widget build(BuildContext context) {
    final match = _barcodeMatch;
    final content = _isPackage
        ? _canReadPhotos && _packageCamera
            ? _packagePreview()
            : _packageContent(match)
        : _describe
            ? _mealContent()
            : _mealPreview();
    if (widget.embeddedOnSelected != null) return content;
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        backgroundColor: AppColors.ivory,
        title: Text(_isPackage ? 'Review package' : 'Meal photo'),
      ),
      body: SafeArea(child: content),
    );
  }

  Widget _packageContent(FoodRecord? match) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (widget.modeControl != null)
          Align(alignment: Alignment.centerLeft, child: widget.modeControl!),
        if (_busy) const LinearProgressIndicator(),
        if (widget.barcode == null)
          const Text(
              'Photograph the package front and its Nutrition Facts to identify the product and serving.'),
        if (match != null)
          Card(
            color: Colors.white,
            child: ListTile(
              title: Text(match.name),
              subtitle: Text([
                if (match.brand != null) match.brand!,
                'Barcode match · Open Food Facts',
              ].join('\n')),
              trailing:
                  _complete(match) ? const Icon(Icons.chevron_right) : null,
              onTap: _busy || !_complete(match)
                  ? null
                  : () => _selectMatch(match, barcode: true),
            ),
          ),
        const SizedBox(height: 8),
        if (_canReadPhotos) ...[
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _openPackageCamera(front: true),
            icon: Icon(_front == null
                ? Icons.camera_alt_outlined
                : Icons.check_circle_outline),
            label: Text(_front == null
                ? 'Photograph package front'
                : 'Retake package front'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _openPackageCamera(front: false),
            icon: Icon(_label == null
                ? Icons.document_scanner_outlined
                : Icons.check_circle_outline),
            label: Text(_label == null
                ? 'Photograph Nutrition Facts'
                : 'Retake Nutrition Facts'),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _description,
          enabled: !_busy,
          onChanged: (_) {
            if (_matches.isNotEmpty) setState(() => _matches = []);
          },
          decoration:
              const InputDecoration(labelText: 'Product name and brand'),
          textCapitalization: TextCapitalization.words,
          maxLength: 140,
        ),
        if (_label != null)
          FilledButton(
            onPressed: _busy ? null : _reviewLabel,
            child: const Text('Review label nutrition'),
          ),
        TextButton(
          onPressed: _busy ? null : _searchOnline,
          child: const Text('Find product in Open Food Facts'),
        ),
        for (final food in _matches)
          Card(
            color: Colors.white,
            child: ListTile(
              title: Text(food.name),
              subtitle: Text([
                if (food.brand != null) food.brand!,
                '${food.calories!.round()} kcal · ${food.servingSize} ${food.servingUnit}',
              ].join(' · ')),
              onTap: _busy ? null : () => _selectMatch(food, barcode: false),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
        if (_message != null) _status(),
      ],
    );
  }

  void _openPackageCamera({required bool front}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _shootFront = front;
      _packageCamera = true;
      _message = null;
    });
  }

  Widget _packagePreview() {
    final front = _shootFront;
    return FoodPhotoCamera(
      toolbar: widget.modeControl ??
          Chip(
            avatar: const Icon(Icons.document_scanner_outlined,
                color: AppColors.pine),
            label: Text(front ? 'Package front' : 'Nutrition label'),
            backgroundColor: AppColors.ivory,
          ),
      prompt:
          front ? 'Capture the package front' : 'Capture the Nutrition Facts',
      busy: _busy,
      onPhoto: (photo) => _takePhoto(front: front, image: photo),
      onGallery: () => _takePhoto(front: front),
      alternative: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, shadows: [
                    Shadow(color: Colors.black, blurRadius: 5),
                  ])),
            ),
          TextButton(
            style: TextButton.styleFrom(
                backgroundColor: AppColors.ivory,
                foregroundColor: AppColors.pine),
            onPressed: _busy
                ? null
                : () {
                    setState(() => _packageCamera = false);
                    if (_description.text.trim().length >= 2 &&
                        _label == null) {
                      _searchOnline();
                    }
                  },
            child: Text(front ? 'Look up by name' : 'No nutrition label'),
          ),
        ],
      ),
    );
  }

  Widget _describeToggle() => SegmentedButton<bool>(
        segments: const [
          ButtonSegment(value: false, label: Text('Snap')),
          ButtonSegment(value: true, label: Text('Describe')),
        ],
        selected: {_describe},
        showSelectedIcon: false,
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
        onSelectionChanged: _busy
            ? null
            : (value) {
                FocusScope.of(context).unfocus();
                setState(() => _describe = value.single);
              },
      );

  Widget _mealPreview() => FoodPhotoCamera(
        toolbar: _describeToggle(),
        prompt: 'Capture the meal',
        busy: _busy,
        onPhoto: (photo) => _takePhoto(image: photo),
        onGallery: _takePhoto,
        alternative: _message == null
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                    color: AppColors.pine,
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(_message!,
                      style: const TextStyle(color: Colors.white)),
                ),
              ),
      );

  Widget _mealContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Align(alignment: Alignment.centerLeft, child: _describeToggle()),
              const SizedBox(height: 16),
              if (_busy) const LinearProgressIndicator(),
              Text('Meal photo', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              const Text(
                  'Use a photo estimate when a label or database match is unavailable.'),
              const SizedBox(height: 12),
              Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _describe = false),
                      icon: Icon(_meal == null
                          ? Icons.camera_alt_outlined
                          : Icons.check_circle_outline),
                      label:
                          Text(_meal == null ? 'Take photo' : 'Retake photo'),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Choose from photo library',
                    onPressed: _busy ? null : _takePhoto,
                    icon: const Icon(Icons.photo_library_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _description,
                enabled: !_busy,
                onChanged: (_) {
                  if (_estimatedMeal != null ||
                      _photoMatches.isNotEmpty ||
                      _message != null) {
                    setState(() {
                      _estimatedMeal = null;
                      _photoMatches = [];
                      _message = null;
                    });
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Meal, restaurant or portion',
                  hintText: 'Optional details',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
                maxLines: 3,
                maxLength: 200,
              ),
              if (_meal?.foodText case final printed?)
                if (printed.searchName case final name?)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('Read from photo: ${[
                      name,
                      ...printed.modifiers
                    ].join(' \u00b7 ')}'),
                  ),
              if (_message != null) _status(),
              if (_estimatedMeal case final estimate?) _estimateCard(estimate),
              for (final food in _photoMatches)
                Card(
                  color: Colors.white,
                  child: ListTile(
                    title: Text(food.name),
                    subtitle: Text([
                      if (food.brand != null) food.brand!,
                      '${food.calories!.round()} kcal',
                      FoodLogSelection(food).portion,
                    ].join(' - ')),
                    trailing: const Icon(Icons.chevron_right),
                    enabled: !_busy,
                    onTap: () => _select(FoodLogSelection(food,
                        reviewNote:
                            'Check that this match and portion fit your meal.')),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy || _meal == null ? null : _estimate,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(_busy
                ? 'Analyzing'
                : _estimatedMeal != null || _photoMatches.isNotEmpty
                    ? 'Analyze again'
                    : 'Analyze photo'),
          ),
        ),
      ],
    );
  }

  Widget _estimateCard(FoodLogSelection selection) {
    final values = selection.nutrition!;
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(selection.food.name,
                style: Theme.of(context).textTheme.titleMedium),
            Text(selection.portion),
            Text('${values.calories.round()} kcal  '
                '${values.protein.toStringAsFixed(1)}P  ${values.fat.toStringAsFixed(1)}F  ${values.carbs.toStringAsFixed(1)}C'),
            const SizedBox(height: 8),
            Text(selection.reviewNote ?? 'Photo estimate'),
            Wrap(
              spacing: 8,
              children: [
                if (widget.onSaveEstimate != null)
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() => widget.onSaveEstimate!(selection),
                            'Could not save the estimate.'),
                    child: const Text('Log estimate'),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => _select(selection),
                  child: const Text('Adjust details'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _status() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(liveRegion: true, child: Text(_message!)),
      );

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }
}
