import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';

/// 150 → «150»; 12.5 → «12,5».
String _grams(num value) => value == value.roundToDouble() ? value.round().toString() : value.toString().replaceAll('.', ',');

/// Mensaje tras guardar una pauta en borrador, con la versión que le asignó la API.
String savedMealPlanMessage(Map<String, dynamic> created) => 'Pauta guardada como borrador (versión ${created['version']}). Revísala y apruébala para publicarla.';

class _FoodLine {
  _FoodLine({required this.code, required this.name, required String grams, this.approved = true}) : grams = TextEditingController(text: grams);
  final String code;
  final String name;
  final bool approved;
  final TextEditingController grams;

  _FoodLine copy() => _FoodLine(code: code, name: name, grams: grams.text, approved: approved);
}

/// Redactar una pauta de alimentación de 7 días: nombre, dieta, energía de referencia y, para cada día, los alimentos aprobados
/// de sus cinco comidas con sus gramos. Se guarda en borrador; la nutricionista la revisa y la aprueba en la lista de pautas.
/// Con [seed] (el detalle de una pauta) parte de su composición: con el mismo código se guarda como versión nueva.
class MealPlanEditorScreen extends StatefulWidget {
  const MealPlanEditorScreen({super.key, required this.api, this.seed});
  final ApiClient api;
  final Map<String, dynamic>? seed;

  @override
  State<MealPlanEditorScreen> createState() => _MealPlanEditorScreenState();
}

class _MealPlanEditorScreenState extends State<MealPlanEditorScreen> {
  late final Map<String, dynamic> _seed = widget.seed ?? const {};
  late final _name = TextEditingController(text: _seed['name'] as String? ?? '');
  late final _code = TextEditingController(text: _seed['code'] as String? ?? '');
  late final _summary = TextEditingController(text: _seed['summary'] as String? ?? '');
  late final _kcal = TextEditingController(text: '${_seed['referenceKcal'] ?? 2000}');
  late String _diet = _seed['diet'] as String? ?? 'mediterranea';
  late final Map<int, Map<String, List<_FoodLine>>> _days = {
    for (var day = 1; day <= 7; day++)
      day: {
        for (final meal in mealLabels.keys)
          meal: [
            for (final item in ((_seed['items'] as List?) ?? const []).cast<Map<String, dynamic>>().where((item) => item['dayNo'] == day && item['meal'] == meal).toList()
              ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int)))
              _FoodLine(code: item['food'] as String, name: item['name'] as String, grams: _grams(item['grams'] as num), approved: item['status'] == 'approved'),
          ],
      },
  };
  int _day = 1;
  String? _error;
  bool _busy = false;
  final _errorKey = GlobalKey();

  @override
  void dispose() {
    for (final controller in [_name, _code, _summary, _kcal]) {
      controller.dispose();
    }
    for (final meals in _days.values) {
      for (final lines in meals.values) {
        for (final line in lines) {
          line.grams.dispose();
        }
      }
    }
    super.dispose();
  }

  void _changed(VoidCallback change) => setState(() { change(); _error = null; });

  void _disposeLater(Iterable<_FoodLine> lines) {
    final old = lines.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final line in old) {
        line.grams.dispose();
      }
    });
  }

  bool _complete(int day) => _days[day]!.values.every((lines) => lines.isNotEmpty);

  Future<void> _add(String meal, List<Map<String, dynamic>> approved) async {
    final lines = _days[_day]![meal]!;
    final picked = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => _FoodPicker(foods: approved, excluded: lines.map((line) => line.code).toSet()));
    if (picked == null) return;
    _changed(() => lines.add(_FoodLine(code: picked['code'] as String, name: picked['name'] as String, grams: _grams((picked['unitGrams'] as num?) ?? 100))));
  }

  Future<void> _copyTo(List<int> targets) async {
    final filled = targets.where((day) => _days[day]!.values.any((lines) => lines.isNotEmpty)).toList();
    if (filled.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Reemplazar días'),
          content: Text('${filled.map((day) => dayNames[day - 1]).join(', ')} ya ${filled.length == 1 ? 'tiene' : 'tienen'} alimentos: se reemplazan por los del ${dayNames[_day - 1].toLowerCase()}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancelar')),
            FilledButton(key: const Key('confirm-copy-day'), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Reemplazar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    _changed(() {
      for (final day in targets) {
        for (final meal in mealLabels.keys) {
          _disposeLater(_days[day]![meal]!);
          _days[day]![meal] = [for (final line in _days[_day]![meal]!) line.copy()];
        }
      }
    });
    if (mounted) showMessage(context, 'Copiado el ${dayNames[_day - 1].toLowerCase()} a ${targets.length == 6 ? 'los demás días' : targets.map((day) => dayNames[day - 1].toLowerCase()).join(', ')}.');
  }

  Future<void> _save() async {
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.post('/api/catalog/meal-plans', {
        'code': _code.text.trim(),
        'name': _name.text.trim(),
        'summary': _summary.text.trim(),
        'diet': _diet,
        'referenceKcal': int.tryParse(_kcal.text.trim()),
        'days': [
          for (var day = 1; day <= 7; day++)
            {
              'dayNo': day,
              'meals': {
                for (final MapEntry(key: meal, value: lines) in _days[day]!.entries) meal: [for (final line in lines) {'food': line.code, 'grams': parseDecimal(line.grams.text)}],
              },
            },
        ],
      }) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, response['mealPlan'] as Map<String, dynamic>);
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() { _busy = false; _error = error.message; });
      // El error aparece sobre el botón y puede quedar fuera de la vista: se centra para leerlo junto al botón.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _errorKey.currentContext;
        if (target != null && target.mounted) Scrollable.ensureVisible(target, alignment: 0.5, duration: const Duration(milliseconds: 200));
      });
    }
  }

  /// Energía y macronutrientes de unos alimentos según su composición por 100 g (lo mismo que calcula la API).
  ({num kcal, num protein, num carbs, num fat}) _sum(Iterable<_FoodLine> lines, Map<String, Map<String, dynamic>> foods) {
    num kcal = 0, protein = 0, carbs = 0, fat = 0;
    for (final line in lines) {
      final food = foods[line.code];
      final grams = parseDecimal(line.grams.text) ?? 0;
      if (food == null) continue;
      kcal += (food['kcal100g'] as num) * grams / 100;
      protein += (food['protein100g'] as num) * grams / 100;
      carbs += (food['carbs100g'] as num) * grams / 100;
      fat += (food['fat100g'] as num) * grams / 100;
    }
    return (kcal: kcal, protein: protein, carbs: carbs, fat: fat);
  }

  String _dayTotals(Map<String, Map<String, dynamic>> foods) {
    final sum = _sum(_days[_day]!.values.expand((lines) => lines), foods);
    if (sum.kcal == 0) return 'Sin alimentos';
    final energy = sum.protein * 4 + sum.carbs * 4 + sum.fat * 9;
    String percent(num value, int factor) => energy > 0 ? '${(value * factor * 100 / energy).round()} %' : '0 %';
    return '${formatNumber(sum.kcal.round())} kcal · proteínas ${percent(sum.protein, 4)}, carbohidratos ${percent(sum.carbs, 4)}, grasas ${percent(sum.fat, 9)}';
  }

  Widget _line(String meal, int position, Map<String, Map<String, dynamic>> foods) {
    final lines = _days[_day]![meal]!;
    final line = lines[position];
    final food = foods[line.code];
    final kcal = _sum([line], foods).kcal.round();
    return Padding(
      key: Key('food-line-$meal-${position + 1}'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              [
                '${formatNumber(kcal)} kcal',
                if (food?['unitName'] != null) '1 ${food!['unitName']} = ${formatNumber(food['unitGrams'] as num)} g',
                if (!line.approved) 'alimento sin aprobar',
              ].join(' · '),
              style: TextStyle(fontSize: 12, color: line.approved ? FitTokens.of(context).muted : Theme.of(context).colorScheme.error),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 92,
          child: TextField(
            key: Key('grams-$meal-${position + 1}'),
            controller: line.grams,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.end,
            decoration: const InputDecoration(labelText: 'Gramos', suffixText: 'g', isDense: true),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
        PopupMenuButton<String>(
          key: Key('food-menu-$meal-${position + 1}'),
          tooltip: 'Mover o quitar',
          onSelected: (value) {
            if (value == 'remove') {
              _disposeLater([line]);
              _changed(() => lines.removeAt(position));
            } else {
              _changed(() => lines.insert(position + (value == 'up' ? -1 : 1), lines.removeAt(position)));
            }
          },
          itemBuilder: (context) => [
            if (position > 0) const PopupMenuItem(value: 'up', child: Text('Subir')),
            if (position < lines.length - 1) const PopupMenuItem(value: 'down', child: Text('Bajar')),
            const PopupMenuItem(value: 'remove', child: Text('Quitar')),
          ],
        ),
      ]),
    );
  }

  Widget _week(List<Map<String, dynamic>> catalog) {
    final foods = {for (final food in catalog) food['code'] as String: food};
    final approved = catalog.where((food) => food['status'] == 'approved').toList();
    final others = [for (var day = 1; day <= 7; day++) if (day != _day) day];
    return SectionCard(
      key: const Key('meal-plan-week'),
      title: 'Semana',
      subtitle: 'Cada día lleva sus cinco comidas. Al mostrarla, cada día se ajusta a las calorías de la persona; las verduras quedan fijas.',
      children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (var day = 1; day <= 7; day++)
            ChoiceChip(
              key: Key('meal-day-$day'),
              label: Text(dayNames[day - 1].substring(0, 3)),
              avatar: _complete(day) ? Icon(Icons.check_circle, size: 16, color: FitTokens.of(context).accent) : null,
              tooltip: '${dayNames[day - 1]}: ${_complete(day) ? 'sus cinco comidas tienen alimentos' : 'faltan comidas por completar'}',
              selected: _day == day,
              // La marca queda para los días completos; el día visible se distingue por el color.
              showCheckmark: false,
              onSelected: (_) => setState(() => _day = day),
            ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(dayNames[_day - 1], style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(_dayTotals(foods), key: const Key('meal-day-totals'), style: Theme.of(context).textTheme.bodySmall),
            ]),
          ),
          PopupMenuButton<List<int>>(
            key: const Key('copy-day'),
            tooltip: 'Copiar este día',
            icon: const Icon(Icons.content_copy),
            onSelected: _copyTo,
            itemBuilder: (context) => [
              PopupMenuItem(value: others, child: const Text('Copiar a los demás días')),
              for (final day in others) PopupMenuItem(value: [day], child: Text('Copiar al ${dayNames[day - 1].toLowerCase()}')),
            ],
          ),
        ]),
        for (final MapEntry(key: meal, value: label) in mealLabels.entries) ...[
          const Divider(height: 24),
          Row(children: [
            Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700))),
            Text('${formatNumber(_sum(_days[_day]![meal]!, foods).kcal.round())} kcal', style: Theme.of(context).textTheme.bodySmall),
          ]),
          const SizedBox(height: 6),
          for (var position = 0; position < _days[_day]![meal]!.length; position++) _line(meal, position, foods),
          if (_days[_day]![meal]!.length < 12)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(key: Key('add-food-$meal'), onPressed: () => _add(meal, approved), icon: const Icon(Icons.add), label: const Text('Agregar alimento')),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final seedName = widget.seed?['name'] as String?;
    return Scaffold(
      appBar: AppBar(title: Text(widget.seed == null ? 'Nueva pauta' : 'Pauta a partir de otra')),
      body: SafeArea(
        child: Loader<List<Map<String, dynamic>>>(
          load: () async => ((await widget.api.get('/api/catalog/foods') as Map)['foods'] as List).cast<Map<String, dynamic>>(),
          builder: (context, catalog, reload) => PageList(
            maxWidth: 760,
            children: [
              const SizedBox(height: 8),
              if (seedName != null)
                Callout(
                  key: const Key('meal-plan-seed-note'),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Text('Partes de «$seedName» (versión ${widget.seed!['version']}), con los gramos tal como se escribieron. Con el mismo código se guarda como versión nueva de esa pauta; con otro código, como pauta nueva. La pauta original no cambia.'),
                ),
              SectionCard(
                title: 'Datos de la pauta',
                children: [
                  TextField(key: const Key('meal-plan-name'), controller: _name, maxLength: 80, decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Por ejemplo, Mediterránea')),
                  TextField(
                    key: const Key('meal-plan-code'),
                    controller: _code,
                    decoration: const InputDecoration(labelText: 'Código (minúsculas, números y guiones)', helperText: 'Si el código ya existe, se guarda como versión nueva de esa pauta.'),
                  ),
                  const SizedBox(height: 8),
                  TextField(key: const Key('meal-plan-summary'), controller: _summary, maxLength: 300, maxLines: 3, minLines: 2, decoration: const InputDecoration(labelText: 'Resumen: la dieta y su fundamento')),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: const Key('meal-plan-diet'),
                        isExpanded: true,
                        initialValue: _diet,
                        decoration: const InputDecoration(labelText: 'Dieta'),
                        items: [for (final entry in dietLabels.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis))],
                        onChanged: (value) => _changed(() => _diet = value!),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('meal-plan-kcal'),
                        controller: _kcal,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Energía de referencia', suffixText: 'kcal', helperText: 'Las calorías diarias para las que escribes los gramos.', helperMaxLines: 3),
                        onChanged: (_) => setState(() => _error = null),
                      ),
                    ),
                  ]),
                ],
              ),
              if (!catalog.any((food) => food['status'] == 'approved'))
                const Callout(key: Key('meal-plan-no-foods'), margin: EdgeInsets.only(bottom: 12), child: Text('Aún no hay alimentos aprobados. Créalos y apruébalos en la pestaña Alimentos.')),
              _week(catalog),
              if (_error != null)
                KeyedSubtree(
                  key: _errorKey,
                  child: Callout(
                    key: const Key('meal-plan-error'),
                    icon: Icons.error_outline,
                    color: Theme.of(context).colorScheme.error,
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!),
                  ),
                ),
              FilledButton(key: const Key('save-meal-plan'), onPressed: _busy ? null : _save, child: Text(_busy ? 'Guardando…' : 'Guardar borrador')),
              const SizedBox(height: 8),
              Text('La pauta queda en borrador: nadie la ve hasta que la apruebes en la lista de pautas.', style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// Elegir un alimento aprobado, con búsqueda por nombre y filtro por grupo.
class _FoodPicker extends StatefulWidget {
  const _FoodPicker({required this.foods, required this.excluded});
  final List<Map<String, dynamic>> foods;
  final Set<String> excluded;

  @override
  State<_FoodPicker> createState() => _FoodPickerState();
}

class _FoodPickerState extends State<_FoodPicker> {
  String? _category;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final foods = widget.foods.where((food) =>
        !widget.excluded.contains(food['code']) && (_category == null || food['category'] == _category) &&
        (query.isEmpty || (food['name'] as String).toLowerCase().contains(query))).toList();
    return AlertDialog(
      title: const Text('Agregar alimento'),
      content: SizedBox(
        width: double.maxFinite,
        height: 460,
        child: ListView(
          children: [
            Text('Solo se ofrecen alimentos aprobados. Se agrega con una medida casera o 100 g, que puedes ajustar.', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            TextField(
              key: const Key('food-picker-search'),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar', isDense: true),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                FilterChip(label: const Text('Todos'), selected: _category == null, onSelected: (_) => setState(() => _category = null)),
                for (final entry in foodCategoryLabels.entries) ...[
                  const SizedBox(width: 6),
                  FilterChip(key: Key('food-picker-category-${entry.key}'), label: Text(entry.value), selected: _category == entry.key, onSelected: (_) => setState(() => _category = entry.key)),
                ],
              ]),
            ),
            if (widget.foods.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('Aún no hay alimentos aprobados. Créalos y apruébalos en la pestaña Alimentos.'))
            else if (foods.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No hay más alimentos con ese filtro.')),
            for (final food in foods)
              ListTile(
                key: Key('pick-food-${food['code']}'),
                title: Text(food['name'] as String),
                subtitle: Text('${foodCategoryLabels[food['category']]} · ${formatNumber(food['kcal100g'] as num)} kcal por 100 g${food['unitName'] == null ? '' : ' · 1 ${food['unitName']} = ${formatNumber(food['unitGrams'] as num)} g'}'),
                onTap: () => Navigator.pop(context, food),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar'))],
    );
  }
}
