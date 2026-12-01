import 'package:flutter/material.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/features/meal_log/services/food_search_ranking.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/models/food_record.dart';
import 'package:macro_time/features/profile/models/user_food_profile.dart';

enum _Preference {
  allergies('Allergies', Icons.health_and_safety_outlined),
  diets('Dietary restrictions', Icons.spa_outlined),
  likes('Foods I like', Icons.favorite_border),
  dislikes('Foods I dislike', Icons.hide_source_outlined);

  const _Preference(this.label, this.icon);
  final String label;
  final IconData icon;

  bool get tracksNone => this == allergies || this == diets;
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

  bool _established(_Preference type) => switch (type) {
        _Preference.allergies => _allergiesEstablished,
        _Preference.diets => _dietEstablished,
        _ => false,
      };

  Future<void> _edit(_Preference type) async {
    final selection = await Navigator.of(context)
        .push<({List<String> items, bool established})>(MaterialPageRoute(
      builder: (_) => _PreferenceEditor(
        type: type,
        selected: _items[type]!,
        established: _established(type),
      ),
    ));
    if (!mounted || selection == null) return;
    setState(() {
      _items[type] = selection.items;
      if (type == _Preference.allergies) {
        _allergiesEstablished = selection.established;
      } else if (type == _Preference.diets) {
        _dietEstablished = selection.established;
      }
    });
  }

  Widget _row(_Preference type) {
    final values = _items[type]!;
    final remaining = values.length - 2;
    final summary = values.isEmpty
        ? (type.tracksNone && !_established(type) ? 'Unanswered' : 'None')
        : values.take(2).join(', ') + (remaining > 0 ? ' +$remaining' : '');
    return ListTile(
      leading: Icon(type.icon, color: AppColors.pine),
      title: Text(type.label),
      subtitle: Text(summary, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: _saving ? null : () => _edit(type),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.ivory,
        appBar: AppBar(title: const Text('Food preferences')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                for (final type in _Preference.values) ...[
                  if (type != _Preference.values.first)
                    const Divider(height: 1),
                  _row(type),
                ],
              ]),
            ),
          ],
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

class _PreferenceEditor extends StatefulWidget {
  const _PreferenceEditor({
    required this.type,
    required this.selected,
    required this.established,
  });

  final _Preference type;
  final List<String> selected;
  final bool established;

  @override
  State<_PreferenceEditor> createState() => _PreferenceEditorState();
}

class _PreferenceEditorState extends State<_PreferenceEditor> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  late final _selected = [...widget.selected];
  late bool _established = widget.established;
  String _query = '';
  FoodDataCentral? _catalog;
  List<FoodRecord> _additionalFoods = const [];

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
  ];

  @override
  void initState() {
    super.initState();
    if (widget.type != _Preference.diets) _load();
  }

  Future<void> _load() async {
    try {
      final foods = await FoodDataCentral.load();
      if (!mounted) return;
      setState(() => _catalog = foods);
      final additional = await FoodDataCentral.loadSearchFoods();
      if (mounted) setState(() => _additionalFoods = additional);
    } catch (_) {
      // A preference can always be recorded by name.
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _add(String value) {
    final text = UserFoodProfile.cleanList([value]).firstOrNull;
    if (text != null &&
        text.length <= 120 &&
        !_selected.any((item) => item.toLowerCase() == text.toLowerCase())) {
      setState(() {
        _selected.add(text);
        _established = true;
        _search.clear();
        _query = '';
      });
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  List<Widget> _dietChoices() {
    final choices = {
      for (final diet in _diets) diet.toLowerCase(): diet,
      for (final diet in _selected) diet.toLowerCase(): diet,
    };
    return [
      CheckboxListTile(
        title: const Text('No dietary restrictions'),
        value: _established && _selected.isEmpty,
        onChanged: (checked) => setState(() {
          _selected.clear();
          _established = checked ?? false;
        }),
      ),
      const Divider(),
      for (final choice in choices.entries)
        CheckboxListTile(
          title: Text(choice.value),
          value: _selected.any((diet) => diet.toLowerCase() == choice.key),
          onChanged: (checked) => setState(() {
            if (checked == true) {
              _selected.add(choice.value);
              _established = true;
            } else {
              _selected.removeWhere((diet) => diet.toLowerCase() == choice.key);
            }
          }),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (widget.type == _Preference.diets) return _editor(_dietChoices());
    final q = _query.trim().toLowerCase();
    final selected = _selected.map((value) => value.toLowerCase()).toSet();
    final suggestions =
        widget.type == _Preference.allergies ? _allergens : const <String>[];
    final catalog = _catalog;
    final foods = catalog == null
        ? const <String>[]
        : q.isEmpty
            ? catalog.recommended.map((food) => food.name)
            : rankFoodSearch(q, catalog.foods, const {},
                    recommended: catalog.recommendedIds,
                    additional: _additionalFoods)
                .map((food) => food.name);
    final names = <String>{
      for (final name in suggestions)
        if (q.isEmpty || matchesFoodName(q, name)) name,
      if (q.isNotEmpty || suggestions.isEmpty) ...foods,
    };
    final matches = names
        .where((name) =>
            name.length <= 120 && !selected.contains(name.toLowerCase()))
        .take(12);
    final canAdd = q.isNotEmpty && !selected.contains(q);
    return _editor([
      if (_selected.isNotEmpty) ...[
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final value in _selected)
            InputChip(
              label: Text(value, overflow: TextOverflow.ellipsis),
              deleteButtonTooltipMessage: 'Remove $value',
              onDeleted: () => setState(() => _selected.remove(value)),
            ),
        ]),
        const SizedBox(height: 12),
      ] else if (widget.type.tracksNone)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('No known food allergies'),
          value: _established,
          onChanged: (value) => setState(() => _established = value),
        ),
      TextField(
        controller: _search,
        maxLength: 120,
        onChanged: (value) => setState(() => _query = value),
        onSubmitted: (value) {
          final exact = matches.where(
              (item) => item.toLowerCase() == value.trim().toLowerCase());
          _add(exact.firstOrNull ?? value);
        },
        decoration: const InputDecoration(
          labelText: 'Search or enter a name',
          prefixIcon: Icon(Icons.search),
          counterText: '',
          border: OutlineInputBorder(),
        ),
      ),
      const SizedBox(height: 8),
      for (final name in matches)
        ListTile(
          title: Text(name),
          trailing: const Icon(Icons.add),
          onTap: () => _add(name),
        ),
      if (canAdd && !matches.any((value) => value.toLowerCase() == q))
        ListTile(
          title: Text('Add “${_query.trim()}”'),
          trailing: const Icon(Icons.add),
          onTap: () => _add(_query),
        ),
    ]);
  }

  Widget _editor(List<Widget> children) => Scaffold(
        appBar: AppBar(title: Text(widget.type.label)),
        body: SafeArea(
          child: ListView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            children: children,
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: FilledButton(
              onPressed: () => Navigator.of(context)
                  .pop((items: _selected, established: _established)),
              child: const Text('Done'),
            ),
          ),
        ),
      );
}
