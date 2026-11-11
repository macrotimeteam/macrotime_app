import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/purchase_transfer_service.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

/// Fast, check-off-driven Grocery Mode. Tap a row to put it in the cart with
/// the planned amount; adjust the actual amount from its menu; put everything
/// away into the Kitchen when done.
class GroceryModeView extends StatefulWidget {
  const GroceryModeView({
    super.key,
    required this.grocery,
    required this.kitchen,
  });

  final GroceryRepository grocery;
  final KitchenRepository kitchen;

  @override
  State<GroceryModeView> createState() => _GroceryModeViewState();
}

class _GroceryModeViewState extends State<GroceryModeView> {
  late final StreamSubscription<GroceryListSnapshot> _subscription;
  GroceryListSnapshot? _snapshot;
  bool _loading = true;
  bool _failed = false;
  bool _transferring = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.grocery.snapshots.listen((snapshot) {
      if (!mounted) return;
      final wasComplete = _snapshot?.isComplete ?? false;
      setState(() => _snapshot = snapshot);
      if (snapshot.isComplete && !wasComplete) HapticFeedback.heavyImpact();
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final snapshot = await widget.grocery.readSnapshot();
      if (mounted) setState(() => _snapshot = snapshot);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggle(GroceryItem item) async {
    HapticFeedback.selectionClick();
    try {
      if (item.isPurchased) {
        await widget.grocery.unmarkPurchased(item.id);
      } else {
        await widget.grocery.markPurchased(item.id, item.quantity, item.unit);
      }
    } catch (_) {
      _showError('Could not update ${item.name}. Try again.');
    }
  }

  Future<void> _adjustPurchased(GroceryItem item) async {
    final result = await showDialog<(double, KitchenUnit)>(
      context: context,
      builder: (_) => QuantityDialog(
        title: 'Amount bought',
        message:
            'Planned ${item.quantityLabel}. Enter what you actually bought.',
        initialQuantity: item.purchasedQuantity ?? item.quantity,
        initialUnit: item.purchasedUnit ?? item.unit,
        confirmLabel: 'In cart',
      ),
    );
    if (result == null) return;
    HapticFeedback.selectionClick();
    try {
      await widget.grocery.markPurchased(item.id, result.$1, result.$2);
    } catch (_) {
      _showError('Could not update ${item.name}. Try again.');
    }
  }

  Future<void> _edit([GroceryItem? item]) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            GroceryItemEditor(repository: widget.grocery, item: item),
      );

  Future<void> _remove(GroceryItem item) async {
    try {
      await widget.grocery.remove(item.id);
    } catch (_) {
      _showError('Could not remove ${item.name}. Try again.');
    }
  }

  Future<void> _putAway() async {
    setState(() => _transferring = true);
    try {
      final result = await PurchaseTransferService(
        kitchen: widget.kitchen,
        grocery: widget.grocery,
      ).transferPurchased();
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Put away ${result.total} ${result.total == 1 ? 'item' : 'items'} in your Kitchen.'),
        ));
      }
    } catch (_) {
      _showError(
          'Could not finish putting items away. Nothing was added twice; try again.');
    } finally {
      if (mounted) setState(() => _transferring = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_failed) {
      return Column(children: [
        const Text(
            'Could not load your grocery list. Saved data has not been replaced.'),
        TextButton(onPressed: _load, child: const Text('Retry')),
      ]);
    }
    final snapshot = _snapshot ?? GroceryListSnapshot([]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProgressHeader(snapshot: snapshot),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add to list'),
            ),
          ),
          if (snapshot.purchasedCount > 0) ...[
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _transferring ? null : _putAway,
                icon: const Icon(Icons.kitchen),
                label: Text(_transferring
                    ? 'Putting away…'
                    : 'Put away ${snapshot.purchasedCount}'),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 16),
        if (snapshot.isEmpty) ...[
          const Icon(Icons.shopping_basket_outlined,
              size: 48, color: AppColors.sage),
          const SizedBox(height: 12),
          Text('Your list is clear',
              textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text('Add what you need, or send low items from your Kitchen.',
              textAlign: TextAlign.center),
        ] else
          for (final category in GroceryCategory.values)
            if (snapshot.inCategory(category).isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Semantics(
                  header: true,
                  child: Text(category.label,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(color: AppColors.sage)),
                ),
              ),
              for (final item in _ordered(snapshot.inCategory(category)))
                _GroceryRow(
                  key: ValueKey(item.id),
                  item: item,
                  onToggle: () => _toggle(item),
                  onAdjust: () => _adjustPurchased(item),
                  onEdit: () => _edit(item),
                  onRemove: () => _remove(item),
                ),
            ],
      ],
    );
  }

  /// Items still to get first, then the cart, each alphabetical.
  List<GroceryItem> _ordered(List<GroceryItem> items) => items.toList()
    ..sort((a, b) {
      if (a.isPurchased != b.isPurchased) return a.isPurchased ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

class _ProgressHeader extends StatelessWidget {
  const _ProgressHeader({required this.snapshot});
  final GroceryListSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final complete = snapshot.isComplete;
    final message = snapshot.isEmpty
        ? 'Nothing to buy yet'
        : complete
            ? 'Cart complete! Put it all away.'
            : '${snapshot.purchasedCount} of ${snapshot.total} in cart';
    return Card(
      color: complete ? AppColors.pine : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(complete ? Icons.celebration : Icons.shopping_cart_outlined,
                  color: complete ? AppColors.gold : AppColors.pine),
              const SizedBox(width: 8),
              Expanded(
                child: Text(message,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(color: complete ? Colors.white : null)),
              ),
            ]),
            const SizedBox(height: 12),
            Semantics(
              label: 'Grocery progress',
              value: '${(snapshot.progress * 100).round()} percent',
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: snapshot.progress),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
                builder: (context, value, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: value,
                    minHeight: 10,
                    color: AppColors.gold,
                    backgroundColor: complete
                        ? Colors.white24
                        : AppColors.pine.withValues(alpha: 0.12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroceryRow extends StatelessWidget {
  const _GroceryRow({
    super.key,
    required this.item,
    required this.onToggle,
    required this.onAdjust,
    required this.onEdit,
    required this.onRemove,
  });

  final GroceryItem item;
  final VoidCallback onToggle, onAdjust, onEdit, onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bought = item.purchasedLabel;
    final detail = bought == null
        ? item.quantityLabel
        : bought == item.quantityLabel
            ? 'In cart · $bought'
            : 'In cart · bought $bought (planned ${item.quantityLabel})';
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: item.isPurchased ? 0.7 : 1,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onToggle,
          onLongPress: onAdjust,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(children: [
              Semantics(
                checked: item.isPurchased,
                label: item.isPurchased
                    ? '${item.name} in cart'
                    : 'Put ${item.name} in cart',
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  transitionBuilder: (child, animation) =>
                      ScaleTransition(scale: animation, child: child),
                  child: Icon(
                    item.isPurchased
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    key: ValueKey(item.isPurchased),
                    color: item.isPurchased ? AppColors.pine : AppColors.sage,
                    size: 28,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name,
                        style: theme.textTheme.titleMedium?.copyWith(
                            decoration: item.isPurchased
                                ? TextDecoration.lineThrough
                                : null)),
                    const SizedBox(height: 2),
                    Text(detail),
                    if (item.note != null && item.note!.isNotEmpty)
                      Text(item.note!,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: AppColors.coral)),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Grocery actions for ${item.name}',
                onSelected: (action) => switch (action) {
                  'bought' => onAdjust(),
                  'edit' => onEdit(),
                  _ => onRemove(),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'bought', child: Text('Amount bought')),
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Add/edit a planned grocery row.
class GroceryItemEditor extends StatefulWidget {
  const GroceryItemEditor({
    super.key,
    required this.repository,
    this.item,
    this.initialName,
    this.initialUnit,
    this.initialCategory,
    this.foodRecordId,
  });

  final GroceryRepository repository;
  final GroceryItem? item;
  final String? initialName;
  final KitchenUnit? initialUnit;
  final GroceryCategory? initialCategory;
  final String? foodRecordId;

  @override
  State<GroceryItemEditor> createState() => _GroceryItemEditorState();
}

class _GroceryItemEditorState extends State<GroceryItemEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _quantity;
  late KitchenUnit _unit;
  late GroceryCategory _category;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _name = TextEditingController(text: item?.name ?? widget.initialName ?? '');
    _quantity = TextEditingController(
        text: item == null
            ? '1'
            : formatQuantity(item.quantity, item.unit).split(' ').first);
    _unit = item?.unit ?? widget.initialUnit ?? KitchenUnit.count;
    _category =
        item?.category ?? widget.initialCategory ?? GroceryCategory.other;
  }

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final quantity = double.parse(_quantity.text.trim());
      final item = widget.item;
      if (item == null) {
        await widget.repository.add(
          name: _name.text,
          quantity: quantity,
          unit: _unit,
          category: _category,
          foodRecordId: widget.foodRecordId,
        );
      } else {
        await widget.repository.update(item.copyWith(
            name: _name.text,
            quantity: quantity,
            unit: _unit,
            category: _category));
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not save. Try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: Text(widget.item == null ? 'Add to list' : 'Edit list item'),
          content: SingleChildScrollView(
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _name,
                    enabled: !_saving,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(labelText: 'Item name'),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Enter an item name'
                        : null,
                  ),
                  const SizedBox(height: 12),
                  _QuantityAndUnit(
                    controller: _quantity,
                    unit: _unit,
                    enabled: !_saving,
                    onUnitChanged: (unit) => setState(() => _unit = unit),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<GroceryCategory>(
                    initialValue: _category,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      for (final category in GroceryCategory.values)
                        DropdownMenuItem(
                            value: category, child: Text(category.label))
                    ],
                    onChanged: _saving
                        ? null
                        : (category) => setState(() => _category = category!),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving…' : 'Save')),
          ],
        ),
      );
}

/// Asks for an amount and unit; returns `(quantity, unit)` or null.
///
/// When [allowedUnits] is given (e.g. units convertible to an inventory
/// item's unit), only those are offered.
class QuantityDialog extends StatefulWidget {
  const QuantityDialog({
    super.key,
    required this.title,
    required this.initialQuantity,
    required this.initialUnit,
    this.message,
    this.allowedUnits,
    this.maxQuantity,
    this.confirmLabel = 'Save',
  });

  final String title;
  final String? message;
  final double initialQuantity;
  final KitchenUnit initialUnit;
  final List<KitchenUnit>? allowedUnits;

  /// Upper bound expressed in [initialUnit].
  final double? maxQuantity;
  final String confirmLabel;

  @override
  State<QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<QuantityDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _quantity = TextEditingController(
      text: formatQuantity(widget.initialQuantity, widget.initialUnit)
          .split(' ')
          .first);
  late KitchenUnit _unit = widget.initialUnit;

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.message != null) ...[
                  Text(widget.message!),
                  const SizedBox(height: 12),
                ],
                _QuantityAndUnit(
                  controller: _quantity,
                  unit: _unit,
                  units: widget.allowedUnits,
                  onUnitChanged: (unit) => setState(() => _unit = unit),
                  extraValidator: (quantity) {
                    final max = widget.maxQuantity;
                    if (max == null) return null;
                    final inBase = _unit.convert(quantity, widget.initialUnit);
                    if (inBase != null && inBase > max + 0.0005) {
                      return 'You only have ${formatQuantity(max, widget.initialUnit)}';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              Navigator.pop(
                  context, (double.parse(_quantity.text.trim()), _unit));
            },
            child: Text(widget.confirmLabel),
          ),
        ],
      );
}

class _QuantityAndUnit extends StatelessWidget {
  const _QuantityAndUnit({
    required this.controller,
    required this.unit,
    required this.onUnitChanged,
    this.units,
    this.enabled = true,
    this.extraValidator,
  });

  final TextEditingController controller;
  final KitchenUnit unit;
  final ValueChanged<KitchenUnit> onUnitChanged;
  final List<KitchenUnit>? units;
  final bool enabled;
  final String? Function(double quantity)? extraValidator;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: controller,
            enabled: enabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Quantity'),
            validator: (value) {
              final quantity = double.tryParse(value?.trim() ?? '');
              if (quantity == null || !quantity.isFinite || quantity <= 0) {
                return 'Enter a quantity greater than zero';
              }
              if (unit == KitchenUnit.count &&
                  quantity != quantity.roundToDouble()) {
                return 'Use a whole number for count';
              }
              return extraValidator?.call(quantity);
            },
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<KitchenUnit>(
            initialValue: unit,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Unit'),
            items: [
              for (final option in units ?? KitchenUnit.values)
                DropdownMenuItem(value: option, child: Text(option.label))
            ],
            onChanged: enabled ? (value) => onUnitChanged(value!) : null,
          ),
        ],
      );
}
