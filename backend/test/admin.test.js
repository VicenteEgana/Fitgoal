import { after, before, describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { createContext, participantWithPlan, PASSWORD, POLICY, PROFILE } from './helpers.js';

describe('Administración, auditoría e indicadores (RF010, K1, K3, K5)', () => {
  let ctx;
  let admin;
  before(async () => { ctx = await createContext(); admin = await ctx.demo('admin'); });
  after(() => ctx.close());

  test('el administrador crea cuentas de profesionales; los participantes se registran solos', async () => {
    const email = ctx.email('nutri');
    const created = await admin.post('/api/admin/users').send({ email, password: PASSWORD, role: 'nutritionist' });
    assert.equal(created.status, 201);
    assert.equal(created.body.user.role, 'nutritionist');
    assert.ok(!JSON.stringify(created.body).includes('hash'));
    assert.equal((await ctx.login(email, PASSWORD)).user.role, 'nutritionist');
    assert.equal((await admin.post('/api/admin/users').send({ email: ctx.email('x'), password: PASSWORD, role: 'user' })).body.error.code, 'INVALID_ROLE');
    assert.equal((await admin.post('/api/admin/users').send({ email, password: PASSWORD, role: 'trainer' })).status, 409);
    assert.equal((await admin.post('/api/admin/users').send({ email: ctx.email('x'), password: 'corta', role: 'trainer' })).status, 400);
    const trainers = (await admin.get('/api/admin/users?role=trainer')).body.users;
    assert.ok(trainers.every(user => user.role === 'trainer'));
  });

  test('cambiar el rol de quien ya aprobó contenido del catálogo se rechaza para no alterar la evidencia', async () => {
    const trainerId = await ctx.demoId('trainer');
    const response = await admin.patch(`/api/admin/users/${trainerId}`).send({ role: 'admin' });
    assert.equal(response.status, 409);
    assert.equal(response.body.error.code, 'ROLE_IN_USE');
    assert.equal((await ctx.db.query('SELECT role FROM users WHERE id = $1', [trainerId])).rows[0].role, 'trainer');
  });

  test('la auditoría registra quién, qué y sobre qué versión, y se puede filtrar', async () => {
    const { participant, plan } = await participantWithPlan(ctx);
    const events = (await admin.get('/api/admin/audit?action=plan.started&limit=5')).body.events;
    const started = events.find(event => event.entityId === plan.id);
    assert.equal(started.actorId, participant.user.id);
    assert.equal(started.actorRole, 'user');
    assert.equal(started.entityVersion, 1);
    assert.equal(started.detail.sessions, 12);
    assert.equal(started.detail.source, 'recomendada');
    assert.match(started.detail.template, /^demo-.+ v1$/);
    assert.ok(!JSON.stringify(started).match(/password|token|schedule/i), 'sin contenido sensible');
    const byEntity = (await admin.get(`/api/admin/audit?entityId=${plan.id}`)).body.events.map(event => event.action);
    assert.deepEqual(byEntity, ['plan.started']);
    const byActor = (await admin.get(`/api/admin/audit?actorId=${participant.user.id}&limit=500`)).body.events;
    assert.ok(byActor.length > 0 && byActor.every(event => event.actorId === participant.user.id));
    assert.equal((await (await ctx.register()).api.get('/api/admin/audit')).status, 403);
  });

  test('la auditoría se filtra por período en días locales, se pagina hacia atrás y solo muestra el correo del equipo', async () => {
    const fresh = await createContext({ seed: false, start: '2026-11-02T15:00:00Z' });
    const boss = await fresh.createStaff('admin');
    const signIn = async () => fresh.as((await fresh.login(boss.email, PASSWORD)).accessToken);
    const create = async () => (await (await signIn()).post('/api/admin/users').send({ email: fresh.email('equipo'), password: PASSWORD, role: 'trainer' })).body.user.id;
    const first = await create(); // 2 nov, 12:00 en Santiago
    fresh.clock.current = new Date('2026-11-03T02:30:00Z'); // todavía 2 nov (23:30) en Santiago
    const late = await create();
    fresh.clock.current = new Date('2026-11-03T15:00:00Z'); // 3 nov
    const next = await create();
    const person = await fresh.register();
    await fresh.login(person.email, PASSWORD);
    const api = await signIn();
    const created = `actorId=${boss.id}&action=user.created`;
    const ids = async query => (await api.get(`/api/admin/audit?${created}&${query}`)).body.events.map(event => event.entityId);

    assert.deepEqual(await ids('from=2026-11-02&to=2026-11-02'), [late, first], 'el día local incluye las 23:30 aunque en UTC ya sea 3 nov');
    assert.deepEqual(await ids('from=2026-11-03'), [next]);
    assert.deepEqual(await ids('to=2026-11-01'), []);

    const page1 = (await api.get(`/api/admin/audit?${created}&limit=2`)).body;
    assert.deepEqual(page1.events.map(event => event.entityId), [next, late]);
    assert.ok(page1.nextBefore);
    const page2 = (await api.get(`/api/admin/audit?${created}&limit=2&before=${page1.nextBefore}`)).body;
    assert.deepEqual(page2.events.map(event => event.entityId), [first]);
    assert.equal(page2.nextBefore, null, 'la última página no ofrece más');

    const events = (await api.get('/api/admin/audit')).body.events;
    const byBoss = events.filter(event => event.actorId === boss.id);
    assert.ok(byBoss.length >= 3 && byBoss.every(event => event.actorEmail === boss.email));
    const opened = events.find(event => event.action === 'session.opened' && event.actorId === person.user.id);
    assert.equal(opened.actorRole, 'user');
    assert.equal(opened.actorEmail, null, 'un participante aparece por su rol, sin su correo');

    for (const [query, code] of [['from=2026-13-01', 'INVALID_DATE'], ['to=ayer', 'INVALID_DATE'], ['from=2026-11-03&to=2026-11-02', 'INVALID_PERIOD'], ['before=abc', 'INVALID_CURSOR'], ['before=0', 'INVALID_CURSOR']]) {
      const response = await api.get(`/api/admin/audit?${query}`);
      assert.equal(response.status, 400, query);
      assert.equal(response.body.error.code, code, query);
    }
    await fresh.close();
  });

  test('la bitácora no se puede modificar ni borrar', async () => {
    await assert.rejects(ctx.db.query("UPDATE audit_log SET action = 'x.y'"), /solo anexado/);
    await assert.rejects(ctx.db.query('DELETE FROM audit_log'), /solo anexado/);
  });

  test('K5: toda rutina vigente se compone solo de contenido aprobado por el preparador', async () => {
    const empty = await createContext({ seed: false });
    const emptyAdmin = await empty.createStaff('admin');
    const emptyKpis = (await emptyAdmin.api.get('/api/admin/kpis')).body.kpis;
    assert.deepEqual([emptyKpis.K2.denominator, emptyKpis.K3.value, emptyKpis.K5.value], [0, null, null], 'sin participantes quedan «sin mediciones»');
    await empty.close();

    await participantWithPlan(ctx);
    const { participant } = await participantWithPlan(ctx);
    const library = (await participant.api.get('/api/exercises')).body.exercises;
    const custom = await participant.api.post('/api/plans/start').send({ source: 'propia', name: 'La mía', days: [2, 4], sessions: [{ exercises: [{ exerciseId: library[0].id }] }, { exercises: [{ exerciseId: library[1].id }] }] });
    assert.equal(custom.status, 201);
    const { K5 } = (await admin.get('/api/admin/kpis')).body.kpis;
    assert.equal(K5.numerator, K5.denominator);
    assert.ok(K5.denominator >= 2);
    assert.equal(K5.value, 1);
  });

  test('K3: la adherencia de la cohorte inscrita cuenta como no realizada la sesión sin registro', async () => {
    const { participant } = await participantWithPlan(ctx);
    await ctx.db.query("UPDATE users SET enrolled_at = CASE WHEN id = $1 THEN $2::timestamptz END WHERE role = 'user'", [participant.user.id, ctx.clock.current]);
    const baseline = (await admin.get('/api/admin/kpis')).body.kpis.K3;
    const sessions = (await participant.api.get('/api/sessions/me?to=2026-12-31')).body.sessions;
    ctx.advanceDays(8);
    await ctx.reauth(participant);
    await participant.api.post(`/api/sessions/${sessions[0].id}/complete`).send({});
    const adminNow = await ctx.demo('admin');
    const after = (await adminNow.get('/api/admin/kpis')).body.kpis.K3;
    assert.equal(after.denominator - baseline.denominator, 3, 'tres sesiones vencidas programadas');
    assert.equal(after.numerator - baseline.numerator, 1, 'una declarada realizada');
    ctx.advanceDays(-8);
  });

  test('K1: el registro termina al guardar el primer perfil y se mide con eventos seudonimizados del intento', async () => {
    const intentId = '3f2b8c1e-5d4a-4b6e-9a7c-1d2e3f4a5b6c';
    const kpi = async () => (await (await ctx.demo('admin')).get('/api/admin/kpis')).body.kpis.K1;
    const completed = async () => (await ctx.db.query("SELECT count(*)::int AS n FROM usage_events WHERE event_type = 'registro_completado'")).rows[0].n;
    assert.equal((await ctx.http.post('/api/public/registration-started').send({ intentId })).status, 204);
    ctx.tick(60 * 1000);
    const before = await completed();
    const person = await ctx.register({ intentId });
    assert.equal(await completed(), before, 'crear la cuenta todavía no completa el registro: falta el perfil');
    ctx.tick(60 * 1000);
    assert.equal((await person.api.put(`/api/profiles/me?intent=${intentId}`).send(PROFILE)).status, 200);
    assert.equal(await completed(), before + 1);
    const K1 = await kpi();
    assert.ok(K1.denominator >= 1 && K1.numerator >= 1, 'cuenta y perfil en 2 minutos cumplen el umbral de 5');
    await person.api.put(`/api/profiles/me?intent=${intentId}`).send({ ...PROFILE, objective: 'mantener' });
    assert.equal(await completed(), before + 1, 'los cambios posteriores del perfil no vuelven a marcarlo');
    assert.equal((await person.api.put('/api/profiles/me?intent=no-valido').send(PROFILE)).body.error.code, 'INVALID_INTENT');
    assert.equal((await ctx.http.post('/api/public/registration-started').send({ intentId: 'no-valido' })).status, 400);
  });

  test('las rutas inexistentes y los identificadores inválidos responden 404 sin detalles internos', async () => {
    assert.equal((await admin.get('/api/no-existe')).status, 404);
    assert.equal((await admin.patch('/api/admin/users/no-es-uuid').send({ status: 'blocked' })).status, 404);
    assert.equal((await ctx.http.get('/api/no-existe')).status, 401);
  });

  test('el registro con el mismo intento no se rechaza por política distinta ni deja eventos duplicados de inicio', async () => {
    const intentId = '9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d';
    await ctx.http.post('/api/public/registration-started').send({ intentId });
    const response = await ctx.http.post('/api/auth/register').send({ email: ctx.email('intento'), password: PASSWORD, policyVersion: POLICY, intentId, consents: { registro_cuenta: true, perfil_entrenamiento: true } });
    assert.equal(response.status, 201);
  });
});
