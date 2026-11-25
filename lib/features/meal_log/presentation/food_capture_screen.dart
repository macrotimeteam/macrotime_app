import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/services/food_photo_service.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

class FoodCaptureScreen extends StatefulWidget {
  const FoodCaptureScreen({super.key, this.barcode});

  final String? barcode;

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
  String? _message;

  bool get _isPackage => widget.barcode != null;
  bool get _canReadPhotos =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    if (_isPackage) _lookupBarcode();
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

  Future<void> _takePhoto({bool front = false}) => _run(() async {
        final evidence = await _photos.capture(classify: !_isPackage);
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
      }, 'Could not read the photo. Check camera access and try again.');

  bool _complete(FoodRecord food) =>
      food.calories != null &&
      food.protein != null &&
      food.carbs != null &&
      food.fat != null;

  void _selectMatch(FoodRecord food, {required bool barcode}) {
    final source = barcode
        ? 'Open Food Facts barcode match. Check the brand and serving against your package.'
        : 'Open Food Facts search result. Use it only if the name, brand and variant match your package.';
    Navigator.pop(
        context,
        FoodLogSelection(food,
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
    Navigator.pop(
        context,
        FoodLogSelection(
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
          Navigator.pop(context, result);
        }
      }, 'Photo estimates need Apple Intelligence on this iPhone. Search for the meal or enter verified values.');

  @override
  Widget build(BuildContext context) {
    final match = _barcodeMatch;
    return Scaffold(
      backgroundColor: AppColors.ivory,
      appBar: AppBar(
        backgroundColor: AppColors.ivory,
        title: Text(_isPackage ? 'Review package' : 'Meal photo'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_isPackage) ...[
              if (match != null)
                Card(
                  color: Colors.white,
                  child: ListTile(
                    title: Text(match.name),
                    subtitle: Text([
                      if (match.brand != null) match.brand!,
                      'Barcode match · Open Food Facts',
                    ].join('\n')),
                    trailing: _complete(match)
                        ? const Icon(Icons.chevron_right)
                        : null,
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
                    onTap:
                        _busy ? null : () => _selectMatch(food, barcode: false),
                    trailing: const Icon(Icons.chevron_right),
                  ),
                ),
            ] else ...[
              const Text(
                'Use a meal photo as a last resort. Ingredients and portions can be hard to tell from a photo.',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _takePhoto,
                icon: Icon(_meal == null
                    ? Icons.camera_alt_outlined
                    : Icons.check_circle_outline),
                label: Text(
                    _meal == null ? 'Take meal photo' : 'Retake meal photo'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _description,
                enabled: !_busy,
                decoration: const InputDecoration(
                  labelText: 'Meal, restaurant or portion (optional)',
                ),
                maxLines: 2,
                maxLength: 200,
              ),
              FilledButton(
                onPressed: _busy || _meal == null ? null : _estimate,
                child: const Text('Review photo estimate'),
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(liveRegion: true, child: Text(_message!)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }
}
