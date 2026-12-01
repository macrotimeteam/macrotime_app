import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/widgets/swipe_to_dismiss_keyboard.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/presentation/grocery_mode_view.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/presentation/kitchen_widgets.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';
import 'package:macro_time/features/kitchen/services/kitchen_food_search.dart';
import 'package:macro_time/features/profile/data/food_repository.dart';
import 'package:macro_time/features/profile/models/food_record.dart';

enum KitchenMode { inventory, grocery }

class KitchenScreen extends StatefulWidget {
  const KitchenScreen({
    super.key,
    this.repository,
    this.groceryRepository,
    this.planGroceries,
    this.savedFoods,
    this.foodSearch,
  });
  final KitchenRepository? repository;

  /// Only read when Grocery Mode or "Add to grocery list" is used.
  final GroceryRepository? groceryRepository;
  final PlanGrocerySync? planGroceries;
  final FoodRepository? savedFoods;

  /// Food Database search used to link an item to a FoodRecord. Defaults to
  /// [searchFoodDatabase]; only called when the user opens the link picker.
  final KitchenFoodSearch? foodSearch;

  @override
  State<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends State<KitchenScreen> {
  late final KitchenRepository _repository;
  late final StreamSubscription<KitchenSnapshot> _subscription;
  final _search = TextEditingController();
  KitchenSnapshot? _snapshot;
  bool _loading = true;
  bool _failed = false;
  StorageArea? _area;
  bool _lowOnly = false;
  KitchenMode _mode = KitchenMode.inventory;

  GroceryRepository get _grocery =>
      widget.groceryRepository ?? GroceryRepository.shared;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? KitchenRepository.shared;
    _subscription = _repository.snapshots.listen((snapshot) {
      if (mounted) setState(() => _snapshot = snapshot);
    });
    _search.addListener(_searchChanged);
    _load();
  }

  void _searchChanged() => setState(() {});

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final snapshot = await _repository.readSnapshot();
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
    _search.dispose();
    super.dispose();
  }

  Future<void> _edit([KitchenItem? item]) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => KitchenItemEditor(
            repository: _repository,
            item: item,
            foodSearch: widget.foodSearch ?? searchFoodDatabase,
            initialArea: _area ?? StorageArea.pantry),
      );

  Future<void> _remove(KitchenItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove item?'),
        content: Text(
            'Remove ${item.name} from your ${item.area.label.toLowerCase()}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _repository.remove(item.id);
      HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove item. Try again.')),
        );
      }
    }
  }

  Future<void> _useSome(KitchenItem item) async {
    final result = await showDialog<(double, KitchenUnit)>(
      context: context,
      builder: (_) => QuantityDialog(
        title: 'Use ${item.name}',
        message: 'You have ${item.quantityLabel}.',
        initialQuantity: item.unit == KitchenUnit.count ? 1 : item.quantity,
        initialUnit: item.unit,
        allowedUnits: [
          for (final unit in KitchenUnit.values)
            if (unit.canConvertTo(item.unit)) unit
        ],
        maxQuantity: item.quantity,
        confirmLabel: 'Use',
      ),
    );
    if (result == null || !mounted) return;
    try {
      await _repository.consume(item.id, result.$1, result.$2);
      HapticFeedback.lightImpact();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update ${item.name}. Try again.')),
        );
      }
    }
  }

  Future<void> _addToGrocery(KitchenItem item) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GroceryItemEditor(
          repository: _grocery,
          initialName: item.name,
          initialUnit: item.unit,
          initialCategory: switch (item.area) {
            StorageArea.freezer => GroceryCategory.frozen,
            StorageArea.pantry => GroceryCategory.pantry,
            _ => GroceryCategory.other,
          },
          foodRecordId: item.foodRecordId,
          brand: item.brand,
        ),
      );

  void _selectArea(StorageArea? area) {
    HapticFeedback.selectionClick();
    setState(() => _area = area);
  }

  void _toggleLowOnly() {
    HapticFeedback.selectionClick();
    setState(() => _lowOnly = !_lowOnly);
  }

  List<Widget> _header() => [
        // Same eyebrow + headline pattern as the Dashboard.
        const Text('Kitchen',
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.sage)),
        const SizedBox(height: 6),
        Semantics(
          header: true,
          child: const Text('Know what you have.', style: KitchenStyle.title),
        ),
        const SizedBox(height: 6),
        const Text('Make room for what’s next.',
            style: TextStyle(color: AppColors.sage)),
        const SizedBox(height: 14),
        SegmentedButton<KitchenMode>(
          segments: const [
            ButtonSegment(
                value: KitchenMode.inventory,
                icon: Icon(Icons.kitchen_outlined),
                label: Text('Inventory')),
            ButtonSegment(
                value: KitchenMode.grocery,
                icon: Icon(Icons.shopping_cart_outlined),
                label: Text('Grocery')),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            backgroundColor: Colors.white,
            selectedBackgroundColor: AppColors.pine,
            selectedForegroundColor: Colors.white,
            foregroundColor: AppColors.pine,
            side: BorderSide(color: AppColors.pine.withValues(alpha: .12)),
          ),
          onSelectionChanged: (selection) {
            HapticFeedback.selectionClick();
            FocusScope.of(context).unfocus();
            setState(() => _mode = selection.single);
          },
        ),
        const SizedBox(height: 16),
      ];

  @override
  Widget build(BuildContext context) {
    if (_mode == KitchenMode.grocery) {
      return SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            ..._header(),
            GroceryModeView(
              grocery: _grocery,
              kitchen: _repository,
              planGroceries: widget.planGroceries,
              savedFoods: widget.savedFoods,
            ),
          ],
        ),
      );
    }
    final all = _snapshot?.items ?? const <KitchenItem>[];
    final query = _search.text.trim().toLowerCase();
    final lowCount = all.where((item) => item.isLowStock).length;
    final showLowOnly = _lowOnly && lowCount > 0;
    final items = all
        .where((item) =>
            (_area == null || item.area == _area) &&
            (!showLowOnly || item.isLowStock) &&
            (item.name.toLowerCase().contains(query) ||
                (item.brand?.toLowerCase().contains(query) ?? false)))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final filtering = query.isNotEmpty || _area != null || showLowOnly;

    return SafeArea(
      child: SwipeDownToDismissKeyboard(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
          children: [
            ..._header(),
            if (!_loading && !_failed && all.isNotEmpty) ...[
              _InventoryHero(
                items: all,
                lowSelected: showLowOnly,
                onToggleLow: _toggleLowOnly,
              ),
              const SizedBox(height: 14),
            ],
            FilledButton.icon(
              onPressed: _loading || _failed ? null : () => _edit(),
              icon: const Icon(Icons.add),
              label: const Text('Add food'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.pine,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: 'Search inventory',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: _search.clear,
                      ),
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: KitchenStyle.outline),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide:
                      BorderSide(color: AppColors.pine.withValues(alpha: .12)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide:
                      const BorderSide(color: AppColors.pine, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 6, children: [
              ChoiceChip(
                  label: const Text('All'),
                  selected: _area == null,
                  onSelected: (_) => _selectArea(null)),
              for (final area in StorageArea.values)
                ChoiceChip(
                    avatar: Icon(KitchenStyle.areaIcon(area), size: 16),
                    label: Text(area.label),
                    selected: _area == area,
                    onSelected: (_) => _selectArea(area)),
              if (lowCount > 0)
                FilterChip(
                  avatar: const Icon(Icons.trending_down_rounded, size: 16),
                  label: const Text('Low stock'),
                  selected: showLowOnly,
                  onSelected: (_) => _toggleLowOnly(),
                ),
            ]),
            const SizedBox(height: 14),
            if (_loading)
              const KitchenLoadingCard(label: 'Opening your Kitchen…')
            else if (_failed)
              KitchenStateCard(
                icon: Icons.cloud_off_outlined,
                title: 'Kitchen unavailable',
                message:
                    'Could not load your inventory. Saved data has not been replaced.',
                action: 'Retry',
                onAction: _load,
              )
            else if (items.isEmpty)
              KitchenStateCard(
                icon: filtering
                    ? Icons.search_off_rounded
                    : Icons.kitchen_outlined,
                title:
                    filtering ? 'No matching foods' : 'Your kitchen is ready',
                message: filtering
                    ? 'Try another name or storage area.'
                    : 'Add your first food with the quantity you know.',
              )
            else ...[
              Text('${items.length} ${items.length == 1 ? 'item' : 'items'}',
                  style: const TextStyle(
                      color: AppColors.sage,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              for (final item in items) ...[
                _KitchenItemCard(
                  key: ValueKey(item.id),
                  item: item,
                  onTap: () => _edit(item),
                  onAction: (action) => switch (action) {
                    _ItemAction.use => _useSome(item),
                    _ItemAction.edit => _edit(item),
                    _ItemAction.grocery => _addToGrocery(item),
                    _ItemAction.remove => _remove(item),
                  },
                ),
                const SizedBox(height: 10),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Dark summary card at the top of the inventory, like the Dashboard's
/// energy card.
class _InventoryHero extends StatelessWidget {
  const _InventoryHero({
    required this.items,
    required this.lowSelected,
    required this.onToggleLow,
  });

  final List<KitchenItem> items;
  final bool lowSelected;
  final VoidCallback onToggleLow;

  @override
  Widget build(BuildContext context) {
    final low = items.where((item) => item.isLowStock).length;
    final areas =
        StorageArea.values.where((area) => items.any((i) => i.area == area));
    return KitchenCard(
      dark: true,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ON HAND',
              style: KitchenStyle.eyebrow.copyWith(color: Colors.white70)),
          const SizedBox(height: 6),
          Semantics(
            label: '${items.length} foods in your Kitchen',
            excludeSemantics: true,
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              children: [
                Text('${items.length}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 36,
                        height: 1.05,
                        fontWeight: FontWeight.w700)),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                      '${items.length == 1 ? 'food' : 'foods'} on hand · '
                      '${areas.length} ${areas.length == 1 ? 'area' : 'areas'}',
                      style: const TextStyle(color: Colors.white70)),
                ),
              ],
            ),
          ),
          if (low > 0) ...[
            const SizedBox(height: 12),
            Semantics(
              button: true,
              selected: lowSelected,
              child: InkWell(
                onTap: onToggleLow,
                borderRadius: BorderRadius.circular(14),
                child: Ink(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.gold
                        .withValues(alpha: lowSelected ? .32 : .18),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    const Icon(Icons.trending_down_rounded,
                        color: AppColors.gold, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          lowSelected
                              ? 'Showing $low low on stock · tap to show all'
                              : '$low low on stock · tap to review',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600)),
                    ),
                  ]),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _ItemAction { use, edit, grocery, remove }

class _KitchenItemCard extends StatelessWidget {
  const _KitchenItemCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.onAction,
  });

  final KitchenItem item;
  final VoidCallback onTap;
  final ValueChanged<_ItemAction> onAction;

  @override
  Widget build(BuildContext context) {
    final color = KitchenStyle.areaColor(item.area);
    return KitchenCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 2, 12),
      child: Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(KitchenStyle.areaIcon(item.area), color: color),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text('${item.quantityLabel} · ${item.area.label}',
                  style: const TextStyle(color: AppColors.sage, fontSize: 13)),
              if (item.isLowStock || item.isLinked) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  if (item.isLowStock)
                    const KitchenBadge(
                        label: 'Running low',
                        color: AppColors.coral,
                        icon: Icons.trending_down_rounded),
                  if (item.isLinked)
                    KitchenBadge(
                        label: item.brand ?? 'Food database',
                        color: AppColors.pine,
                        icon: Icons.verified_outlined),
                ]),
              ],
            ],
          ),
        ),
        PopupMenuButton<_ItemAction>(
          tooltip: 'Actions for ${item.name}',
          onSelected: onAction,
          itemBuilder: (_) => const [
            PopupMenuItem(value: _ItemAction.use, child: Text('Use some')),
            PopupMenuItem(value: _ItemAction.edit, child: Text('Edit / move')),
            PopupMenuItem(
                value: _ItemAction.grocery, child: Text('Add to grocery list')),
            PopupMenuItem(value: _ItemAction.remove, child: Text('Remove')),
          ],
        ),
      ]),
    );
  }
}

/// The Food Database record an item is linked to, kept as identity hints.
typedef _FoodLink = ({
  String id,
  String name,
  String? brand,
  String type,
  String? preparationState,
});

class KitchenItemEditor extends StatefulWidget {
  const KitchenItemEditor({
    super.key,
    required this.repository,
    required this.initialArea,
    this.item,
    this.foodSearch,
  });
  final KitchenRepository repository;
  final KitchenItem? item;
  final StorageArea initialArea;

  /// When null the "Match to food database" option is hidden.
  final KitchenFoodSearch? foodSearch;

  @override
  State<KitchenItemEditor> createState() => _KitchenItemEditorState();
}

class _KitchenItemEditorState extends State<KitchenItemEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _quantity;
  late KitchenUnit _unit;
  late StorageArea _area;
  _FoodLink? _link;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _name = TextEditingController(text: item?.name ?? '');
    _quantity = TextEditingController(
        text: item == null
            ? '1'
            : formatQuantity(item.quantity, item.unit).split(' ').first);
    _unit = item?.unit ?? KitchenUnit.count;
    _area = item?.area ?? widget.initialArea;
    final id = item?.foodRecordId;
    if (item != null && id != null) {
      _link = (
        id: id,
        name: item.name,
        brand: item.brand,
        type: item.foodType ?? KitchenFoodType.generic,
        preparationState: item.preparationState,
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _chooseLink() async {
    final search = widget.foodSearch;
    if (search == null) return;
    final record = await showDialog<FoodRecord>(
      context: context,
      builder: (_) =>
          FoodLinkDialog(search: search, initialQuery: _name.text.trim()),
    );
    if (record == null || !mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _link = (
        id: record.id,
        name: record.name,
        brand: record.brand,
        type: record.type,
        preparationState: record.preparationState,
      );
      if (_name.text.trim().isEmpty) _name.text = record.name;
    });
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
      final link = _link;
      if (item == null) {
        await widget.repository.add(
            name: _name.text,
            quantity: quantity,
            unit: _unit,
            area: _area,
            foodRecordId: link?.id,
            brand: link?.brand,
            foodType: link?.type,
            preparationState: link?.preparationState);
      } else {
        await widget.repository.update(KitchenItem(
            id: item.id,
            name: _name.text,
            quantity: quantity,
            unit: _unit,
            area: _area,
            foodRecordId: link?.id,
            brand: link?.brand,
            foodType: link?.type,
            preparationState: link?.preparationState));
      }
      HapticFeedback.lightImpact();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(
            () => _error = 'Could not save. Check your storage and try again.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _linkSection() {
    final link = _link;
    if (link == null) {
      if (widget.foodSearch == null) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onPressed: _saving ? null : _chooseLink,
          icon: const Icon(Icons.link_rounded),
          label: const Text('Match to food database'),
        ),
      );
    }
    final detail = [
      if (link.brand != null) link.brand!,
      switch (link.type) {
        KitchenFoodType.packaged => 'Packaged product',
        KitchenFoodType.restaurant => 'Restaurant item',
        _ => 'Generic food',
      },
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(
        color: KitchenStyle.tint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        const Icon(Icons.verified_outlined, color: AppColors.pine, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(link.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(detail,
                  style: const TextStyle(color: AppColors.sage, fontSize: 12)),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Remove food match',
          onPressed: _saving ? null : () => setState(() => _link = null),
          icon: const Icon(Icons.close_rounded),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: Text(widget.item == null ? 'Add food' : 'Edit food'),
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
                          decoration:
                              const InputDecoration(labelText: 'Food name'),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                                  ? 'Enter a food name'
                                  : null),
                      const SizedBox(height: 8),
                      _linkSection(),
                      const SizedBox(height: 8),
                      TextFormField(
                          controller: _quantity,
                          enabled: !_saving,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          decoration:
                              const InputDecoration(labelText: 'Quantity'),
                          validator: (value) {
                            final quantity =
                                double.tryParse(value?.trim() ?? '');
                            if (quantity == null ||
                                !quantity.isFinite ||
                                quantity <= 0) {
                              return 'Enter a quantity greater than zero';
                            }
                            if (_unit == KitchenUnit.count &&
                                quantity != quantity.roundToDouble()) {
                              return 'Use a whole number for count';
                            }
                            return null;
                          }),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<KitchenUnit>(
                          initialValue: _unit,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Unit'),
                          items: [
                            for (final unit in KitchenUnit.values)
                              DropdownMenuItem(
                                  value: unit, child: Text(unit.label))
                          ],
                          onChanged: _saving
                              ? null
                              : (unit) => setState(() => _unit = unit!)),
                      const SizedBox(height: 8),
                      const Text(
                          'Enter the amount in the selected unit. Changing units does not convert the quantity.',
                          style:
                              TextStyle(color: AppColors.sage, fontSize: 12)),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<StorageArea>(
                          initialValue: _area,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Storage area'),
                          items: [
                            for (final area in StorageArea.values)
                              DropdownMenuItem(
                                  value: area, child: Text(area.label))
                          ],
                          onChanged: _saving
                              ? null
                              : (area) => setState(() => _area = area!)),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(_error!,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ],
                    ],
                  ))),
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

/// Picks a Food Database record to link a Kitchen item to.
class FoodLinkDialog extends StatefulWidget {
  const FoodLinkDialog({
    super.key,
    required this.search,
    this.initialQuery = '',
  });

  final KitchenFoodSearch search;
  final String initialQuery;

  @override
  State<FoodLinkDialog> createState() => _FoodLinkDialogState();
}

class _FoodLinkDialogState extends State<FoodLinkDialog> {
  late final TextEditingController _query =
      TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  List<FoodRecord> _results = const [];
  bool _searching = false;
  bool _failed = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().length >= 2) {
      unawaited(Future<void>.microtask(_run));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _run);
  }

  Future<void> _run() async {
    final request = ++_request;
    final text = _query.text.trim();
    if (text.length < 2) {
      setState(() {
        _results = const [];
        _searching = false;
        _failed = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _failed = false;
    });
    try {
      final results = await widget.search(text);
      if (!mounted || request != _request) return;
      setState(() => _results = results);
    } catch (_) {
      if (mounted && request == _request) setState(() => _failed = true);
    } finally {
      if (mounted && request == _request) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Match to food database'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _query,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: _changed,
                onSubmitted: (_) => _run(),
                decoration: const InputDecoration(
                  labelText: 'Search food database',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              const SizedBox(height: 8),
              if (_searching) const LinearProgressIndicator(),
              Expanded(
                child: SwipeDownToDismissKeyboard(
                  child: _failed
                      ? Center(
                          child: TextButton(
                              onPressed: _run,
                              child:
                                  const Text('Could not search foods. Retry')))
                      : _results.isEmpty
                          ? Center(
                              child: Text(
                                _query.text.trim().length < 2
                                    ? 'Type a food or brand.'
                                    : _searching
                                        ? 'Searching…'
                                        : 'No foods found.',
                                style: const TextStyle(color: AppColors.sage),
                              ),
                            )
                          : ListView.separated(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: _results.length,
                              separatorBuilder: (context, index) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final food = _results[index];
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(food.name),
                                  subtitle: Text([
                                    if (food.brand != null) food.brand!,
                                    switch (food.type) {
                                      KitchenFoodType.packaged => 'Packaged',
                                      KitchenFoodType.restaurant =>
                                        'Restaurant',
                                      _ => 'Generic',
                                    },
                                  ].join(' · ')),
                                  onTap: () => Navigator.pop(context, food),
                                );
                              },
                            ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
        ],
      );
}
