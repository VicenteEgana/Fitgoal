import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';

class _Line {
  _Line({required this.code, required this.name, required String prescription, this.approved = true}) : prescription = TextEditingController(text: prescription);
  final String code;
  final String name;
  final bool approved;
  final TextEditingController prescription;
}

class _Session {
  _Session({String label = '', List<_Line>? lines}) : label = TextEditingController(text: label), lines = lines ?? [];
  final TextEditingController label;
  final List<_Line> lines;
}

/// Mensaje tras guardar una rutina en borrador, con la versión que le asignó la API.
String savedTemplateMessage(Map<String, dynamic> created) => 'Rutina guardada como borrador (versión ${created['version']}). Revísala y apruébala para publicarla.';

/// Redactar una rutina del catálogo (CU-22): a quién se dirige, cómo organiza la semana y sus sesiones, con ejercicios aprobados
/// y la indicación de cada uno. Se guarda en borrador; el preparador la revisa y la aprueba en la lista de rutinas.
/// Con [seed] (el detalle de una rutina) parte de ella: con el mismo código se guarda como versión nueva; con otro, como rutina nueva.
class TemplateEditorScreen extends StatefulWidget {
  const TemplateEditorScreen({super.key, required this.api, this.seed});
  final ApiClient api;
  final Map<String, dynamic>? seed;

  @override
  State<TemplateEditorScreen> createState() => _TemplateEditorScreenState();
}

class _TemplateEditorScreenState extends State<TemplateEditorScreen> {
  static const _durations = [20, 30, 45, 60];
  late final Map<String, dynamic> _seed = widget.seed ?? const {};
  late final _name = TextEditingController(text: _seed['name'] as String? ?? '');
  late final _code = TextEditingController(text: _seed['code'] as String? ?? '');
  late final _summary = TextEditingController(text: _seed['summary'] as String? ?? '');
  late String _objective = _seed['objective'] as String? ?? 'bajar';
  late String _level = _seed['level'] as String? ?? 'principiante';
  late String _equipment = _seed['equipment'] as String? ?? 'sin_equipo';
  late String _category = _seed['bmiCategory'] as String? ?? 'general';
  late String _split = _seed['split'] as String? ?? 'full_body';
  late int _minDays = _seed['minDays'] as int? ?? 2;
  late int _maxDays = _seed['maxDays'] as int? ?? 3;
  late int _minutes = _seed['sessionMinutes'] as int? ?? 30;
  late int _weeks = _seed['weeks'] as int? ?? 4;
  late final List<_Session> _sessions = [
    for (final session in ((_seed['sessions'] as List?) ?? const []).cast<Map<String, dynamic>>())
      _Session(label: session['label'] as String, lines: [
        for (final exercise in (session['exercises'] as List).cast<Map<String, dynamic>>())
          _Line(code: exercise['code'] as String, name: exercise['name'] as String, prescription: exercise['prescription'] as String, approved: exercise['status'] == 'approved'),
      ]),
  ];
  String? _error;
  bool _busy = false;
  final _errorKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (_sessions.isEmpty) _sessions.add(_Session());
  }

  @override
  void dispose() {
    for (final controller in [_name, _code, _summary]) {
      controller.dispose();
    }
    for (final session in _sessions) {
      session.label.dispose();
      for (final line in session.lines) {
        line.prescription.dispose();
      }
    }
    super.dispose();
  }

  Future<void> _add(_Session session) async {
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CatalogExercisePicker(api: widget.api, excluded: session.lines.map((line) => line.code).toSet()),
    );
    if (picked == null) return;
    setState(() {
      session.lines.add(_Line(code: picked['code'] as String, name: picked['name'] as String, prescription: picked['defaultPrescription'] as String));
      _error = null;
    });
  }

  void _move(_Session session, int position, int delta) {
    final target = position + delta;
    if (target < 0 || target >= session.lines.length) return;
    setState(() => session.lines.insert(target, session.lines.removeAt(position)));
  }

  void _removeLine(_Session session, int position) {
    final line = session.lines[position];
    setState(() => session.lines.removeAt(position));
    WidgetsBinding.instance.addPostFrameCallback((_) => line.prescription.dispose());
  }

  void _removeSession(_Session session) {
    setState(() => _sessions.remove(session));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      session.label.dispose();
      for (final line in session.lines) {
        line.prescription.dispose();
      }
    });
  }

  Future<void> _save() async {
    setState(() { _busy = true; _error = null; });
    try {
      final response = await widget.api.post('/api/catalog/templates', {
        'code': _code.text.trim(),
        'name': _name.text.trim(),
        'summary': _summary.text.trim(),
        'objective': _objective,
        'level': _level,
        'equipment': _equipment,
        'bmiCategory': _category,
        'split': _split,
        'minDays': _minDays,
        'maxDays': _maxDays,
        'sessionMinutes': _minutes,
        'weeks': _weeks,
        'sessions': [
          for (final (index, session) in _sessions.indexed)
            {
              'sessionNo': index + 1,
              'label': session.label.text.trim(),
              'exercises': [for (final line in session.lines) {'code': line.code, 'prescription': line.prescription.text.trim()}],
            },
        ],
      }) as Map<String, dynamic>;
      if (mounted) Navigator.pop(context, response['template'] as Map<String, dynamic>);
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

  Widget _dropdown<T>(String key, String label, T value, Map<T, String> options, ValueChanged<T> onChanged, {String? helper}) => DropdownButtonFormField<T>(
    key: Key(key),
    isExpanded: true,
    initialValue: value,
    decoration: InputDecoration(labelText: label, helperText: helper, helperMaxLines: 2),
    items: [for (final entry in options.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis))],
    onChanged: (value) => setState(() { onChanged(value as T); _error = null; }),
  );

  Widget _pair(Widget first, Widget second) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: first), const SizedBox(width: 12), Expanded(child: second)]),
  );

  Widget _line(_Session session, int sessionNo, int position) {
    final line = session.lines[position];
    final tokens = FitTokens.of(context);
    return Padding(
      key: Key('exercise-line-$sessionNo-${position + 1}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 30,
          height: 30,
          margin: const EdgeInsets.only(top: 4, right: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: tokens.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(9)),
          child: Text('${position + 1}', style: TextStyle(fontWeight: FontWeight.w800, color: tokens.accent, fontFeatures: tabularFigures)),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            if (!line.approved) Text('Ejercicio sin aprobar: apruébalo antes de aprobar la rutina.', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 10),
            TextField(
              key: Key('prescription-$sessionNo-${position + 1}'),
              controller: line.prescription,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Indicación', hintText: 'Por ejemplo, 3 series de 10 repeticiones', isDense: true, counterText: ''),
              onChanged: (_) => setState(() => _error = null),
            ),
          ]),
        ),
        PopupMenuButton<String>(
          key: Key('exercise-menu-$sessionNo-${position + 1}'),
          tooltip: 'Mover o quitar',
          onSelected: (value) {
            if (value == 'remove') {
              _removeLine(session, position);
            } else {
              _move(session, position, value == 'up' ? -1 : 1);
            }
          },
          itemBuilder: (context) => [
            if (position > 0) const PopupMenuItem(value: 'up', child: Text('Subir')),
            if (position < session.lines.length - 1) const PopupMenuItem(value: 'down', child: Text('Bajar')),
            const PopupMenuItem(value: 'remove', child: Text('Quitar')),
          ],
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final seedName = widget.seed?['name'] as String?;
    return Scaffold(
      appBar: AppBar(title: Text(widget.seed == null ? 'Nueva rutina' : 'Rutina a partir de otra')),
      body: SafeArea(
        child: PageList(
          maxWidth: 760,
          children: [
            const SizedBox(height: 8),
            if (seedName != null)
              Callout(
                key: const Key('template-seed-note'),
                margin: const EdgeInsets.only(bottom: 12),
                child: Text('Partes de «$seedName» (versión ${widget.seed!['version']}). Con el mismo código se guarda como versión nueva de esa rutina; con otro código, como rutina nueva. La rutina original no cambia.'),
              ),
            SectionCard(
              title: 'Datos de la rutina',
              children: [
                TextField(key: const Key('template-name'), controller: _name, maxLength: 80, decoration: const InputDecoration(labelText: 'Nombre', hintText: 'Por ejemplo, Full body · Bajar de peso · Principiante')),
                TextField(
                  key: const Key('template-code'),
                  controller: _code,
                  decoration: const InputDecoration(labelText: 'Código (minúsculas, números y guiones)', helperText: 'Si el código ya existe, se guarda como versión nueva de esa rutina.'),
                ),
                const SizedBox(height: 8),
                TextField(key: const Key('template-summary'), controller: _summary, maxLength: 200, maxLines: 3, minLines: 2, decoration: const InputDecoration(labelText: 'Resumen: para quién es y qué incluye')),
              ],
            ),
            SectionCard(
              title: 'Para quién es',
              subtitle: 'Las reglas recomiendan cada rutina a quienes tienen este objetivo, nivel, equipo y categoría de IMC.',
              children: [
                _pair(
                  _dropdown('template-objective', 'Objetivo', _objective, objectiveLabels, (value) => _objective = value),
                  _dropdown('template-level', 'Nivel', _level, levelLabels, (value) => _level = value),
                ),
                _pair(
                  _dropdown('template-equipment', 'Equipo', _equipment, equipmentLabels, (value) => _equipment = value),
                  _dropdown('template-category', 'Categoría de IMC', _category, bmiCategoryLabels, (value) => _category = value),
                ),
                if (_category == 'general') const HintLine('«General» es para quien no informa su estatura y peso: conviene que sea de bajo impacto.'),
              ],
            ),
            SectionCard(
              title: 'Semana',
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _dropdown('template-split', 'División', _split, splitLabels, (value) => _split = value, helper: splitDescriptions[_split]),
                ),
                _pair(
                  _dropdown('template-min-days', 'Mínimo de días', _minDays, {for (var day = 1; day <= 7; day++) day: '$day'}, (value) => _minDays = value),
                  _dropdown('template-max-days', 'Máximo de días', _maxDays, {for (var day = 1; day <= 7; day++) day: '$day'}, (value) => _maxDays = value),
                ),
                _pair(
                  _dropdown('template-minutes', 'Minutos por sesión', _minutes, {for (final minutes in _durations) minutes: '$minutes min'}, (value) => _minutes = value),
                  _dropdown('template-weeks', 'Semanas', _weeks, {for (var week = 1; week <= 12; week++) week: '$week'}, (value) => _weeks = value),
                ),
              ],
            ),
            for (final (index, session) in _sessions.indexed)
              SectionCard(
                key: Key('template-session-${index + 1}'),
                title: 'Sesión ${index + 1}',
                subtitle: session.lines.isEmpty ? 'Sin ejercicios' : '${session.lines.length} ${session.lines.length == 1 ? 'ejercicio' : 'ejercicios'}',
                trailing: _sessions.length > 1
                    ? IconButton(key: Key('remove-session-${index + 1}'), icon: const Icon(Icons.delete_outline), tooltip: 'Quitar la sesión', onPressed: () => _removeSession(session))
                    : null,
                children: [
                  TextField(
                    key: Key('session-name-${index + 1}'),
                    controller: session.label,
                    maxLength: 40,
                    decoration: const InputDecoration(labelText: 'Nombre de la sesión', hintText: 'Por ejemplo, Tren superior A', isDense: true),
                    onChanged: (_) => setState(() => _error = null),
                  ),
                  for (var position = 0; position < session.lines.length; position++) _line(session, index + 1, position),
                  if (session.lines.length < 20)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(key: Key('add-exercise-${index + 1}'), onPressed: () => _add(session), icon: const Icon(Icons.add), label: const Text('Agregar ejercicio')),
                    ),
                ],
              ),
            if (_sessions.length < 7)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: OutlinedButton.icon(key: const Key('add-session'), onPressed: () => setState(() => _sessions.add(_Session())), icon: const Icon(Icons.add), label: const Text('Agregar sesión')),
              ),
            if (_error != null)
              KeyedSubtree(
                key: _errorKey,
                child: Callout(
                  key: const Key('template-error'),
                  icon: Icons.error_outline,
                  color: Theme.of(context).colorScheme.error,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Text(_error!),
                ),
              ),
            FilledButton(key: const Key('save-template'), onPressed: _busy ? null : _save, child: Text(_busy ? 'Guardando…' : 'Guardar borrador')),
            const SizedBox(height: 8),
            Text('La rutina queda en borrador: nadie la ve hasta que la apruebes en la lista de rutinas.', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

/// Elegir un ejercicio aprobado del catálogo, con búsqueda por nombre y filtro por grupo.
class _CatalogExercisePicker extends StatefulWidget {
  const _CatalogExercisePicker({required this.api, required this.excluded});
  final ApiClient api;
  final Set<String> excluded;

  @override
  State<_CatalogExercisePicker> createState() => _CatalogExercisePickerState();
}

class _CatalogExercisePickerState extends State<_CatalogExercisePicker> {
  String? _group;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Agregar ejercicio'),
      content: SizedBox(
        width: double.maxFinite,
        height: 460,
        child: Loader<List<Map<String, dynamic>>>(
          load: () async => ((await widget.api.get('/api/catalog/exercises') as Map)['exercises'] as List).cast<Map<String, dynamic>>().where((exercise) => exercise['status'] == 'approved').toList(),
          builder: (context, approved, reload) {
            final query = _query.trim().toLowerCase();
            final exercises = approved.where((exercise) =>
                !widget.excluded.contains(exercise['code']) && (_group == null || exercise['muscleGroup'] == _group) &&
                (query.isEmpty || (exercise['name'] as String).toLowerCase().contains(query))).toList();
            return ListView(
              children: [
                Text('Solo se ofrecen ejercicios aprobados. Al agregarlo se copia su indicación sugerida, que puedes ajustar.', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('picker-search'),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar', isDense: true),
                  onChanged: (value) => setState(() => _query = value),
                ),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    FilterChip(key: const Key('picker-group-all'), label: const Text('Todos'), selected: _group == null, onSelected: (_) => setState(() => _group = null)),
                    for (final entry in muscleGroupLabels.entries) ...[
                      const SizedBox(width: 6),
                      FilterChip(key: Key('picker-group-${entry.key}'), label: Text(entry.value), selected: _group == entry.key, onSelected: (_) => setState(() => _group = entry.key)),
                    ],
                  ]),
                ),
                if (approved.isEmpty)
                  const Padding(padding: EdgeInsets.all(16), child: Text('Aún no hay ejercicios aprobados. Créalos y apruébalos en la pestaña Ejercicios.', key: Key('picker-empty')))
                else if (exercises.isEmpty)
                  const Padding(padding: EdgeInsets.all(16), child: Text('No hay más ejercicios con ese filtro.')),
                for (final exercise in exercises)
                  ListTile(
                    key: Key('pick-${exercise['code']}'),
                    leading: Icon(muscleGroupIcons[exercise['muscleGroup']], size: 20),
                    title: Text(exercise['name'] as String),
                    subtitle: Text('${muscleGroupLabels[exercise['muscleGroup']]} · ${exercise['defaultPrescription']}${exercise['highImpact'] == true ? ' · alto impacto' : ''}'),
                    onTap: () => Navigator.pop(context, exercise),
                  ),
              ],
            );
          },
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar'))],
    );
  }
}
