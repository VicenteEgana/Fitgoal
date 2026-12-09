import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';

const _splits = ['full_body', 'upper_lower', 'push_pull_legs'];
const _categories = ['general', 'bajo_peso', 'normal', 'sobrepeso', 'obesidad'];

/// Las combinaciones de la matriz de unas reglas de entrenamiento: objetivo, nivel, equipo, categoría de IMC, división y código.
List<({String objective, String level, String equipment, String category, String split, String code})> matrixCells(Object? matrix) => [
  if (matrix is Map)
    for (final MapEntry(key: objective, value: levels) in matrix.entries)
      if (levels is Map)
        for (final MapEntry(key: level, value: equipments) in levels.entries)
          if (equipments is Map)
            for (final MapEntry(key: equipment, value: categories) in equipments.entries)
              if (categories is Map)
                for (final MapEntry(key: category, value: splits) in categories.entries)
                  if (splits is Map)
                    for (final MapEntry(key: split, value: code) in splits.entries)
                      (objective: '$objective', level: '$level', equipment: '$equipment', category: '$category', split: '$split', code: '$code'),
];

/// Resumen de unas reglas de entrenamiento para la lista de versiones.
String describeTrainingRules(Map<String, dynamic> content) {
  final cells = matrixCells(content['matrix']).length;
  final conditions = (content['splitRules'] as List?)?.length ?? 0;
  return '$cells ${cells == 1 ? 'rutina recomendada' : 'rutinas recomendadas'} · $conditions ${conditions == 1 ? 'condición' : 'condiciones'} de división';
}

String _cellKey(String objective, String level, String equipment, String category, String split) => '$objective|$level|$equipment|$category|$split';
String _templateCell(Map<String, dynamic> template) =>
    _cellKey(template['objective'] as String, template['level'] as String, template['equipment'] as String, template['bmiCategory'] as String, template['split'] as String);

class _SplitRule {
  _SplitRule({this.level, this.minDays, this.maxDays, this.split = 'full_body', String reason = ''}) : reason = TextEditingController(text: reason);
  String? level;
  int? minDays;
  int? maxDays;
  String split;
  final TextEditingController reason;

  Map<String, dynamic> toJson() => {'level': ?level, 'minDays': ?minDays, 'maxDays': ?maxDays, 'split': split, 'reason': reason.text.trim()};
}

/// Versión nueva de las reglas de entrenamiento (CU-24): qué rutina aprobada se recomienda para cada combinación, qué división
/// se elige según el nivel y los días, qué grupos se sugieren por objetivo y las reglas de seguridad por categoría de IMC.
/// Parte de [base] (la versión más reciente) y se guarda en borrador con una nota de cambio; al aprobarla, la API verifica que
/// cada rutina nombrada esté aprobada y corresponda a su combinación.
class TrainingRulesEditorScreen extends StatefulWidget {
  const TrainingRulesEditorScreen({super.key, required this.api, this.base});
  final ApiClient api;
  final Map<String, dynamic>? base;

  @override
  State<TrainingRulesEditorScreen> createState() => _TrainingRulesEditorScreenState();
}

class _TrainingRulesEditorScreenState extends State<TrainingRulesEditorScreen> {
  late final Map<String, dynamic> _content = Map<String, dynamic>.from((widget.base?['content'] as Map?) ?? const {});
  final _note = TextEditingController();
  /// Rutina elegida para cada combinación (objetivo|nivel|equipo|categoría|división) → código.
  final Map<String, String> _matrix = {};
  /// Rutinas de la versión anterior que hoy no están aprobadas o no corresponden a su combinación.
  final List<String> _dropped = [];
  bool _matrixReady = false;
  late final List<_SplitRule> _splitRules = [
    for (final rule in ((_content['splitRules'] as List?) ?? const []).cast<Map<String, dynamic>>())
      _SplitRule(level: rule['level'] as String?, minDays: rule['minDays'] as int?, maxDays: rule['maxDays'] as int?, split: rule['split'] as String? ?? 'full_body', reason: rule['reason'] as String? ?? ''),
  ];
  late final Map<String, List<String>> _focus = {
    for (final objective in objectiveLabels.keys) objective: [...(((_content['focusGroups'] as Map?)?[objective] as List?) ?? const []).cast<String>()],
  };
  late final Map<String, dynamic> _safety = Map<String, dynamic>.from((_content['safety'] as Map?) ?? const {});
  late final Set<String> _avoidHighImpact = {...((_safety['avoidHighImpact'] as List?) ?? const []).cast<String>()};
  late final Map<String, Map<String, String>> _adjust = {
    for (final category in bmiLabels.keys)
      category: {...(((_safety['adjustObjective'] as Map?)?[category] as Map?) ?? const {}).cast<String, String>()},
  };
  late final Map<String, TextEditingController> _notices = {
    for (final category in bmiLabels.keys) category: TextEditingController(text: ((_safety['notices'] as Map?)?[category] as String?) ?? ''),
  };
  String? _error;
  bool _busy = false;
  final _errorKey = GlobalKey();

  @override
  void dispose() {
    _note.dispose();
    for (final rule in _splitRules) {
      rule.reason.dispose();
    }
    for (final controller in _notices.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _loadTemplates() async {
    final approved = ((await widget.api.get('/api/catalog/templates') as Map)['templates'] as List).cast<Map<String, dynamic>>().where((template) => template['status'] == 'approved').toList()
      ..sort((a, b) => _order(a).compareTo(_order(b)));
    if (!_matrixReady) {
      _matrixReady = true;
      final byCode = {for (final template in approved) template['code'] as String: template};
      for (final cell in matrixCells(_content['matrix'])) {
        final template = byCode[cell.code];
        if (template != null && _templateCell(template) == _cellKey(cell.objective, cell.level, cell.equipment, cell.category, cell.split)) {
          _matrix[_templateCell(template)] = cell.code;
        } else if (!_dropped.contains(cell.code)) {
          _dropped.add(cell.code);
        }
      }
    }
    return approved;
  }

  String _order(Map<String, dynamic> template) => [
    objectiveLabels.keys.toList().indexOf(template['objective'] as String),
    levelLabels.keys.toList().indexOf(template['level'] as String),
    equipmentLabels.keys.toList().indexOf(template['equipment'] as String),
    _categories.indexOf(template['bmiCategory'] as String),
    _splits.indexOf(template['split'] as String),
  ].join('-') + (template['name'] as String);

  Map<String, dynamic> _matrixJson() {
    Map<String, dynamic> at(Map<String, dynamic> parent, String key) => parent[key] ??= <String, dynamic>{};
    final matrix = <String, dynamic>{};
    for (final MapEntry(key: cell, value: code) in _matrix.entries) {
      final [objective, level, equipment, category, split] = cell.split('|');
      at(at(at(at(matrix, objective), level), equipment), category)[split] = code;
    }
    return matrix;
  }

  Map<String, dynamic>? _safetyJson() {
    final adjust = {for (final MapEntry(key: category, value: changes) in _adjust.entries) if (changes.isNotEmpty) category: changes};
    final notices = {for (final MapEntry(key: category, value: controller) in _notices.entries) if (controller.text.trim().isNotEmpty) category: controller.text.trim()};
    final safety = <String, dynamic>{
      ..._safety,
      'adjustObjective': adjust,
      'avoidHighImpact': [for (final category in bmiLabels.keys) if (_avoidHighImpact.contains(category)) category],
      'notices': notices,
    };
    if (adjust.isEmpty) safety.remove('adjustObjective');
    if (_avoidHighImpact.isEmpty) safety.remove('avoidHighImpact');
    if (notices.isEmpty) safety.remove('notices');
    return safety.isEmpty ? null : safety;
  }

  Future<void> _save() async {
    final content = <String, dynamic>{
      ..._content,
      'matrix': _matrixJson(),
      'splitRules': [for (final rule in _splitRules) rule.toJson()],
      'focusGroups': _focus,
      'safety': _safetyJson(),
    };
    if (_splitRules.isEmpty) content.remove('splitRules');
    if (content['safety'] == null) content.remove('safety');
    final note = _note.text.trim();
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.post('/api/catalog/rules', {'domain': 'entrenamiento', 'content': content, 'changeNote': note.isEmpty ? null : note}) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, response['rules'] as Map<String, dynamic>);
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

  void _changed(VoidCallback change) => setState(() { change(); _error = null; });

  Widget _matrixSection(List<Map<String, dynamic>> approved) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final template in approved) {
      (groups['${template['objective']}|${template['level']}|${template['equipment']}'] ??= []).add(template);
    }
    return SectionCard(
      key: const Key('rules-matrix'),
      title: 'Rutinas que se recomiendan',
      subtitle: '${_matrix.length} ${_matrix.length == 1 ? 'combinación' : 'combinaciones'} con rutina',
      children: [
        Text('Marca la rutina aprobada que se recomienda para cada combinación de objetivo, nivel, equipo, categoría de IMC y división. Cada combinación lleva una sola rutina: marcar otra reemplaza la anterior.', style: Theme.of(context).textTheme.bodySmall),
        if (_dropped.isNotEmpty)
          Callout(
            key: const Key('rules-dropped'),
            icon: Icons.warning_amber_rounded,
            color: FitTokens.of(context).danger,
            child: Text('La versión ${widget.base?['version']} recomendaba rutinas que hoy no están aprobadas o ya no corresponden a su combinación, y no se incluyen: ${_dropped.join(', ')}.'),
          ),
        if (approved.isEmpty)
          const Callout(key: Key('rules-no-templates'), child: Text('Aún no hay rutinas aprobadas. Créalas y apruébalas en la pestaña Rutinas; sin ellas, las reglas no recomiendan ninguna.')),
        for (final MapEntry(key: group, value: templates) in groups.entries)
          ExpansionTile(
            key: Key('matrix-group-${group.replaceAll('|', '-')}'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: Text(group.split('|').indexed.map((entry) => [objectiveLabels, levelLabels, equipmentLabels][entry.$1][entry.$2]).join(' · ')),
            subtitle: Text('${templates.where((template) => _matrix[_templateCell(template)] == template['code']).length} de ${templates.length} marcadas'),
            children: [
              for (final template in templates)
                CheckboxListTile(
                  key: Key('matrix-${template['code']}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _matrix[_templateCell(template)] == template['code'],
                  title: Text(template['name'] as String),
                  subtitle: Text('${bmiCategoryLabels[template['bmiCategory']]} · ${splitLabels[template['split']]} · ${template['code']}'),
                  onChanged: (selected) => _changed(() => selected == true ? _matrix[_templateCell(template)] = template['code'] as String : _matrix.remove(_templateCell(template))),
                ),
            ],
          ),
      ],
    );
  }

  Widget _dropdown<T>(String key, String label, T value, Map<T, String> options, ValueChanged<T> onChanged) => DropdownButtonFormField<T>(
    key: Key(key),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(labelText: label, isDense: true),
    items: [for (final entry in options.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis))],
    onChanged: (value) => _changed(() => onChanged(value as T)),
  );

  Widget _splitSection() {
    final days = <int?, String>{null: 'Cualquiera', for (var day = 1; day <= 7; day++) day: '$day'};
    return SectionCard(
      key: const Key('rules-splits'),
      title: 'División de la semana',
      subtitle: 'Se aplica la primera condición que se cumple, de arriba hacia abajo.',
      children: [
        for (final (index, rule) in _splitRules.indexed)
          Container(
            key: Key('split-rule-${index + 1}'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: FitTokens.of(context).border)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('Condición ${index + 1}', style: const TextStyle(fontWeight: FontWeight.w700))),
                PopupMenuButton<String>(
                  key: Key('split-rule-menu-${index + 1}'),
                  tooltip: 'Mover o quitar',
                  onSelected: (value) {
                    if (value == 'remove') {
                      final removed = _splitRules[index];
                      _changed(() => _splitRules.removeAt(index));
                      WidgetsBinding.instance.addPostFrameCallback((_) => removed.reason.dispose());
                    } else {
                      final target = index + (value == 'up' ? -1 : 1);
                      _changed(() => _splitRules.insert(target, _splitRules.removeAt(index)));
                    }
                  },
                  itemBuilder: (context) => [
                    if (index > 0) const PopupMenuItem(value: 'up', child: Text('Subir')),
                    if (index < _splitRules.length - 1) const PopupMenuItem(value: 'down', child: Text('Bajar')),
                    const PopupMenuItem(value: 'remove', child: Text('Quitar')),
                  ],
                ),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Column(children: [
                  Row(children: [
                    Expanded(child: _dropdown<String?>('split-rule-level-${index + 1}', 'Nivel', rule.level, {null: 'Cualquiera', ...levelLabels}, (value) => rule.level = value)),
                    const SizedBox(width: 12),
                    Expanded(child: _dropdown<String>('split-rule-split-${index + 1}', 'División', rule.split, splitLabels, (value) => rule.split = value)),
                  ]),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(child: _dropdown<int?>('split-rule-min-${index + 1}', 'Desde (días)', rule.minDays, days, (value) => rule.minDays = value)),
                    const SizedBox(width: 12),
                    Expanded(child: _dropdown<int?>('split-rule-max-${index + 1}', 'Hasta (días)', rule.maxDays, days, (value) => rule.maxDays = value)),
                  ]),
                  TextField(
                    key: Key('split-rule-reason-${index + 1}'),
                    controller: rule.reason,
                    maxLength: 200,
                    maxLines: 2,
                    minLines: 1,
                    decoration: const InputDecoration(labelText: 'Motivo que ve la persona', isDense: true),
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ]),
              ),
            ]),
          ),
        if (_splitRules.length < 20)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(key: const Key('add-split-rule'), onPressed: () => _changed(() => _splitRules.add(_SplitRule())), icon: const Icon(Icons.add), label: const Text('Agregar condición')),
          ),
      ],
    );
  }

  Widget _focusSection() => SectionCard(
    key: const Key('rules-focus'),
    title: 'Grupos sugeridos por objetivo',
    subtitle: 'Se sugieren a quien arma su propia rutina, en el orden en que los marques.',
    children: [
      for (final MapEntry(key: objective, value: label) in objectiveLabels.entries) ...[
        Padding(padding: const EdgeInsets.only(top: 8, bottom: 4), child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final MapEntry(key: group, value: groupLabel) in muscleGroupLabels.entries)
            FilterChip(
              key: Key('focus-$objective-$group'),
              label: Text(_focus[objective]!.contains(group) ? '${_focus[objective]!.indexOf(group) + 1}. $groupLabel' : groupLabel),
              selected: _focus[objective]!.contains(group),
              showCheckmark: false,
              onSelected: (selected) => _changed(() => selected ? _focus[objective]!.add(group) : _focus[objective]!.remove(group)),
            ),
        ]),
      ],
    ],
  );

  Widget _safetySection() => SectionCard(
    key: const Key('rules-safety'),
    title: 'Seguridad según el IMC',
    subtitle: 'Opcional: cambia el objetivo con que se recomienda, evita ejercicios de alto impacto y agrega una orientación.',
    children: [
      for (final category in bmiLabels.keys)
        ExpansionTile(
          key: Key('safety-$category'),
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          maintainState: true,
          title: Text(bmiCategoryLabels[category]!),
          subtitle: Text([
            for (final MapEntry(key: from, value: to) in _adjust[category]!.entries) '${objectiveLabels[from]} → ${objectiveLabels[to]!.toLowerCase()}',
            if (_avoidHighImpact.contains(category)) 'sin alto impacto',
            if (_notices[category]!.text.trim().isNotEmpty) 'con orientación',
          ].join(' · ').ifEmpty('Sin ajustes')),
          children: [
            SwitchListTile(
              key: Key('avoid-impact-$category'),
              contentPadding: EdgeInsets.zero,
              title: const Text('No sugerir ejercicios de alto impacto'),
              value: _avoidHighImpact.contains(category),
              onChanged: (value) => _changed(() => value ? _avoidHighImpact.add(category) : _avoidHighImpact.remove(category)),
            ),
            for (final MapEntry(key: objective, value: objectiveLabel) in objectiveLabels.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _dropdown<String?>(
                  'adjust-$category-$objective',
                  'Si quiere ${objectiveLabel.toLowerCase()}, se recomienda para',
                  _adjust[category]![objective],
                  {null: 'El mismo objetivo', for (final MapEntry(key: other, value: otherLabel) in objectiveLabels.entries) if (other != objective) other: otherLabel},
                  (value) => value == null ? _adjust[category]!.remove(objective) : _adjust[category]![objective] = value,
                ),
              ),
            TextField(
              key: Key('notice-$category'),
              controller: _notices[category],
              maxLength: 300,
              maxLines: 3,
              minLines: 1,
              decoration: const InputDecoration(labelText: 'Orientación que ve la persona (opcional)', isDense: true),
              onChanged: (_) => setState(() => _error = null),
            ),
          ],
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final base = widget.base;
    return Scaffold(
      appBar: AppBar(title: const Text('Nueva versión de reglas')),
      body: SafeArea(
        child: Loader<List<Map<String, dynamic>>>(
          load: _loadTemplates,
          builder: (context, approved, reload) => PageList(
            maxWidth: 760,
            children: [
              const SizedBox(height: 8),
              Callout(
                key: const Key('rules-base-note'),
                margin: const EdgeInsets.only(bottom: 12),
                child: Text(base == null
                    ? 'Es la primera versión de las reglas de entrenamiento. Se guarda en borrador y orienta las recomendaciones cuando la apruebes.'
                    : 'Parte de la versión ${base['version']} (${{'draft': 'en borrador', 'approved': 'vigente', 'retired': 'retirada'}[base['status']]}). Se guarda como versión nueva en borrador; la vigente sigue orientando las recomendaciones hasta que apruebes esta.'),
              ),
              SectionCard(
                title: 'Nota de cambio',
                children: [
                  TextField(key: const Key('rules-note'), controller: _note, maxLines: 2, minLines: 1, decoration: const InputDecoration(labelText: 'Qué cambia respecto de la versión anterior', isDense: true)),
                ],
              ),
              _matrixSection(approved),
              _splitSection(),
              _focusSection(),
              _safetySection(),
              if (_error != null)
                KeyedSubtree(
                  key: _errorKey,
                  child: Callout(
                    key: const Key('rules-error'),
                    icon: Icons.error_outline,
                    color: Theme.of(context).colorScheme.error,
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Text(_error!),
                  ),
                ),
              FilledButton(key: const Key('save-rules'), onPressed: _busy ? null : _save, child: Text(_busy ? 'Guardando…' : 'Guardar borrador')),
            ],
          ),
        ),
      ),
    );
  }
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
