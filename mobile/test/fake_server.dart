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
  final List<({String method, String path, Map<String, dynamic>? body})> calls = [];

  late final MockClient client = MockClient((request) async {
    final key = '${request.method} ${request.url.path}';
    final decoded = request.body.isEmpty ? null : jsonDecode(request.body) as Map<String, dynamic>;
    calls.add((method: request.method, path: request.url.path, body: decoded));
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
  Iterable<({String method, String path, Map<String, dynamic>? body})> calledTo(String method, String path) => calls.where((call) => call.method == method && call.path == path);

  ApiClient api({TokenStore? tokens}) => ApiClient(baseUrl: 'http://test', client: client, tokens: tokens ?? MemoryTokenStore());
}

Map<String, dynamic> session(String role, {bool fictitious = false, String access = 'access-1', String refresh = 'refresh-1'}) => {
  'accessToken': access,
  'refreshToken': refresh,
  'expiresInSeconds': 900,
  'user': {'id': 'u-1', 'email': '$role@prueba.cl', 'role': role, 'isFictitious': fictitious},
};

Map<String, dynamic> error(String code, String message) => {'error': {'code': code, 'message': message}};

/// Catálogo del preparador en memoria: lista, detalle, creación, aprobación y retiro de rutinas, y lista, creación y aprobación
/// de reglas, como la API (una versión nueva por código o ámbito, en borrador; aprobar retira la aprobada anterior). No valida
/// los cuerpos: las pruebas de validación reemplazan la ruta con [FakeServer.on].
class FakeCatalog {
  FakeCatalog(this.server, {List<Map<String, dynamic>> templates = const [], Map<String, List<Map<String, dynamic>>> sessions = const {}, List<Map<String, dynamic>> exercises = const [], List<Map<String, dynamic>> rules = const []})
      : templates = [for (final template in templates) {...template}],
        rules = [for (final rule in rules) {...rule}] {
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
