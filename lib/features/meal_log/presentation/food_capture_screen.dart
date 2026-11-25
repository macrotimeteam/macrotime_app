import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

class FoodCaptureScreen extends StatefulWidget {
  const FoodCaptureScreen({
    super.key,
    this.barcode,
    this.package = false,
    this.embeddedOnSelected,
  });

  final String? barcode;
  final bool package;
  final Future<void> Function(FoodLogSelection)? embeddedOnSelected;

  @override
  State<FoodCaptureScreen> createState() => _FoodCaptureScreenState();
}

class _FoodCaptureScreenState extends State<FoodCaptureScreen> {
  final _database = OpenFoodFactsService();
  final _converter = OpenFoodFactsConverter();
  final _photos = FoodPhotoService();
  final _description = TextEditingController();
  PhotoEvidence? _front;
  PhotoEvidence? _label;
  PhotoEvidence? _meal;
  FoodRecord? _barcodeMatch;
  List<FoodRecord> _matches = [];
  bool _busy = false;
  bool _describe = true;
  String? _message;

  bool get _isPackage => widget.package || widget.barcode != null;
  bool get _canReadPhotos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    if (widget.barcode != null) _lookupBarcode();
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

  Future<void> _lookupBarcode() => _run(() async {
        final raw = await _database.getProduct(widget.barcode!);
        if (!mounted) return;
        final food = raw == null ? null : _converter.convertProduct(raw);
        _barcodeMatch = food;
        if (food == null) {
          _message = _canReadPhotos
              ? 'No product matched this barcode. Take a photo of the front to continue.'
              : 'No product matched this barcode. Search by name and brand.';
        } else {
          _description.text = food.name;
        }
      }, 'Barcode lookup is unavailable. You can still read the package photos.');

  Future<void> _takePhoto({
    bool front = false,
    ImageSource source = ImageSource.camera,
  }) =>
      _run(() async {
        final evidence =
            await _photos.capture(classify: !_isPackage, source: source);
        if (!mounted || evidence == null) return;
        if (!_isPackage) {
          _meal = evidence;
          if (evidence.description.isEmpty) {
            _message =
                'The photo could not be identified. Add a short description or retake it.';
          }
        } else if (front) {
          _front = evidence;
          _matches = [];
          if (evidence.productQuery.isNotEmpty && _barcodeMatch == null) {
            _description.text = evidence.productQuery;
          } else if (evidence.productQuery.isEmpty) {
            _message =
                'No product name was readable. Retake the photo or enter the name and brand.';
          }
        } else {
          _label = evidence;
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

  Future<void> _estimate() => _run(() async {
        final result = await _photos.estimate(_meal!, _description.text.trim());
        if (!mounted) return;
        if (result == null) {
          _message =
              'Could not identify the meal reliably. Add more detail or search for its ingredients.';
        } else {
          await _select(result);
        }
      }, 'Photo estimates need Apple Intelligence on this iPhone. Search for the meal or enter verified values.');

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
    final content = _isPackage ? _packageContent(match) : _mealContent();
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
            onPressed: _busy ? null : () => _takePhoto(front: true),
            icon: Icon(_front == null
                ? Icons.camera_alt_outlined
                : Icons.check_circle_outline),
            label: Text(_front == null
                ? 'Photograph package front'
                : 'Retake package front'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _takePhoto,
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

  Widget _mealContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Photo')),
                    ButtonSegment(value: true, label: Text('Add context')),
                  ],
                  selected: {_describe},
                  showSelectedIcon: false,
                  onSelectionChanged: (value) =>
                      setState(() => _describe = value.single),
                ),
              ),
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
                      onPressed: _busy ? null : _takePhoto,
                      icon: Icon(_meal == null
                          ? Icons.camera_alt_outlined
                          : Icons.check_circle_outline),
                      label:
                          Text(_meal == null ? 'Take photo' : 'Retake photo'),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Choose from photo library',
                    onPressed: _busy
                        ? null
                        : () => _takePhoto(source: ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                  ),
                ],
              ),
              if (_describe) ...[
                const SizedBox(height: 18),
                TextField(
                  controller: _description,
                  enabled: !_busy,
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
              ],
              if (_message != null) _status(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: FilledButton.icon(
            onPressed: _busy || _meal == null ? null : _estimate,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Analyze photo'),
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
