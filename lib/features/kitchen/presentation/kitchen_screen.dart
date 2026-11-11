import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/grocery/models/grocery_item.dart';
import 'package:macro_time/features/grocery/presentation/grocery_mode_view.dart';
import 'package:macro_time/features/grocery/repositories/grocery_repository.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

enum KitchenMode { inventory, grocery }

class KitchenScreen extends StatefulWidget {
  const KitchenScreen({super.key, this.repository, this.groceryRepository});
  final KitchenRepository? repository;

  /// Only read when Grocery Mode or "Add to grocery list" is used.
  final GroceryRepository? groceryRepository;

  @override
  State<KitchenScreen> createState() => _KitchenScreenState();
}

class _KitchenScreenState extends State<KitchenScreen> {
  late final KitchenRepository _repository;
  late final StreamSubscription<KitchenSnapshot> _subscription;
  KitchenSnapshot? _snapshot;
  bool _loading = true;
  bool _failed = false;
  String _query = '';
  StorageArea? _area;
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
    _load();
  }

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
    super.dispose();
  }

  Future<void> _edit([KitchenItem? item]) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => KitchenItemEditor(
            repository: _repository,
            item: item,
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
        ),
      );

  @override
  Widget build(BuildContext context) {
    final header = <Widget>[
      const Text('Kitchen', style: AppFonts.sectionHeading),
      const SizedBox(height: 4),
      const Text('Know what you have. Make room for what’s next.',
          style: AppFonts.body),
      const SizedBox(height: 12),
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
        onSelectionChanged: (selection) {
          HapticFeedback.selectionClick();
          setState(() => _mode = selection.single);
        },
      ),
      const SizedBox(height: 16),
    ];
    if (_mode == KitchenMode.grocery) {
      return SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ...header,
            GroceryModeView(grocery: _grocery, kitchen: _repository),
          ],
        ),
      );
    }
    final items = (_snapshot?.items ?? <KitchenItem>[])
        .where((item) =>
            (_area == null || item.area == _area) &&
            item.name.toLowerCase().contains(_query.trim().toLowerCase()))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return SafeArea(
        child: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        ...header,
        FilledButton.icon(
            onPressed: _loading || _failed ? null : () => _edit(),
            icon: const Icon(Icons.add),
            label: const Text('Add food')),
        const SizedBox(height: 16),
        TextField(
            decoration: const InputDecoration(
                labelText: 'Search inventory',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder()),
            onChanged: (value) => setState(() => _query = value)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 4, children: [
          ChoiceChip(
              label: const Text('All'),
              selected: _area == null,
              onSelected: (_) => setState(() => _area = null)),
          for (final area in StorageArea.values)
            ChoiceChip(
                label: Text(area.label),
                selected: _area == area,
                onSelected: (_) => setState(() => _area = area)),
        ]),
        const SizedBox(height: 20),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_failed) ...[
          const Text(
              'Could not load your inventory. Saved data has not been replaced.'),
          TextButton(onPressed: _load, child: const Text('Retry')),
        ] else if (items.isEmpty) ...[
          const Icon(Icons.kitchen_outlined, size: 48, color: AppColors.sage),
          const SizedBox(height: 12),
          Text(
              _query.trim().isNotEmpty
                  ? 'No matching foods'
                  : 'Your kitchen is ready',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
              _query.trim().isNotEmpty
                  ? 'Try another name or storage area.'
                  : 'Add your first food with the quantity you know.',
              textAlign: TextAlign.center),
        ] else ...[
          Text('${items.length} ${items.length == 1 ? 'item' : 'items'}',
              style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 8),
          for (final item in items)
            Card(
                child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(item.name,
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text('${item.quantityLabel} · ${item.area.label}'),
                      if (item.isLowStock) ...[
                        const SizedBox(height: 4),
                        Text('Running low',
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(color: AppColors.coral)),
                      ],
                    ])),
                PopupMenuButton<String>(
                  tooltip: 'Actions for ${item.name}',
                  onSelected: (action) => switch (action) {
                    'use' => _useSome(item),
                    'edit' => _edit(item),
                    'grocery' => _addToGrocery(item),
                    _ => _remove(item),
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'use', child: Text('Use some')),
                    PopupMenuItem(value: 'edit', child: Text('Edit / move')),
                    PopupMenuItem(
                        value: 'grocery', child: Text('Add to grocery list')),
                    PopupMenuItem(value: 'remove', child: Text('Remove')),
                  ],
                ),
              ]),
            )),
        ],
      ],
    ));
  }
}

class KitchenItemEditor extends StatefulWidget {
  const KitchenItemEditor(
      {super.key,
      required this.repository,
      required this.initialArea,
      this.item});
  final KitchenRepository repository;
  final KitchenItem? item;
  final StorageArea initialArea;

  @override
  State<KitchenItemEditor> createState() => _KitchenItemEditorState();
}

class _KitchenItemEditorState extends State<KitchenItemEditor> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _quantity;
  late KitchenUnit _unit;
  late StorageArea _area;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _name = TextEditingController(text: item?.name ?? '');
    _quantity = TextEditingController(text: item?.quantity.toString() ?? '1');
    _unit = item?.unit ?? KitchenUnit.count;
    _area = item?.area ?? widget.initialArea;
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
            name: _name.text, quantity: quantity, unit: _unit, area: _area);
      } else {
        await widget.repository.update(KitchenItem(
            id: item.id,
            name: _name.text,
            quantity: quantity,
            unit: _unit,
            area: _area,
            foodRecordId: item.foodRecordId));
      }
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
                      const SizedBox(height: 12),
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
                          'Enter the amount in the selected unit. Changing units does not convert the quantity.'),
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
