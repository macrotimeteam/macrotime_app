import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';
import 'package:macro_time/features/grocery/services/purchase_transfer_service.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_match.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_widgets.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/kitchen_matcher.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/data/local_food_repository.dart';
import 'package:macro_time/features/profile/data/open_food_facts_converter.dart';
import 'package:macro_time/features/profile/data/open_food_facts_service.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/presentation/barcode_scanner_screen.dart';

/// Fast, check-off-driven Grocery Mode. Tap a row to put it in the cart with
/// the planned amount; long-press (or use its menu) to record the actual
/// amount; put everything away into the Kitchen when done.
class GroceryModeView extends StatefulWidget {
  const GroceryModeView({
    super.key,
    required this.grocery,
    required this.kitchen,
    this.planGroceries,
    this.savedFoods,
    this.findBarcode,
  });

  final GroceryRepository grocery;
  final KitchenRepository kitchen;
  final PlanGrocerySync? planGroceries;
  final FoodRepository? savedFoods;
  final Future<FoodRecord?> Function(String barcode)? findBarcode;

  @override
  State<GroceryModeView> createState() => _GroceryModeViewState();
}

class _GroceryModeViewState extends State<GroceryModeView> {
  late final StreamSubscription<GroceryListSnapshot> _subscription;
  late final StreamSubscription<KitchenSnapshot> _kitchenSubscription;
  GroceryListSnapshot? _snapshot;
  List<KitchenItem> _inventory = const [];
  bool _loading = true;
  bool _failed = false;
  bool _transferring = false;
  bool _scanning = false;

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
      if (mounted) setState(() => _inventory = kitchen.items);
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
    try {
      final kitchen = await widget.kitchen.readSnapshot();
      if (mounted) setState(() => _inventory = kitchen.items);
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

  void _showMessage(String message) {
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
      final plan = widget.planGroceries;
      if (item.source == GrocerySource.deficit && plan != null) {
        await _refreshPlanGroceries(plan);
      }
    } catch (_) {
      _showMessage('Could not update ${item.name}. Try again.');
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
      final plan = widget.planGroceries;
      if (item.source == GrocerySource.deficit && plan != null) {
        await _refreshPlanGroceries(plan);
      }
    } catch (_) {
      _showMessage('Could not update ${item.name}. Try again.');
    }
  }

  Future<FoodRecord?> _lookupBarcode(String code) async {
    if (widget.findBarcode case final find?) return find(code);
    try {
      final saved = await (widget.savedFoods ?? LocalFoodRepository())
          .getFoodByBarcode(code);
      if (saved != null) return saved;
    } catch (_) {
      // The barcode catalog can still identify it when saved foods are offline.
    }
    final raw = await OpenFoodFactsService().getProduct(code);
    return raw == null ? null : OpenFoodFactsConverter().convertProduct(raw);
  }

  Future<void> _scan() async {
    if (_scanning ||
        _transferring ||
        MealPlanningActivity.isPlanning(context, listen: false)) return;
    setState(() => _scanning = true);
    try {
      final barcode = await Navigator.of(context).push<String>(
        MaterialPageRoute(
            builder: (_) => BarcodeScannerScreen(
                  useCamera: kIsWeb ||
                      const {
                        TargetPlatform.iOS,
                        TargetPlatform.android,
                        TargetPlatform.macOS
                      }.contains(defaultTargetPlatform),
                )),
      );
      if (!mounted ||
          barcode == null ||
          MealPlanningActivity.isPlanning(context, listen: false)) return;
      FoodRecord? food;
      try {
        food =
            await _lookupBarcode(barcode).timeout(const Duration(seconds: 5));
      } catch (_) {
        // The list remains selectable when the product is unknown or offline.
      }
      final snapshot = await widget.grocery.readSnapshot();
      if (!mounted || MealPlanningActivity.isPlanning(context, listen: false))
        return;
      final items = snapshot.items.where((item) => !item.isPurchased).toList();
      if (items.isEmpty) {
        _showMessage('Your list has no items left to check off.');
        return;
      }
      final match = _suggestItem(items, barcode, food);
      final result = await showDialog<_ScannedQuantity>(
        context: context,
        builder: (_) => _ScanConfirmation(
          items: items,
          match: match,
          product: food,
          inventory: _inventory,
        ),
      );
      if (!mounted ||
          result == null ||
          MealPlanningActivity.isPlanning(context, listen: false)) return;
      final row = result.item;
      final planGroceries = widget.planGroceries;
      if (result.area case final area?) {
        final onHand = await widget.kitchen.recordOnHand(KitchenItem(
          id: newLocalId(),
          name: row.name,
          quantity: result.quantity,
          unit: result.unit,
          area: area,
          foodRecordId: row.foodRecordId,
          brand: row.brand,
        ));
        if (row.source != GrocerySource.deficit || planGroceries == null) {
          await widget.grocery
              .coverWithKitchenStock(row.id, onHand, result.unit);
        }
      } else {
        await widget.grocery
            .markPurchased(row.id, result.quantity, result.unit);
      }
      HapticFeedback.lightImpact();
      if (planGroceries != null &&
          !await _refreshPlanGroceries(planGroceries)) {
        return;
      }
      _showMessage(result.area == null
          ? '${row.name} checked off.'
          : 'Kitchen amount saved. Grocery list updated.');
    } catch (_) {
      _showMessage('Could not finish updating your list. Scan again to retry.');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<bool> _refreshPlanGroceries(PlanGrocerySync plan) async {
    try {
      await plan.sync();
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text(
              'Item updated. The meal plan’s Grocery list needs a refresh.'),
          action: SnackBarAction(
              label: 'Retry',
              onPressed: () async {
                if (await _refreshPlanGroceries(plan)) {
                  _showMessage('Grocery list updated.');
                }
              }),
        ));
      }
      return false;
    }
  }

  static GroceryItem? _suggestItem(
      List<GroceryItem> items, String barcode, FoodRecord? product) {
    final code = barcode.padLeft(14, '0');
    final exact = items.where((item) {
      final id = item.foodRecordId;
      return id != null &&
          (id == product?.id ||
              (id.startsWith('off_') &&
                  id.substring(4).padLeft(14, '0') == code));
    }).toList();
    if (exact.length == 1) return exact.single;
    if (product == null || exact.isNotEmpty) return null;
    final scanned = KitchenItem(
      id: product.id,
      name: product.name,
      quantity: 1,
      unit: KitchenUnit.count,
      area: StorageArea.other,
      brand: product.brand,
      preparationState: product.preparationState,
    );
    final matches = items
        .where((item) => const KitchenMatcher()
            .confidenceFor(
                IngredientRequirement(name: item.name, brand: item.brand),
                scanned)
            .isResolved)
        .toList();
    return matches.length == 1 ? matches.single : null;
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
      _showMessage('Could not remove ${item.name}. Try again.');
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
      _showMessage(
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
    final lowStock = _inventory
        .where((item) =>
            item.isLowStock &&
            !listed.contains(KitchenMatcher.identityKey(item.name)))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final suggestions = lowStock.take(5).toList();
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
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
                onPressed: _scanning ||
                        _transferring ||
                        snapshot.remainingCount == 0 ||
                        MealPlanningActivity.isPlanning(context)
                      ? null
                      : _scan,
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: Text(_scanning ? 'Checking…' : 'Scan barcode'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                side: BorderSide(color: AppColors.pine.withValues(alpha: .25)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
          ],
        ),
        if (MealPlanningActivity.isPlanning(context))
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(MealPlanningActivity.scansPaused),
          ),
        if (snapshot.purchasedCount > 0) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: _transferring || _scanning ? null : _putAway,
            icon: const Icon(Icons.kitchen),
            label: Text(_transferring
                ? 'Putting away…'
                : 'Put away ${snapshot.purchasedCount}'),
          ),
        ],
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
            category: _category,
            source: item.source == GrocerySource.deficit
                ? GrocerySource.manual
                : item.source,
            note: item.source == GrocerySource.deficit ? '' : null,
            kitchenCredit:
                !_unit.canConvertTo(item.unit) || item.name != _name.text.trim()
                    ? 0
                    : item.unit.convert(item.kitchenCredit, _unit)));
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

typedef _ScannedQuantity = ({
  GroceryItem item,
  double quantity,
  KitchenUnit unit,
  StorageArea? area,
});

class _ScanConfirmation extends StatefulWidget {
  const _ScanConfirmation({
    required this.items,
    required this.match,
    required this.product,
    required this.inventory,
  });

  final List<GroceryItem> items;
  final GroceryItem? match;
  final FoodRecord? product;
  final List<KitchenItem> inventory;

  @override
  State<_ScanConfirmation> createState() => _ScanConfirmationState();
}

class _ScanConfirmationState extends State<_ScanConfirmation> {
  final _form = GlobalKey<FormState>();
  final _quantity = TextEditingController();
  late GroceryItem? _item = widget.match;
  late KitchenUnit _unit = widget.match?.unit ?? KitchenUnit.count;
  late StorageArea _area = _storageFor(widget.match);
  bool _atHome = false;

  StorageArea _storageFor(GroceryItem? item) {
    if (item == null) return StorageArea.other;
    final match = const KitchenMatcher().match(
      IngredientRequirement(
        name: item.name,
        foodRecordId: item.foodRecordId,
        brand: item.brand,
      ),
      widget.inventory,
    );
    return match.matchedItems
            .where((stock) => stock.unit.canConvertTo(item.unit))
            .firstOrNull
            ?.area ??
        match.matchedItems.firstOrNull?.area ??
        item.category.suggestedArea;
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final item = _item;
    return AlertDialog(
      title: const Text('Check off a grocery item'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(product == null
                  ? 'Barcode not identified. Choose the item from your list.'
                  : [product.brand, product.name]
                      .whereType<String>()
                      .join(' · ')),
              const SizedBox(height: 12),
              DropdownButtonFormField<GroceryItem>(
                initialValue: item,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Grocery item'),
                items: [
                  for (final row in widget.items)
                    DropdownMenuItem(
                      value: row,
                      child: Text('${row.name} · ${row.quantityLabel}',
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (changed) {
                  if (changed == null) return;
                  setState(() {
                    _item = changed;
                    _unit = changed.unit;
                    _area = _storageFor(changed);
                    _quantity.clear();
                  });
                },
              ),
              if (item != null) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('In cart'),
                      selected: !_atHome,
                      onSelected: (_) => setState(() => _atHome = false),
                    ),
                    ChoiceChip(
                      label: const Text('Already have it'),
                      selected: _atHome,
                      onSelected: (_) => setState(() => _atHome = true),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(_atHome
                    ? 'Enter the total you have in this storage location.'
                    : 'Enter the amount you’re buying.'),
                const SizedBox(height: 12),
                _QuantityAndUnit(
                  key: ValueKey(item.id),
                  controller: _quantity,
                  unit: _unit,
                  units:
                      KitchenUnit.values.where(item.unit.canConvertTo).toList(),
                  onUnitChanged: (unit) => setState(() => _unit = unit),
                ),
                if (_atHome) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<StorageArea>(
                    key: ValueKey((item.id, 'storage')),
                    initialValue: _area,
                    decoration: const InputDecoration(labelText: 'Storage'),
                    items: [
                      for (final area in StorageArea.values)
                        DropdownMenuItem(value: area, child: Text(area.label)),
                    ],
                    onChanged: (area) => setState(() => _area = area!),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: item == null
              ? null
              : () {
                  if (!_form.currentState!.validate()) return;
                  Navigator.pop<_ScannedQuantity>(context, (
                    item: item,
                    quantity: double.parse(_quantity.text.trim()),
                    unit: _unit,
                    area: _atHome ? _area : null,
                  ));
                },
          child: Text(_atHome ? 'Save to Kitchen' : 'Check off'),
        ),
      ],
    );
  }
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
    super.key,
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
