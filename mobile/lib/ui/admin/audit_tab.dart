import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../common.dart';
import 'accounts_tab.dart' show accountStatusLabels;

const auditEntityLabels = {
  'user': 'Cuenta',
  'profile': 'Perfil',
  'consent': 'Consentimiento',
  'data_request': 'Solicitud de derechos',
  'plan': 'Rutina de un participante',
  'session': 'Sesión de entrenamiento',
  'template': 'Rutina del catálogo',
  'exercise': 'Ejercicio',
  'rules': 'Reglas',
  'meal_plan': 'Pauta',
  'food': 'Alimento',
};

const auditActionLabels = {
  'user.registered': 'Cuenta registrada',
  'user.created': 'Cuenta creada por administración',
  'user.updated': 'Rol o estado de la cuenta cambiado',
  'user.password_changed': 'Contraseña cambiada',
  'user.purged': 'Cuenta eliminada por plazo de conservación',
  'session.opened': 'Inicio de sesión',
  'session.reuse_detected': 'Reuso de una sesión detectado',
  'session.moved': 'Sesión cambiada de día',
  'profile.updated': 'Perfil actualizado',
  'consent.granted': 'Consentimiento otorgado',
  'consent.revoked': 'Consentimiento revocado',
  'plan.started': 'Rutina iniciada',
  'template.created': 'Rutina del catálogo creada',
  'template.approved': 'Rutina del catálogo aprobada',
  'template.retired': 'Rutina del catálogo retirada',
  'exercise.created': 'Ejercicio creado',
  'exercise.approved': 'Ejercicio aprobado',
  'exercise.retired': 'Ejercicio retirado',
  'rules.created': 'Reglas creadas',
  'rules.approved': 'Reglas aprobadas',
  'meal_plan.created': 'Pauta creada',
  'meal_plan.approved': 'Pauta aprobada',
  'meal_plan.retired': 'Pauta retirada',
  'food.created': 'Alimento creado',
  'food.approved': 'Alimento aprobado',
  'food.retired': 'Alimento retirado',
  'datarequest.created': 'Solicitud de derechos recibida',
  'datarequest.extended': 'Prórroga de una solicitud',
  'datarequest.resolved': 'Solicitud de derechos resuelta',
  'datarequest.rejected': 'Solicitud de derechos rechazada',
  'restore.account_erased': 'Eliminación reaplicada tras una restauración',
  'restore.account_blocked': 'Bloqueo reaplicado tras una restauración',
  'restore.consent_revoked': 'Revocación reaplicada tras una restauración',
};

const _detailLabels = {
  'role': 'rol', 'status': 'estado', 'type': 'tipo', 'consents': 'consentimientos', 'template': 'rutina', 'source': 'origen',
  'from': 'desde', 'to': 'hasta', 'purpose': 'finalidad', 'reason': 'motivo', 'motivo': 'motivo', 'days': 'días', 'via': 'vía',
};

/// Una entidad concreta por la que se filtra la auditoría (por ejemplo, la cuenta desde la que se abrió).
typedef AuditEntity = ({String type, String id, String label});

/// Auditoría (CU-28): la bitácora «entidad.verbo», de la más reciente a la más antigua, con filtros por entidad, actor y acción.
class AuditTab extends StatefulWidget {
  const AuditTab({super.key, required this.api, this.entity});
  final ApiClient api;
  final AuditEntity? entity;

  @override
  State<AuditTab> createState() => _AuditTabState();
}

class _AuditTabState extends State<AuditTab> {
  late String? _entityType = widget.entity?.type;
  late AuditEntity? _entity = widget.entity;
  String? _actorId;
  String? _action;
  int _limit = 100;
  Future<List<Map<String, dynamic>>>? _people;

  Future<({List<Map<String, dynamic>> events, Map<String, Map<String, dynamic>> people})> _load() async {
    // Las cuentas sirven para mostrar el correo de quien actuó y para elegir un actor del equipo.
    _people ??= widget.api.get('/api/admin/users').then((data) => ((data as Map)['users'] as List).cast<Map<String, dynamic>>());
    final query = {
      'entityType': ?_entityType,
      'entityId': ?_entity?.id,
      'actorId': ?_actorId,
      'action': ?_action,
      'limit': '$_limit',
    };
    final events = ((await widget.api.get(Uri(path: '/api/admin/audit', queryParameters: query).toString()) as Map)['events'] as List).cast<Map<String, dynamic>>();
    final people = await _people!.catchError((_) => <Map<String, dynamic>>[]);
    return (events: events, people: {for (final person in people) person['id'] as String: person});
  }

  void _filter(void Function() change, Future<void> Function() reload) {
    setState(() {
      change();
      _limit = 100;
    });
    reload();
  }

  String _actor(Map<String, dynamic> event, Map<String, Map<String, dynamic>> people) {
    final id = event['actorId'] as String?;
    if (id == null) return 'Sistema';
    final email = people[id]?['email'] as String?;
    final role = roleLabels[event['actorRole']] ?? event['actorRole'];
    return email == null ? '$role (cuenta ${id.substring(0, 8)})' : '$email ($role)';
  }

  /// El correo si la entidad es una cuenta conocida; si no, el comienzo de su identificador.
  String _entityName(Map<String, dynamic> event, Map<String, Map<String, dynamic>> people) {
    final id = event['entityId'] as String;
    return (event['entityType'] == 'user' ? (people[id]?['email'] as String?) : null) ?? id.substring(0, 8);
  }

  String _entityText(Map<String, dynamic> event, Map<String, Map<String, dynamic>> people) {
    final type = event['entityType'] as String;
    final label = auditEntityLabels[type] ?? type;
    if (event['entityId'] == null) return label;
    final version = event['entityVersion'] == null ? '' : ', versión ${event['entityVersion']}';
    return '$label ${_entityName(event, people)}$version';
  }

  String? _detail(Object? detail) {
    if (detail is! Map || detail.isEmpty) return null;
    String value(String key, Object? item) => switch (item) {
          List list => list.join(', '),
          String text when key == 'role' => roleLabels[text] ?? text,
          String text when key == 'status' => accountStatusLabels[text] ?? text,
          _ => '$item',
        };
    return [for (final MapEntry(:key, value: item) in detail.entries) if (item != null) '${_detailLabels[key] ?? key}: ${value(key as String, item)}'].join(' · ');
  }

  Widget _filters(Map<String, Map<String, dynamic>> people, Future<void> Function() reload) {
    final staff = [for (final person in people.values) if (person['role'] != 'user' && person['email'] != null) person];
    final chips = [
      if (_entity != null)
        InputChip(key: const Key('audit-entity-chip'), label: Text('${auditEntityLabels[_entity!.type] ?? _entity!.type}: ${_entity!.label}'), onDeleted: () => _filter(() => _entity = null, reload)),
      if (_action != null)
        InputChip(key: const Key('audit-action-chip'), label: Text('Acción: ${auditActionLabels[_action] ?? _action}'), onDeleted: () => _filter(() => _action = null, reload)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 12, runSpacing: 8, children: [
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            key: const Key('audit-entity-type'),
            isExpanded: true,
            initialValue: _entityType,
            decoration: const InputDecoration(labelText: 'Entidad'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Todas')),
              for (final MapEntry(key: type, value: label) in auditEntityLabels.entries) DropdownMenuItem(value: type, child: Text(label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) => _filter(() {
              _entityType = value;
              if (_entity?.type != value) _entity = null;
            }, reload),
          ),
        ),
        SizedBox(
          width: 240,
          child: DropdownButtonFormField<String?>(
            key: const Key('audit-actor'),
            isExpanded: true,
            initialValue: _actorId,
            decoration: const InputDecoration(labelText: 'Quién actuó'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Cualquiera')),
              for (final person in staff) DropdownMenuItem(value: person['id'] as String, child: Text(person['email'] as String, overflow: TextOverflow.ellipsis)),
              // Un participante elegido desde un evento también queda como opción, para que el filtro se vea.
              if (_actorId != null && !staff.any((person) => person['id'] == _actorId))
                DropdownMenuItem(value: _actorId, child: Text(people[_actorId]?['email'] as String? ?? 'Cuenta ${_actorId!.substring(0, 8)}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (value) => _filter(() => _actorId = value, reload),
          ),
        ),
      ]),
      if (chips.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 8, children: chips)),
    ]);
  }

  Widget _event(Map<String, dynamic> event, Map<String, Map<String, dynamic>> people, Future<void> Function() reload) {
    final action = event['action'] as String;
    final detail = _detail(event['detail']);
    final entityId = event['entityId'] as String?;
    final actorId = event['actorId'] as String?;
    return Card(
      child: ListTile(
        key: Key('audit-event-${event['id']}'),
        title: Text(auditActionLabels[action] ?? action),
        subtitle: Text(
          '${formatDateTime(event['occurredAt'] as String)} · $action\n'
          'Por ${_actor(event, people)}\n'
          '${_entityText(event, people)}${detail == null ? '' : '\n$detail'}',
        ),
        isThreeLine: true,
        trailing: PopupMenuButton<String>(
          key: Key('audit-event-menu-${event['id']}'),
          tooltip: 'Filtrar por este evento',
          onSelected: (choice) => _filter(() {
            switch (choice) {
              case 'action':
                _action = action;
              case 'actor':
                _actorId = actorId;
              case 'entity':
                _entityType = event['entityType'] as String;
                _entity = (type: _entityType!, id: entityId!, label: _entityName(event, people));
            }
          }, reload),
          itemBuilder: (context) => [
            const PopupMenuItem(value: 'action', child: Text('Solo esta acción')),
            if (actorId != null) const PopupMenuItem(value: 'actor', child: Text('Solo quien actuó')),
            if (entityId != null) const PopupMenuItem(value: 'entity', child: Text('Solo esta entidad')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Loader<({List<Map<String, dynamic>> events, Map<String, Map<String, dynamic>> people})>(
      keepPrevious: true,
      load: _load,
      builder: (context, data, reload) => PageList(
        maxWidth: 860,
        children: [
          const SizedBox(height: 12),
          _filters(data.people, reload),
          const SizedBox(height: 8),
          Text(
            'Bitácora de solo anexado: registra quién hizo qué y sobre qué, sin contraseñas, tokens ni datos de salud. Los más recientes primero.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          if (data.events.isEmpty)
            const EmptyState(key: Key('audit-empty'), icon: Icons.history, title: 'No hay eventos con estos filtros', message: Text('Quita algún filtro para ver más.')),
          for (final event in data.events) _event(event, data.people, reload),
          if (data.events.length >= _limit && _limit < 500)
            TextButton(
              key: const Key('audit-more'),
              onPressed: () {
                setState(() => _limit = 500);
                reload();
              },
              child: const Text('Mostrar más eventos (hasta 500)'),
            ),
        ],
      ),
    );
  }
}
