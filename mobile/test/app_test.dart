import 'package:fitgoal/api/api_client.dart';
import 'package:fitgoal/api/token_store.dart';
import 'package:fitgoal/app.dart';
import 'package:fitgoal/settings.dart';
import 'package:fitgoal/ui/admin/accounts_tab.dart' show generatePassword;
import 'package:fitgoal/ui/admin/audit_tab.dart' show auditDetail, isoDay, parseChileanDate;
import 'package:fitgoal/ui/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:http/testing.dart';

import 'fake_server.dart';

Map<String, dynamic> profile({int version = 1, bool nutrition = false, double? weight, double? height, double? bmi, String? category, List<int> days = const [1, 3, 5]}) => {
  'id': 'p-1', 'version': version, 'age': 30, 'objective': 'bajar', 'level': 'principiante', 'days': days,
  'durationMinutes': 30, 'equipment': 'sin_equipo', 'weightKg': nutrition ? 80 : weight, 'heightCm': nutrition ? 180 : height,
  'bmi': nutrition ? 24.7 : bmi, 'bmiCategory': nutrition ? 'normal' : category,
  'sexParam': nutrition ? 'masculino' : null, 'activityLevel': nutrition ? 'moderado' : null, 'isFictitious': nutrition,
};

Map<String, dynamic> planData({String source = 'recomendada', int profileVersion = 1}) => {
  'id': 'pl-1', 'version': 1, 'source': source, 'weeks': 4, 'sessionMinutes': 30, 'days': [1, 3], 'status': 'vigente', 'profileVersion': profileVersion, 'rulesVersion': 1,
  'startsOn': '2026-11-03', 'endsOn': '2026-11-30', 'currentWeek': 2, 'restDays': [2, 4, 5, 6, 7],
  'week': [
    for (var day = 1; day <= 7; day++)
      day == 1 || day == 3
          ? {'day': day, 'dayLabel': _dayLabels[day - 1], 'type': 'entrenamiento', 'sessionNo': day == 1 ? 1 : 2, 'label': source == 'recomendada' ? (day == 1 ? 'Cuerpo completo A' : 'Cuerpo completo B') : 'Sesión ${day == 1 ? 1 : 2}'}
          : {'day': day, 'dayLabel': _dayLabels[day - 1], 'type': 'descanso', 'sessionNo': null, 'label': 'Descanso'},
  ],
  'name': source == 'recomendada' ? 'Bajar de peso · principiante · sin equipo · IMC normal' : 'Mi rutina de martes',
  'template': source == 'recomendada' ? {'code': 'demo-bajar', 'version': 1, 'name': 'Bajar de peso', 'split': 'full_body'} : null,
  'schedule': [
    {'day': 1, 'dayLabel': 'Lunes', 'sessionNo': 1, 'label': source == 'recomendada' ? 'Cuerpo completo A' : 'Sesión 1', 'exercises': [
      {'code': 'sentarse-y-levantarse', 'name': 'Sentarse y levantarse', 'description': 'Ejemplo general.', 'muscleGroup': 'piernas', 'requiresEquipment': false, 'prescription': '2 series de 8 repeticiones'},
    ]},
    {'day': 3, 'dayLabel': 'Miércoles', 'sessionNo': 2, 'label': source == 'recomendada' ? 'Cuerpo completo B' : 'Sesión 2', 'exercises': [
      {'code': 'caminata', 'name': 'Caminata', 'description': 'Actividad cotidiana.', 'muscleGroup': 'cardio', 'requiresEquipment': false, 'prescription': '10 minutos a ritmo cómodo'},
    ]},
  ],
};

const _sessionLabels = {
  'full_body': ['Cuerpo completo A', 'Cuerpo completo B', 'Cuerpo completo C'],
  'upper_lower': ['Tren superior A', 'Tren inferior A', 'Tren superior B', 'Tren inferior B'],
  'push_pull_legs': ['Empuje: pecho, hombros y tríceps', 'Tracción: espalda y bíceps', 'Piernas y zona media'],
};
const _splitDays = {'full_body': [2, 3], 'upper_lower': [4, 4], 'push_pull_legs': [3, 6]};

Map<String, dynamic> routineData({String id = 't-1', bool recommended = true, bool alternative = false, String split = 'full_body', String category = 'normal', String objective = 'bajar', bool fits = true}) => {
  'id': id, 'code': 'demo-$id', 'version': 1, 'name': 'Rutina $id · ${objective == 'bajar' ? 'bajar' : objective}', 'summary': 'Demostración para $objective.',
  'objective': objective, 'level': 'principiante', 'equipment': 'sin_equipo', 'bmiCategory': category, 'split': split, 'sessionLabels': _sessionLabels[split],
  'minDays': _splitDays[split]![0], 'maxDays': _splitDays[split]![1], 'sessionMinutes': 30, 'weeks': 4,
  'status': 'approved', 'sessionsCount': _sessionLabels[split]!.length, 'recommended': recommended, 'alternative': alternative,
  'reasons': recommended
      ? ['Coincide con tu objetivo: bajar de peso.', 'Es para nivel principiante y sin equipo.', 'Si estás empezando, conviene trabajar todo el cuerpo (full body) en cada sesión, 2 o 3 días por semana.']
      : alternative ? ['Para tu mismo objetivo, nivel, equipo e IMC, organizada en otra división.'] : <String>[],
  'fit': {'ok': fits, 'notes': fits ? <String>[] : ['Se hace al menos 2 días por semana y tu perfil tiene 1; puedes elegir otros días al iniciarla.']},
};

Map<String, dynamic> exerciseData(String code, String name, String group, {bool suggested = false, String? reason, bool equipment = false, bool highImpact = false}) => {
  'id': 'e-$code', 'code': code, 'name': name, 'description': 'Descripción de $name.', 'muscleGroup': group, 'minLevel': 'principiante',
  'requiresEquipment': equipment, 'highImpact': highImpact, 'defaultPrescription': '2 series de 8 repeticiones', 'status': 'approved', 'suggested': suggested, 'reason': reason,
};

const _diets = ['mediterranea', 'alta_proteina', 'baja_carbohidratos', 'vegetariana'];

Map<String, dynamic> mealItem(String code, String name, num grams, {String? household, num protein = 5, num carbs = 10, num fat = 3}) =>
    {'code': code, 'name': name, 'category': 'proteinas', 'grams': grams, 'household': household, 'kcal': 90, 'protein': protein, 'carbs': carbs, 'fat': fat};

List<Map<String, dynamic>> _positioned(List<Map<String, dynamic>> items) => [for (final (index, item) in items.indexed) {...item, 'position': index + 1}];

Map<String, dynamic> mealDay(int dayNo, String dayLabel, {num kcal = 2000, List<Map<String, dynamic>>? lunch}) => {
  'dayNo': dayNo, 'dayLabel': dayLabel, 'totals': {'kcal': kcal, 'protein': 110, 'carbs': 230, 'fat': 75, 'percent': {'protein': 21, 'carbs': 46, 'fat': 33}},
  'meals': [
    {'meal': 'desayuno', 'label': 'Desayuno', 'totals': {'kcal': 420, 'protein': 20, 'carbs': 45, 'fat': 15}, 'items': _positioned([mealItem('pan-integral', 'Pan integral de molde', 60, household: '≈ 2 rebanadas'), mealItem('palta', 'Palta Hass', 50, household: '≈ ¼ unidad')])},
    {'meal': 'almuerzo', 'label': 'Almuerzo', 'totals': {'kcal': 650, 'protein': 45, 'carbs': 70, 'fat': 18}, 'items': _positioned(lunch ?? [mealItem('pechuga-de-pollo', 'Pechuga de pollo a la plancha', 150), mealItem('arroz-blanco', 'Arroz blanco cocido', 130, household: '≈ ¾ taza')])},
  ],
};

Map<String, dynamic> mealPlanSummary(String diet) => {
  'id': 'mp-$diet', 'code': 'pauta-$diet', 'version': 1, 'name': diet, 'summary': 'Resumen de la dieta $diet.', 'diet': diet, 'referenceKcal': 2000, 'status': 'approved',
  'average': {'kcal': 2000, 'protein': 110, 'carbs': 230, 'fat': 75, 'percent': {'protein': diet == 'alta_proteina' ? 36 : 21, 'carbs': 46, 'fat': 33}},
};

/// Rutas de la pestaña «Alimentación»: pautas aprobadas y el detalle de cada una.
void nutritionRoutes(FakeServer server, {Map<String, dynamic>? target, List<Map<String, dynamic>> notices = const [], int kcal = 2000}) {
  server.get('/api/meal-plans', {
    'objective': 'bajar', 'objectiveLabel': 'déficit', 'target': target, 'notices': notices,
    'disclaimer': 'Pauta general aprobada por una nutricionista: no reemplaza una evaluación individual.',
    'plans': [for (final diet in _diets) mealPlanSummary(diet)],
  });
  for (final diet in _diets) {
    server.get('/api/meal-plans/mp-$diet', {
      'plan': mealPlanSummary(diet), 'personalized': target != null, 'kcal': kcal, 'target': target, 'notices': notices, 'disclaimer': 'x',
      'days': [
        mealDay(1, 'Lunes', kcal: kcal, lunch: diet == 'vegetariana' ? [mealItem('lentejas', 'Lentejas cocidas', 250, household: '≈ 1¼ tazas')] : null),
        mealDay(2, 'Martes', kcal: kcal + 10, lunch: [mealItem('merluza', 'Merluza al horno', 120)]),
      ],
    });
  }
}

const _dayLabels = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'];

Map<String, dynamic> sessionOfDay(String id, String name, {bool completed = false, bool canRegister = false, List<Map<String, dynamic>>? exercises}) => {
  'id': id, 'sessionNo': 1, 'name': name, 'label': name, 'minutes': 30, 'completed': completed, 'completedAt': null, 'note': null, 'planStatus': 'vigente', 'canRegister': canRegister,
  'groups': ['piernas', 'cardio'],
  'exercises': exercises ?? [
    {'code': 'sentarse-y-levantarse', 'name': 'Sentarse y levantarse', 'description': 'Ejemplo general.', 'muscleGroup': 'piernas', 'requiresEquipment': false, 'prescription': '2 series de 8 repeticiones'},
    {'code': 'caminata', 'name': 'Caminata', 'description': 'Actividad cotidiana.', 'muscleGroup': 'cardio', 'requiresEquipment': false, 'prescription': '10 minutos a ritmo cómodo'},
  ],
};

/// Horario de la semana del 9 al 15 de noviembre (hoy, martes 10): `days` reemplaza el estado y la sesión de algunos días.
Map<String, dynamic> weekData({Map<int, (String, Map<String, dynamic>?)> days = const {}, String fallback = 'sin_rutina', String? previousWeek, String? nextWeek, bool plan = false}) => {
  'today': '2026-11-10', 'weekStart': '2026-11-09', 'weekEnd': '2026-11-15', 'previousWeek': previousWeek, 'nextWeek': nextWeek,
  'plan': plan ? {'id': 'pl-1', 'name': 'Rutina', 'startsOn': '2026-11-03', 'endsOn': '2026-11-30'} : null,
  'days': [
    for (var day = 1; day <= 7; day++)
      {
        'date': '2026-11-${(8 + day).toString().padLeft(2, '0')}', 'weekday': day, 'dayLabel': _dayLabels[day - 1], 'isToday': day == 2,
        'status': days[day]?.$1 ?? fallback, 'session': days[day]?.$2,
      },
  ],
  'restSuggestions': [{'code': 'movilidad-de-hombros', 'name': 'Movilidad de hombros', 'description': 'Círculos suaves.', 'prescription': '10 círculos hacia cada lado'}],
};

/// Semana con rutina: el lunes 9 quedó sin registrar (lo cubrió el comodín), hoy martes descansa y el miércoles 11 está programado.
Map<String, dynamic> planWeek() => weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-02', nextWeek: '2026-11-16', days: {
  1: ('comodin', sessionOfDay('s-1', 'Cuerpo completo A', canRegister: true)),
  3: ('programada', sessionOfDay('s-2', 'Cuerpo completo B', exercises: [
    {'code': 'caminata', 'name': 'Caminata', 'description': 'Actividad cotidiana.', 'muscleGroup': 'cardio', 'requiresEquipment': false, 'prescription': '10 minutos a ritmo cómodo'},
  ])),
});

Map<String, dynamic> streakData({int current = 0, int best = 0, String today = 'sin_rutina', bool freeze = true, int? milestone, String? lastMissedOn}) => {
  'current': current, 'best': best, 'since': null, 'today': today, 'atRisk': today == 'pendiente', 'milestone': milestone,
  'nextMilestone': {'days': current < 3 ? 3 : current < 7 ? 7 : 14, 'remaining': (current < 3 ? 3 : current < 7 ? 7 : 14) - current},
  'freeze': freeze ? {'available': true, 'usedOn': null} : {'available': false, 'usedOn': '2026-11-09'}, 'lastMissedOn': lastMissedOn,
};

Map<String, dynamic> progressData({double? adherence, int planned = 0, int completed = 0, Map<String, dynamic>? streak, List<Map<String, dynamic>> weeks = const []}) => {
  'today': '2026-11-10', 'planned': planned, 'completed': completed, 'adherence': adherence, 'weeks': weeks,
  'streak': streak ?? streakData(),
  'calendar': [
    for (var index = 0; index < 35; index++)
      {'date': DateTime.utc(2026, 10, 12).add(Duration(days: index)).toIso8601String().substring(0, 10), 'status': streak == null ? 'sin_rutina' : index < 22 ? 'sin_rutina' : index.isEven ? 'hecho' : 'descanso'},
  ],
  'weightsEnabled': false, 'weights': [],
};

/// Rutas que usa la pestaña «Mi rutina» del participante.
void planRoutes(FakeServer server, {Object? plan, List<Object> sessions = const [], Object? profileData, Map<String, dynamic>? progress, Map<String, dynamic>? schedule}) {
  server.get('/api/plans/me', {'plan': plan});
  server.get('/api/sessions/me', {'today': '2026-11-10', 'sessions': sessions});
  server.get('/api/progress/me', progress ?? progressData());
  server.get('/api/profiles/me', {'profile': profileData});
  server.get('/api/schedule/me', schedule ?? (plan == null ? weekData() : planWeek()));
}

/// Desplaza la lista principal hasta que el elemento sea visible.
Future<void> reveal(WidgetTester tester, Finder finder, {double delta = 300}) async {
  await tester.scrollUntilVisible(finder, delta, scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

/// Rutas que usa la pestaña «Rutinas»: catálogo aprobado, biblioteca y rutina vigente.
void routinesRoutes(FakeServer server, {List<Map<String, dynamic>> routines = const [], List<Map<String, dynamic>> exercises = const [], Map<String, dynamic>? profileData, Map<String, dynamic>? body, List<Map<String, dynamic>> notices = const []}) {
  server.get('/api/routines', {
    'rulesVersion': 1,
    'profile': profileData == null ? null : {'objective': 'bajar', 'level': 'principiante', 'equipment': 'sin_equipo', 'days': profileData['days'], 'durationMinutes': 30},
    'body': body,
    'notices': notices,
    'routines': routines,
  });
  server.get('/api/exercises', {'groups': ['piernas', 'empuje', 'traccion', 'core', 'cardio', 'movilidad'], 'exercises': exercises});
}

Future<void> pumpApp(WidgetTester tester, FakeServer server, {TokenStore? tokens, ThemeController? theme, Size size = const Size(420, 900)}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(FitGoalApp(api: server.api(tokens: tokens), theme: theme));
  await tester.pumpAndSettle();
}

/// Desplaza hasta el elemento y lo toca, como lo haría una persona con la pantalla.
Future<void> press(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) await tester.scrollUntilVisible(finder, 300, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Future<void> signIn(WidgetTester tester, {String email = 'a@prueba.cl'}) async {
  await tester.enterText(find.byKey(const Key('email')), email);
  await tester.enterText(find.byKey(const Key('password')), 'Clave-de-prueba-2026');
  await press(tester, find.byKey(const Key('submit')));
  await tester.pumpAndSettle();
}

/// Elige un ejercicio en el selector (un diálogo con su propia lista desplazable).
Future<void> pick(WidgetTester tester, String code) async {
  final finder = find.byKey(Key('pick-$code'));
  if (finder.evaluate().isEmpty || tester.getRect(finder).bottom > 640) {
    await tester.scrollUntilVisible(finder, 120, scrollable: find.descendant(of: find.byType(AlertDialog), matching: find.byType(Scrollable)).first);
  }
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> goToRoutines(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.explore_outlined));
  await tester.pumpAndSettle();
}

void main() {
  group('Acceso y registro (RF001, RF009)', () {
    testWidgets('inicia sesión y muestra el plan del participante', (tester) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      await pumpApp(tester, server);
      expect(find.byKey(const Key('submit')), findsOneWidget);
      await signIn(tester);
      expect(find.byKey(const Key('no-plan')), findsOneWidget);
      expect(server.calledTo('POST', '/api/auth/login').single.body, {'email': 'a@prueba.cl', 'password': 'Clave-de-prueba-2026'});
    });

    testWidgets('la tecla Enter en la contraseña envía el inicio de sesión una sola vez', (tester) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      await pumpApp(tester, server);
      await tester.enterText(find.byKey(const Key('email')), 'a@prueba.cl');
      await tester.enterText(find.byKey(const Key('password')), 'Clave-de-prueba-2026');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-plan')), findsOneWidget);
      expect(server.calledTo('POST', '/api/auth/login'), hasLength(1));
    });

    testWidgets('muestra el error de la API sin guardar nada si las credenciales son inválidas', (tester) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => FakeResponse(401, error('INVALID_CREDENTIALS', 'Correo o contraseña incorrectos.')));
      await pumpApp(tester, server);
      await signIn(tester);
      expect(find.text('Correo o contraseña incorrectos.'), findsOneWidget);
      expect(find.byKey(const Key('no-plan')), findsNothing);
    });

    testWidgets('el registro menciona la alimentación, abre la política y envía el consentimiento del piloto', (tester) async {
      final server = FakeServer()
        ..on('POST', '/api/public/registration-started', (_, _) => {})
        ..on('POST', '/api/auth/register', (_, _) => FakeResponse(201, session('user')));
      planRoutes(server);
      await pumpApp(tester, server);
      await press(tester, find.byKey(const Key('switch-mode')));
      await tester.pumpAndSettle();
      expect(find.textContaining('rutinas y pautas de alimentación'), findsOneWidget);
      await press(tester, find.byKey(const Key('policy-link')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('policy-dialog')), findsOneWidget);
      expect(find.text('Cuánto tiempo los conservamos'), findsOneWidget);
      await tester.tap(find.byKey(const Key('policy-close')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('email')), 'nueva@prueba.cl');
      await tester.enterText(find.byKey(const Key('password')), 'Clave-de-prueba-2026');
      await press(tester, find.byKey(const Key('consent-account')));
      await press(tester, find.byKey(const Key('consent-profile')));
      await press(tester, find.byKey(const Key('consent-pilot')));
      await press(tester, find.byKey(const Key('submit')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/auth/register').single.body!['consents'], {'registro_cuenta': true, 'perfil_entrenamiento': true, 'evaluacion_piloto': true});
    });

    testWidgets('el registro exige aceptar los consentimientos obligatorios y envía la versión de la política', (tester) async {
      final server = FakeServer()
        ..on('POST', '/api/public/registration-started', (_, _) => {})
        ..on('POST', '/api/auth/register', (_, _) => FakeResponse(201, session('user')));
      planRoutes(server);
      await pumpApp(tester, server);
      await press(tester, find.byKey(const Key('switch-mode')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/public/registration-started'), hasLength(1));
      await tester.enterText(find.byKey(const Key('email')), 'nueva@prueba.cl');
      await tester.enterText(find.byKey(const Key('password')), 'Clave-de-prueba-2026');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('auth-error')), findsOneWidget);
      expect(server.calledTo('POST', '/api/auth/register'), isEmpty);

      expect(find.byKey(const Key('consent-body-data')), findsNothing, reason: 'la estatura y el peso se piden en el perfil guiado, con su consentimiento');
      await press(tester, find.byKey(const Key('consent-account')));
      await press(tester, find.byKey(const Key('consent-profile')));
      await press(tester, find.byKey(const Key('consent-reminders')));
      await press(tester, find.byKey(const Key('submit')));
      await tester.pumpAndSettle();
      final body = server.calledTo('POST', '/api/auth/register').single.body!;
      expect(body['policyVersion'], 'politica-datos-2026-10-v1');
      expect(body['consents'], {'registro_cuenta': true, 'perfil_entrenamiento': true, 'recordatorios': true});
      expect(body['intentId'], hasLength(36));
      expect(find.byKey(const Key('onb-progress')), findsOneWidget, reason: 'al crear la cuenta empieza el perfil guiado');
    });

    testWidgets('rechaza correos y contraseñas inválidos antes de llamar a la API', (tester) async {
      final server = FakeServer();
      await pumpApp(tester, server);
      await press(tester, find.byKey(const Key('switch-mode')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('email')), 'no-es-correo');
      await tester.enterText(find.byKey(const Key('password')), 'corta');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('submit')));
      await tester.pumpAndSettle();
      expect(find.text('Ingresa un correo válido.'), findsOneWidget);
      expect(find.text('La contraseña debe tener al menos 10 caracteres.'), findsOneWidget);
      expect(server.calls.where((call) => call.path == '/api/auth/register'), isEmpty);
    });

    testWidgets('restaura la sesión guardada y entra directo al plan', (tester) async {
      final good = FakeServer()..get('/api/auth/me', {'user': session('user')['user']});
      planRoutes(good);
      await pumpApp(tester, good, tokens: MemoryTokenStore()..access = 'a'..refresh = 'r');
      expect(find.byKey(const Key('no-plan')), findsOneWidget);
    });

    testWidgets('si la sesión guardada ya no es válida, vuelve al inicio de sesión y olvida los tokens', (tester) async {
      final bad = FakeServer()
        ..on('GET', '/api/auth/me', (_, _) => FakeResponse(401, error('UNAUTHORIZED', 'expiró')))
        ..on('POST', '/api/auth/refresh', (_, _) => FakeResponse(401, error('UNAUTHORIZED', 'expiró')));
      final tokens = MemoryTokenStore()..access = 'a'..refresh = 'r';
      await pumpApp(tester, bad, tokens: tokens);
      expect(find.byKey(const Key('submit')), findsOneWidget);
      expect(tokens.refresh, isNull, reason: 'se olvidan los tokens vencidos');
    });

    testWidgets('cerrar sesión llama a la API y borra los tokens', (tester) async {
      final tokens = MemoryTokenStore();
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('user'))
        ..on('POST', '/api/auth/logout', (_, _) => FakeResponse(204, null));
      planRoutes(server);
      await pumpApp(tester, server, tokens: tokens);
      await signIn(tester);
      expect(tokens.refresh, 'refresh-1');
      await press(tester, find.byKey(const Key('account-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/auth/logout'), hasLength(1));
      expect(tokens.refresh, isNull);
      expect(find.byKey(const Key('submit')), findsOneWidget);
    });

    testWidgets('el tema se elige en el menú de cuenta (sistema, claro u oscuro) y se recuerda en el dispositivo', (tester) async {
      final store = MemoryPreferenceStore();
      final theme = ThemeController(store);
      await theme.load();
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      await pumpApp(tester, server, theme: theme);
      await signIn(tester);
      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.system, reason: 'por defecto sigue el tema del sistema');
      expect(app().darkTheme?.brightness, Brightness.dark);

      await tester.tap(find.byKey(const Key('account-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('theme-dark')));
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.dark);
      expect(Theme.of(tester.element(find.byKey(const Key('no-plan')))).brightness, Brightness.dark, reason: 'las pantallas usan el tema oscuro');
      expect(store.values['fitgoal.theme'], 'dark');

      final restored = ThemeController(store);
      await restored.load();
      expect(restored.value, ThemeMode.dark, reason: 'al volver a abrir la app se usa el tema elegido');
      await tester.tap(find.byKey(const Key('account-menu')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const Key('theme-dark')), matching: find.byIcon(Icons.check)), findsOneWidget, reason: 'marca el tema elegido');
      await tester.tap(find.byKey(const Key('theme-light')));
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.light);
    });
  });

  Future<FakeServer> signedIn(WidgetTester tester, void Function(FakeServer) setup, {bool fictitious = false}) async {
    final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user', fictitious: fictitious));
    setup(server);
    await pumpApp(tester, server);
    await signIn(tester);
    return server;
  }

  group('Perfil guiado al crear la cuenta (RF001, RF002, K1)', () {
    String? sentIntent;
    /// Crea una cuenta y deja la app en el primer paso del perfil guiado.
    Future<FakeServer> registered(WidgetTester tester, {List<Map<String, dynamic>> consents = const []}) async {
      final server = FakeServer()
        ..on('POST', '/api/public/registration-started', (_, _) => {})
        ..on('POST', '/api/auth/register', (_, _) => FakeResponse(201, session('user')))
        ..get('/api/consents', {'policyVersion': 'politica-datos-2026-10-v1', 'consents': consents})
        ..on('POST', '/api/consents', (_, body) => FakeResponse(201, body))
        ..on('PUT', '/api/profiles/me', (request, body) {
          sentIntent = request.url.queryParameters['intent'];
          return {'profile': profile()};
        });
      planRoutes(server, profileData: profile());
      routinesRoutes(server, routines: [routineData()], profileData: profile());
      await pumpApp(tester, server);
      await press(tester, find.byKey(const Key('switch-mode')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('email')), 'nueva@prueba.cl');
      await tester.enterText(find.byKey(const Key('password')), 'Clave-de-prueba-2026');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('consent-account')));
      await press(tester, find.byKey(const Key('consent-profile')));
      await press(tester, find.byKey(const Key('submit')));
      await tester.pumpAndSettle();
      return server;
    }

    Future<void> next(WidgetTester tester) async {
      await press(tester, find.byKey(const Key('onb-next')));
      await tester.pumpAndSettle();
    }

    /// Objetivo, experiencia, días y edad: los pasos obligatorios.
    Future<void> basics(WidgetTester tester) async {
      await press(tester, find.byKey(const Key('onb-objective-mantener')));
      await next(tester);
      await press(tester, find.byKey(const Key('onb-level-con_experiencia')));
      await press(tester, find.byKey(const Key('onb-equipment-con_equipo')));
      await next(tester);
      await press(tester, find.byKey(const Key('onb-day-2')));
      await press(tester, find.byKey(const Key('onb-day-4')));
      await press(tester, find.byKey(const Key('onb-duration-45')));
      await next(tester);
      await tester.enterText(find.byKey(const Key('onb-age')), '34');
      await next(tester);
    }

    testWidgets('pide objetivo, experiencia, días, edad, estatura y peso, y guarda el perfil con su consentimiento', (tester) async {
      final server = await registered(tester);
      expect(find.text('¿Cuál es tu objetivo?'), findsOneWidget);
      await basics(tester);
      expect(find.text('Tu estatura y tu peso'), findsOneWidget);
      expect(find.text('Omitir'), findsOneWidget, reason: 'la estatura y el peso son opcionales');
      await press(tester, find.byKey(const Key('onb-consent-body')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('onb-height')), '172');
      await tester.enterText(find.byKey(const Key('onb-weight')), '70,5');
      await next(tester);
      expect(find.text('Tus calorías'), findsOneWidget);
      await next(tester);
      expect(find.text('Revisa tu perfil'), findsOneWidget);
      expect(find.text('172 cm · 70,5 kg'), findsOneWidget);
      await press(tester, find.byKey(const Key('onb-save')));
      await tester.pumpAndSettle();

      expect(server.calledTo('POST', '/api/consents').map((call) => call.body), [
        {'purpose': 'datos_corporales', 'granted': true, 'policyVersion': 'politica-datos-2026-10-v1'},
      ], reason: 'el consentimiento se pide en el paso donde se piden los datos y se registra antes de guardarlos');
      final saved = server.calledTo('PUT', '/api/profiles/me').single.body!;
      expect(saved, {'age': 34, 'objective': 'mantener', 'level': 'con_experiencia', 'days': [2, 4], 'durationMinutes': 45, 'equipment': 'con_equipo', 'weightKg': 70.5, 'heightCm': 172.0});
      expect(sentIntent, server.calledTo('POST', '/api/public/registration-started').single.body!['intentId'], reason: 'el primer perfil cierra el intento de registro que mide K1');
      expect(find.text('Perfil listo: estas son tus rutinas recomendadas.'), findsOneWidget);
      expect(find.byKey(const Key('onb-progress')), findsNothing);
    });

    testWidgets('sin estatura ni peso no pide consentimiento ni calorías, y lo dice en el resumen', (tester) async {
      final server = await registered(tester);
      await basics(tester);
      await next(tester);
      expect(find.text('Revisa tu perfil'), findsOneWidget, reason: 'sin estatura y peso no hay paso de calorías');
      expect(find.textContaining('rutinas generales de bajo impacto'), findsOneWidget);
      await press(tester, find.byKey(const Key('onb-save')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents'), isEmpty);
      expect(server.calledTo('PUT', '/api/profiles/me').single.body!.containsKey('weightKg'), isFalse);
    });

    testWidgets('no avanza sin objetivo, días o una edad adulta, y valida la estatura y el peso', (tester) async {
      await registered(tester);
      await next(tester);
      expect(find.text('Elige tu objetivo.'), findsOneWidget);
      await press(tester, find.byKey(const Key('onb-objective-bajar')));
      await next(tester);
      await next(tester);
      await next(tester);
      expect(find.text('Elige al menos un día.'), findsOneWidget);
      await press(tester, find.byKey(const Key('onb-day-1')));
      await next(tester);
      await tester.enterText(find.byKey(const Key('onb-age')), '17');
      await next(tester);
      expect(find.textContaining('FitGoal es para personas adultas'), findsWidgets);
      await tester.enterText(find.byKey(const Key('onb-age')), '40');
      await next(tester);
      await press(tester, find.byKey(const Key('onb-consent-body')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('onb-height')), '90');
      await tester.enterText(find.byKey(const Key('onb-weight')), '60');
      await next(tester);
      expect(find.text('La estatura debe estar entre 100 y 250 cm.'), findsOneWidget);
    });

    testWidgets('«Más tarde» deja el perfil para después y entra a la app', (tester) async {
      final server = await registered(tester);
      await press(tester, find.byKey(const Key('onb-later')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onb-progress')), findsNothing);
      expect(server.calledTo('PUT', '/api/profiles/me'), isEmpty);
    });
  });

  group('Mi rutina del participante (RF004, RF006, RF007)', () {
    testWidgets('sin rutina invita a ver rutinas y, sin perfil, a completarlo', (tester) async {
      await signedIn(tester, planRoutes);
      expect(find.byKey(const Key('no-plan')), findsOneWidget);
      expect(find.byKey(const Key('go-profile')), findsOneWidget);
      expect(find.byKey(const Key('go-routines')), findsOneWidget);
    });

    testWidgets('con perfil y sin rutina solo ofrece ver las rutinas', (tester) async {
      await signedIn(tester, (server) => planRoutes(server, profileData: profile()));
      expect(find.byKey(const Key('go-profile')), findsNothing);
      expect(find.byKey(const Key('go-routines')), findsOneWidget);
    });

    testWidgets('muestra la racha, la semana con el descanso de hoy y la sesión de cada día, y permite registrar una sesión vencida', (tester) async {
      final server = await signedIn(tester, (server) {
        planRoutes(
          server,
          plan: planData(),
          profileData: profile(),
          sessions: [
            {'id': 's-1', 'label': 'Lunes · Cuerpo completo A', 'plannedDate': '2026-11-09', 'completed': false, 'planStatus': 'vigente'},
            {'id': 's-2', 'label': 'Miércoles · Cuerpo completo B', 'plannedDate': '2026-11-11', 'completed': false, 'planStatus': 'vigente'},
          ],
          progress: progressData(adherence: 0.5, planned: 2, completed: 1, streak: streakData(current: 4, best: 9, today: 'descanso', freeze: false), weeks: [{'weekStart': '2026-11-09', 'planned': 1, 'completed': 0}]),
        );
        server.on('POST', '/api/sessions/s-1/complete', (_, _) => {'session': {'id': 's-1'}, 'weightRejected': null});
      });
      expect(find.text('4'), findsOneWidget);
      expect(find.text('Récord: 9 días'), findsOneWidget);
      expect(find.textContaining('Comodín usado el lun 9 nov', findRichText: true), findsOneWidget);
      expect(find.text('Hoy descansas: el descanso también suma a tu racha.'), findsOneWidget);
      expect(find.text('Faltan 3 días para tu racha de 7'), findsOneWidget);

      expect(find.text('9 – 15 nov'), findsOneWidget);
      expect(find.text('Hoy · martes 10 nov'), findsOneWidget, reason: 'se abre en el día de hoy');
      expect(find.byKey(const Key('rest-day')), findsOneWidget);
      expect(find.text('Movilidad de hombros'), findsOneWidget, reason: 'el descanso sugiere movilidad aprobada, opcional');

      await tester.tap(find.byKey(const Key('day-cell-2026-11-11')));
      await tester.pumpAndSettle();
      expect(find.text('Cuerpo completo B'), findsOneWidget);
      expect(find.text('Programada.'), findsOneWidget);
      expect(find.byKey(const Key('start-session')), findsNothing, reason: 'una sesión futura no se empieza ni se registra');

      await tester.tap(find.byKey(const Key('day-cell-2026-11-09')));
      await tester.pumpAndSettle();
      expect(find.text('Sin registrar: la cubrió tu comodín semanal y tu racha sigue.'), findsOneWidget);
      expect(find.text('Sentarse y levantarse'), findsOneWidget);
      expect(find.text('2 series de 8 repeticiones'), findsOneWidget);
      expect(find.byKey(const Key('day-register-s-1')), findsOneWidget);

      await reveal(tester, find.byKey(const Key('complete-s-1')));
      expect(find.byKey(const Key('complete-s-2')), findsNothing, reason: 'una sesión futura no queda pendiente de registrar');
      await press(tester, find.byKey(const Key('complete-s-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('session-note')), 'Sin molestias');
      await press(tester, find.byKey(const Key('session-save')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/sessions/s-1/complete').single.body, {'note': 'Sin molestias'});
      expect(find.text('Sesión registrada. ¡Bien hecho!'), findsOneWidget);

      await reveal(tester, find.byKey(const Key('plan-name')));
      expect(find.text('Recomendada'), findsOneWidget);
      expect(find.text('Rutina aprobada por un profesional · versión 1'), findsOneWidget);
      expect(find.text('Semana 2 de 4 · termina el lun 30 nov'), findsOneWidget);
      expect(find.byKey(const Key('profile-changed')), findsNothing);
      await press(tester, find.byKey(const Key('plan-week')));
      await tester.pumpAndSettle();
      expect(find.text('Martes · Descanso'), findsOneWidget, reason: 'la semana tipo muestra los días de descanso');
      expect(find.byKey(const Key('week-day-1')), findsOneWidget);
      await reveal(tester, find.byKey(const Key('adherence')));
      expect(find.text('Adherencia: 50 %'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('calendar')));
      expect(find.byKey(const Key('calendar')), findsOneWidget);
    });

    testWidgets('navega entre semanas del horario y vuelve a la actual', (tester) async {
      final server = await signedIn(tester, (server) => planRoutes(server, plan: planData(), profileData: profile(), progress: progressData(streak: streakData(current: 2, best: 2, today: 'descanso'))));
      final next = {
        ...weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-09'),
        'weekStart': '2026-11-16', 'weekEnd': '2026-11-22',
        'days': [
          for (var day = 1; day <= 7; day++)
            {'date': '2026-11-${15 + day}', 'weekday': day, 'dayLabel': _dayLabels[day - 1], 'isToday': false, 'status': day == 1 ? 'programada' : 'descanso', 'session': day == 1 ? sessionOfDay('s-9', 'Cuerpo completo A') : null},
        ],
      };
      server.on('GET', '/api/schedule/me', (request, _) => request.url.queryParameters['date'] == '2026-11-16' ? next : weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-02', nextWeek: '2026-11-16'));
      await tester.tap(find.byKey(const Key('week-next')));
      await tester.pumpAndSettle();
      expect(find.text('16 – 22 nov'), findsOneWidget);
      expect(find.text('lunes 16 nov'), findsOneWidget, reason: 'en otra semana se abre su primer día');
      expect(find.text('Cuerpo completo A'), findsOneWidget);
      await tester.tap(find.byKey(const Key('week-today')));
      await tester.pumpAndSettle();
      expect(find.text('9 – 15 nov'), findsOneWidget);
      expect(server.calls.where((call) => call.path == '/api/schedule/me').length, 3);
    });

    testWidgets('si hoy toca entrenar, el modo sesión marca las series, cuenta el descanso y registra al terminar', (tester) async {
      final server = await signedIn(tester, (server) {
        planRoutes(
          server,
          plan: planData(),
          profileData: profile(),
          progress: progressData(streak: streakData(current: 5, best: 5, today: 'pendiente')),
          schedule: weekData(plan: true, fallback: 'descanso', days: {2: ('pendiente', sessionOfDay('s-3', 'Cuerpo completo A', canRegister: true))}),
        );
        server.on('POST', '/api/sessions/s-3/complete', (_, _) => {'session': {'id': 's-3'}, 'weightRejected': null});
      });
      expect(find.text('Hoy te toca entrenar: registra tu sesión para sumar un día.'), findsOneWidget);
      expect(find.text('Te toca hoy.'), findsOneWidget);
      await press(tester, find.byKey(const Key('start-session')));
      await tester.pumpAndSettle();
      expect(find.text('0/3 series'), findsOneWidget, reason: '2 series de sentadillas y 1 bloque de caminata');

      await tester.tap(find.byKey(const Key('set-0-0')));
      await tester.pump();
      expect(find.text('Descanso: 1:00'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Descanso: 0:55'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rest-add')));
      await tester.pump();
      expect(find.text('Descanso: 1:10'), findsOneWidget);
      await tester.tap(find.byKey(const Key('rest-skip')));
      await tester.pump();
      expect(find.byKey(const Key('rest-timer')), findsNothing);

      await tester.tap(find.byKey(const Key('set-0-1')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('set-1-0')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('set-1-0')));
      await tester.pumpAndSettle();
      expect(find.text('3/3 series'), findsOneWidget);
      expect(find.byKey(const Key('rest-timer')), findsNothing, reason: 'al terminar todas las series no hay descanso');

      await tester.tap(find.byKey(const Key('finish-session')));
      await tester.pumpAndSettle();
      expect(find.text('Registrar Cuerpo completo A'), findsOneWidget);
      await tester.tap(find.byKey(const Key('session-save')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/sessions/s-3/complete').single.body, <String, dynamic>{});
      expect(find.text('Sesión registrada. ¡Bien hecho!'), findsOneWidget);
      expect(find.byKey(const Key('week-range')), findsOneWidget, reason: 'vuelve a «Mi rutina», donde estaba');
    });

    testWidgets('si hoy toca entrenar, la tarjeta de la racha ofrece empezar la sesión sin buscarla', (tester) async {
      await signedIn(tester, (server) => planRoutes(
        server,
        plan: planData(),
        profileData: profile(),
        progress: progressData(streak: streakData(current: 5, best: 5, today: 'pendiente')),
        schedule: weekData(plan: true, fallback: 'descanso', days: {2: ('pendiente', sessionOfDay('s-3', 'Cuerpo completo A', canRegister: true))}),
      ));
      expect(find.text('Empezar: Cuerpo completo A'), findsOneWidget);
      await tester.tap(find.byKey(const Key('hero-start-session')));
      await tester.pumpAndSettle();
      expect(find.text('0/3 series'), findsOneWidget, reason: 'abre el modo sesión');
    });

    testWidgets('una sesión que no se pudo hacer se cambia a un día libre y el día original queda como «movida»', (tester) async {
      Map<String, dynamic>? schedule = weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-02', nextWeek: '2026-11-16', days: {
        1: ('perdido', {...sessionOfDay('s-1', 'Cuerpo completo A', canRegister: true), 'canMove': true}),
        3: ('programada', {...sessionOfDay('s-2', 'Cuerpo completo B'), 'canMove': true}),
      });
      final server = await signedIn(tester, (server) {
        planRoutes(
          server,
          plan: planData(),
          profileData: profile(),
          sessions: [{'id': 's-1', 'label': 'Lunes · Cuerpo completo A', 'plannedDate': '2026-11-09', 'completed': false, 'planStatus': 'vigente', 'canMove': true}],
          progress: progressData(streak: streakData(current: 3, best: 3, today: 'descanso')),
        );
        server.on('GET', '/api/schedule/me', (_, _) => schedule);
        server.get('/api/sessions/s-1/move-options', {
          'session': {'id': 's-1', 'plannedDate': '2026-11-09', 'canMove': true}, 'name': 'Cuerpo completo A',
          'options': [
            {'date': '2026-11-10', 'dayLabel': 'Martes', 'isToday': true, 'nextToSession': true},
            {'date': '2026-11-12', 'dayLabel': 'Jueves', 'isToday': false, 'nextToSession': true},
            {'date': '2026-11-14', 'dayLabel': 'Sábado', 'isToday': false, 'nextToSession': false},
          ],
        });
        server.on('POST', '/api/sessions/s-1/move', (_, body) {
          // Tras moverla, el lunes queda como «movida» y la sesión aparece el sábado.
          schedule = weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-02', nextWeek: '2026-11-16', days: {
            1: ('movida', null),
            3: ('programada', {...sessionOfDay('s-2', 'Cuerpo completo B'), 'canMove': true}),
            6: ('programada', {...sessionOfDay('s-1', 'Cuerpo completo A'), 'canMove': true, 'movedFrom': '2026-11-09'}),
          });
          (schedule!['days'] as List)[0]['movedTo'] = '2026-11-14';
          return {'session': {'id': 's-1', 'plannedDate': body!['date'], 'movedFrom': '2026-11-09'}};
        });
      });

      expect(find.byKey(const Key('move-s-1')), findsOneWidget, reason: 'la lista «Sin registrar» ofrece cambiarla de día');
      await tester.tap(find.byKey(const Key('day-cell-2026-11-11')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('day-move-s-2')), findsOneWidget, reason: 'una sesión futura también se puede cambiar de día');
      await tester.tap(find.byKey(const Key('day-cell-2026-11-09')));
      await tester.pumpAndSettle();
      expect(find.text('Sin registrar. Si no pudiste hacerla, cámbiala a otro día.'), findsOneWidget);

      await press(tester, find.byKey(const Key('day-move-s-1')));
      await tester.pumpAndSettle();
      expect(find.text('Cuerpo completo A · programada el lunes 9 nov'), findsOneWidget);
      expect(find.text('Hoy · martes 10 nov'), findsOneWidget, reason: 'hoy aparece como opción');
      expect(find.text('Con descanso antes y después.'), findsOneWidget);
      expect(find.text('Queda junto a otra sesión: sin descanso entre ambas.'), findsNWidgets(2));
      expect(tester.widget<FilledButton>(find.byKey(const Key('move-confirm'))).onPressed, isNull, reason: 'primero hay que elegir un día');
      await tester.tap(find.byKey(const Key('move-option-2026-11-14')));
      await tester.pumpAndSettle();
      expect(find.text('Cambiar al sábado 14 nov'), findsOneWidget);
      await tester.tap(find.byKey(const Key('move-confirm')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/sessions/s-1/move').single.body, {'date': '2026-11-14'});
      expect(find.text('«Cuerpo completo A» quedó para el sábado 14 nov.'), findsOneWidget);

      expect(find.text('Movida desde el lunes 9 nov'), findsOneWidget, reason: 'la semana queda a la vista en el nuevo día de la sesión');
      expect(find.byKey(const Key('day-move-s-1')), findsOneWidget, reason: 'se puede volver a cambiar');
      await tester.tap(find.byKey(const Key('day-cell-2026-11-09')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('moved-day')), findsOneWidget, reason: 'el lunes ahora figura como «movida»');
      expect(find.text('La cambiaste al sábado 14 nov. Este día no suma ni corta tu racha.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('show-moved-day')));
      await tester.pumpAndSettle();
      expect(find.text('Movida desde el lunes 9 nov'), findsOneWidget);
    });

    testWidgets('la racha explica sus reglas y, tras cortarse, anima a no fallar dos veces seguidas', (tester) async {
      await signedIn(tester, (server) => planRoutes(server, plan: planData(), profileData: profile(), progress: progressData(streak: streakData(current: 0, best: 12, today: 'descanso', lastMissedOn: '2026-11-09'))));
      expect(find.text('0'), findsOneWidget);
      expect(find.textContaining('no fallar dos veces seguidas'), findsOneWidget);
      await tester.tap(find.byKey(const Key('streak-info')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Comodín semanal'), findsOneWidget);
      expect(find.textContaining('descansar también es parte del plan'), findsOneWidget);
    });

    testWidgets('una rutina propia se identifica como armada por la persona con ejercicios aprobados', (tester) async {
      await signedIn(tester, (server) => planRoutes(server, plan: planData(source: 'propia'), profileData: profile()));
      await reveal(tester, find.byKey(const Key('plan-name')));
      expect(find.text('Propia'), findsOneWidget);
      expect(find.text('Armada por ti con ejercicios aprobados por un profesional'), findsOneWidget);
    });

    testWidgets('si el perfil cambió después de empezar la rutina lo avisa y lleva a las recomendadas', (tester) async {
      await signedIn(tester, (server) {
        planRoutes(server, plan: planData(), profileData: profile(version: 2));
        routinesRoutes(server, routines: [routineData()], profileData: profile(version: 2));
      });
      await reveal(tester, find.byKey(const Key('profile-changed')));
      expect(find.byKey(const Key('profile-changed')), findsOneWidget);
      await press(tester, find.byKey(const Key('see-routines')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('build-routine')), findsOneWidget);
    });

    testWidgets('si el preparador publicó una versión nueva, la rutina sigue igual y se puede actualizar con los mismos días', (tester) async {
      late FakeServer api;
      await signedIn(tester, (server) {
        api = server;
        planRoutes(server, plan: {...planData(), 'templateUpdate': {'kind': 'nueva_version', 'templateId': 't-2', 'version': 2, 'minDays': 2, 'maxDays': 3, 'fitsDays': true}}, profileData: profile());
        server.on('POST', '/api/plans/start', (_, body) => FakeResponse(201, {'plan': {'id': 'pl-2', 'version': 2}}));
      });
      await reveal(tester, find.byKey(const Key('template-update')));
      expect(find.textContaining('La tuya sigue igual hasta que decidas actualizarla'), findsOneWidget);
      await press(tester, find.byKey(const Key('update-template')));
      await tester.pumpAndSettle();
      expect(find.textContaining('tus mismos días'), findsOneWidget);
      await press(tester, find.byKey(const Key('confirm-template-update')));
      await tester.pumpAndSettle();
      final call = api.calledTo('POST', '/api/plans/start').single;
      expect(call.body, {'source': 'recomendada', 'templateId': 't-2', 'days': [1, 3]});
      expect(find.text('Listo: desde mañana sigues la versión 2.'), findsOneWidget);
    });

    testWidgets('si el preparador retiró la rutina lo informa y ofrece ver otras, sin botón para actualizar', (tester) async {
      await signedIn(tester, (server) => planRoutes(server, plan: {...planData(), 'templateUpdate': {'kind': 'retirada'}}, profileData: profile()));
      await reveal(tester, find.byKey(const Key('template-update')));
      expect(find.textContaining('dejó de ofrecer esta rutina'), findsOneWidget);
      expect(find.byKey(const Key('update-template')), findsNothing);
      expect(find.byKey(const Key('update-see-routines')), findsOneWidget);
    });

    testWidgets('con la alimentación apagada en el servidor no aparece su pestaña', (tester) async {
      await signedIn(tester, (server) {
        planRoutes(server, profileData: profile());
        server.get('/api/features', {'features': {'nutrition': false}});
      });
      await tester.pumpAndSettle();
      expect(find.text('Alimentación'), findsNothing);
      expect(find.text('Perfil'), findsOneWidget);
    });

    testWidgets('un error de red se informa con la opción de reintentar y no finge que algo se guardó', (tester) async {
      var online = false;
      await signedIn(tester, (server) {
        planRoutes(server);
        server.on('GET', '/api/plans/me', (_, _) => online ? {'plan': null} : FakeResponse(503, error('INTERNAL_ERROR', 'No se pudo completar la operación.')));
      });
      expect(find.text('No se pudo completar la operación.'), findsOneWidget);
      online = true;
      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('no-plan')), findsOneWidget);
    });
  });

  group('Rutinas recomendadas y biblioteca de ejercicios (RF004, RF005)', () {
    final library = [
      exerciseData('caminata', 'Caminata', 'cardio'),
      exerciseData('plancha', 'Plancha', 'core'),
      exerciseData('mini-sentadillas', 'Mini sentadillas', 'piernas'),
      exerciseData('curl', 'Curl de bíceps', 'traccion', equipment: true),
    ];

    Future<FakeServer> openRoutines(WidgetTester tester, {List<Map<String, dynamic>>? routines, Map<String, dynamic>? profileData, Object? plan, Map<String, dynamic>? body, List<Map<String, dynamic>> notices = const []}) async {
      final server = await signedIn(tester, (server) {
        planRoutes(server, plan: plan, profileData: profileData);
        routinesRoutes(server, routines: routines ?? [routineData(), routineData(id: 't-2', category: 'sobrepeso'), routineData(id: 't-3', recommended: false, objective: 'subir')], exercises: library, profileData: profileData, body: body, notices: notices);
        server.get('/api/routines/t-1', {'routine': {
          ...routineData(), 'sessions': [
            {'sessionNo': 1, 'label': 'Cuerpo completo A', 'exercises': [{'id': 'e-caminata', 'code': 'caminata', 'name': 'Caminata', 'description': 'x', 'muscleGroup': 'cardio', 'requiresEquipment': false, 'prescription': '10 minutos a ritmo cómodo', 'defaultPrescription': '10 minutos a ritmo cómodo'}]},
            {'sessionNo': 2, 'label': 'Cuerpo completo B', 'exercises': [{'id': 'e-plancha', 'code': 'plancha', 'name': 'Plancha', 'description': 'x', 'muscleGroup': 'core', 'requiresEquipment': false, 'prescription': '3 series de 20 segundos', 'defaultPrescription': '3 series de 20 segundos'}]},
          ],
        }});
        server.on('POST', '/api/plans/start', (_, _) => FakeResponse(201, {'plan': {'id': 'pl-1', 'version': 1, 'sessionsScheduled': 12}}));
      });
      await goToRoutines(tester);
      return server;
    }

    testWidgets('«Para ti» muestra solo las rutinas recomendadas con sus motivos', (tester) async {
      await openRoutines(tester, profileData: profile());
      expect(find.byKey(const Key('routine-t-1')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-2')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-3')), findsNothing, reason: 'no corresponde al perfil');
      expect(find.text('Recomendada'), findsNWidgets(2));
      expect(find.textContaining('Coincide con tu objetivo'), findsNWidgets(2));
      expect(find.textContaining('Elegidas por un profesional para bajar de peso'), findsOneWidget);
      expect(find.textContaining('Si estás empezando, conviene trabajar todo el cuerpo (full body)'), findsNWidgets(2), reason: 'el motivo de la división');
      expect(find.byKey(const Key('alternatives-title')), findsNothing, reason: 'sin alternativas no hay sección');
    });

    testWidgets('«Para ti» muestra después las otras divisiones para el mismo perfil', (tester) async {
      await openRoutines(tester, profileData: profile(), routines: [
        routineData(),
        routineData(id: 't-4', recommended: false, alternative: true, split: 'upper_lower'),
        routineData(id: 't-5', recommended: false, alternative: true, split: 'push_pull_legs'),
        routineData(id: 't-3', recommended: false, objective: 'subir'),
      ]);
      expect(find.text('Recomendada'), findsOneWidget);
      expect(find.textContaining('Full body · 3 sesiones · 2 a 3 días/semana'), findsOneWidget);
      final title = find.byKey(const Key('alternatives-title'));
      await tester.scrollUntilVisible(title, 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Otras formas de organizar tu semana'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('routine-t-5')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Upper/Lower · 4 sesiones · 4 días/semana'), findsOneWidget);
      expect(find.textContaining('Push/Pull/Legs · 3 sesiones · 3 a 6 días/semana'), findsOneWidget);
      expect(find.textContaining('organizada en otra división'), findsNWidgets(2));
      expect(find.byKey(const Key('routine-t-3')), findsNothing, reason: 'otro objetivo no es alternativa');
    });

    testWidgets('«Para ti» muestra el IMC y los avisos de las reglas de seguridad aprobadas', (tester) async {
      await openRoutines(
        tester,
        profileData: profile(weight: 50, height: 170, bmi: 17.3, category: 'bajo_peso'),
        body: {'bmi': 17.3, 'category': 'bajo_peso', 'label': 'bajo peso'},
        notices: [
          {'code': 'objective_adjusted', 'text': 'Con tu IMC (17.3, bajo peso) no recomendamos rutinas para bajar de peso: te mostramos rutinas para subir de peso. Consulta a un profesional de la salud.'},
          {'code': 'bmi_reference', 'text': 'El IMC es solo una referencia: no distingue músculo de grasa ni reemplaza una evaluación profesional.'},
        ],
      );
      expect(find.byKey(const Key('bmi-line')), findsOneWidget);
      expect(find.text('Tu IMC: 17,3 (bajo peso)'), findsOneWidget);
      expect(find.textContaining('no recomendamos rutinas para bajar de peso'), findsOneWidget);
      expect(find.textContaining('no distingue músculo de grasa'), findsOneWidget);
      expect(find.byKey(const Key('go-profile-body')), findsNothing, reason: 'ya informó su estatura y peso');
    });

    testWidgets('sin estatura ni peso invita a indicarlos para afinar las recomendaciones', (tester) async {
      final server = await openRoutines(
        tester,
        profileData: profile(),
        notices: [{'code': 'body_data_missing', 'text': 'Sin tu estatura y peso te mostramos rutinas generales de bajo impacto.'}],
      );
      server.get('/api/consents', {'policyVersion': 'politica-datos-2026-10-v1', 'consents': []});
      expect(find.byKey(const Key('notice-body_data_missing')), findsOneWidget);
      await press(tester, find.byKey(const Key('go-profile-body')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('age')), findsOneWidget, reason: 'lleva al perfil');
    });

    testWidgets('sin perfil invita a completarlo y no marca ninguna como recomendada', (tester) async {
      await openRoutines(tester, routines: [routineData(recommended: false)]);
      expect(find.byKey(const Key('go-profile-routines')), findsOneWidget);
      expect(find.byKey(const Key('no-recommended')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-1')), findsNothing);
    });

    testWidgets('sin coincidencias para el perfil invita a explorar todas las rutinas', (tester) async {
      await openRoutines(tester, routines: [routineData(recommended: false)], profileData: profile());
      expect(find.textContaining('Todavía no hay una rutina recomendada'), findsOneWidget);
    });

    testWidgets('«Todas» permite explorar el catálogo y filtrar por objetivo', (tester) async {
      await openRoutines(tester, profileData: profile());
      await tester.tap(find.text('Todas'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('routine-t-3')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('routine-t-3')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('filter-subir')), -300, scrollable: find.byType(Scrollable).first);
      await press(tester, find.byKey(const Key('filter-subir')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routine-t-3')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-1')), findsNothing);
      await press(tester, find.byKey(const Key('filter-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routine-t-1')), findsOneWidget);
    });

    testWidgets('«Todas» filtra también por división: full body, upper/lower o push/pull/legs', (tester) async {
      await openRoutines(tester, profileData: profile(), routines: [
        routineData(),
        routineData(id: 't-4', recommended: false, alternative: true, split: 'upper_lower'),
        routineData(id: 't-5', recommended: false, alternative: true, split: 'push_pull_legs'),
      ]);
      await tester.tap(find.text('Todas'));
      await tester.pumpAndSettle();
      expect(find.text('3 rutinas'), findsOneWidget);
      await press(tester, find.byKey(const Key('split-push_pull_legs')));
      await tester.pumpAndSettle();
      expect(find.text('1 rutina'), findsOneWidget);
      expect(find.byKey(const Key('routine-t-5')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-1')), findsNothing);
      await press(tester, find.byKey(const Key('split-upper_lower')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routine-t-4')), findsOneWidget);
      expect(find.byKey(const Key('routine-t-5')), findsNothing);
      await press(tester, find.byKey(const Key('split-all')));
      await tester.pumpAndSettle();
      expect(find.text('3 rutinas'), findsOneWidget);
    });

    testWidgets('«Ejercicios» lista la biblioteca aprobada y se filtra por grupo', (tester) async {
      await openRoutines(tester, profileData: profile());
      await tester.tap(find.text('Ejercicios'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('exercise-caminata')), findsOneWidget);
      await reveal(tester, find.byKey(const Key('exercise-curl')));
      expect(find.byKey(const Key('exercise-curl')), findsOneWidget);
      await press(tester, find.byKey(const Key('group-core')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('exercise-plancha')), findsOneWidget);
      expect(find.byKey(const Key('exercise-caminata')), findsNothing);
      await tester.tap(find.byKey(const Key('exercise-plancha')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Indicación sugerida: 2 series de 8 repeticiones'), findsOneWidget);
    });

    testWidgets('los grupos musculares son botones que explican brevemente de qué se trata cada uno', (tester) async {
      await openRoutines(tester, profileData: profile());
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      final core = find.byKey(const Key('group-chip-core'));
      await reveal(tester, core);
      await tester.tap(core);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('group-info-core')), findsOneWidget);
      expect(find.text('Ejercicios que mantienen el tronco firme y estable mientras brazos y piernas se mueven.'), findsOneWidget);
      expect(find.text('Abdominales (recto y transverso), oblicuos, zona lumbar y glúteos.'), findsOneWidget);
      expect(find.text('Consejo'), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('group-info-core')), findsNothing);
    });

    testWidgets('en «Ejercicios» explica todos los grupos o el grupo filtrado', (tester) async {
      await openRoutines(tester, profileData: profile());
      await tester.tap(find.text('Ejercicios'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('group-guide')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('group-guide-sheet')), findsOneWidget);
      expect(find.byKey(const Key('group-info-piernas')), findsOneWidget);
      expect(find.byKey(const Key('group-info-empuje')), findsOneWidget);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('group-traccion')));
      await tester.pumpAndSettle();
      expect(find.text('¿Qué es tracción?'), findsOneWidget);
      await press(tester, find.byKey(const Key('group-guide')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('group-info-traccion')), findsOneWidget);
      expect(find.byKey(const Key('group-info-piernas')), findsNothing);
      expect(find.textContaining('Equilibran el trabajo de empuje'), findsOneWidget);
    });

    testWidgets('avisa cuando la rutina pide más días de los que indica el perfil, sin impedir verla', (tester) async {
      await openRoutines(tester, routines: [routineData(fits: false)], profileData: profile(days: const [1]));
      expect(find.textContaining('al menos 2 días por semana'), findsOneWidget);
      expect(find.byKey(const Key('routine-t-1')), findsOneWidget);
    });

    testWidgets('empezar una rutina recomendada envía los días elegidos y vuelve a «Mi rutina» con el aviso', (tester) async {
      final server = await openRoutines(tester, profileData: profile());
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      expect(find.text('Rutina aprobada por un profesional'), findsOneWidget);
      expect(find.text('Full body: cuerpo completo en cada sesión'), findsOneWidget);
      String dayText(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;
      expect(dayText('day-plan-1'), 'Cuerpo completo A');
      expect(dayText('day-plan-3'), 'Cuerpo completo B');
      expect(dayText('day-plan-5'), 'Cuerpo completo A', reason: 'las sesiones se repiten en ciclo');
      expect(find.byKey(const Key('day-rest-2')), findsOneWidget, reason: 'los días no elegidos son de descanso');
      expect(find.byKey(const Key('day-rest-7')), findsOneWidget);
      await reveal(tester, find.text('3 series de 20 segundos · Zona media (core)'));
      expect(find.text('Sesión 2 · Cuerpo completo B'), findsOneWidget);
      await press(tester, find.byKey(const Key('start-routine')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start').single.body, {'source': 'recomendada', 'templateId': 't-1', 'days': [1, 3, 5]});
      expect(find.byKey(const Key('plan-name')).evaluate().isNotEmpty || find.byKey(const Key('no-plan')).evaluate().isNotEmpty, isTrue, reason: 'vuelve a la pestaña «Mi rutina»');
      expect(find.text('Tu rutina empezó. Tus sesiones ya están en tu agenda.'), findsOneWidget);
    });

    testWidgets('con una rutina vigente pide confirmar antes de reemplazarla', (tester) async {
      final server = await openRoutines(tester, profileData: profile(), plan: planData());
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('start-routine')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start'), isEmpty, reason: 'todavía no se confirmó');
      await tester.tap(find.byKey(const Key('confirm-start')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start'), hasLength(1));
    });

    testWidgets('no deja empezar con menos o más días de los que contempla la rutina', (tester) async {
      final server = await openRoutines(tester, profileData: profile(days: const [1]));
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('days-error')), findsNothing, reason: 'se completan los días hasta el mínimo');
      await press(tester, find.byKey(const Key('day-3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('days-error')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('start-routine'))).onPressed, isNull);
      expect(server.calledTo('POST', '/api/plans/start'), isEmpty);
    });

    testWidgets('un error al empezar se informa y la persona sigue en el detalle', (tester) async {
      final server = await openRoutines(tester, profileData: profile());
      server.on('POST', '/api/plans/start', (_, _) => FakeResponse(409, error('TEMPLATE_NOT_AVAILABLE', 'Esa rutina ya no está disponible. Elige otra de la lista.')));
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('start-routine')));
      await tester.pumpAndSettle();
      expect(find.text('Esa rutina ya no está disponible. Elige otra de la lista.'), findsOneWidget);
      expect(find.byKey(const Key('start-routine')), findsOneWidget);
    });
    testWidgets('avisa cuando dos días seguidos trabajan los mismos músculos y deja de avisar al separarlos', (tester) async {
      final server = await openRoutines(tester, profileData: profile(days: const [1, 2]));
      final legs = {'id': 'e-sentadilla', 'code': 'sentadilla', 'name': 'Sentadilla', 'description': 'x', 'muscleGroup': 'piernas', 'requiresEquipment': false, 'prescription': '3 series de 12 repeticiones', 'defaultPrescription': '3 series de 12 repeticiones'};
      server.get('/api/routines/t-1', {'routine': {
        ...routineData(), 'sessions': [
          {'sessionNo': 1, 'label': 'Cuerpo completo A', 'exercises': [legs]},
          {'sessionNo': 2, 'label': 'Cuerpo completo B', 'exercises': [legs]},
        ],
      }});
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Lunes y martes trabajas piernas dos días seguidos'), findsOneWidget);
      await press(tester, find.byKey(const Key('day-2')));
      await press(tester, find.byKey(const Key('day-4')));
      await tester.pumpAndSettle();
      expect(find.textContaining('dos días seguidos'), findsNothing);
    });

    testWidgets('una rutina recomendada se puede personalizar como rutina propia, con sus sesiones en los días elegidos', (tester) async {
      final server = await openRoutines(tester, profileData: profile());
      server.on('POST', '/api/plans/start', (_, _) => FakeResponse(201, {'plan': {'id': 'pl-3', 'version': 1, 'sessionsScheduled': 12}}));
      await press(tester, find.byKey(const Key('routine-t-1')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('customize-routine')));
      await tester.pumpAndSettle();
      expect(find.text('Crear mi rutina'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('routine-name'))).controller!.text, 'Full body personalizada');
      await reveal(tester, find.text('Lunes · Cuerpo completo A'));
      expect(find.text('Lunes · Cuerpo completo A'), findsOneWidget);
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start').single.body, {
        'source': 'propia', 'name': 'Full body personalizada', 'days': [1, 3, 5],
        'sessions': [
          {'label': 'Cuerpo completo A', 'exercises': [{'exerciseId': 'e-caminata'}]},
          {'label': 'Cuerpo completo B', 'exercises': [{'exerciseId': 'e-plancha'}]},
          {'label': 'Cuerpo completo A', 'exercises': [{'exerciseId': 'e-caminata'}]},
        ],
      });
      expect(find.text('Tu rutina empezó. Tus sesiones ya están en tu agenda.'), findsOneWidget);
    });

    testWidgets('«Todas» busca por nombre y filtra por nivel y equipo; «Ejercicios» busca y filtra por equipo', (tester) async {
      await openRoutines(tester, profileData: profile(), routines: [routineData(), routineData(id: 't-3', recommended: false, objective: 'subir')]);
      await tester.tap(find.text('Todas'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('routine-search')), 'SUBIR');
      await tester.pumpAndSettle();
      expect(find.text('1 rutina'), findsOneWidget);
      expect(find.byKey(const Key('routine-t-3')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('routine-search')), '');
      await press(tester, find.byKey(const Key('level-con_experiencia')));
      await tester.pumpAndSettle();
      expect(find.text('0 rutinas'), findsOneWidget);
      await press(tester, find.byKey(const Key('level-con_experiencia')));
      await tester.pumpAndSettle();
      expect(find.text('2 rutinas'), findsOneWidget);

      await reveal(tester, find.text('Ejercicios'), delta: -300);
      await tester.tap(find.text('Ejercicios'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('exercise-search')), 'sentad');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('exercise-mini-sentadillas')), findsOneWidget);
      expect(find.byKey(const Key('exercise-caminata')), findsNothing);
      await tester.enterText(find.byKey(const Key('exercise-search')), '');
      await press(tester, find.byKey(const Key('exercise-equipment-con_equipo')));
      await tester.pumpAndSettle();
      expect(find.text('1 ejercicio'), findsOneWidget);
      expect(find.byKey(const Key('exercise-curl')), findsOneWidget);
    });

    testWidgets('cada rutina muestra su semana: días de entrenamiento según el perfil y días de descanso', (tester) async {
      await openRoutines(tester, profileData: profile());
      expect(find.byKey(const Key('routine-week-t-1')), findsOneWidget);
      expect(find.byTooltip('Lunes: Cuerpo completo A'), findsWidgets);
      expect(find.byTooltip('Martes: descanso'), findsWidgets);
    });

  });

  group('Armar una rutina propia (RF005)', () {
    Future<FakeServer> openBuilder(WidgetTester tester, {bool suggestions = true}) async {
      final server = await signedIn(tester, (server) {
        planRoutes(server, profileData: profile());
        routinesRoutes(server, exercises: [exerciseData('caminata', 'Caminata', 'cardio'), exerciseData('plancha', 'Plancha', 'core')], profileData: profile());
        if (suggestions) {
          server.get('/api/exercises/suggestions', {'rulesVersion': 1, 'objective': 'bajar', 'focus': ['cardio', 'piernas', 'core'], 'exercises': [
            exerciseData('caminata', 'Caminata', 'cardio', suggested: true, reason: 'Sugerido para bajar de peso: trabaja el sistema cardiovascular.'),
            exerciseData('plancha', 'Plancha', 'core', suggested: true, reason: 'Sugerido para bajar de peso: trabaja la zona media (core).'),
            exerciseData('estiramiento', 'Estiramiento', 'movilidad', reason: 'Disponible para tu nivel y equipo.'),
          ]});
        } else {
          server.on('GET', '/api/exercises/suggestions', (_, _) => FakeResponse(409, error('NO_APPROVED_RULES', 'Aún no hay reglas de recomendación aprobadas por el preparador físico.')));
        }
        server.on('POST', '/api/plans/start', (_, _) => FakeResponse(201, {'plan': {'id': 'pl-2', 'version': 1, 'sessionsScheduled': 8}}));
      });
      await goToRoutines(tester);
      await press(tester, find.byKey(const Key('build-routine')));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('elige nombre, días y ejercicios sugeridos, ajusta las series y empieza al instante', (tester) async {
      final server = await openBuilder(tester);
      await tester.enterText(find.byKey(const Key('routine-name')), 'Mi rutina');
      await press(tester, find.byKey(const Key('day-2')));
      await press(tester, find.byKey(const Key('day-4')));
      await tester.pumpAndSettle();
      expect(find.text('Martes · Sesión 1'), findsOneWidget);
      expect(find.text('Jueves · Sesión 2'), findsOneWidget);

      await press(tester, find.byKey(const Key('add-2')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sugeridos para bajar de peso'), findsOneWidget);
      expect(find.text('Sugerido para bajar de peso: trabaja el sistema cardiovascular.'), findsOneWidget);
      await pick(tester, 'caminata');
      expect(find.text('Sugerida: 2 series de 8 repeticiones'), findsOneWidget);

      await press(tester, find.byKey(const Key('edit-2-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sets-field')), '3');
      await tester.enterText(find.byKey(const Key('amount-field')), '12');
      await tester.tap(find.byKey(const Key('save-prescription')));
      await tester.pumpAndSettle();
      expect(find.text('3 series de 12 repeticiones'), findsOneWidget);

      await press(tester, find.byKey(const Key('add-4')));
      await tester.pumpAndSettle();
      await pick(tester, 'plancha');
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start').single.body, {
        'source': 'propia', 'name': 'Mi rutina', 'days': [2, 4],
        'sessions': [
          {'exercises': [{'exerciseId': 'e-caminata', 'sets': 3, 'reps': 12}]},
          {'exercises': [{'exerciseId': 'e-plancha'}]},
        ],
      });
      expect(find.text('Tu rutina empezó. Tus sesiones ya están en tu agenda.'), findsOneWidget);
    });

    testWidgets('los segundos se envían como tales y «usar la sugerida» quita el ajuste', (tester) async {
      final server = await openBuilder(tester);
      await tester.enterText(find.byKey(const Key('routine-name')), 'Plancha diaria');
      await press(tester, find.byKey(const Key('day-1')));
      await press(tester, find.byKey(const Key('add-1')));
      await tester.pumpAndSettle();
      await pick(tester, 'plancha');
      await press(tester, find.byKey(const Key('edit-1-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unit-seconds')));
      await tester.enterText(find.byKey(const Key('sets-field')), '2');
      await tester.enterText(find.byKey(const Key('amount-field')), '30');
      await tester.tap(find.byKey(const Key('save-prescription')));
      await tester.pumpAndSettle();
      expect(find.text('2 series de 30 segundos'), findsOneWidget);
      await press(tester, find.byKey(const Key('edit-1-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('use-default')));
      await tester.pumpAndSettle();
      expect(find.text('Sugerida: 2 series de 8 repeticiones'), findsOneWidget);
      await press(tester, find.byKey(const Key('edit-1-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unit-seconds')));
      await tester.enterText(find.byKey(const Key('sets-field')), '4');
      await tester.enterText(find.byKey(const Key('amount-field')), '45');
      await tester.tap(find.byKey(const Key('save-prescription')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(((server.calledTo('POST', '/api/plans/start').single.body!['sessions'] as List).single as Map)['exercises'], [{'exerciseId': 'e-plancha', 'sets': 4, 'seconds': 45}]);
    });

    testWidgets('limita las series y repeticiones a valores seguros antes de guardar el ajuste', (tester) async {
      await openBuilder(tester);
      await tester.enterText(find.byKey(const Key('routine-name')), 'X');
      await press(tester, find.byKey(const Key('day-1')));
      await press(tester, find.byKey(const Key('add-1')));
      await tester.pumpAndSettle();
      await pick(tester, 'caminata');
      await press(tester, find.byKey(const Key('edit-1-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sets-field')), '9');
      await tester.enterText(find.byKey(const Key('amount-field')), '10');
      await tester.tap(find.byKey(const Key('save-prescription')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('edit-error')), findsOneWidget);
      expect(find.byKey(const Key('save-prescription')), findsOneWidget, reason: 'el diálogo sigue abierto hasta que los valores sean válidos');
    });

    testWidgets('pide nombre, al menos un día y un ejercicio por día antes de enviar', (tester) async {
      final server = await openBuilder(tester);
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(find.text('Ponle un nombre a tu rutina.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('routine-name')), 'Mi rutina');
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(find.text('Elige al menos un día.'), findsOneWidget);
      await press(tester, find.byKey(const Key('day-2')));
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(find.text('Agrega al menos un ejercicio a cada día.'), findsOneWidget);
      expect(server.calledTo('POST', '/api/plans/start'), isEmpty);
    });

    testWidgets('un ejercicio ya agregado a un día no se ofrece de nuevo y se puede quitar', (tester) async {
      await openBuilder(tester);
      await press(tester, find.byKey(const Key('day-2')));
      await press(tester, find.byKey(const Key('add-2')));
      await tester.pumpAndSettle();
      await pick(tester, 'caminata');
      await press(tester, find.byKey(const Key('add-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick-caminata')), findsNothing);
      expect(find.byKey(const Key('pick-plancha')), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('remove-2-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('item-2-0')), findsNothing);
    });

    testWidgets('sin reglas aprobadas el selector ofrece igualmente la biblioteca aprobada', (tester) async {
      await openBuilder(tester, suggestions: false);
      await press(tester, find.byKey(const Key('day-2')));
      await press(tester, find.byKey(const Key('add-2')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sugeridos para'), findsNothing);
      expect(find.byKey(const Key('pick-caminata')), findsOneWidget);
    });
    testWidgets('nombra cada sesión, ordena los ejercicios y muestra el equilibrio de grupos de la semana', (tester) async {
      final server = await openBuilder(tester);
      await tester.enterText(find.byKey(const Key('routine-name')), 'Mi semana');
      await press(tester, find.byKey(const Key('day-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('day-rest-2')), findsOneWidget, reason: 'los días no elegidos son de descanso');
      await press(tester, find.byKey(const Key('add-1')));
      await tester.pumpAndSettle();
      await pick(tester, 'caminata');
      await press(tester, find.byKey(const Key('add-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('picker-search')), 'plan');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick-estiramiento')), findsNothing, reason: 'la búsqueda filtra por nombre');
      await pick(tester, 'plancha');
      expect(find.textContaining('Aún no incluyes ejercicios de piernas, empuje, tracción'), findsOneWidget);
      expect(find.text('Cardio: 1'), findsOneWidget);

      await press(tester, find.byKey(const Key('order-1-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bajar'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const Key('item-1-0')), matching: find.text('Plancha')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('session-label-1')), 'Cardio y core');
      await tester.pumpAndSettle();
      expect(find.text('Lunes · Cardio y core'), findsOneWidget);
      await press(tester, find.byKey(const Key('start-custom')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/plans/start').single.body, {
        'source': 'propia', 'name': 'Mi semana', 'days': [1],
        'sessions': [{'label': 'Cardio y core', 'exercises': [{'exerciseId': 'e-plancha'}, {'exerciseId': 'e-caminata'}]}],
      });
    });

  });

  group('Perfil (RF001, RF002)', () {
    Future<FakeServer> openProfile(WidgetTester tester, {bool fictitious = false, Map<String, dynamic>? existing, bool bodyConsent = false, bool nutritionConsent = false}) async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('user', fictitious: fictitious))
        ..get('/api/consents', {'policyVersion': 'politica-datos-2026-10-v1', 'consents': [
          {'purpose': 'recordatorios', 'granted': true}, {'purpose': 'seguimiento_progreso', 'granted': false},
          {'purpose': 'datos_corporales', 'granted': bodyConsent}, {'purpose': 'datos_nutricionales', 'granted': nutritionConsent},
        ]});
      planRoutes(server, profileData: existing);
      server.get('/api/profiles/me', {'profile': existing});
      await pumpApp(tester, server);
      await signIn(tester);
      await tester.tap(find.text('Perfil'));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('valida edad adulta y días antes de guardar; no escribe nada si hay errores', (tester) async {
      final server = await openProfile(tester);
      await tester.enterText(find.byKey(const Key('age')), '17');
      await press(tester, find.byKey(const Key('save-profile')));
      await tester.pumpAndSettle();
      expect(find.textContaining('entre 18 y 120'), findsOneWidget);
      expect(find.byKey(const Key('days-error')), findsOneWidget);
      expect(server.calls.where((call) => call.method == 'PUT'), isEmpty);
    });

    testWidgets('guarda el perfil con los días ordenados y avisa que se creó una versión nueva', (tester) async {
      final server = await openProfile(tester);
      server.on('PUT', '/api/profiles/me', (_, _) => {'profile': profile()});
      await tester.enterText(find.byKey(const Key('age')), '30');
      await press(tester, find.byKey(const Key('day-5')));
      await press(tester, find.byKey(const Key('day-1')));
      await press(tester, find.byKey(const Key('duration-45')));
      await press(tester, find.byKey(const Key('save-profile')));
      await tester.pumpAndSettle();
      final body = server.calls.firstWhere((call) => call.method == 'PUT').body!;
      expect(body, {'age': 30, 'objective': 'bajar', 'level': 'principiante', 'days': [1, 5], 'durationMinutes': 45, 'equipment': 'sin_equipo'});
      expect(find.textContaining('Tu rutina actual no cambia'), findsOneWidget);
    });

    testWidgets('el sexo y la actividad se piden solo con su consentimiento específico, también en cuentas reales', (tester) async {
      final server = await openProfile(tester, bodyConsent: true);
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      expect(find.byKey(const Key('weight')), findsOneWidget, reason: 'la estatura y el peso son datos normales del perfil');
      expect(find.byKey(const Key('sex')), findsNothing);
      await press(tester, find.byKey(const Key('consent-nutrition')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body, {'purpose': 'datos_nutricionales', 'granted': true, 'policyVersion': 'politica-datos-2026-10-v1'});
      await tester.scrollUntilVisible(find.byKey(const Key('activity')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(const Key('sex')), findsOneWidget);
    });

    testWidgets('con los datos nutricionales se muestran el mantenimiento y las calorías de la pauta', (tester) async {
      final server = await openProfile(tester, existing: profile(nutrition: true), bodyConsent: true, nutritionConsent: true);
      server.get('/api/estimates/energy', {'estimate': {
        'formula': {'name': 'Mifflin-St Jeor', 'version': 1}, 'restingEnergyKcal': 1780, 'maintenanceKcal': 2759, 'targetKcal': 2200, 'objectiveLabel': 'déficit',
        'adjustments': 'Factor de actividad 1,55 y déficit (-20 %) según las reglas nutricionales aprobadas v1.', 'notice': 'Es una estimación de referencia: no sustituye una evaluación profesional.',
      }});
      await press(tester, find.byKey(const Key('estimate')));
      await tester.pumpAndSettle();
      expect(find.text('Gasto en reposo: 1780 kcal/día'), findsOneWidget);
      expect(find.text('Mantenimiento: 2.759 kcal/día'), findsOneWidget);
      expect(find.text('Tu pauta (déficit): 2.200 kcal/día'), findsOneWidget);
      expect(find.textContaining('no sustituye una evaluación profesional'), findsOneWidget);
    });

    testWidgets('el perfil permite autorizar la evaluación del piloto y leer la política', (tester) async {
      final server = await openProfile(tester);
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      await press(tester, find.byKey(const Key('consent-pilot')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body, {'purpose': 'evaluacion_piloto', 'granted': true, 'policyVersion': 'politica-datos-2026-10-v1'});
      await press(tester, find.byKey(const Key('policy-link')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('policy-dialog')), findsOneWidget);
    });

    testWidgets('revocar un consentimiento llama a la API con la versión de la política', (tester) async {
      final server = await openProfile(tester);
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      await press(tester, find.byKey(const Key('consent-reminders')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body, {'purpose': 'recordatorios', 'granted': false, 'policyVersion': 'politica-datos-2026-10-v1'});
    });
  });

  group('Estatura y peso con consentimiento específico: IMC (RF001, RF009)', () {
    Future<FakeServer> openProfile(WidgetTester tester, {required bool granted, Map<String, dynamic>? existing}) async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('user'))
        ..get('/api/consents', {'policyVersion': 'politica-datos-2026-10-v1', 'consents': [{'purpose': 'datos_corporales', 'granted': granted}, {'purpose': 'recordatorios', 'granted': true}]});
      planRoutes(server, profileData: existing ?? profile());
      await pumpApp(tester, server);
      await signIn(tester);
      await tester.tap(find.text('Perfil'));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('revocar la estatura y el peso pide confirmar, y cancelar no borra nada', (tester) async {
      final server = await openProfile(tester, granted: true, existing: profile(weight: 70, height: 175, bmi: 22.9, category: 'normal'));
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      await press(tester, find.byKey(const Key('consent-body-data')));
      await tester.pumpAndSettle();
      expect(find.textContaining('tu historial de peso. No se puede deshacer.'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents'), isEmpty);
      expect(find.byKey(const Key('weight')), findsOneWidget);

      await press(tester, find.byKey(const Key('consent-body-data')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-revoke')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body, {'purpose': 'datos_corporales', 'granted': false, 'policyVersion': 'politica-datos-2026-10-v1'});
      expect(find.byKey(const Key('weight')), findsNothing);
    });

    testWidgets('sin consentimiento no se piden la estatura ni el peso y se puede otorgar desde el perfil', (tester) async {
      final server = await openProfile(tester, granted: false);
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      expect(find.byKey(const Key('weight')), findsNothing);
      await press(tester, find.byKey(const Key('consent-body-data')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body, {'purpose': 'datos_corporales', 'granted': true, 'policyVersion': 'politica-datos-2026-10-v1'});
      expect(find.byKey(const Key('weight')), findsOneWidget);
      expect(find.byKey(const Key('height')), findsOneWidget);
    });

    testWidgets('con consentimiento la estatura y el peso viajan en el perfil y se muestra el IMC calculado', (tester) async {
      final server = await openProfile(tester, granted: true, existing: profile(weight: 70, height: 175, bmi: 22.9, category: 'normal'));
      server.on('PUT', '/api/profiles/me', (_, _) => {'profile': profile(version: 2, weight: 65, height: 170, bmi: 22.5, category: 'normal')});
      expect(find.text('Tu IMC: 22,9 · peso normal. Es solo una referencia: no distingue músculo de grasa.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('height')), '170');
      await tester.enterText(find.byKey(const Key('weight')), '65,5');
      await press(tester, find.byKey(const Key('save-profile')));
      await tester.pumpAndSettle();
      final body = server.calledTo('PUT', '/api/profiles/me').single.body!;
      expect([body['heightCm'], body['weightKg']], [170, 65.5]);
      expect(body.containsKey('sexParam'), isFalse);
      expect(find.textContaining('Tu rutina actual no cambia'), findsOneWidget);
    });

    testWidgets('la estatura y el peso van juntos y dentro de rangos humanos; si falla, no se escribe nada', (tester) async {
      final server = await openProfile(tester, granted: true);
      Future<void> saveAndGoUp() async {
        await press(tester, find.byKey(const Key('save-profile')));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.byKey(const Key('height')), -300, scrollable: find.byType(Scrollable).first);
      }
      await tester.enterText(find.byKey(const Key('age')), '30');
      await press(tester, find.byKey(const Key('day-1')));
      await tester.enterText(find.byKey(const Key('weight')), '70');
      await saveAndGoUp();
      expect(find.text('Entre 100 y 250 cm.'), findsOneWidget, reason: 'falta la estatura');
      await tester.enterText(find.byKey(const Key('height')), '90');
      await saveAndGoUp();
      expect(find.text('Entre 100 y 250 cm.'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('height')), '170');
      await tester.enterText(find.byKey(const Key('weight')), '20');
      await saveAndGoUp();
      expect(find.text('Entre 30 y 300 kg.'), findsOneWidget);
      expect(server.calls.where((call) => call.method == 'PUT'), isEmpty);
    });

    testWidgets('al revocar el consentimiento los campos se vacían y no se envían', (tester) async {
      final server = await openProfile(tester, granted: true, existing: profile(weight: 70, height: 175, bmi: 22.9, category: 'normal'));
      server.on('POST', '/api/consents', (_, _) => FakeResponse(201, {}));
      server.on('PUT', '/api/profiles/me', (_, _) => {'profile': profile(version: 2)});
      expect(find.byKey(const Key('weight')), findsOneWidget);
      await press(tester, find.byKey(const Key('consent-body-data')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-revoke')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/consents').single.body!['granted'], false);
      expect(find.byKey(const Key('weight')), findsNothing);
      await press(tester, find.byKey(const Key('save-profile')));
      await tester.pumpAndSettle();
      final body = server.calledTo('PUT', '/api/profiles/me').single.body!;
      expect(body.containsKey('weightKg') || body.containsKey('heightCm'), isFalse);
    });
  });

  group('Mis datos (RF009) y avisos (RF008)', () {
    testWidgets('solicitar un derecho muestra el comprobante y la solicitud queda listada', (tester) async {
      final requests = <Map<String, dynamic>>[];
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      server.on('GET', '/api/data-requests/me', (_, _) => {'requests': requests});
      server.on('POST', '/api/data-requests', (_, body) {
        final request = {'id': 'r-1', 'type': body!['type'], 'status': 'recibida', 'receiptCode': 'DR-20261102-ABC123', 'dueAt': '2026-12-02T15:00:00.000Z'};
        requests.add(request);
        return FakeResponse(201, {'request': request});
      });
      await pumpApp(tester, server);
      await signIn(tester);
      await tester.tap(find.text('Mis datos'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('right-acceso')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/data-requests').single.body, {'type': 'acceso'});
      expect(find.textContaining('DR-20261102-ABC123'), findsWidgets);
    });

    testWidgets('la eliminación pide confirmación antes de enviar la solicitud', (tester) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      server.get('/api/data-requests/me', {'requests': []});
      server.on('POST', '/api/data-requests', (_, body) => FakeResponse(201, {'request': {'id': 'r-2', 'type': 'eliminacion', 'receiptCode': 'DR-X', 'status': 'recibida', 'dueAt': '2026-12-02T15:00:00.000Z'}}));
      await pumpApp(tester, server);
      await signIn(tester);
      await tester.tap(find.text('Mis datos'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('right-eliminacion')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/data-requests'), isEmpty);
      await press(tester, find.byKey(const Key('confirm-erase')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/data-requests').single.body, {'type': 'eliminacion'});
    });

    testWidgets('los avisos se listan y se marcan como leídos al tocarlos', (tester) async {
      var read = false;
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
      planRoutes(server);
      server.on('GET', '/api/notifications/me', (_, _) => {'unread': read ? 0 : 1, 'notifications': [{'id': 'n-1', 'type': 'solicitud_derechos', 'message': 'Tu solicitud sobre datos personales fue resuelta.', 'createdAt': '2026-11-02T15:00:00.000Z', 'read': read}]});
      server.on('POST', '/api/notifications/n-1/read', (_, _) { read = true; return FakeResponse(204, null); });
      await pumpApp(tester, server);
      await signIn(tester);
      await tester.tap(find.byKey(const Key('open-notifications')));
      await tester.pumpAndSettle();
      expect(find.text('1 sin leer'), findsOneWidget);
      await tester.tap(find.text('Tu solicitud sobre datos personales fue resuelta.'));
      await tester.pumpAndSettle();
      expect(find.text('0 sin leer'), findsOneWidget);
    });
  });

  group('Catálogo del preparador físico: aprueba una vez, para todas las personas (RF005)', () {
    Map<String, dynamic> template(String id, String status, {String name = 'Bajar de peso · principiante · sin equipo · 60 a 80 kg'}) => {
      'id': id, 'code': 'demo-$id', 'version': status == 'draft' ? 2 : 1, 'name': name, 'summary': 'Demostración.', 'objective': 'bajar', 'level': 'principiante', 'equipment': 'sin_equipo',
      'bmiCategory': 'normal', 'split': 'full_body', 'sessionLabels': ['Cuerpo completo A'], 'minDays': 2, 'maxDays': 3, 'sessionMinutes': 30, 'weeks': 4, 'status': status,
    };

    Future<FakeServer> openCatalog(WidgetTester tester, {List<Map<String, dynamic>>? templates, List<Map<String, dynamic>>? exercises, List<Map<String, dynamic>>? rules}) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('trainer'));
      FakeCatalog(
        server,
        templates: templates ?? [template('t-2', 'approved', name: 'Mantener peso'), template('t-1', 'draft')],
        sessions: {'t-1': [
          {'sessionNo': 1, 'label': 'Cuerpo completo A', 'exercises': [{'code': 'caminata', 'name': 'Caminata', 'prescription': '10 minutos', 'status': 'approved'}]},
        ]},
        exercises: exercises ?? [exerciseData('caminata', 'Caminata', 'cardio'), exerciseData('sentadilla', 'Sentadilla', 'piernas'), {...exerciseData('zancada', 'Zancada lateral', 'piernas'), 'status': 'draft'}],
        rules: rules ?? [
          {'id': 'r-2', 'domain': 'entrenamiento', 'version': 2, 'status': 'draft', 'changeNote': 'Más movilidad al inicio'},
          {'id': 'r-1', 'domain': 'entrenamiento', 'version': 1, 'status': 'approved', 'changeNote': null},
          {'id': 'n-1', 'domain': 'nutricion', 'version': 1, 'status': 'approved', 'changeNote': null},
        ],
      );
      await pumpApp(tester, server);
      await signIn(tester, email: 'preparador@prueba.cl');
      return server;
    }

    /// Elige una opción de una lista desplegable del formulario.
    Future<void> choose(WidgetTester tester, String key, String option) async {
      await press(tester, find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    Future<void> openTab(WidgetTester tester, String tab) async {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
    }

    testWidgets('lista primero las rutinas pendientes y permite revisarlas y aprobarlas', (tester) async {
      final server = await openCatalog(tester);
      expect(find.text('Catálogo'), findsOneWidget);
      expect(find.text('1 rutina espera tu aprobación.'), findsOneWidget);
      final draftPosition = tester.getTopLeft(find.byKey(const Key('template-t-1'))).dy;
      final approvedPosition = tester.getTopLeft(find.byKey(const Key('template-t-2'))).dy;
      expect(draftPosition, lessThan(approvedPosition), reason: 'los borradores van primero');
      await press(tester, find.byKey(const Key('template-t-1')));
      await tester.pumpAndSettle();
      expect(find.text('Caminata'), findsOneWidget);
      expect(find.text('10 minutos'), findsOneWidget);
      expect(find.text('Sesión 1 · Cuerpo completo A'), findsOneWidget);
      expect(find.textContaining('Full body · Principiante'), findsOneWidget);
      await press(tester, find.byKey(const Key('approve-template')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/templates/t-1/approve'), hasLength(1));
      expect(find.text('No hay rutinas pendientes de aprobación.'), findsOneWidget, reason: 'vuelve a la lista actualizada');
    });

    testWidgets('si falta aprobar un ejercicio de la rutina, informa el motivo y la rutina sigue en borrador', (tester) async {
      final server = await openCatalog(tester);
      server.on('POST', '/api/catalog/templates/t-1/approve', (_, _) => FakeResponse(409, error('EXERCISES_NOT_APPROVED', 'Aprueba antes estos ejercicios: zancada-lateral.')));
      await press(tester, find.byKey(const Key('template-t-1')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('approve-template')));
      await tester.pumpAndSettle();
      expect(find.text('Aprueba antes estos ejercicios: zancada-lateral.'), findsOneWidget);
      expect(find.byKey(const Key('approve-template')), findsOneWidget);
    });

    testWidgets('ejercicios: aprueba un borrador y retira uno aprobado', (tester) async {
      final server = await openCatalog(tester);
      server.on('POST', '/api/catalog/exercises/e-zancada/approve', (_, _) => {'exercise': {'status': 'approved'}});
      server.on('POST', '/api/catalog/exercises/e-caminata/retire', (_, _) => {'exercise': {'status': 'retired'}});
      await tester.tap(find.text('Ejercicios'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('approve-exercise-e-zancada')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/exercises/e-zancada/approve'), hasLength(1));
      await press(tester, find.byKey(const Key('retire-exercise-e-caminata')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/exercises/e-caminata/retire'), hasLength(1));
    });

    testWidgets('ejercicios: crea un borrador con grupo, nivel e indicación sugerida', (tester) async {
      final server = await openCatalog(tester);
      server.on('POST', '/api/catalog/exercises', (_, _) => FakeResponse(201, {'exercise': {'id': 'x', 'status': 'draft'}}));
      await tester.tap(find.text('Ejercicios'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-exercise')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('exercise-name')), 'Puente de glúteos');
      await tester.enterText(find.byKey(const Key('exercise-code')), 'puente-de-gluteos');
      await tester.enterText(find.byKey(const Key('exercise-description')), 'Elevar la cadera desde el suelo.');
      await tester.enterText(find.byKey(const Key('exercise-prescription')), '2 series de 10 repeticiones');
      await tester.tap(find.byKey(const Key('save-exercise')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/exercises').single.body, {
        'code': 'puente-de-gluteos', 'name': 'Puente de glúteos', 'description': 'Elevar la cadera desde el suelo.',
        'muscleGroup': 'piernas', 'minLevel': 'principiante', 'requiresEquipment': false, 'highImpact': false, 'defaultPrescription': '2 series de 10 repeticiones',
      });
      expect(find.textContaining('Ejercicio guardado como borrador'), findsOneWidget);
    });

    testWidgets('reglas: muestra solo las de entrenamiento y aprueba una versión en borrador', (tester) async {
      final server = await openCatalog(tester);
      server.on('POST', '/api/catalog/rules/r-2/approve', (_, _) => {'rules': {'status': 'approved'}});
      await tester.tap(find.text('Reglas'));
      await tester.pumpAndSettle();
      expect(find.text('Reglas de entrenamiento · versión 2'), findsOneWidget);
      expect(find.text('Reglas de entrenamiento · versión 1'), findsOneWidget);
      expect(find.textContaining('nutricion'), findsNothing);
      await press(tester, find.byKey(const Key('approve-rules-r-2')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/rules/r-2/approve'), hasLength(1));
    });

    testWidgets('redacta una rutina en borrador con sus sesiones, ejercicios aprobados e indicaciones, y queda pendiente de aprobación', (tester) async {
      final server = await openCatalog(tester);
      await tester.tap(find.byKey(const Key('new-template')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('template-name')), 'Full body · Mantener peso · Principiante');
      await tester.enterText(find.byKey(const Key('template-code')), 'full-body-mantener');
      await tester.enterText(find.byKey(const Key('template-summary')), 'Cuerpo completo dos o tres días por semana.');
      await choose(tester, 'template-objective', 'Mantener peso');
      await choose(tester, 'template-category', 'IMC normal');
      await choose(tester, 'template-split', 'Upper/Lower');
      expect(find.text('Tren superior e inferior en días distintos'), findsOneWidget, reason: 'explica la división elegida');
      await choose(tester, 'template-min-days', '4');
      await choose(tester, 'template-max-days', '5');
      await choose(tester, 'template-minutes', '45 min');
      await reveal(tester, find.byKey(const Key('session-name-1')));
      await tester.enterText(find.byKey(const Key('session-name-1')), 'Tren superior A');
      await press(tester, find.byKey(const Key('add-exercise-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick-zancada')), findsNothing, reason: 'solo se ofrecen ejercicios aprobados');
      await pick(tester, 'caminata');
      expect(find.text('2 series de 8 repeticiones'), findsOneWidget, reason: 'copia la indicación sugerida del ejercicio');
      await tester.enterText(find.byKey(const Key('prescription-1-1')), '15 minutos a ritmo cómodo');
      await press(tester, find.byKey(const Key('add-session')));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('session-name-2')));
      await tester.enterText(find.byKey(const Key('session-name-2')), 'Tren inferior A');
      await press(tester, find.byKey(const Key('add-exercise-2')));
      await tester.pumpAndSettle();
      await pick(tester, 'sentadilla');
      await press(tester, find.byKey(const Key('save-template')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/templates').single.body, {
        'code': 'full-body-mantener', 'name': 'Full body · Mantener peso · Principiante', 'summary': 'Cuerpo completo dos o tres días por semana.',
        'objective': 'mantener', 'level': 'principiante', 'equipment': 'sin_equipo', 'bmiCategory': 'normal', 'split': 'upper_lower',
        'minDays': 4, 'maxDays': 5, 'sessionMinutes': 45, 'weeks': 4,
        'sessions': [
          {'sessionNo': 1, 'label': 'Tren superior A', 'exercises': [{'code': 'caminata', 'prescription': '15 minutos a ritmo cómodo'}]},
          {'sessionNo': 2, 'label': 'Tren inferior A', 'exercises': [{'code': 'sentadilla', 'prescription': '2 series de 8 repeticiones'}]},
        ],
      });
      expect(find.text('Rutina guardada como borrador (versión 1). Revísala y apruébala para publicarla.'), findsOneWidget);
      expect(find.text('2 rutinas esperan tu aprobación.'), findsOneWidget, reason: 'la rutina nueva queda entre las pendientes');
      await press(tester, find.byKey(const Key('template-t-new-3')));
      await tester.pumpAndSettle();
      expect(find.text('Sesión 2 · Tren inferior A'), findsOneWidget);
      expect(find.text('15 minutos a ritmo cómodo'), findsOneWidget);
      await press(tester, find.byKey(const Key('approve-template')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/templates/t-new-3/approve'), hasLength(1));
      expect(find.text('1 rutina espera tu aprobación.'), findsOneWidget);
    });

    testWidgets('al redactar una rutina ordena y quita ejercicios y sesiones antes de guardar', (tester) async {
      final server = await openCatalog(tester);
      await tester.tap(find.byKey(const Key('new-template')));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('add-exercise-1')));
      for (final code in ['caminata', 'sentadilla']) {
        await press(tester, find.byKey(const Key('add-exercise-1')));
        await tester.pumpAndSettle();
        await pick(tester, code);
      }
      await press(tester, find.byKey(const Key('exercise-menu-1-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Subir'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('add-exercise-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick-caminata')), findsNothing, reason: 'un ejercicio ya agregado a la sesión no se ofrece de nuevo');
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('exercise-menu-1-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('add-session')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('remove-session-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('template-session-2')), findsNothing);
      await press(tester, find.byKey(const Key('save-template')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/templates').single.body!['sessions'], [
        {'sessionNo': 1, 'label': '', 'exercises': [{'code': 'sentadilla', 'prescription': '2 series de 8 repeticiones'}]},
      ]);
    });

    testWidgets('si la API rechaza la rutina, muestra su mensaje y conserva lo escrito', (tester) async {
      final server = await openCatalog(tester);
      server.on('POST', '/api/catalog/templates', (_, _) => FakeResponse(400, error('INVALID_SESSIONS', 'Cada sesión debe tener entre 1 y 20 ejercicios.')));
      await tester.tap(find.byKey(const Key('new-template')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('template-name')), 'Rutina sin ejercicios');
      await press(tester, find.byKey(const Key('save-template')));
      await tester.pumpAndSettle();
      expect(find.text('Cada sesión debe tener entre 1 y 20 ejercicios.'), findsOneWidget);
      expect(server.calledTo('POST', '/api/catalog/templates').single.body!['sessions'], [{'sessionNo': 1, 'label': '', 'exercises': []}], reason: 'la app no inventa validaciones: envía lo escrito y muestra la respuesta');
      expect(find.byKey(const Key('save-template')).hitTestable(), findsOneWidget, reason: 'el error se lee junto al botón');
      await tester.scrollUntilVisible(find.text('Rutina sin ejercicios'), -300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Rutina sin ejercicios'), findsOneWidget);
      expect(find.text('Nueva rutina'), findsOneWidget, reason: 'sigue en el formulario');
    });

    testWidgets('una rutina sirve de base para una versión nueva con el mismo código', (tester) async {
      final server = await openCatalog(tester);
      await press(tester, find.byKey(const Key('template-t-1')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('copy-template')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('template-seed-note')), findsOneWidget);
      expect(find.text('demo-t-1'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('prescription-1-1')));
      expect(find.text('10 minutos'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('prescription-1-1')), '12 minutos');
      await press(tester, find.byKey(const Key('save-template')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/templates').single.body, {
        'code': 'demo-t-1', 'name': 'Bajar de peso · principiante · sin equipo · 60 a 80 kg', 'summary': 'Demostración.',
        'objective': 'bajar', 'level': 'principiante', 'equipment': 'sin_equipo', 'bmiCategory': 'normal', 'split': 'full_body',
        'minDays': 2, 'maxDays': 3, 'sessionMinutes': 30, 'weeks': 4,
        'sessions': [{'sessionNo': 1, 'label': 'Cuerpo completo A', 'exercises': [{'code': 'caminata', 'prescription': '12 minutos'}]}],
      });
      expect(find.text('Rutina guardada como borrador (versión 3). Revísala y apruébala para publicarla.'), findsOneWidget);
      expect(find.text('2 rutinas esperan tu aprobación.'), findsOneWidget, reason: 'vuelve a la lista actualizada');
    });

    testWidgets('reglas: crea una versión nueva a partir de la más reciente y queda en borrador para aprobarla', (tester) async {
      final server = await openCatalog(tester, rules: [
        {'id': 'r-2', 'domain': 'entrenamiento', 'version': 2, 'status': 'draft', 'changeNote': 'Más movilidad al inicio', 'content': {
          'matrix': {
            'bajar': {'principiante': {'sin_equipo': {'normal': {'full_body': 'demo-t-2'}}}},
            'mantener': {'principiante': {'sin_equipo': {'normal': {'full_body': 'demo-retirada'}}}},
          },
          'splitRules': [{'level': 'principiante', 'split': 'full_body', 'reason': 'Si estás empezando, full body.'}],
          'focusGroups': {'bajar': ['cardio', 'piernas'], 'mantener': ['piernas'], 'subir': ['empuje']},
          'safety': {'adjustObjective': {'bajo_peso': {'bajar': 'subir'}}, 'avoidHighImpact': ['obesidad'], 'notices': {'obesidad': 'Empieza con bajo impacto.'}},
        }},
        {'id': 'r-1', 'domain': 'entrenamiento', 'version': 1, 'status': 'approved', 'changeNote': null, 'content': {'matrix': {}, 'focusGroups': {}}},
      ]);
      await openTab(tester, 'Reglas');
      expect(find.textContaining('2 rutinas recomendadas · 1 condición de división'), findsOneWidget, reason: 'resume el contenido de cada versión');
      await tester.tap(find.byKey(const Key('new-rules')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Parte de la versión 2 (en borrador)'), findsOneWidget);
      expect(find.textContaining('no se incluyen: demo-retirada'), findsOneWidget, reason: 'avisa la rutina que ya no está aprobada');
      await tester.enterText(find.byKey(const Key('rules-note')), 'Upper/lower desde 4 días');
      await press(tester, find.byKey(const Key('matrix-group-bajar-principiante-sin_equipo')));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('matrix-demo-t-2'))).value, isTrue, reason: 'conserva la rutina de la versión anterior');
      await press(tester, find.byKey(const Key('add-split-rule')));
      await tester.pumpAndSettle();
      await choose(tester, 'split-rule-level-2', 'Con experiencia');
      await choose(tester, 'split-rule-split-2', 'Upper/Lower');
      await choose(tester, 'split-rule-min-2', '4');
      await reveal(tester, find.byKey(const Key('split-rule-reason-2')));
      await tester.enterText(find.byKey(const Key('split-rule-reason-2')), 'Con 4 días o más, upper/lower.');
      FocusManager.instance.primaryFocus?.unfocus(); // cierra el teclado: con el campo enfocado, la lista vuelve a mostrarlo
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('focus-subir-traccion')));
      await tester.pumpAndSettle();
      expect(find.text('2. Tracción'), findsOneWidget, reason: 'el orden en que se marcan es la prioridad');
      await press(tester, find.byKey(const Key('safety-sobrepeso')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('avoid-impact-sobrepeso')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('save-rules')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/rules').single.body, {
        'domain': 'entrenamiento', 'changeNote': 'Upper/lower desde 4 días', 'content': {
          'matrix': {'bajar': {'principiante': {'sin_equipo': {'normal': {'full_body': 'demo-t-2'}}}}},
          'splitRules': [
            {'level': 'principiante', 'split': 'full_body', 'reason': 'Si estás empezando, full body.'},
            {'level': 'con_experiencia', 'minDays': 4, 'split': 'upper_lower', 'reason': 'Con 4 días o más, upper/lower.'},
          ],
          'focusGroups': {'bajar': ['cardio', 'piernas'], 'mantener': ['piernas'], 'subir': ['empuje', 'traccion']},
          'safety': {'adjustObjective': {'bajo_peso': {'bajar': 'subir'}}, 'avoidHighImpact': ['sobrepeso', 'obesidad'], 'notices': {'obesidad': 'Empieza con bajo impacto.'}},
        },
      });
      expect(find.text('Reglas guardadas como borrador (versión 3). Apruébalas para que entren en vigencia.'), findsOneWidget);
      expect(find.text('Reglas de entrenamiento · versión 3'), findsOneWidget);
      await press(tester, find.byKey(const Key('approve-rules-r-new-3')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/rules/r-new-3/approve'), hasLength(1));
      expect(find.text('Reglas aprobadas: ya orientan las recomendaciones.'), findsOneWidget);
    });

    testWidgets('con el catálogo vacío invita a crear la primera rutina y la primera versión de reglas, y muestra el error de la API', (tester) async {
      final server = await openCatalog(tester, templates: [], rules: []);
      expect(find.text('Aún no hay rutinas en el catálogo'), findsOneWidget);
      server.on('POST', '/api/catalog/rules', (_, _) => FakeResponse(400, error('INVALID_RULES', 'Indica al menos un grupo válido para el objetivo bajar.')));
      await openTab(tester, 'Reglas');
      expect(find.byKey(const Key('rules-empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-rules')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Es la primera versión'), findsOneWidget);
      expect(find.byKey(const Key('rules-no-templates')), findsOneWidget);
      await press(tester, find.byKey(const Key('save-rules')));
      await tester.pumpAndSettle();
      expect(find.text('Indica al menos un grupo válido para el objetivo bajar.'), findsOneWidget);
      expect(server.calledTo('POST', '/api/catalog/rules').single.body, {
        'domain': 'entrenamiento', 'changeNote': null, 'content': {'matrix': <String, dynamic>{}, 'focusGroups': {'bajar': <String>[], 'mantener': <String>[], 'subir': <String>[]}},
      });
      expect(find.byKey(const Key('save-rules')).hitTestable(), findsOneWidget, reason: 'sigue en el formulario, con el error junto al botón');
    });
  });

  group('Administración y otros roles', () {
    testWidgets('administración lista las solicitudes de derechos y las resuelve', (tester) async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('admin'))
        ..get('/api/admin/data-requests', {'requests': [{'id': 'r-1', 'type': 'acceso', 'receiptCode': 'DR-1', 'email': 'a@prueba.cl', 'dueAt': '2026-12-02T15:00:00.000Z', 'extensionApplied': false}]})
        ..on('POST', '/api/admin/data-requests/r-1/resolve', (_, _) => {'request': {}});
      await pumpApp(tester, server);
      await signIn(tester, email: 'admin@prueba.cl');
      expect(find.textContaining('acceso · DR-1'), findsOneWidget);
      await press(tester, find.byKey(const Key('actions-r-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Resolver'));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/admin/data-requests/r-1/resolve').single.body, {'outcome': 'resuelta'});
    });

    testWidgets('los indicadores muestran numerador y denominador, o «Sin mediciones»', (tester) async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('admin'))
        ..get('/api/admin/data-requests', {'requests': []})
        ..get('/api/admin/kpis', {'note': 'Cifras de la cohorte.', 'kpis': {
          'K1': {'numerator': 0, 'denominator': 0, 'value': null, 'description': 'Registros rápidos.'},
          'K2': {'numerator': 0, 'denominator': 0, 'value': null, 'description': 'Retención.'},
          'K3': {'numerator': 3, 'denominator': 4, 'value': 0.75, 'description': 'Adherencia.'},
          'K5': {'numerator': 2, 'denominator': 2, 'value': 1, 'description': 'Rutinas con contenido aprobado.'},
          'K6': {'description': 'Se mide con k6.'}, 'K7': {'description': 'Se mide con el sondeo.'},
        }});
      await pumpApp(tester, server);
      await signIn(tester, email: 'admin@prueba.cl');
      // En un teléfono la barra de pestañas se desplaza: Indicadores queda a la derecha.
      await tester.ensureVisible(find.text('Indicadores'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Indicadores'));
      await tester.pumpAndSettle();
      expect(find.text('75 %  (3 de 4)'), findsOneWidget);
      expect(find.text('Sin mediciones'), findsNWidgets(2));
    });

    Map<String, dynamic> account(String id, String? email, String role, {String status = 'active', bool fictitious = false, String? enrolledAt}) => {
      'id': id, 'email': email, 'role': role, 'status': status, 'isFictitious': fictitious, 'enrolledAt': enrolledAt, 'createdAt': '2026-11-01T12:00:00.000Z',
    };

    testWidgets('administración crea cuentas del equipo; si la API las rechaza, el error queda en el diálogo (CU-26)', (tester) async {
      final users = [account('u-1', 'admin@prueba.cl', 'admin')];
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('admin'))
        ..get('/api/admin/data-requests', {'requests': []})
        ..on('GET', '/api/admin/users', (_, _) => {'users': users})
        ..on('POST', '/api/admin/users', (_, body) {
          if (body!['email'] == 'repetido@prueba.cl') return FakeResponse(409, error('EMAIL_IN_USE', 'Ya existe una cuenta con ese correo.'));
          final user = account('u-${users.length + 1}', body['email'] as String, body['role'] as String);
          users.insert(0, user);
          return FakeResponse(201, {'user': user});
        });
      await pumpApp(tester, server);
      await signIn(tester, email: 'admin@prueba.cl');
      await tester.tap(find.text('Cuentas'));
      await tester.pumpAndSettle();
      expect(find.text('admin@prueba.cl (tú)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('new-account')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-account-email')), 'repetido@prueba.cl');
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-account')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-account-error')), findsOneWidget, reason: 'el diálogo sigue abierto con el motivo');
      expect(find.text('Ya existe una cuenta con ese correo.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('new-account-email')), 'nutri@prueba.cl');
      await tester.tap(find.byKey(const Key('new-account-role')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nutricionista').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-account')));
      await tester.pumpAndSettle();
      final sent = server.calledTo('POST', '/api/admin/users').last.body!;
      expect([sent['email'], sent['role'], (sent['password'] as String).length], ['nutri@prueba.cl', 'nutritionist', 16]);
      expect(find.text('Cuenta creada: nutri@prueba.cl (Nutricionista).'), findsOneWidget);
      expect(find.text('nutri@prueba.cl'), findsOneWidget);
    });

    testWidgets('administración cambia roles y bloquea o desbloquea cuentas ajenas, y filtra por rol y correo (CU-26)', (tester) async {
      final users = [
        account('u-1', 'admin@prueba.cl', 'admin'),
        account('t-1', 'prepa@prueba.cl', 'trainer'),
        account('p-1', 'persona@prueba.cl', 'user', status: 'blocked', fictitious: true, enrolledAt: '2026-11-01T12:00:00.000Z'),
        account('d-1', null, 'user', status: 'deleted'),
      ];
      Map<String, dynamic> user(String id) => users.firstWhere((item) => item['id'] == id);
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('admin'))
        ..get('/api/admin/data-requests', {'requests': []})
        ..on('GET', '/api/admin/users', (request, _) {
          final role = request.url.queryParameters['role'];
          return {'users': [for (final item in users) if (role == null || item['role'] == role) item]};
        });
      for (final id in ['t-1', 'p-1']) {
        server.on('PATCH', '/api/admin/users/$id', (_, body) {
          if (body!['role'] == 'admin') return FakeResponse(409, error('ROLE_IN_USE', 'No se puede cambiar el rol de una cuenta que ya aprobó contenido del catálogo: crea una cuenta nueva.'));
          user(id).addAll(body);
          return {'user': user(id)};
        });
      }
      await pumpApp(tester, server, size: const Size(420, 1400)); // alto: las cuatro cuentas caben sin desplazar
      await signIn(tester, email: 'admin@prueba.cl');
      await tester.tap(find.text('Cuentas'));
      await tester.pumpAndSettle();
      expect(find.text('admin@prueba.cl (tú)'), findsOneWidget);
      expect(find.byKey(const Key('account-actions-u-1')), findsNothing, reason: 'nadie modifica su propia cuenta');
      expect(find.textContaining('ficticia · inscrita en el piloto'), findsOneWidget);
      expect(find.byKey(const Key('blocked-p-1')), findsOneWidget);
      expect(find.text('Cuenta eliminada'), findsOneWidget);
      expect(find.byKey(const Key('account-d-1')), findsOneWidget);
      expect(find.byKey(const Key('account-actions-d-1')), findsNothing, reason: 'una cuenta eliminada no tiene acciones');

      await press(tester, find.byKey(const Key('account-actions-t-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bloquear'));
      await tester.pumpAndSettle();
      expect(server.calledTo('PATCH', '/api/admin/users/t-1'), isEmpty, reason: 'pide confirmar antes de bloquear');
      await tester.tap(find.byKey(const Key('confirm-block')));
      await tester.pumpAndSettle();
      expect(server.calledTo('PATCH', '/api/admin/users/t-1').single.body, {'status': 'blocked'});
      expect(find.byKey(const Key('blocked-t-1')), findsOneWidget);

      await press(tester, find.byKey(const Key('account-actions-p-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Desbloquear'));
      await tester.pumpAndSettle();
      expect(server.calledTo('PATCH', '/api/admin/users/p-1').single.body, {'status': 'active'});
      expect(find.byKey(const Key('blocked-p-1')), findsNothing);

      await press(tester, find.byKey(const Key('account-actions-t-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cambiar rol'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('role-choice')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Administración').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-role')));
      await tester.pumpAndSettle();
      expect(server.calledTo('PATCH', '/api/admin/users/t-1').last.body, {'role': 'admin'});
      expect(find.textContaining('crea una cuenta nueva'), findsOneWidget, reason: 'se explica por qué no se cambió');
      expect(user('t-1')['role'], 'trainer');

      await press(tester, find.byKey(const Key('role-filter-trainer')));
      await tester.pumpAndSettle();
      expect(find.text('prepa@prueba.cl'), findsOneWidget);
      expect(find.text('persona@prueba.cl'), findsNothing);
      await press(tester, find.byKey(const Key('role-filter-all')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('account-search')), 'PERSO');
      await tester.pumpAndSettle();
      expect(find.text('persona@prueba.cl'), findsOneWidget);
      expect(find.text('prepa@prueba.cl'), findsNothing);
    });

    testWidgets('la auditoría muestra quién hizo qué, filtra por entidad, período y actor, y carga eventos anteriores (CU-28)', (tester) async {
      final queries = <Map<String, String>>[];
      Map<String, dynamic> event(int id, String action, String entityType, String entityId, {String? actorId, String? actorRole, String? actorEmail, int? version, Map<String, dynamic> detail = const {}}) => {
        'id': id, 'occurredAt': '2026-11-02T15:00:00.000Z', 'actorId': actorId, 'actorRole': actorRole, 'actorEmail': actorEmail,
        'action': action, 'entityType': entityType, 'entityId': entityId, 'entityVersion': version, 'detail': detail,
      };
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('admin'))
        ..get('/api/admin/data-requests', {'requests': []})
        ..on('GET', '/api/admin/audit', (request, _) {
          final query = request.url.queryParameters;
          queries.add(query);
          if (query['before'] == '11') {
            return {'events': [event(10, 'user.created', 'user', 'f0e1d2c3-0000-4000-8000-000000000000', actorId: 'u-1', actorRole: 'admin', actorEmail: 'admin@prueba.cl', detail: {'role': 'trainer'})], 'nextBefore': null};
          }
          return {
            'events': [
              event(12, 'template.approved', 'template', 'a1b2c3d4-0000-4000-8000-000000000000', actorId: 't-1', actorRole: 'trainer', actorEmail: 'prepa@prueba.cl', version: 2),
              event(11, 'session.opened', 'user', 'p1p1p1p1-0000-4000-8000-000000000000', actorId: 'p1p1p1p1-0000-4000-8000-000000000000', actorRole: 'user'),
            ],
            'nextBefore': '11',
          };
        });
      await pumpApp(tester, server);
      await signIn(tester, email: 'admin@prueba.cl');
      await tester.tap(find.text('Auditoría'));
      await tester.pumpAndSettle();
      expect(queries.single, {'limit': '50'});
      expect(find.text('Rutina del catálogo aprobada'), findsOneWidget);
      expect(find.textContaining('Por: Preparador físico · prepa@prueba.cl'), findsOneWidget);
      expect(find.textContaining('Rutina del catálogo v2 · a1b2c3d4'), findsOneWidget);
      expect(find.textContaining('Por: Participante · p1p1p1p1\n'), findsOneWidget, reason: 'de un participante se muestra el rol y el identificador, sin correo');

      await press(tester, find.byKey(const Key('audit-more')));
      await tester.pumpAndSettle();
      expect(queries.last, {'limit': '50', 'before': '11'});
      expect(find.text('Cuenta del equipo creada'), findsOneWidget);
      expect(find.textContaining('rol: Preparador físico'), findsOneWidget);
      expect(find.byKey(const Key('audit-more')), findsNothing, reason: 'no hay más páginas');

      await press(tester, find.byKey(const Key('audit-entity')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ejercicio').last);
      await tester.pumpAndSettle();
      expect(queries.last, {'entityType': 'exercise', 'limit': '50'});

      await press(tester, find.byKey(const Key('period-7')));
      await tester.pumpAndSettle();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      expect([queries.last['from'], queries.last['to']], [isoDay(today.subtract(const Duration(days: 6))), isoDay(today)]);

      await press(tester, find.byKey(const Key('period-custom')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('period-from')), '31-02-2026');
      await tester.enterText(find.byKey(const Key('period-to')), '5-11-2026');
      await tester.tap(find.byKey(const Key('apply-period')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('period-error')), findsOneWidget, reason: 'el 31 de febrero no existe');
      final before = queries.length;
      await tester.enterText(find.byKey(const Key('period-from')), '1/11/2026');
      await tester.tap(find.byKey(const Key('apply-period')));
      await tester.pumpAndSettle();
      expect(queries.length, before + 1);
      expect(queries.last, {'entityType': 'exercise', 'from': '2026-11-01', 'to': '2026-11-05', 'limit': '50'});
      expect(find.text('1-11-2026 al 5-11-2026'), findsOneWidget);

      await press(tester, find.byKey(const Key('audit-actions-12')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver solo este actor'));
      await tester.pumpAndSettle();
      expect(queries.last['actorId'], 't-1');
      expect(find.text('Actor: Preparador físico · prepa@prueba.cl'), findsOneWidget);
      await press(tester, find.descendant(of: find.byKey(const Key('actor-filter')), matching: find.byType(Icon)).last);
      await tester.pumpAndSettle();
      expect(queries.last.containsKey('actorId'), isFalse);
      expect(find.byKey(const Key('actor-filter')), findsNothing);
    });

    test('fechas del período de auditoría y contraseña inicial de una cuenta', () {
      expect(parseChileanDate('4-11-2026'), DateTime(2026, 11, 4));
      expect(parseChileanDate('04/11/2026'), DateTime(2026, 11, 4));
      expect(parseChileanDate('31-02-2026'), isNull);
      expect(parseChileanDate('2026-11-04'), isNull);
      expect(isoDay(DateTime(2026, 1, 5)), '2026-01-05');
      expect(auditDetail({'status': 'blocked', 'replaced': true, 'nuevo': 3}), 'estado: bloqueada · reemplazó otra rutina: sí · nuevo: 3');
      final password = generatePassword();
      expect(password.length, 16);
      expect(password, isNot(matches(RegExp('[0O1lI]'))), reason: 'sin caracteres que se confunden');
    });

  });

  group('Alimentación: pautas de 7 días según el objetivo y la dieta (RF005)', () {
    Future<FakeServer> openNutrition(WidgetTester tester, {Map<String, dynamic>? target, List<Map<String, dynamic>> notices = const [], int kcal = 2000}) async {
      final server = await signedIn(tester, (server) {
        planRoutes(server, profileData: profile());
        nutritionRoutes(server, target: target, notices: notices, kcal: kcal);
        server.get('/api/consents', {'policyVersion': 'politica-datos-2026-10-v1', 'consents': []});
      });
      await tester.tap(find.byIcon(Icons.restaurant_menu_outlined));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('sin datos muestra porciones de referencia, las cuatro dietas e invita a completar el perfil', (tester) async {
      await openNutrition(tester, notices: [{'code': 'nutrition_data_missing', 'text': 'Para ajustar los gramos a tus calorías indica tu estatura, peso, sexo y nivel de actividad.'}]);
      expect(find.text('Alimentación'), findsWidgets);
      expect(find.text('Porciones de referencia: 2.000 kcal al día'), findsOneWidget);
      expect(find.textContaining('Tu objetivo es déficit'), findsOneWidget);
      expect(find.byKey(const Key('nutrition-notice-nutrition_data_missing')), findsOneWidget);
      for (final diet in ['mediterranea', 'alta_proteina', 'baja_carbohidratos', 'vegetariana']) {
        expect(find.byKey(Key('diet-$diet')), findsOneWidget);
      }
      await press(tester, find.byKey(const Key('go-profile-nutrition')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('age')), findsOneWidget, reason: 'lleva al perfil');
    });

    testWidgets('con datos muestra las calorías del objetivo y, por día, cada comida con gramos y medidas caseras', (tester) async {
      await openNutrition(tester, kcal: 2200, target: {'label': 'déficit', 'targetKcal': 2200, 'maintenanceKcal': 2759, 'activityFactor': 1.55, 'adjustmentPercent': -20, 'rulesVersion': 1, 'notices': []});
      expect(find.text('Déficit: 2.200 kcal al día'), findsOneWidget);
      expect(find.textContaining('Mantenimiento estimado: 2.759 kcal (Mifflin-St Jeor × 1,55) · -20 %'), findsOneWidget);
      expect(find.text('Proteínas 21 % · Carbohidratos 46 % · Grasas 33 % de la energía'), findsOneWidget);
      await press(tester, find.byKey(const Key('meal-day-1')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('meal-item-almuerzo-pechuga-de-pollo')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('150 g'), findsOneWidget);
      expect(find.text('130 g'), findsOneWidget);
      expect(find.text('≈ ¾ taza'), findsOneWidget, reason: 'la medida casera va en su propia etiqueta');
      expect(find.text('Lunes: 2.200 kcal · P 110 g · C 230 g · G 75 g'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('meal-day-2')), -300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byKey(const Key('meal-day-2')));
      await tester.pumpAndSettle();
      expect(find.text('Martes: 2.210 kcal · P 110 g · C 230 g · G 75 g'), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('meal-item-almuerzo-merluza')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Merluza al horno'), findsOneWidget);
    });

    testWidgets('cambiar de dieta carga su pauta', (tester) async {
      final server = await openNutrition(tester);
      await press(tester, find.byKey(const Key('diet-vegetariana')));
      await tester.pumpAndSettle();
      expect(server.calledTo('GET', '/api/meal-plans/mp-vegetariana'), hasLength(1));
      expect(find.text('Resumen de la dieta vegetariana.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('meal-day-1')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(const Key('meal-item-almuerzo-lentejas')), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('250 g'), findsOneWidget);
      expect(find.text('≈ 1¼ tazas'), findsOneWidget);
    });

    testWidgets('si falta un alimento lo cambia por un equivalente aprobado, en una comida o en toda la semana, y puede volver a la pauta original', (tester) async {
      final server = await openNutrition(tester);
      Map<String, dynamic> detail({required int swaps, List<Map<String, dynamic>>? lunch}) => {
        'plan': mealPlanSummary('mediterranea'), 'personalized': false, 'kcal': 2000, 'target': null, 'notices': [], 'disclaimer': 'x', 'swaps': swaps, 'changed': 2,
        'days': [mealDay(1, 'Lunes', lunch: lunch), mealDay(2, 'Martes', kcal: 2010, lunch: [mealItem('merluza', 'Merluza al horno', 120)])],
      };
      server
        ..on('GET', '/api/meal-plans/mp-mediterranea/alternatives', (request, _) => {
          'item': {'dayNo': 1, 'dayLabel': 'Lunes', 'meal': 'almuerzo', 'mealLabel': 'Almuerzo', 'position': int.parse(request.url.queryParameters['position']!), 'category': 'proteinas',
            'current': {'code': 'pechuga-de-pollo', 'name': 'Pechuga de pollo a la plancha', 'grams': 150, 'household': null, 'kcal': 248, 'protein': 47, 'carbs': 0, 'fat': 5}, 'original': null},
          'sameFoodCount': 2,
          'alternatives': [
            {'code': 'merluza', 'name': 'Merluza al horno', 'grams': 235, 'household': null, 'kcal': 247, 'protein': 54, 'carbs': 0, 'fat': 3, 'usual': true},
            {'code': 'huevo', 'name': 'Huevo', 'grams': 150, 'household': '≈ 3 unidades', 'kcal': 233, 'protein': 19, 'carbs': 2, 'fat': 16, 'usual': false},
          ],
        })
        ..on('PUT', '/api/meal-plans/mp-mediterranea/swaps', (_, _) => detail(swaps: 2, lunch: [
          {...mealItem('merluza', 'Merluza al horno', 235), 'swappedFrom': {'code': 'pechuga-de-pollo', 'name': 'Pechuga de pollo a la plancha'}},
          mealItem('arroz-blanco', 'Arroz blanco cocido', 130, household: '≈ ¾ taza'),
        ]))
        ..on('DELETE', '/api/meal-plans/mp-mediterranea/swaps', (_, _) => detail(swaps: 0));
      await press(tester, find.byKey(const Key('meal-day-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('¿No tienes un alimento?'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('meal-swap-almuerzo-1')));
      await tester.tap(find.byKey(const Key('meal-swap-almuerzo-1')));
      await tester.pumpAndSettle();
      expect(find.text('Cambiar Pechuga de pollo a la plancha'), findsOneWidget);
      expect(find.textContaining('del grupo proteínas'), findsOneWidget);
      expect(find.textContaining('Habitual en esta comida · 235 g'), findsOneWidget);
      expect(find.textContaining('150 g (≈ 3 unidades)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('swap-whole-week')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('swap-option-merluza')));
      await tester.pumpAndSettle();
      expect(server.calledTo('PUT', '/api/meal-plans/mp-mediterranea/swaps').single.body, {'dayNo': 1, 'meal': 'almuerzo', 'position': 1, 'food': 'merluza', 'wholeWeek': true});
      expect(find.text('Merluza al horno en vez de pechuga de pollo a la plancha en 2 comidas.'), findsOneWidget);
      expect(find.byKey(const Key('swap-sheet')), findsNothing, reason: 'la hoja se cierra');
      await reveal(tester, find.byKey(const Key('meal-swapped-almuerzo-1')));
      expect(find.text('En vez de pechuga de pollo a la plancha'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('undo-swaps')));
      expect(find.text('Cambiaste 2 alimentos de esta pauta.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('undo-swaps')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-undo-swaps')));
      await tester.pumpAndSettle();
      expect(server.calledTo('DELETE', '/api/meal-plans/mp-mediterranea/swaps'), hasLength(1));
      expect(find.byKey(const Key('meal-swapped-almuerzo-1')), findsNothing);
      expect(find.byKey(const Key('undo-swaps')), findsNothing);
      expect(find.text('Volviste a la pauta original.'), findsOneWidget);
    });
  });

  group('Catálogo de la nutricionista: aprueba una vez, para todas las personas (RF005)', () {
    const nutritionRules = {
      'activityFactors': {'sedentario': 1.2, 'ligero': 1.375, 'moderado': 1.55, 'intenso': 1.725},
      'objectiveAdjustments': {'bajar': -20, 'mantener': 0, 'subir': 10},
      'maxDeficitKcal': 750,
      'minimumKcal': {'femenino': 1200, 'masculino': 1500},
      'safety': {'adjustObjective': {'bajo_peso': {'bajar': 'mantener'}}, 'notices': {'bajo_peso': 'Con bajo peso no se recomienda comer en déficit.'}},
    };

    Future<FakeServer> openNutritionCatalog(WidgetTester tester, {List<Map<String, dynamic>>? mealPlans, List<Map<String, dynamic>>? rules}) async {
      final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('nutritionist'));
      Map<String, dynamic> item(int dayNo, String meal, String food, String name, num grams, {String status = 'approved'}) =>
          {'dayNo': dayNo, 'meal': meal, 'position': 1, 'food': food, 'name': name, 'category': 'cereales', 'grams': grams, 'status': status};
      FakeCatalog(
        server,
        mealPlans: mealPlans ?? [{...mealPlanSummary('mediterranea'), 'version': 2, 'name': 'Mediterránea', 'status': 'draft'}, {...mealPlanSummary('vegetariana'), 'name': 'Vegetariana'}],
        mealPlanDetails: {'mp-mediterranea': {
          'pendingFoods': ['mote'], 'weekAverage': {'kcal': 2000, 'percent': {'protein': 21, 'carbs': 46, 'fat': 33}}, 'days': [mealDay(1, 'Lunes')],
          'items': [
            item(1, 'desayuno', 'arroz-blanco', 'Arroz blanco cocido', 60),
            item(1, 'almuerzo', 'mote', 'Mote de trigo cocido', 130, status: 'draft'),
            item(2, 'cena', 'arroz-blanco', 'Arroz blanco cocido', 12.5),
          ],
        }},
        foods: [
          {'id': 'f-1', 'code': 'mote', 'name': 'Mote de trigo cocido', 'category': 'cereales', 'kcal100g': 110, 'protein100g': 3.5, 'carbs100g': 23, 'fat100g': 0.6, 'unitName': 'taza', 'unitGrams': 160, 'status': 'draft'},
          {'id': 'f-2', 'code': 'arroz-blanco', 'name': 'Arroz blanco cocido', 'category': 'cereales', 'kcal100g': 130, 'protein100g': 2.7, 'carbs100g': 28.2, 'fat100g': 0.3, 'unitName': null, 'unitGrams': null, 'status': 'approved'},
          {'id': 'f-3', 'code': 'pan-integral', 'name': 'Pan integral de molde', 'category': 'cereales', 'kcal100g': 250, 'protein100g': 9, 'carbs100g': 43, 'fat100g': 3.5, 'unitName': 'rebanada', 'unitGrams': 30, 'status': 'approved'},
          {'id': 'f-4', 'code': 'manzana', 'name': 'Manzana', 'category': 'frutas', 'kcal100g': 52, 'protein100g': 0.3, 'carbs100g': 14, 'fat100g': 0.2, 'unitName': 'unidad', 'unitGrams': 150, 'status': 'approved'},
        ],
        rules: rules ?? [
          {'id': 'n-1', 'domain': 'nutricion', 'version': 1, 'status': 'approved', 'changeNote': 'Reglas nutricionales de demostración', 'content': nutritionRules},
          {'id': 'r-1', 'domain': 'entrenamiento', 'version': 1, 'status': 'approved', 'changeNote': null},
        ],
      );
      await pumpApp(tester, server);
      await signIn(tester, email: 'nutricionista@prueba.cl');
      return server;
    }

    Future<void> choose(WidgetTester tester, String key, String option) async {
      await press(tester, find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    /// Cierra el teclado: con un campo enfocado, la lista vuelve a mostrarlo y no deja llegar a lo que está más abajo.
    Future<void> hideKeyboard(WidgetTester tester) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
    }

    /// Agrega un alimento a una comida del día visible, desde el selector.
    Future<void> addFood(WidgetTester tester, String meal, String code) async {
      await press(tester, find.byKey(Key('add-food-$meal')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byKey(Key('pick-food-$code')), 120, scrollable: find.descendant(of: find.byType(AlertDialog), matching: find.byType(Scrollable)).first);
      await tester.tap(find.byKey(Key('pick-food-$code')));
      await tester.pumpAndSettle();
    }

    testWidgets('revisa una pauta en borrador, ve los alimentos pendientes y la aprueba', (tester) async {
      final server = await openNutritionCatalog(tester);
      expect(find.text('Catálogo nutricional'), findsOneWidget);
      expect(find.text('1 pauta espera tu aprobación.'), findsOneWidget);
      await press(tester, find.byKey(const Key('meal-plan-mp-mediterranea')));
      await tester.pumpAndSettle();
      expect(find.text('Alimentos sin aprobar: mote'), findsOneWidget);
      expect(find.textContaining('proteínas 21 %, carbohidratos 46 %, grasas 33 %'), findsOneWidget);
      await tester.tap(find.byKey(const Key('review-day-1')));
      await tester.pumpAndSettle();
      expect(find.text('Pechuga de pollo a la plancha: 150 g'), findsOneWidget);
      await press(tester, find.byKey(const Key('approve-meal-plan')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/meal-plans/mp-mediterranea/approve'), hasLength(1));
      expect(find.text('No hay pautas pendientes de aprobación.'), findsOneWidget);
    });

    testWidgets('los alimentos muestran su composición por 100 g y se aprueban; las reglas son solo las nutricionales', (tester) async {
      final server = await openNutritionCatalog(tester);
      server.on('POST', '/api/catalog/foods/f-1/approve', (_, _) => {'food': {'id': 'f-1', 'status': 'approved'}});
      await tester.tap(find.text('Alimentos'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cereales y tubérculos · por 100 g: 110 kcal · P 3,5 · C 23 · G 0,6'), findsOneWidget);
      expect(find.textContaining('1 taza = 160 g'), findsOneWidget);
      await tester.tap(find.byKey(const Key('approve-food-f-1')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/foods/f-1/approve'), hasLength(1));
      await tester.tap(find.text('Reglas'));
      await tester.pumpAndSettle();
      expect(find.text('Reglas nutricionales · versión 1'), findsOneWidget);
      expect(find.textContaining('Reglas de entrenamiento'), findsNothing);
      expect(find.byKey(const Key('new-rules')), findsOneWidget, reason: 'la nutricionista redacta versiones nuevas de sus reglas');
    });

    testWidgets('crea un alimento en borrador con su composición y medida casera', (tester) async {
      final server = await openNutritionCatalog(tester);
      server.on('POST', '/api/catalog/foods', (_, _) => FakeResponse(201, {'food': {'id': 'f-3', 'status': 'draft'}}));
      await tester.tap(find.text('Alimentos'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-food')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('food-name')), 'Porotos granados');
      await tester.enterText(find.byKey(const Key('food-code')), 'porotos-granados');
      await tester.enterText(find.byKey(const Key('food-kcal')), '120');
      await tester.enterText(find.byKey(const Key('food-protein')), '7,5');
      await tester.enterText(find.byKey(const Key('food-carbs')), '21');
      await tester.enterText(find.byKey(const Key('food-fat')), '0,8');
      await tester.enterText(find.byKey(const Key('food-unit-name')), 'taza');
      await tester.enterText(find.byKey(const Key('food-unit-grams')), '200');
      await tester.tap(find.byKey(const Key('save-food')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/foods').single.body, {
        'code': 'porotos-granados', 'name': 'Porotos granados', 'category': 'cereales', 'kcal100g': 120.0, 'protein100g': 7.5, 'carbs100g': 21.0, 'fat100g': 0.8, 'unitName': 'taza', 'unitGrams': 200.0,
      });
      expect(find.textContaining('Alimento guardado como borrador'), findsOneWidget);
    });

    testWidgets('redacta una pauta de 7 días con alimentos aprobados y sus gramos, copia un día a los demás y queda pendiente de aprobación', (tester) async {
      final server = await openNutritionCatalog(tester);
      await tester.tap(find.byKey(const Key('new-meal-plan')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('meal-plan-name')), 'Vegetariana liviana');
      await tester.enterText(find.byKey(const Key('meal-plan-code')), 'vegetariana-liviana');
      await tester.enterText(find.byKey(const Key('meal-plan-summary')), 'Pauta vegetariana para 1.800 kcal.');
      await tester.enterText(find.byKey(const Key('meal-plan-kcal')), '1800');
      await hideKeyboard(tester);
      await choose(tester, 'meal-plan-diet', 'Vegetariana');
      await press(tester, find.byKey(const Key('add-food-desayuno')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pick-food-mote')), findsNothing, reason: 'solo se ofrecen alimentos aprobados');
      await tester.tap(find.byKey(const Key('pick-food-pan-integral')));
      await tester.pumpAndSettle();
      expect(find.text('30'), findsOneWidget, reason: 'se agrega con su medida casera');
      await tester.enterText(find.byKey(const Key('grams-desayuno-1')), '60');
      await hideKeyboard(tester);
      await addFood(tester, 'colacion', 'manzana');
      await addFood(tester, 'almuerzo', 'arroz-blanco');
      await addFood(tester, 'once', 'pan-integral');
      await addFood(tester, 'cena', 'arroz-blanco');
      expect(find.textContaining('563 kcal'), findsOneWidget, reason: 'suma la energía del día con la composición de cada alimento');
      await press(tester, find.byKey(const Key('copy-day')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copiar a los demás días'));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('meal-day-2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('grams-almuerzo-1')), '120,5');
      await hideKeyboard(tester);
      await press(tester, find.byKey(const Key('save-meal-plan')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/meal-plans').single.body, {
        'code': 'vegetariana-liviana', 'name': 'Vegetariana liviana', 'summary': 'Pauta vegetariana para 1.800 kcal.', 'diet': 'vegetariana', 'referenceKcal': 1800,
        'days': [
          for (var day = 1; day <= 7; day++)
            {'dayNo': day, 'meals': {
              'desayuno': [{'food': 'pan-integral', 'grams': 60}], 'colacion': [{'food': 'manzana', 'grams': 150}],
              'almuerzo': [{'food': 'arroz-blanco', 'grams': day == 2 ? 120.5 : 100}], 'once': [{'food': 'pan-integral', 'grams': 30}], 'cena': [{'food': 'arroz-blanco', 'grams': 100}],
            }},
        ],
      });
      expect(find.text('Pauta guardada como borrador (versión 1). Revísala y apruébala para publicarla.'), findsOneWidget);
      expect(find.text('2 pautas esperan tu aprobación.'), findsOneWidget, reason: 'la pauta nueva queda entre las pendientes');
      await press(tester, find.byKey(const Key('meal-plan-mp-new-3')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('approve-meal-plan')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/meal-plans/mp-new-3/approve'), hasLength(1));
      expect(find.text('1 pauta espera tu aprobación.'), findsOneWidget);
    });

    testWidgets('si la API rechaza la pauta, muestra su mensaje junto al botón y envía lo escrito sin validar por su cuenta', (tester) async {
      final server = await openNutritionCatalog(tester);
      server.on('POST', '/api/catalog/meal-plans', (_, _) => FakeResponse(400, error('INVALID_MEALS', 'Cada comida lleva entre 1 y 12 alimentos.')));
      await tester.tap(find.byKey(const Key('new-meal-plan')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('save-meal-plan')));
      await tester.pumpAndSettle();
      expect(find.text('Cada comida lleva entre 1 y 12 alimentos.'), findsOneWidget);
      expect(find.byKey(const Key('save-meal-plan')).hitTestable(), findsOneWidget);
      final body = server.calledTo('POST', '/api/catalog/meal-plans').single.body!;
      expect(body['referenceKcal'], 2000);
      expect((body['days'] as List).first, {'dayNo': 1, 'meals': {'desayuno': <Object>[], 'colacion': <Object>[], 'almuerzo': <Object>[], 'once': <Object>[], 'cena': <Object>[]}});
    });

    testWidgets('una pauta sirve de base para una versión nueva con sus gramos tal como se escribieron', (tester) async {
      final server = await openNutritionCatalog(tester);
      await press(tester, find.byKey(const Key('meal-plan-mp-mediterranea')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('copy-meal-plan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('meal-plan-seed-note')), findsOneWidget);
      expect(find.text('pauta-mediterranea'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('grams-almuerzo-1')));
      expect(find.textContaining('alimento sin aprobar'), findsOneWidget, reason: 'avisa el alimento que falta aprobar');
      await press(tester, find.byKey(const Key('meal-day-2')));
      await tester.pumpAndSettle();
      await reveal(tester, find.byKey(const Key('grams-cena-1')));
      expect(find.text('12,5'), findsOneWidget);
      await press(tester, find.byKey(const Key('save-meal-plan')));
      await tester.pumpAndSettle();
      final body = server.calledTo('POST', '/api/catalog/meal-plans').single.body!;
      expect([body['code'], body['name'], body['diet'], body['referenceKcal']], ['pauta-mediterranea', 'Mediterránea', 'mediterranea', 2000]);
      final days = (body['days'] as List).cast<Map<String, dynamic>>();
      expect(days[0]['meals'], {'desayuno': [{'food': 'arroz-blanco', 'grams': 60}], 'colacion': <Object>[], 'almuerzo': [{'food': 'mote', 'grams': 130}], 'once': <Object>[], 'cena': <Object>[]});
      expect(days[1]['meals']['cena'], [{'food': 'arroz-blanco', 'grams': 12.5}]);
      expect(find.text('Pauta guardada como borrador (versión 3). Revísala y apruébala para publicarla.'), findsOneWidget);
      expect(find.text('2 pautas esperan tu aprobación.'), findsOneWidget, reason: 'vuelve a la lista actualizada');
    });

    testWidgets('reglas: crea una versión nueva de las nutricionales a partir de la vigente y la aprueba', (tester) async {
      final server = await openNutritionCatalog(tester);
      await tester.tap(find.text('Reglas'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bajar -20 %, Mantener 0 %, Subir 10 % · déficit hasta 750 kcal · mínimo 1.200 y 1.500 kcal'), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-rules')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Parte de la versión 1 (vigente)'), findsOneWidget);
      expect(find.text('1,375'), findsOneWidget, reason: 'muestra los valores de la versión de la que parte');
      await tester.enterText(find.byKey(const Key('rules-note')), 'Déficit más suave');
      await tester.enterText(find.byKey(const Key('adjustment-bajar')), '-15');
      await tester.enterText(find.byKey(const Key('max-deficit')), '');
      await hideKeyboard(tester);
      await press(tester, find.byKey(const Key('safety-obesidad')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('avoid-impact-obesidad')), findsNothing, reason: 'el alto impacto es de entrenamiento');
      await choose(tester, 'adjust-obesidad-subir', 'Mantener peso');
      await press(tester, find.byKey(const Key('save-rules')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/rules').single.body, {
        'domain': 'nutricion', 'changeNote': 'Déficit más suave', 'content': {
          'activityFactors': {'sedentario': 1.2, 'ligero': 1.375, 'moderado': 1.55, 'intenso': 1.725},
          'objectiveAdjustments': {'bajar': -15, 'mantener': 0, 'subir': 10},
          'minimumKcal': {'femenino': 1200, 'masculino': 1500},
          'safety': {'adjustObjective': {'bajo_peso': {'bajar': 'mantener'}, 'obesidad': {'subir': 'mantener'}}, 'notices': {'bajo_peso': 'Con bajo peso no se recomienda comer en déficit.'}},
        },
      });
      expect(find.text('Reglas guardadas como borrador (versión 2). Apruébalas para que entren en vigencia.'), findsOneWidget);
      await press(tester, find.byKey(const Key('approve-rules-r-new-3')));
      await tester.pumpAndSettle();
      expect(server.calledTo('POST', '/api/catalog/rules/r-new-3/approve'), hasLength(1));
      expect(find.text('Reglas nutricionales · versión 1'), findsOneWidget);
    });

    testWidgets('con el catálogo vacío invita a crear la primera pauta y las primeras reglas, y muestra el error de la API', (tester) async {
      final server = await openNutritionCatalog(tester, mealPlans: [], rules: []);
      expect(find.text('Aún no hay pautas en el catálogo'), findsOneWidget);
      server.on('POST', '/api/catalog/rules', (_, _) => FakeResponse(400, error('INVALID_RULES', 'Indica un factor de actividad entre 1 y 2,5 para cada nivel: sedentario, ligero, moderado, intenso.')));
      await tester.tap(find.text('Reglas'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('rules-empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-rules')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Es la primera versión de las reglas nutricionales'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('activity-moderado')), 'uno coma cinco');
      await hideKeyboard(tester);
      await press(tester, find.byKey(const Key('save-rules')));
      await tester.pumpAndSettle();
      expect(find.text('Indica un factor de actividad entre 1 y 2,5 para cada nivel: sedentario, ligero, moderado, intenso.'), findsOneWidget);
      expect(server.calledTo('POST', '/api/catalog/rules').single.body!['content'], {
        'activityFactors': {'sedentario': null, 'ligero': null, 'moderado': null, 'intenso': null},
        'objectiveAdjustments': {'bajar': null, 'mantener': null, 'subir': null},
        'minimumKcal': {'femenino': null, 'masculino': null},
      }, reason: 'lo que no es un número viaja vacío y la API dice qué falta');
      expect(find.byKey(const Key('save-rules')).hitTestable(), findsOneWidget);
    });
  });

  group('Horario y recuperación (cálculos de la interfaz)', () {
    test('cuenta las series de cada indicación para el modo sesión', () {
      expect(setsIn('2 series de 8 repeticiones'), 2);
      expect(setsIn('3 series de 20 segundos'), 3);
      expect(setsIn('1 serie de 1 repetición'), 1);
      expect(setsIn('2 repeticiones de 30 segundos por pierna'), 2);
      expect(setsIn('10 minutos a ritmo cómodo'), 1);
      expect(setsIn('5 repeticiones hacia cada lado'), 1);
    });

    test('los días por defecto respetan el perfil y completan con días separados', () {
      expect(defaultDays(const [1, 3, 5], 2, 3), [1, 3, 5]);
      expect(defaultDays(const [1, 2, 3, 4, 5, 6], 4, 4), [1, 2, 3, 4]);
      expect(defaultDays(const [2], 3, 6), [1, 2, 3]);
      expect(defaultDays(null, 2, 3), [1, 3]);
    });

    test('avisa del mismo grupo de fuerza en días seguidos (también de domingo a lunes) y de una semana sin descanso', () {
      expect(recoveryWarnings({1: {'piernas'}, 3: {'piernas'}}), isEmpty);
      expect(recoveryWarnings({1: {'piernas', 'core'}, 2: {'empuje', 'core'}}), isEmpty, reason: 'la zona media no exige un día entre sesiones');
      expect(recoveryWarnings({1: {'piernas'}, 2: {'piernas', 'empuje'}}).single, contains('Lunes y martes trabajas piernas'));
      expect(recoveryWarnings({7: {'traccion'}, 1: {'traccion'}}).single, contains('Domingo y lunes trabajas tracción'));
      final everyDay = recoveryWarnings({for (var day = 1; day <= 7; day++) day: {'cardio'}});
      expect(everyDay.single, contains('No tienes días de descanso'));
    });
  });

  group('Cliente de la API', () {
    test('ante un 401 renueva la sesión y reintenta la petición con el token nuevo', () async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('user', access: 'viejo', refresh: 'refresh-viejo'))
        ..on('GET', '/api/profiles/me', (request, _) => request.headers['Authorization'] == 'Bearer nuevo' ? {'profile': null} : FakeResponse(401, error('UNAUTHORIZED', 'expiró')))
        ..on('POST', '/api/auth/refresh', (_, _) => session('user', access: 'nuevo', refresh: 'refresh-nuevo'));
      final tokens = MemoryTokenStore();
      final api = server.api(tokens: tokens);
      await api.login('a@b.cl', 'clave');
      final results = await Future.wait([api.get('/api/profiles/me'), api.get('/api/profiles/me')]);
      expect(results, hasLength(2));
      expect(tokens.refresh, 'refresh-nuevo');
      expect(server.calledTo('POST', '/api/auth/refresh'), isNotEmpty);
    });

    test('si la renovación falla se olvidan los tokens y se avisa que la sesión expiró', () async {
      final server = FakeServer()
        ..on('POST', '/api/auth/login', (_, _) => session('user'))
        ..on('GET', '/api/profiles/me', (_, _) => FakeResponse(401, error('UNAUTHORIZED', 'expiró')))
        ..on('POST', '/api/auth/refresh', (_, _) => FakeResponse(401, error('UNAUTHORIZED', 'expiró')));
      final tokens = MemoryTokenStore();
      final api = server.api(tokens: tokens);
      var expired = false;
      api.onSessionExpired = () => expired = true;
      await api.login('a@b.cl', 'clave');
      await expectLater(api.get('/api/profiles/me'), throwsA(isA<ApiException>()));
      expect(expired, isTrue);
      expect(tokens.refresh, isNull);
      expect(api.user, isNull);
    });

    test('un fallo de red se informa como tal y no finge que algo se guardó', () async {
      final api = ApiClient(baseUrl: 'http://test', client: MockClient((_) async => throw ClientException('sin red')), tokens: MemoryTokenStore());
      final failure = await api.put('/api/profiles/me', {'age': 30}).then<ApiException?>((_) => null, onError: (Object e) => e as ApiException);
      expect(failure, isNotNull);
      expect(failure!.isNetwork, isTrue);
      expect(failure.message, contains('No hay conexión'));
    });
  });

  testWidgets('a 360 px de ancho la rutina del participante no desborda', (tester) async {
    final server = FakeServer()..on('POST', '/api/auth/login', (_, _) => session('user'));
    planRoutes(
      server,
      plan: planData(),
      profileData: profile(version: 2),
      sessions: [{'id': 's-1', 'label': 'Lunes · Sesión 1', 'plannedDate': '2026-11-09', 'completed': false, 'planStatus': 'vigente'}],
      progress: progressData(adherence: 0, planned: 1, streak: streakData(current: 12, best: 30, today: 'pendiente', freeze: false), weeks: [{'weekStart': '2026-11-09', 'planned': 1, 'completed': 0}]),
      schedule: weekData(plan: true, fallback: 'descanso', previousWeek: '2026-11-02', nextWeek: '2026-11-16', days: {
        1: ('comodin', sessionOfDay('s-1', 'Empuje: pecho, hombros y tríceps', canRegister: true)),
        2: ('pendiente', sessionOfDay('s-2', 'Tracción: espalda y bíceps', canRegister: true)),
      }),
    );
    routinesRoutes(server, routines: [routineData(), routineData(id: 't-2', fits: false)], exercises: [exerciseData('caminata', 'Caminata', 'cardio')], profileData: profile(version: 2));
    server.get('/api/routines/t-1', {'routine': {...routineData(), 'sessions': [
      {'sessionNo': 1, 'label': 'Cuerpo completo A', 'exercises': [{'id': 'e-caminata', 'code': 'caminata', 'name': 'Caminata', 'description': 'x', 'muscleGroup': 'cardio', 'requiresEquipment': false, 'prescription': '10 minutos a ritmo cómodo', 'defaultPrescription': '10 minutos a ritmo cómodo'}]},
    ]}});
    await pumpApp(tester, server, size: const Size(360, 780));
    await signIn(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('streak-card')), findsOneWidget);
    await press(tester, find.byKey(const Key('start-session')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('set-0-0')));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'el modo sesión con el temporizador cabe en 360 px');
    await tester.tap(find.byKey(const Key('rest-skip')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Rutina aprobada por un profesional · versión 1'));
    expect(tester.takeException(), isNull);
    await goToRoutines(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('routine-t-1')), findsOneWidget);
    await press(tester, find.byKey(const Key('routine-t-1')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'el detalle con la semana y sus descansos cabe en 360 px');
    await tester.pageBack();
    await tester.pumpAndSettle();
    nutritionRoutes(server, target: {'label': 'superávit', 'targetKcal': 3050, 'maintenanceKcal': 2759, 'activityFactor': 1.55, 'adjustmentPercent': 10, 'rulesVersion': 1, 'notices': []}, kcal: 3050);
    await tester.tap(find.byIcon(Icons.restaurant_menu_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Superávit: 3.050 kcal al día'), findsOneWidget);
  });
}
