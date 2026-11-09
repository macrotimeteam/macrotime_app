import 'dart:async';

import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/kitchen/models/kitchen_item.dart';
import 'package:macro_time/features/kitchen/models/kitchen_snapshot.dart';
import 'package:macro_time/features/kitchen/repositories/kitchen_repository.dart';

class KitchenScreen extends StatefulWidget {
  const KitchenScreen({super.key, this.repository});
  final KitchenRepository? repository;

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

  @override
  Widget build(BuildContext context) {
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
        const Text('Kitchen', style: AppFonts.sectionHeading),
        const SizedBox(height: 4),
        const Text('Know what you have. Make room for what’s next.',
            style: AppFonts.body),
        const SizedBox(height: 16),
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
                    ])),
                PopupMenuButton<String>(
                  tooltip: 'Actions for ${item.name}',
                  onSelected: (action) {
                    if (action == 'edit') {
                      _edit(item);
                    } else {
                      _remove(item);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit / move')),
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
