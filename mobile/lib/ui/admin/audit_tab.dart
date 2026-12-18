import 'dart:convert';

import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';
import 'accounts_tab.dart' show roleLabels;

const auditEntityLabels = {
  'user': 'Cuenta',
  'profile': 'Perfil',
  'consent': 'Consentimiento',
  'data_request': 'Solicitud de derechos',
  'plan': 'Rutina de un participante',
  'session': 'Sesión de entrenamiento',
  'exercise': 'Ejercicio',
  'template': 'Rutina del catálogo',
  'food': 'Alimento',
  'meal_plan': 'Pauta de alimentación',
  'rules': 'Reglas',
};

const auditActionLabels = {
  'user.registered': 'Participante registrado',
  'user.created': 'Cuenta del equipo creada',
  'user.updated': 'Rol o estado de una cuenta cambiado',
  'user.password_changed': 'Contraseña cambiada',
  'user.purged': 'Cuenta eliminada por inactividad',
  'session.opened': 'Inicio de sesión',
  'session.reuse_detected': 'Reutilización de un acceso vencido: sesión cerrada',
  'session.moved': 'Sesión cambiada de día',
  'profile.updated': 'Perfil actualizado',
  'consent.granted': 'Consentimiento otorgado',
  'consent.revoked': 'Consentimiento revocado',
  'datarequest.created': 'Solicitud de derechos recibida',
  'datarequest.extended': 'Prórroga aplicada a una solicitud',
  'datarequest.resolved': 'Solicitud de derechos resuelta',
  'datarequest.rejected': 'Solicitud de derechos rechazada',
  'plan.started': 'Rutina iniciada',
  'exercise.created': 'Ejercicio en borrador',
  'exercise.approved': 'Ejercicio aprobado',
  'exercise.retired': 'Ejercicio retirado',
  'template.created': 'Rutina del catálogo en borrador',
  'template.approved': 'Rutina del catálogo aprobada',
  'template.retired': 'Rutina del catálogo retirada',
  'food.created': 'Alimento en borrador',
  'food.approved': 'Alimento aprobado',
  'food.retired': 'Alimento retirado',
  'meal_plan.created': 'Pauta en borrador',
  'meal_plan.approved': 'Pauta aprobada',
  'meal_plan.retired': 'Pauta retirada',
  'rules.created': 'Reglas en borrador',
  'rules.approved': 'Reglas aprobadas',
  'restore.account_erased': 'Eliminación reaplicada tras restaurar un respaldo',
  'restore.account_blocked': 'Bloqueo reaplicado tras restaurar un respaldo',
  'restore.consent_revoked': 'Revocación reaplicada tras restaurar un respaldo',
};

const _periods = {'all': 'Todo', 'today': 'Hoy', '7': 'Últimos 7 días', '30': 'Últimos 30 días'};

String _two(int value) => value.toString().padLeft(2, '0');

/// Fecha para la API: «2026-11-04».
String isoDay(DateTime date) => '${date.year}-${_two(date.month)}-${_two(date.day)}';

/// Fecha como se escribe en Chile: «4-11-2026».
String chileanDay(DateTime date) => '${date.day}-${date.month}-${date.year}';

/// «4-11-2026», «04/11/2026» o «4.11.2026» → la fecha; null si no existe.
DateTime? parseChileanDate(String text) {
  final match = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})$').firstMatch(text.trim());
  if (match == null) return null;
  final day = int.parse(match[1]!), month = int.parse(match[2]!), year = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day ? date : null;
}

String _shortId(String id) => id.length > 8 ? id.substring(0, 8) : id;

/// Quién actuó: «Sistema» si no hubo actor; el correo solo para cuentas del equipo (la API lo omite para participantes).
String auditActor(Map<String, dynamic> event) {
  final id = event['actorId'] as String?;
  if (id == null) return 'Sistema';
  final role = roleLabels[event['actorRole']] ?? event['actorRole'] ?? 'Cuenta';
  return '$role · ${event['actorEmail'] ?? _shortId(id)}';
}

String auditEntity(Map<String, dynamic> event) {
  final type = event['entityType'] as String;
  final version = event['entityVersion'];
  final id = event['entityId'] as String?;
  return '${auditEntityLabels[type] ?? type}${version == null ? '' : ' v$version'}${id == null ? '' : ' · ${_shortId(id)}'}';
}

/// Nombres en español de las claves que la API guarda en el detalle; una clave nueva se muestra tal cual.
const _detailKeys = {
  'changed': 'cambió', 'role': 'rol', 'status': 'estado', 'purpose': 'finalidad', 'type': 'tipo', 'source': 'origen', 'template': 'plantilla',
  'sessions': 'sesiones programadas', 'replaced': 'reemplazó otra rutina', 'from': 'desde', 'to': 'hacia', 'notified': 'personas avisadas',
  'swaps': 'cambios de alimentos', 'reason': 'motivo', 'days': 'días', 'consents': 'consentimientos', 'via': 'vía',
};
const _statusLabels = {'active': 'activa', 'blocked': 'bloqueada', 'deleted': 'eliminada'};

/// Metadatos del evento en una línea: «rol: Preparador físico · estado: activa».
String auditDetail(Object? detail) {
  if (detail is! Map || detail.isEmpty) return '';
  String value(Object? item) => switch (item) {
    final String text when roleLabels.containsKey(text) => roleLabels[text]!,
    final String text when _statusLabels.containsKey(text) => _statusLabels[text]!,
    true => 'sí',
    false => 'no',
    null => '—',
    final List<Object?> list => list.map(value).join(', '),
    final Map<Object?, Object?> map => jsonEncode(map),
    _ => '$item',
  };
  return [for (final entry in detail.entries) '${_detailKeys[entry.key] ?? entry.key}: ${value(entry.value)}'].join(' · ');
}

/// Auditoría (CU-28): bitácora de solo lectura filtrable por entidad, período, actor y entidad concreta, de la más reciente a la
/// más antigua y por páginas.
class AuditTab extends StatefulWidget {
  const AuditTab({super.key, required this.api});
  final ApiClient api;

  @override
  State<AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<AuditTab> {
  static const _pageSize = 50;

  String? _entityType;
  ({String id, String label})? _actor;
  ({String id, String label})? _entity;
  String _period = 'all';
  DateTime? _from;
  DateTime? _to;

  List<Map<String, dynamic>> _events = const [];
  String? _nextBefore;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  /// Cada carga lleva un número: si los filtros cambian mientras espera, su respuesta se descarta.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  (DateTime, DateTime)? get _range {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return switch (_period) {
      'today' => (today, today),
      '7' => (today.subtract(const Duration(days: 6)), today),
      '30' => (today.subtract(const Duration(days: 29)), today),
      'custom' when _from != null && _to != null => (_from!, _to!),
      _ => null,
    };
  }

  Map<String, String> get _filters {
    final range = _range;
    return {
      'entityType': ?_entityType,
      'actorId': ?_actor?.id,
      'entityId': ?_entity?.id,
      if (range != null) ...{'from': isoDay(range.$1), 'to': isoDay(range.$2)},
    };
  }

  Future<void> _load({bool more = false}) async {
    final ticket = ++_request;
    if (more) {
      setState(() => _loadingMore = true);
    } else if (!_loading || _error != null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final query = Uri(queryParameters: {..._filters, 'limit': '$_pageSize', if (more) 'before': ?_nextBefore}).query;
      final data = await widget.api.get('/api/admin/audit?$query') as Map<String, dynamic>;
      if (!mounted || ticket != _request) return;
      final events = (data['events'] as List).cast<Map<String, dynamic>>();
      setState(() {
        _events = more ? [..._events, ...events] : events;
        _nextBefore = data['nextBefore'] as String?;
        _loading = false;
        _loadingMore = false;
      });
    } catch (error) {
      if (!mounted || ticket != _request) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!more) _error = error;
      });
      if (more) showMessage(context, errorText(error));
    }
  }

  void _apply(VoidCallback change) {
    setState(change);
    _load();
  }

  Future<void> _pickPeriod() async {
    final from = TextEditingController(text: _from == null ? '' : chileanDay(_from!));
    final to = TextEditingController(text: _to == null ? '' : chileanDay(_to!));
    String? error;
    final chosen = await showDialog<(DateTime, DateTime)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Elegir período'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(key: const Key('period-from'), controller: from, keyboardType: TextInputType.datetime, decoration: const InputDecoration(labelText: 'Desde (dd-mm-aaaa)')),
            TextField(key: const Key('period-to'), controller: to, keyboardType: TextInputType.datetime, decoration: const InputDecoration(labelText: 'Hasta (dd-mm-aaaa)')),
            const SizedBox(height: 8),
            Text('Ambos días se incluyen completos.', style: Theme.of(context).textTheme.bodySmall),
            if (error != null) ...[
              const SizedBox(height: 8),
              Text(error!, key: const Key('period-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancelar')),
            FilledButton(
              key: const Key('apply-period'),
              onPressed: () {
                final start = parseChileanDate(from.text), end = parseChileanDate(to.text);
                if (start == null || end == null) {
                  setDialog(() => error = 'Escribe ambas fechas como dd-mm-aaaa, por ejemplo 4-11-2026.');
                } else if (start.isAfter(end)) {
                  setDialog(() => error = 'La fecha «desde» no puede ser posterior a «hasta».');
                } else {
                  Navigator.pop(dialogContext, (start, end));
                }
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    _apply(() {
      _period = 'custom';
      _from = chosen.$1;
      _to = chosen.$2;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final custom = _period == 'custom' && _from != null && _to != null;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('La bitácora es de solo lectura: no se modifica ni se borra, y no guarda contraseñas, tokens ni datos de salud.', style: text.bodySmall),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            key: const Key('audit-entity'),
            isExpanded: true,
            initialValue: _entityType,
            decoration: const InputDecoration(labelText: 'Entidad', isDense: true),
            items: [
              const DropdownMenuItem(value: null, child: Text('Todas')),
              for (final entry in auditEntityLabels.entries) DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) => _apply(() => _entityType = value),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final entry in _periods.entries)
              ChoiceChip(key: Key('period-${entry.key}'), label: Text(entry.value), selected: _period == entry.key, onSelected: (_) => _apply(() => _period = entry.key)),
            ChoiceChip(
              key: const Key('period-custom'),
              avatar: const Icon(Icons.date_range, size: 18),
              label: Text(custom ? '${chileanDay(_from!)} al ${chileanDay(_to!)}' : 'Otro período…'),
              selected: custom,
              onSelected: (_) => _pickPeriod(),
            ),
          ]),
          if (_actor != null || _entity != null) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 4, children: [
              if (_actor != null)
                InputChip(key: const Key('actor-filter'), avatar: const Icon(Icons.person_outline, size: 18), label: Text('Actor: ${_actor!.label}'), onDeleted: () => _apply(() => _actor = null)),
              if (_entity != null)
                InputChip(key: const Key('entity-filter'), avatar: const Icon(Icons.history, size: 18), label: Text('Historial: ${_entity!.label}'), onDeleted: () => _apply(() => _entity = null)),
            ]),
          ],
          const SizedBox(height: 12),
          if (_loading)
            const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator(key: Key('audit-loading'))))
          else if (_error != null)
            EmptyState(
              icon: Icons.cloud_off,
              color: Theme.of(context).colorScheme.error,
              title: 'No pudimos cargar la auditoría',
              message: Text(errorText(_error!)),
              action: FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Reintentar')),
            )
          else if (_events.isEmpty)
            const EmptyState(key: Key('audit-empty'), icon: Icons.history, title: 'No hay eventos para estos filtros', message: Text('Prueba con otro período o quita algún filtro.'))
          else ...[
            for (final event in _events)
              _AuditEventCard(
                event: event,
                onActor: () => _apply(() => _actor = (id: event['actorId'] as String, label: auditActor(event))),
                onEntity: () => _apply(() => _entity = (id: event['entityId'] as String, label: auditEntity(event))),
              ),
            if (_nextBefore != null)
              Center(
                child: _loadingMore
                    ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())
                    : OutlinedButton.icon(key: const Key('audit-more'), onPressed: () => _load(more: true), icon: const Icon(Icons.expand_more), label: const Text('Ver eventos anteriores')),
              ),
          ],
        ],
      ),
    );
  }
}

class _AuditEventCard extends StatelessWidget {
  const _AuditEventCard({required this.event, required this.onActor, required this.onEntity});
  final Map<String, dynamic> event;
  final VoidCallback onActor;
  final VoidCallback onEntity;

  @override
  Widget build(BuildContext context) {
    final action = event['action'] as String;
    final detail = auditDetail(event['detail']);
    final muted = FitTokens.of(context).muted;
    return Card(
      child: ListTile(
        key: Key('audit-${event['id']}'),
        title: Text(auditActionLabels[action] ?? action),
        subtitle: Text.rich(TextSpan(children: [
          TextSpan(text: '${formatDateTime(event['occurredAt'] as String)} · $action\n', style: TextStyle(color: muted, fontSize: 12)),
          TextSpan(text: 'Por: ${auditActor(event)}\n'),
          TextSpan(text: auditEntity(event)),
          if (detail.isNotEmpty) TextSpan(text: '\n$detail', style: TextStyle(color: muted, fontSize: 12)),
        ])),
        isThreeLine: true,
        trailing: event['actorId'] == null && event['entityId'] == null
            ? null
            : PopupMenuButton<String>(
                key: Key('audit-actions-${event['id']}'),
                tooltip: 'Filtrar',
                onSelected: (value) => value == 'actor' ? onActor() : onEntity(),
                itemBuilder: (context) => [
                  if (event['actorId'] != null) const PopupMenuItem(value: 'actor', child: Text('Ver solo este actor')),
                  if (event['entityId'] != null) const PopupMenuItem(value: 'entity', child: Text('Ver el historial de esta entidad')),
                ],
              ),
      ),
    );
  }
}
