# FitGoal · cliente Flutter

Aplicación Flutter (web y Android) conectada a la API de `../backend`. Una sola base de código con cuatro experiencias según el rol de la cuenta:

| Rol | Pantallas | Qué hace |
|---|---|---|
| Participante (`user`) | Mi rutina · Rutinas · Alimentación · Perfil · Mis datos (los avisos, en la barra superior) | En «Mi rutina» ve su racha (con un botón para empezar la sesión de hoy), el horario de la semana (la sesión de cada día o el descanso), entrena en el modo sesión con temporizador de descanso y, si no puede hacer una sesión, la cambia a otro día libre. Completa el perfil (con estatura y peso opcionales y su consentimiento; la app muestra su IMC), ve las rutinas recomendadas (full body, upper/lower o push/pull/legs según su nivel y días, con las otras divisiones como alternativas), explora el catálogo filtrando por objetivo y división y la biblioteca de ejercicios, empieza una rutina al instante o arma la propia con sugerencias, elige una dieta y ve su pauta de alimentación de 7 días con los gramos ajustados a las calorías de su objetivo (si da su sexo y actividad con su consentimiento), cambia un alimento que no tiene por un equivalente aprobado, ve qué trabaja cada grupo muscular (empuje, tracción…) al tocarlo, registra sesiones y peso, ve su adherencia y ejerce sus derechos sobre datos. |
| Preparador (`trainer`) | Catálogo (Rutinas · Ejercicios · Reglas) | Ve primero lo pendiente de aprobación. Redacta rutinas en borrador (a quién se dirigen, división, días, duración y semanas, y sus sesiones con ejercicios aprobados y la indicación de cada uno), desde cero o a partir de otra para crear una versión nueva; revisa una rutina y la aprueba o retira. Crea ejercicios en borrador y los aprueba o retira. Crea versiones nuevas de las reglas de entrenamiento (la rutina de cada combinación, las condiciones que eligen la división, los grupos sugeridos por objetivo y la seguridad según el IMC) y las aprueba. |
| Nutricionista (`nutritionist`) | Pautas · Alimentos · Reglas | Redacta pautas de 7 días en borrador (dieta, energía de referencia y, para cada día, los alimentos aprobados de sus cinco comidas con sus gramos), desde cero o a partir de otra para crear una versión nueva; las revisa y aprueba o retira (ve los alimentos sin aprobar). Crea alimentos con su composición por 100 g y los aprueba o retira. Crea versiones nuevas de las reglas nutricionales (factores de actividad, ajuste por objetivo, tope del déficit, mínimo por sexo y seguridad según el IMC) y las aprueba. |
| Administración (`admin`) | Solicitudes · Cuentas · Auditoría · Indicadores · Avisos | Solicitudes de derechos (resolver, rechazar, prorrogar). Cuentas: crea las del equipo (preparador, nutricionista o administración) con una contraseña temporal, cambia roles y bloquea o desbloquea. Auditoría: la bitácora «entidad.verbo» con quién actuó, filtrada por entidad, actor o acción. Indicadores K1, K2, K3 y K5 con numerador y denominador, y avisos. |

## Iniciar

El modo habitual es el iniciador de la raíz (`Iniciar_FitGoal.cmd`), que compila la app y la sirve junto a la API en http://127.0.0.1:3000/app/.

Para desarrollo con recarga en caliente, inicia la API (`npm start` en `backend`) y ejecuta desde `mobile`:

```powershell
flutter pub get
flutter run -d chrome --dart-define=API_BASE_URL=http://127.0.0.1:3000 --dart-define=DEMO_MODE=true
```

Si el SDK no está en el PATH: `& 'C:\Users\Vicente\Documents\flutter\bin\flutter.bat' run ...`.

Compilación web servida por la API (el prefijo `MSYS_NO_PATHCONV=1` solo se necesita en Git Bash):

```powershell
flutter build web --base-href=/app/ --no-web-resources-cdn --dart-define=API_BASE_URL=http://127.0.0.1:3000 --dart-define=DEMO_MODE=true
```

### Parámetros de compilación

| `--dart-define` | Efecto |
|---|---|
| `API_BASE_URL` | Dirección de la API (por defecto `http://127.0.0.1:3000`). En el emulador Android estándar, `http://10.0.2.2:3000`. Vacía (`--dart-define=API_BASE_URL=`), la app web usa el mismo origen que la sirve: así la compila la imagen del piloto. |
| `DEMO_MODE=true` | Muestra la opción «Cuenta de demostración (datos ficticios)» en el registro, que habilita la estimación energética de prueba. Debe omitirse en una compilación real. |

## Comportamiento relevante

- Tema claro, oscuro o igual que el sistema (por defecto), desde el menú de cuenta en cualquier rol. Se recuerda en el dispositivo con `shared_preferences`; no viaja al servidor.
- Los tokens se guardan con `flutter_secure_storage`. Ante un 401 la app renueva la sesión una sola vez (varias peticiones simultáneas comparten la renovación) y reintenta; si la renovación falla, vuelve al inicio de sesión con un aviso.
- Cada petición tiene un límite de 10 segundos y los errores de red se informan como tales; nunca se finge que algo se guardó. Cada pantalla de datos permite reintentar y «tirar para actualizar».
- El registro exige aceptar por separado el tratamiento de la cuenta y del perfil; la estatura y el peso, los recordatorios, el seguimiento de progreso y la evaluación del piloto son opcionales. La política de datos se lee en la app. Se envía la versión de la política vigente.
- **Rutinas recomendadas:** «Para ti» muestra solo las que coinciden con el perfil, con sus motivos y avisos (por ejemplo, si piden más días de los que indicó); «Todas» permite explorar el catálogo aprobado por objetivo; «Ejercicios» es la biblioteca aprobada, filtrable por grupo.
- **Empezar:** elegir una rutina precarga los días del perfil (dentro del rango de la rutina). Si ya hay una rutina vigente, la app pide confirmar el reemplazo.
- **Rutina propia:** el selector muestra primero los ejercicios sugeridos para el objetivo (con su motivo); series, repeticiones y segundos se validan antes de enviar. Si no hay reglas aprobadas, ofrece igualmente la biblioteca.
- Cambiar el perfil no modifica la rutina vigente: «Mi rutina» avisa que cambió y lleva a las recomendadas.
- Al revocar el consentimiento de los datos corporales, los campos desaparecen del formulario y dejan de enviarse. El IMC se muestra solo como referencia y los avisos de seguridad (por ejemplo, con bajo peso no se recomienda bajar de peso) vienen de las reglas aprobadas por el preparador.
- Enter en el campo de contraseña envía el inicio de sesión.
- **Catálogo del preparador:** «Nueva rutina» y «Usar como base» guardan la rutina en borrador (con el mismo código, como versión nueva); el selector ofrece solo ejercicios aprobados y copia su indicación sugerida, que se puede ajustar. «Nueva versión» de las reglas parte de la versión más reciente, conserva las rutinas que siguen aprobadas para su combinación y avisa las que ya no.
- **Catálogo de la nutricionista:** «Nueva pauta» y «Usar como base» guardan la pauta en borrador; «Usar como base» parte de los gramos tal como se escribieron, no de los ajustados a la energía de referencia. El selector ofrece solo alimentos aprobados y los agrega con su medida casera (o 100 g). Cada día muestra su energía y sus macronutrientes mientras se escribe, y se puede copiar a los demás días. «Nueva versión» de las reglas nutricionales parte de la versión más reciente.
- En ambos catálogos las validaciones son las de la API: la app muestra su mensaje junto al botón de guardar.
- **Administración:** «Nueva cuenta» crea cuentas del equipo; la contraseña temporal se escribe o se genera al azar y se muestra una sola vez para entregarla. Cambiar el rol o bloquear avisa que se cierran las sesiones abiertas de esa persona; lo que la API rechaza (la cuenta propia, o el rol de quien ya aprobó contenido del catálogo) se informa con su mensaje. «Ver en la auditoría» abre la bitácora filtrada por esa cuenta, y cada evento permite filtrar por su acción, su actor o su entidad.

## Comprobaciones

```powershell
flutter analyze    # sin problemas
flutter test       # 105 pruebas con una API simulada (test/fake_server.dart)
```

Las pruebas simulan la API con `MockClient`; las reglas de negocio se prueban en `backend/test`. El flujo completo (perfil, recomendación, inicio, rutina propia y catálogo) también se recorrió en el navegador contra la API real. Compilar para web no comprueba Android: no hay SDK ni emulador en este equipo.

## Android en desarrollo

Con Android SDK y emulador:

```powershell
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```

Un dispositivo físico requiere la dirección del equipo en la red local y una API accesible allí. `android/app/src/debug/AndroidManifest.xml` habilita HTTP solo en desarrollo.
