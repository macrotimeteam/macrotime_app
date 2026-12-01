import 'package:flutter/material.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/models/kitchen_equipment_preferences.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';

class KitchenEquipmentScreen extends StatefulWidget {
  const KitchenEquipmentScreen({
    super.key,
    this.profile,
    this.userId = LocalProfileRepository.localUserId,
  });

  final LocalProfileRepository? profile;
  final String userId;

  @override
  State<KitchenEquipmentScreen> createState() => _KitchenEquipmentScreenState();
}

class _KitchenEquipmentScreenState extends State<KitchenEquipmentScreen> {
  static const _suggested = [
    'Stovetop',
    'Oven',
    'Microwave',
    'Air fryer',
    'Rice cooker',
    'Slow cooker',
    'Pressure cooker',
    'Toaster',
    'Toaster oven',
    'Blender',
    'Food processor',
    'Grill',
  ];
  late final _repository = widget.profile ?? LocalProfileRepository();
  final _custom = TextEditingController();
  List<String> _tools = [];
  bool _onlyAvailable = false;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final settings = await _repository.getKitchenEquipment(widget.userId);
      if (!mounted) return;
      setState(() {
        _tools = [...?settings?.tools];
        _onlyAvailable = settings?.onlyAvailable ?? false;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load cooking tools.');
    }
  }

  bool _has(String name) =>
      _tools.any((tool) => tool.toLowerCase() == name.toLowerCase());

  void _toggle(String name, bool selected) {
    setState(() {
      _error = null;
      if (selected && !_has(name)) {
        if (_tools.length >= 40) {
          _error = 'You can save up to 40 cooking tools.';
          return;
        }
        _tools.add(name);
      } else if (!selected) {
        _tools.removeWhere((tool) => tool.toLowerCase() == name.toLowerCase());
      }
    });
  }

  void _addCustom() {
    final name = UserFoodProfile.cleanList([_custom.text]).firstOrNull;
    if (name == null) return;
    if (name.length > 80) {
      setState(() => _error = 'Use a shorter name for this tool.');
      return;
    }
    _toggle(name, true);
    if (_error == null) _custom.clear();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _repository.saveKitchenEquipment(
        widget.userId,
        KitchenEquipmentPreferences(
            tools: _tools, onlyAvailable: _onlyAvailable),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = 'Could not save cooking tools. Try again.';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final customNames = _tools.where((tool) => !_suggested
        .any((suggested) => suggested.toLowerCase() == tool.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: const Text('Cooking tools')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          children: [
            if (_loading)
              if (_error == null)
                const Text('Loading cooking tools…')
              else
                TextButton(
                    onPressed: _load, child: const Text('Retry loading tools'))
            else ...[
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  title: const Text('Use only my cooking tools'),
                  subtitle: Text(_onlyAvailable && _tools.isEmpty
                      ? 'Coach will plan no-cook meals.'
                      : 'Applies to meals AI Coach plans for you.'),
                  value: _onlyAvailable,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _onlyAvailable = value),
                ),
              ),
              const SizedBox(height: 24),
              Text('Tools you have',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final tool in [..._suggested, ...customNames])
                    FilterChip(
                      label: Text(tool),
                      selected: _has(tool),
                      onSelected:
                          _saving ? null : (value) => _toggle(tool, value),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _custom,
                enabled: !_saving,
                maxLength: 80,
                onSubmitted: (_) => _addCustom(),
                decoration: InputDecoration(
                  labelText: 'Add a cooking tool',
                  border: const OutlineInputBorder(),
                  counterText: '',
                  suffixIcon: IconButton(
                    tooltip: 'Add tool',
                    onPressed: _saving ? null : _addCustom,
                    icon: const Icon(Icons.add),
                  ),
                ),
              ),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ],
        ),
      ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save cooking tools'),
                ),
              ),
            ),
    );
  }
}
