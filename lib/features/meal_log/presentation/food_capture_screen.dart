import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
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
    this.productName,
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
  final String? productName;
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
  PhotoProductIdentity? _product;
  FoodRecord? get _barcodeMatch => widget.barcodeMatch;
  FoodLogSelection? _estimatedMeal;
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
    _packageCamera = widget.productName != null ||
        (widget.package && widget.barcode == null);
    if (widget.productName case final name?) {
      _description.text = name;
      _shootFront = false;
    } else if (widget.barcode != null) {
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
    if (_busy || MealPlanningActivity.isPlanning(context, listen: false))
      return;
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
                classify: !_isPackage || front,
                source: ImageSource.gallery,
              )
            : await _photos.inspect(image, classify: !_isPackage || front);
        if (!mounted ||
            evidence == null ||
            MealPlanningActivity.isPlanning(context, listen: false)) return;
        if (!_isPackage) {
          _meal = evidence;
          _product = null;
          _matches = [];
          _describe = true;
          _estimatedMeal = null;
        } else if (front) {
          _front = evidence;
          _shootFront = false;
          _packageCamera = false;
          _product = null;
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

  Future<void> _searchOnline() => _run(
        () => _findProductCandidates(_description.text),
        'Online lookup is unavailable. Try again or photograph the label.',
      );

  Future<void> _findProductCandidates(String query) async {
    final results =
        await (widget.searchPublicFoods ?? _database.searchProducts)(query);
    if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
      return;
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
  }

  Future<void> _lookupDetectedProduct(PhotoProductIdentity product) async {
    if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
      return;
    _product = product;
    _matches = [];
    _description.text = product.query;
    if (product.barcode case final code?) {
      try {
        final raw = await _database.getProduct(code);
        final food = raw == null ? null : _converter.convertProduct(raw);
        if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
          return;
        if (food != null && _complete(food)) {
          _matches = [food];
          return;
        }
      } catch (_) {
        // A product name can still be searched when barcode lookup fails.
      }
    }
    if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
      return;
    await _findProductCandidates(product.query);
  }

  Future<void> _identifyPackage() => _run(() async {
        final product = await _photos.identifyProduct(_front!);
        if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
          return;
        if (product == null) {
          await _findProductCandidates(_description.text);
        } else {
          await _lookupDetectedProduct(product);
        }
      }, 'Could not identify this product. Try a clearer photo or search by name.');

  FoodLogSelection? get _photoLabel {
    final product = _product;
    final photo = _meal;
    if (product == null || photo == null) return null;
    return readNutritionLabel(
      lines: photo.lines,
      name: product.query,
      barcode: product.barcode,
    );
  }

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
    final description = _description.text.trim();
    FoodLogSelection? selection;
    try {
      final analysis = await _photos.analyze(meal, description);
      if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
        return;
      if (analysis.product case final product?) {
        try {
          await _lookupDetectedProduct(product);
        } catch (_) {
          _message =
              'Could not look up this product. Try again or scan its label.';
        }
        return;
      }
      selection = analysis.estimate;
    } catch (_) {
      // A database estimate is still possible if the on-device model is unavailable.
    }
    if (!mounted) return;
    selection ??= await referencePhotoEstimate(meal, description);
    if (!mounted) return;
    selection ??= await _estimateFromMatches(meal, description);
    if (!mounted ||
        selection == null ||
        MealPlanningActivity.isPlanning(context, listen: false)) return;
    _estimatedMeal = selection;
    await _saveEstimate();
  }

  Future<void> _saveEstimate() =>
      (widget.onSaveEstimate ?? _select)(_estimatedMeal!);

  Future<FoodLogSelection?> _estimateFromMatches(
    PhotoEvidence meal,
    String description,
  ) async {
    Iterable<String> words(String value) => RegExp(r'[a-z0-9]+')
        .allMatches(value.toLowerCase())
        .map((match) => match[0]!);
    final printed = meal.foodText;
    final visual = photoFoodLabel(meal.labels);
    final describedFood = PhotoFoodText([description]);
    final usePrintedName =
        printed.searchName != null && describedFood.searchName == null;
    final identity = describedFood.searchName != null
        ? describedFood
        : usePrintedName
            ? printed
            : PhotoFoodText([if (visual != null) visual]);
    final query = usePrintedName
        ? printed.searchQuery
        : description.isNotEmpty
            ? describedFood.lines.firstOrNull ?? description
            : visual;
    final queryWords = query == null
        ? const <String>{}
        : words(query).where((word) => word.length > 2).toSet();
    if (query == null || queryWords.isEmpty) {
      _message =
          'Could not identify the food. Add its name or retake the photo.';
      return null;
    }

    final wholeFruit = meal.wholeFruitHint(description);
    FoodRecord? best;
    var bestScore = 0;
    void consider(FoodRecord food) {
      if (!_complete(food) ||
          (wholeFruit != null && wholeFruitName(food.name) != wholeFruit) ||
          !identity.matchesName(food.name) ||
          identity.contradictsMilk(food.name)) {
        return;
      }
      final titleWords = words(food.name).toSet();
      final score = queryWords.intersection(titleWords).length;
      if (score <= bestScore) return;
      best = food;
      bestScore = score;
    }

    try {
      final local =
          await widget.searchSavedFoods?.call(query) ?? const <FoodRecord>[];
      if (!mounted) return null;
      local.forEach(consider);
    } catch (_) {
      if (!mounted) return null;
    }
    if (bestScore < queryWords.length) {
      try {
        final products =
            await (widget.searchPublicFoods ?? _database.searchProducts)(query);
        if (!mounted) return null;
        for (final product in products) {
          final food = _converter.convertProduct(product);
          if (food != null) consider(food);
        }
      } catch (_) {
        if (!mounted) return null;
        if (best == null) _message = 'Could not look up the food. Try again.';
      }
    }
    final match = best;
    if (match == null) {
      _message ??=
          'Could not estimate nutrition. Add a food name or try a clearer photo.';
      return null;
    }

    final printedName = printed.searchName;
    final name = usePrintedName && printedName != null
        ? printed.describeEstimate(
            printedName[0].toUpperCase() + printedName.substring(1))
        : match.name;
    return FoodLogSelection(FoodRecord(
      id: 'meal-photo-${match.id}',
      name: name,
      type: 'generic',
      servingSize: match.servingSize,
      servingUnit: match.servingUnit,
      calories: match.calories,
      protein: match.protein,
      carbs: match.carbs,
      fat: match.fat,
      source: 'meal_photo_estimate',
      verificationStatus: 'needsReview',
    ));
  }

  Future<void> _select(FoodLogSelection selection) async {
    if (MealPlanningActivity.isPlanning(context, listen: false)) return;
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
    final planning = MealPlanningActivity.isPlanning(context);
    final Widget content;
    if (planning) {
      content = const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text(MealPlanningActivity.scansPaused,
              textAlign: TextAlign.center),
        ),
      );
    } else if (_isPackage) {
      content = _canReadPhotos && _packageCamera
          ? _packagePreview()
          : _packageContent(match);
    } else {
      content = _describe ? _mealContent() : _mealPreview();
    }
    if (widget.embeddedOnSelected != null) return content;
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        backgroundColor: AppColors.ivory,
        title: Text(_isPackage ? 'Review package' : 'Food photo'),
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
        if (_front?.cloudPhoto != null)
          TextButton.icon(
            onPressed: _busy ? null : _identifyPackage,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Identify with Gemini'),
          ),
        ..._productCards(),
        if (_message != null) _status(),
      ],
    );
  }

  Iterable<Widget> _productCards() sync* {
    final barcode = _product?.barcode;
    for (final food in _matches.take(8)) {
      yield Card(
        color: Colors.white,
        child: ListTile(
          title: Text(food.name),
          subtitle: Text([
            if (food.brand != null) food.brand!,
            '${food.calories!.round()} kcal · ${food.servingSize} ${food.servingUnit}',
          ].join(' · ')),
          onTap: _busy
              ? null
              : () => _selectMatch(food,
                  barcode: barcode != null && food.barcode == barcode),
          trailing: const Icon(Icons.chevron_right),
        ),
      );
    }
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
        prompt: 'Capture food or a package',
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
              Text('Food photo', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              const Text(
                'Analyze a meal or package with Gemini. Confirm a product match before adding it.',
              ),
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
                      _product != null ||
                      _message != null) {
                    setState(() {
                      _estimatedMeal = null;
                      _product = null;
                      _matches = [];
                      _message = null;
                    });
                  }
                },
                decoration: const InputDecoration(
                  labelText: 'Food, brand, restaurant or portion',
                  hintText: 'Optional details',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
                maxLines: 3,
                maxLength: 200,
              ),
              if (_product case final product?) ...[
                Text(
                  product.query,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (_matches.isNotEmpty)
                  const Text('Confirm the brand, variant, and serving.'),
                ..._productCards(),
                if (_photoLabel case final selection?)
                  TextButton(
                    onPressed: _busy ? null : () => _select(selection),
                    child: const Text('Review nutrition from photo'),
                  ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () async {
                          final result = await Navigator.of(context)
                              .push<FoodLogSelection>(
                            MaterialPageRoute(
                              builder: (_) => FoodCaptureScreen(
                                barcode: product.barcode,
                                package: true,
                                productName: product.query,
                              ),
                            ),
                          );
                          if (mounted && result != null) await _select(result);
                        },
                  child: const Text('Scan Nutrition Facts'),
                ),
              ],
              if (_message != null) _status(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy || _meal == null
                ? null
                : _estimatedMeal == null
                    ? _estimate
                    : () => _run(_saveEstimate,
                        'Could not save the estimate. Try again.'),
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(_busy
                ? 'Analyzing'
                : _estimatedMeal != null
                    ? 'Retry save'
                    : 'Analyze photo'),
          ),
        ),
      ],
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
