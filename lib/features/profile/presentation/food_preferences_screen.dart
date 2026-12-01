import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';

enum _Preference {
  allergies('Allergies'),
  diets('Dietary preferences'),
  likes('Foods I like'),
  dislikes('Foods I dislike');

  const _Preference(this.label);
  final String label;
}

class FoodPreferencesScreen extends StatefulWidget {
  const FoodPreferencesScreen(
      {super.key, required this.profile, required this.save});
  final UserFoodProfile profile;
  final Future<void> Function(UserFoodProfile) save;

  @override
  State<FoodPreferencesScreen> createState() => _FoodPreferencesScreenState();
}

class _FoodPreferencesScreenState extends State<FoodPreferencesScreen> {
  late final _items = {
    _Preference.allergies: [...widget.profile.allergies],
    _Preference.diets: [...widget.profile.dietaryPreferences],
    _Preference.likes: [...widget.profile.likes],
    _Preference.dislikes: [...widget.profile.dislikes],
  };
  late bool _allergiesEstablished = widget.profile.allergiesEstablished;
  late bool _dietEstablished = widget.profile.dietaryPreferencesEstablished;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.save(UserFoodProfile(
        allergiesEstablished: _allergiesEstablished,
        dietaryPreferencesEstablished: _dietEstablished,
        allergies: _items[_Preference.allergies]!,
        dietaryPreferences: _items[_Preference.diets]!,
        likes: _items[_Preference.likes]!,
        dislikes: _items[_Preference.dislikes]!,
      ));
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save preferences. Try again.')),
      );
      setState(() => _saving = false);
    }
  }

  Future<void> _choose(_Preference type) async {
    final name = await showModalBottomSheet<String>(
      isScrollControlled: true,
      showDragHandle: true,
      context: context,
      builder: (_) => _PreferenceSearch(type: type, selected: _items[type]!),
    );
    if (name == null || !mounted) return;
    setState(() {
      _items[type]!.add(name);
      if (type == _Preference.allergies) _allergiesEstablished = true;
      if (type == _Preference.diets) _dietEstablished = true;
    });
  }

  Widget _section(_Preference type) {
    final values = _items[type]!;
    final checked = switch (type) {
      _Preference.allergies => _allergiesEstablished,
      _Preference.diets => _dietEstablished,
      _ => false,
    };
    final tracksNone =
        type == _Preference.allergies || type == _Preference.diets;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(type.label, style: Theme.of(context).textTheme.titleMedium),
          if (values.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 6, runSpacing: 4, children: [
                for (final value in values)
                  InputChip(
                    label: Text(value, overflow: TextOverflow.ellipsis),
                    deleteButtonTooltipMessage: 'Remove $value',
                    onDeleted: _saving
                        ? null
                        : () => setState(() => values.remove(value)),
                  ),
              ]),
            )
          else if (tracksNone)
            Text(checked ? 'None' : 'Unanswered'),
          Wrap(spacing: 8, children: [
            TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add'),
              onPressed: _saving ? null : () => _choose(type),
            ),
            if (tracksNone && values.isEmpty)
              TextButton(
                onPressed: _saving
                    ? null
                    : () => setState(() {
                          if (type == _Preference.allergies) {
                            _allergiesEstablished = !_allergiesEstablished;
                          } else {
                            _dietEstablished = !_dietEstablished;
                          }
                        }),
                child: Text(checked ? 'Mark unanswered' : 'Mark none'),
              ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(title: const Text('Food preferences')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [for (final type in _Preference.values) _section(type)],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save preferences'),
            ),
          ),
        ),
      );
}

class _PreferenceSearch extends StatefulWidget {
  const _PreferenceSearch({required this.type, required this.selected});
  final _Preference type;
  final List<String> selected;

  @override
  State<_PreferenceSearch> createState() => _PreferenceSearchState();
}

class _PreferenceSearchState extends State<_PreferenceSearch> {
  String _query = '';
  List<String> _foods = const [];

  static const _allergens = [
    'Milk',
    'Eggs',
    'Fish',
    'Shellfish',
    'Tree nuts',
    'Peanuts',
    'Wheat',
    'Soy',
    'Sesame',
  ];
  static const _diets = [
    'Vegetarian',
    'Vegan',
    'Pescatarian',
    'Gluten-free',
    'Dairy-free',
    'Halal',
    'Kosher',
    'High protein',
  ];

  @override
  void initState() {
    super.initState();
    if (widget.type != _Preference.diets) _load();
  }

  Future<void> _load() async {
    try {
      final foods = await FoodDataCentral.load();
      if (mounted)
        setState(() => _foods = [for (final food in foods.foods) food.name]);
    } catch (_) {
      // A preference can always be recorded by name.
    }
  }

  void _add(String value) {
    final text = UserFoodProfile.cleanList([value]).firstOrNull;
    if (text != null &&
        text.length <= 120 &&
        !widget.selected
            .any((item) => item.toLowerCase() == text.toLowerCase())) {
      Navigator.of(context).pop(text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final selected =
        widget.selected.map((value) => value.toLowerCase()).toSet();
    final suggestions = switch (widget.type) {
      _Preference.allergies => _allergens,
      _Preference.diets => _diets,
      _ => const <String>[],
    };
    final names = <String>{...suggestions, if (q.isNotEmpty) ..._foods};
    final matches = names
        .where((name) =>
            !selected.contains(name.toLowerCase()) &&
            name.toLowerCase().contains(q))
        .take(12);
    final canAdd = q.isNotEmpty && !selected.contains(q);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: Column(children: [
            Text(widget.type.label,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            TextField(
              autofocus: true,
              maxLength: 120,
              onChanged: (value) => setState(() => _query = value),
              onSubmitted: _add,
              decoration: const InputDecoration(
                labelText: 'Search or enter a name',
                prefixIcon: Icon(Icons.search),
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final name in matches)
                    ListTile(
                        title: Text(name),
                        trailing: const Icon(Icons.add),
                        onTap: () => _add(name)),
                  if (canAdd &&
                      !matches.any((value) => value.toLowerCase() == q))
                    ListTile(
                      title: Text('Add “${_query.trim()}”'),
                      trailing: const Icon(Icons.add),
                      onTap: () => _add(_query),
                    ),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
