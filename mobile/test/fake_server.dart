import 'dart:convert';

import 'package:fitgoal/api/api_client.dart';
import 'package:fitgoal/api/token_store.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';

class FakeResponse {
  FakeResponse(this.status, this.body);
  final int status;
  final Object? body;
}

typedef Handler = Object? Function(Request request, Map<String, dynamic>? body);

/// Servidor falso sobre MockClient: registra cada llamada y responde según la ruta.
class FakeServer {
  final Map<String, Handler> routes = {};
  final List<({String method, String path, Map<String, String> query, Map<String, dynamic>? body})> calls = [];

  late final MockClient client = MockClient((request) async {
    final key = '${request.method} ${request.url.path}';
    final decoded = request.body.isEmpty ? null : jsonDecode(request.body) as Map<String, dynamic>;
    calls.add((method: request.method, path: request.url.path, query: request.url.queryParameters, body: decoded));
    final handler = routes[key];
    const headers = {'content-type': 'application/json; charset=utf-8'};
    if (handler == null) {
      return Response(jsonEncode({'error': {'code': 'NOT_FOUND', 'message': 'Ruta sin definir en la prueba: $key'}}), 404, headers: headers);
    }
    final result = handler(request, decoded);
    if (result is FakeResponse) return Response(jsonEncode(result.body), result.status, headers: headers);
    return Response(jsonEncode(result ?? {}), 200, headers: headers);
  });

  void on(String method, String path, Handler handler) => routes['$method $path'] = handler;
  void get(String path, Object? body) => on('GET', path, (_, _) => body);
  Iterable<({String method, String path, Map<String, String> query, Map<String, dynamic>? body})> calledTo(String method, String path) => calls.where((call) => call.method == method && call.path == path);

  ApiClient api({TokenStore? tokens}) => ApiClient(baseUrl: 'http://test', client: client, tokens: tokens ?? MemoryTokenStore());
}

Map<String, dynamic> session(String role, {bool fictitious = false, String access = 'access-1', String refresh = 'refresh-1'}) => {
  'accessToken': access,
  'refreshToken': refresh,
  'expiresInSeconds': 900,
  'user': {'id': 'u-1', 'email': '$role@prueba.cl', 'role': role, 'isFictitious': fictitious},
};

Map<String, dynamic> error(String code, String message) => {'error': {'code': code, 'message': message}};

/// Catálogo profesional en memoria: rutinas y pautas (lista, detalle, creación, aprobación y retiro), ejercicios y alimentos
/// (lista) y reglas (lista, creación y aprobación), como la API: una versión nueva por código o ámbito, en borrador, y aprobar
/// retira la aprobada anterior. No valida los cuerpos: las pruebas de validación reemplazan la ruta con [FakeServer.on].
class FakeCatalog {
  FakeCatalog(
    this.server, {
    List<Map<String, dynamic>> templates = const [],
    Map<String, List<Map<String, dynamic>>> sessions = const {},
    List<Map<String, dynamic>> exercises = const [],
    List<Map<String, dynamic>> rules = const [],
    List<Map<String, dynamic>> mealPlans = const [],
    Map<String, Map<String, dynamic>> mealPlanDetails = const {},
    List<Map<String, dynamic>> foods = const [],
  })  : templates = [for (final template in templates) {...template}],
        rules = [for (final rule in rules) {...rule}],
        mealPlans = [for (final plan in mealPlans) {...plan}] {
    for (final plan in this.mealPlans) {
      _mealPlanRoutes(plan['id'] as String, mealPlanDetails[plan['id']] ?? const {});
    }
    server
      ..on('GET', '/api/catalog/meal-plans', (_, _) => {'mealPlans': this.mealPlans})
      ..get('/api/catalog/foods', {'foods': foods})
      ..on('POST', '/api/catalog/meal-plans', (_, body) {
        final code = body!['code'] as String;
        final plan = {
          for (final key in ['code', 'name', 'summary', 'diet', 'referenceKcal']) key: body[key],
          'id': 'mp-new-${this.mealPlans.length + 1}', 'version': _nextVersion(this.mealPlans.where((item) => item['code'] == code)), 'status': 'draft', 'approvedAt': null,
        };
        this.mealPlans.add(plan);
        _mealPlanRoutes(plan['id'] as String, _composition(body, foods));
        return FakeResponse(201, {'mealPlan': plan});
      });
    for (final template in this.templates) {
      _templateRoutes(template['id'] as String, sessions[template['id']] ?? const []);
    }
    for (final rule in this.rules) {
      _ruleRoutes(rule['id'] as String);
    }
    server
      ..on('GET', '/api/catalog/templates', (_, _) => {'templates': this.templates})
      ..get('/api/catalog/exercises', {'exercises': exercises})
      ..on('GET', '/api/catalog/rules', (_, _) => {'rules': this.rules})
      ..on('POST', '/api/catalog/templates', (_, body) {
        final code = body!['code'] as String;
        final template = {
          for (final key in ['code', 'name', 'summary', 'objective', 'level', 'equipment', 'bmiCategory', 'split', 'minDays', 'maxDays', 'sessionMinutes', 'weeks']) key: body[key],
          'id': 't-new-${this.templates.length + 1}', 'version': _nextVersion(this.templates.where((item) => item['code'] == code)), 'status': 'draft', 'approvedAt': null,
          'sessionLabels': [for (final session in body['sessions'] as List) session['label']],
        };
        this.templates.add(template);
        _templateRoutes(template['id'] as String, [
          for (final session in (body['sessions'] as List).cast<Map<String, dynamic>>())
            {
              'sessionNo': session['sessionNo'], 'label': session['label'],
              'exercises': [
                for (final item in (session['exercises'] as List).cast<Map<String, dynamic>>())
                  {'code': item['code'], 'name': _exerciseName(exercises, item['code'] as String), 'prescription': item['prescription'], 'status': 'approved'},
              ],
            },
        ]);
        return FakeResponse(201, {'template': {'id': template['id'], 'code': code, 'version': template['version'], 'status': 'draft'}});
      })
      ..on('POST', '/api/catalog/rules', (_, body) {
        final domain = body!['domain'] as String;
        final rule = {
          'id': 'r-new-${this.rules.length + 1}', 'domain': domain, 'version': _nextVersion(this.rules.where((item) => item['domain'] == domain)),
          'status': 'draft', 'content': body['content'], 'changeNote': body['changeNote'], 'approvedAt': null,
        };
        this.rules.insert(0, rule);
        _ruleRoutes(rule['id'] as String);
        return FakeResponse(201, {'rules': {'id': rule['id'], 'domain': domain, 'version': rule['version'], 'status': 'draft'}});
      });
  }

  final FakeServer server;
  final List<Map<String, dynamic>> templates;
  final List<Map<String, dynamic>> rules;
  final List<Map<String, dynamic>> mealPlans;

  static const _meals = {'desayuno': 'Desayuno', 'colacion': 'Colación', 'almuerzo': 'Almuerzo', 'once': 'Once', 'cena': 'Cena'};
  static const _dayLabels = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];

  /// Detalle de una pauta creada: su composición tal como llegó, y los días con los mismos gramos (sin ajustar a la referencia).
  static Map<String, dynamic> _composition(Map<String, dynamic> body, List<Map<String, dynamic>> foods) {
    Map<String, dynamic> food(Object? code) => foods.firstWhere((item) => item['code'] == code, orElse: () => {'name': code, 'category': 'cereales', 'kcal100g': 0, 'status': 'approved'});
    final items = [
      for (final day in (body['days'] as List).cast<Map<String, dynamic>>())
        for (final MapEntry(key: meal, value: list) in (day['meals'] as Map<String, dynamic>).entries)
          for (final (index, item) in (list as List).cast<Map<String, dynamic>>().indexed)
            {
              'dayNo': day['dayNo'], 'meal': meal, 'position': index + 1, 'food': item['food'], 'name': food(item['food'])['name'],
              'category': food(item['food'])['category'], 'grams': item['grams'], 'status': food(item['food'])['status'],
            },
    ];
    num kcal(Iterable<Map<String, dynamic>> list) => list.fold<num>(0, (sum, item) => sum + (food(item['food'])['kcal100g'] as num) * ((item['grams'] as num?) ?? 0) / 100);
    final days = [
      for (var dayNo = 1; dayNo <= 7; dayNo++)
        if (items.any((item) => item['dayNo'] == dayNo))
          {
            'dayNo': dayNo, 'dayLabel': _dayLabels[dayNo - 1], 'totals': {'kcal': kcal(items.where((item) => item['dayNo'] == dayNo)).round()},
            'meals': [
              for (final MapEntry(key: meal, value: label) in _meals.entries)
                if (items.any((item) => item['dayNo'] == dayNo && item['meal'] == meal))
                  {'meal': meal, 'label': label, 'items': [for (final item in items.where((item) => item['dayNo'] == dayNo && item['meal'] == meal)) {'name': item['name'], 'grams': item['grams']}]},
            ],
          },
    ];
    return {
      'items': items, 'days': days, 'pendingFoods': {for (final item in items) if (item['status'] != 'approved') item['food']}.toList(),
      'weekAverage': {'kcal': days.isEmpty ? 0 : (kcal(items) / days.length).round(), 'percent': {'protein': 0, 'carbs': 0, 'fat': 0}},
    };
  }

  void _mealPlanRoutes(String id, Map<String, dynamic> detail) {
    Map<String, dynamic> plan() => mealPlans.firstWhere((item) => item['id'] == id);
    server
      ..on('GET', '/api/catalog/meal-plans/$id', (_, _) => {'mealPlan': {...plan(), ...detail}})
      ..on('POST', '/api/catalog/meal-plans/$id/approve', (_, _) {
        for (final other in mealPlans.where((item) => item['code'] == plan()['code'] && item['status'] == 'approved')) {
          other['status'] = 'retired';
        }
        plan()['status'] = 'approved';
        return {'mealPlan': {'id': id, 'code': plan()['code'], 'version': plan()['version'], 'status': 'approved'}};
      })
      ..on('POST', '/api/catalog/meal-plans/$id/retire', (_, _) {
        plan()['status'] = 'retired';
        return {'mealPlan': {'id': id, 'status': 'retired'}};
      });
  }

  static int _nextVersion(Iterable<Map<String, dynamic>> items) => items.fold(0, (max, item) => (item['version'] as int) > max ? item['version'] as int : max) + 1;
  static String _exerciseName(List<Map<String, dynamic>> exercises, String code) => exercises.firstWhere((item) => item['code'] == code, orElse: () => {'name': code})['name'] as String;

  void _templateRoutes(String id, List<Map<String, dynamic>> sessions) {
    Map<String, dynamic> template() => templates.firstWhere((item) => item['id'] == id);
    server
      ..on('GET', '/api/catalog/templates/$id', (_, _) => {'template': {...template(), 'sessions': sessions}})
      ..on('POST', '/api/catalog/templates/$id/approve', (_, _) {
        for (final other in templates.where((item) => item['code'] == template()['code'] && item['status'] == 'approved')) {
          other['status'] = 'retired';
        }
        template()['status'] = 'approved';
        return {'template': {'id': id, 'code': template()['code'], 'version': template()['version'], 'status': 'approved'}};
      })
      ..on('POST', '/api/catalog/templates/$id/retire', (_, _) {
        template()['status'] = 'retired';
        return {'template': {'id': id, 'status': 'retired'}};
      });
  }

  void _ruleRoutes(String id) {
    server.on('POST', '/api/catalog/rules/$id/approve', (_, _) {
      final rule = rules.firstWhere((item) => item['id'] == id);
      for (final other in rules.where((item) => item['domain'] == rule['domain'] && item['status'] == 'approved')) {
        other['status'] = 'retired';
      }
      rule['status'] = 'approved';
      return {'rules': {'id': id, 'domain': rule['domain'], 'version': rule['version'], 'status': 'approved'}};
    });
  }
}

/// Administración en memoria: cuentas (lista con filtro por rol, creación, cambio de rol y bloqueo, como la API: nadie cambia sus
/// propios privilegios) y la auditoría con sus filtros. Cada cambio de cuenta agrega su evento. No valida los cuerpos.
class FakeAdmin {
  FakeAdmin(this.server, {required List<Map<String, dynamic>> users, List<Map<String, dynamic>> events = const [], this.selfId = 'u-1'})
      : users = [for (final user in users) {...user}],
        events = [for (final event in events) {...event}] {
    for (final user in this.users) {
      _userRoutes(user['id'] as String);
    }
    server
      ..on('GET', '/api/admin/users', (request, _) {
        final role = request.url.queryParameters['role'];
        return {'users': [for (final user in this.users.reversed) if (role == null || user['role'] == role) user]};
      })
      ..on('POST', '/api/admin/users', (_, body) {
        final user = {
          'id': 'u-new-${this.users.length + 1}', 'email': body!['email'], 'role': body['role'], 'status': 'active',
          'isFictitious': false, 'enrolledAt': null, 'createdAt': '2026-12-09T15:00:00.000Z',
        };
        this.users.add(user);
        _userRoutes(user['id'] as String);
        _log('user.created', user['id'] as String, {'role': body['role']});
        return FakeResponse(201, {'user': user});
      })
      ..on('GET', '/api/admin/audit', (request, _) {
        final query = request.url.queryParameters;
        bool matches(Map<String, dynamic> event) => [('entityType', 'entityType'), ('entityId', 'entityId'), ('action', 'action'), ('actorId', 'actorId')]
            .every((filter) => query[filter.$1] == null || event[filter.$2] == query[filter.$1]);
        final limit = int.tryParse(query['limit'] ?? '') ?? 100;
        return {'events': this.events.reversed.where(matches).take(limit).toList()};
      });
  }

  final FakeServer server;
  final List<Map<String, dynamic>> users;
  final List<Map<String, dynamic>> events;
  final String selfId;

  void _log(String action, String entityId, Map<String, dynamic> detail) => events.add({
        'id': events.length + 1, 'occurredAt': '2026-12-09T15:00:00.000Z', 'actorId': selfId, 'actorRole': 'admin', 'action': action,
        'entityType': 'user', 'entityId': entityId, 'entityVersion': null, 'detail': detail,
      });

  void _userRoutes(String id) {
    server.on('PATCH', '/api/admin/users/$id', (_, body) {
      if (id == selfId) return FakeResponse(403, {'error': {'code': 'FORBIDDEN', 'message': 'Nadie puede modificar sus propios privilegios.'}});
      final user = users.firstWhere((item) => item['id'] == id);
      user
        ..['role'] = body!['role'] ?? user['role']
        ..['status'] = body['status'] ?? user['status'];
      _log('user.updated', id, {'role': user['role'], 'status': user['status']});
      return {'user': user};
    });
  }
}
