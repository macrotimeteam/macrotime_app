import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/purchase_transfer_service.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_widgets.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';

/// Fast, check-off-driven Grocery Mode. Tap a row to put it in the cart with
/// the planned amount; long-press (or use its menu) to record the actual
/// amount; put everything away into the Kitchen when done.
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
  late final StreamSubscription<KitchenSnapshot> _kitchenSubscription;
  GroceryListSnapshot? _snapshot;
  List<KitchenItem> _lowStock = const [];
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
    _kitchenSubscription = widget.kitchen.snapshots.listen((kitchen) {
      if (mounted) setState(() => _lowStock = _low(kitchen));
    });
    _load();
  }

  static List<KitchenItem> _low(KitchenSnapshot kitchen) =>
      kitchen.items.where((item) => item.isLowStock).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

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
    try {
      final kitchen = await widget.kitchen.readSnapshot();
      if (mounted) setState(() => _lowStock = _low(kitchen));
    } catch (_) {
      // Suggestions are optional; the list works without them.
    }
  }

  @override
  void dispose() {
    _subscription.cancel();
    _kitchenSubscription.cancel();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggle(GroceryItem item) async {
    if (item.isPurchased) {
      HapticFeedback.selectionClick();
    } else {
      HapticFeedback.lightImpact();
    }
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
    HapticFeedback.lightImpact();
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

  Future<void> _restock(KitchenItem item) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GroceryItemEditor(
          repository: widget.grocery,
          initialName: item.name,
          initialUnit: item.unit,
          initialCategory: switch (item.area) {
            StorageArea.freezer => GroceryCategory.frozen,
            StorageArea.pantry => GroceryCategory.pantry,
            _ => GroceryCategory.other,
          },
          foodRecordId: item.foodRecordId,
          brand: item.brand,
          source: GrocerySource.lowStock,
        ),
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
              'Put away ${result.total} ${result.total == 1 ? 'item' : 'items'} in your Kitchen.'
              '${result.merged > 0 ? ' Added to food you already had.' : ''}'),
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
    if (_loading) {
      return const KitchenLoadingCard(label: 'Opening your list…');
    }
    if (_failed) {
      return KitchenStateCard(
        icon: Icons.cloud_off_outlined,
        title: 'List unavailable',
        message:
            'Could not load your grocery list. Saved data has not been replaced.',
        action: 'Retry',
        onAction: _load,
      );
    }
    final snapshot = _snapshot ?? GroceryListSnapshot([]);
    final listed = {
      for (final item in snapshot.items)
        if (!item.isPurchased) KitchenMatcher.identityKey(item.name),
    };
    final suggestions = _lowStock
        .where(
            (item) => !listed.contains(KitchenMatcher.identityKey(item.name)))
        .take(5)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ProgressHeader(snapshot: snapshot),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add to list'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                side: BorderSide(color: AppColors.pine.withValues(alpha: .25)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
          if (snapshot.purchasedCount > 0) ...[
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                onPressed: _transferring ? null : _putAway,
                icon: const Icon(Icons.kitchen),
                label: Text(_transferring
                    ? 'Putting away…'
                    : 'Put away ${snapshot.purchasedCount}'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.pine,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
          ],
        ]),
        const SizedBox(height: 18),
        if (snapshot.isEmpty)
          const KitchenStateCard(
            icon: Icons.shopping_basket_outlined,
            title: 'Your list is clear',
            message: 'Add what you need, or restock what is running low.',
          )
        else
          for (final category in GroceryCategory.values)
            if (snapshot.inCategory(category).isNotEmpty)
              _CategorySection(
                category: category,
                items: _ordered(snapshot.inCategory(category)),
                onToggle: _toggle,
                onAdjust: _adjustPurchased,
                onEdit: _edit,
                onRemove: _remove,
              ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 18),
          _RestockSection(items: suggestions, onAdd: _restock),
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
    final complete = snapshot.isComplete;
    final message = snapshot.isEmpty
        ? 'Nothing to buy yet'
        : complete
            ? 'Cart complete! Put it all away.'
            : '${snapshot.purchasedCount} of ${snapshot.total} in cart';
    final detail = snapshot.isEmpty
        ? 'Plan a quick trip.'
        : complete
            ? 'Everything is in the cart.'
            : '${snapshot.remainingCount} still to find';
    final ring = Semantics(
      label: 'Grocery progress',
      value: '${(snapshot.progress * 100).round()} percent',
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: snapshot.progress),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) => SizedBox(
          width: 84,
          height: 84,
          child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(
              child: CircularProgressIndicator(
                value: value,
                strokeWidth: 7,
                strokeCap: StrokeCap.round,
                color: AppColors.gold,
                backgroundColor: Colors.white.withValues(alpha: .14),
              ),
            ),
            ExcludeSemantics(
              child: complete
                  ? const Icon(Icons.celebration_rounded,
                      color: AppColors.gold, size: 30)
                  : Text('${(value * 100).round()}%',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      ),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('SHOPPING',
            style: KitchenStyle.eyebrow.copyWith(color: Colors.white70)),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Text(message,
              key: ValueKey(message),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  height: 1.2,
                  fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 6),
        Text(detail, style: const TextStyle(color: Colors.white70)),
      ],
    );
    return KitchenCard(
      dark: true,
      padding: const EdgeInsets.all(22),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 260 ||
              MediaQuery.textScalerOf(context).scale(16) > 24) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [text, const SizedBox(height: 16), ring],
            );
          }
          return Row(children: [
            Expanded(child: text),
            const SizedBox(width: 16),
            ring,
          ]);
        },
      ),
    );
  }
}

class _CategorySection extends StatelessWidget {
  const _CategorySection({
    required this.category,
    required this.items,
    required this.onToggle,
    required this.onAdjust,
    required this.onEdit,
    required this.onRemove,
  });

  final GroceryCategory category;
  final List<GroceryItem> items;
  final ValueChanged<GroceryItem> onToggle, onAdjust, onEdit, onRemove;

  @override
  Widget build(BuildContext context) {
    final done = items.where((item) => item.isPurchased).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
            child: Row(children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(category.label,
                      style: const TextStyle(
                          color: AppColors.sage,
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                ),
              ),
              KitchenBadge(
                label: '$done/${items.length}',
                color: done == items.length ? AppColors.pine : AppColors.sage,
                icon: done == items.length ? Icons.check_rounded : null,
              ),
            ]),
          ),
          for (final item in items) ...[
            _GroceryRow(
              key: ValueKey(item.id),
              item: item,
              onToggle: () => onToggle(item),
              onAdjust: () => onAdjust(item),
              onEdit: () => onEdit(item),
              onRemove: () => onRemove(item),
            ),
            const SizedBox(height: 8),
          ],
        ],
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
    final bought = item.purchasedLabel;
    final detail = bought == null
        ? item.quantityLabel
        : bought == item.quantityLabel
            ? 'In cart · $bought'
            : 'In cart · bought $bought (planned ${item.quantityLabel})';
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: item.isPurchased ? 0.65 : 1,
      child: KitchenCard(
        onTap: onToggle,
        onLongPress: onAdjust,
        padding: const EdgeInsets.fromLTRB(12, 10, 2, 10),
        child: Row(children: [
          Semantics(
            checked: item.isPurchased,
            label: item.isPurchased
                ? '${item.name} in cart'
                : 'Put ${item.name} in cart',
            child: AnimatedScale(
              scale: item.isPurchased ? 1.08 : 1,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutBack,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: Icon(
                  item.isPurchased
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  key: ValueKey(item.isPurchased),
                  color: item.isPurchased ? AppColors.pine : AppColors.sage,
                  size: 30,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        decoration: item.isPurchased
                            ? TextDecoration.lineThrough
                            : null)),
                const SizedBox(height: 2),
                Text(detail,
                    style:
                        const TextStyle(color: AppColors.sage, fontSize: 13)),
                if ((item.note != null && item.note!.isNotEmpty) ||
                    item.source != GrocerySource.manual) ...[
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if (item.source == GrocerySource.deficit)
                      const KitchenBadge(
                          label: 'For your plan',
                          color: AppColors.pine,
                          icon: Icons.auto_awesome_outlined),
                    if (item.source == GrocerySource.lowStock)
                      const KitchenBadge(
                          label: 'Restock',
                          color: AppColors.gold,
                          icon: Icons.trending_down_rounded),
                  ]),
                  if (item.note != null && item.note!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(item.note!,
                        style: const TextStyle(
                            color: AppColors.coral, fontSize: 12)),
                  ],
                ],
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
    );
  }
}

/// Low-stock Kitchen foods not yet on the list. Adding one opens the editor
/// so the user chooses how much to buy; nothing is guessed.
class _RestockSection extends StatelessWidget {
  const _RestockSection({required this.items, required this.onAdd});
  final List<KitchenItem> items;
  final ValueChanged<KitchenItem> onAdd;

  @override
  Widget build(BuildContext context) => KitchenCard(
        padding: const EdgeInsets.fromLTRB(18, 16, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: const Text('Low in your Kitchen',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 2),
            const Text('Tap + to add one to this trip.',
                style: TextStyle(color: AppColors.sage, fontSize: 13)),
            const SizedBox(height: 4),
            for (final item in items)
              Row(children: [
                Expanded(
                  child: Text('${item.name} · ${item.quantityLabel} left',
                      style: const TextStyle(fontSize: 14)),
                ),
                IconButton(
                  tooltip: 'Add ${item.name} to list',
                  onPressed: () => onAdd(item),
                  icon: const Icon(Icons.add_circle_outline_rounded,
                      color: AppColors.pine),
                ),
              ]),
          ],
        ),
      );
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
    this.brand,
    this.source = GrocerySource.manual,
  });

  final GroceryRepository repository;
  final GroceryItem? item;
  final String? initialName;
  final KitchenUnit? initialUnit;
  final GroceryCategory? initialCategory;
  final String? foodRecordId;
  final String? brand;

  /// Where a new row comes from (e.g. a low-stock restock suggestion).
  final GrocerySource source;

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
          source: widget.source,
          foodRecordId: widget.foodRecordId,
          brand: widget.brand,
        );
      } else {
        await widget.repository.update(item.copyWith(
            name: _name.text,
            quantity: quantity,
            unit: _unit,
            category: _category));
      }
      HapticFeedback.selectionClick();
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
