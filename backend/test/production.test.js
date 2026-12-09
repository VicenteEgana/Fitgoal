import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import { loadConfig } from '../src/config.js';
import pg from 'pg';
import { createDatabase, pgTypeParsers } from '../src/db.js';
import { verifyPassword } from '../src/lib/security.js';
import { createStaffAccount } from '../src/modules/admin.js';
import { createContext } from './helpers.js';

const run = promisify(execFile);
const BACKEND = fileURLToPath(new URL('..', import.meta.url));

describe('Configuración de producción (piloto en Render)', () => {
  const secrets = { NODE_ENV: 'production', JWT_SECRET: 'j'.repeat(40), PSEUDONYM_SECRET: 'p'.repeat(40), DATA_ENCRYPTION_KEY: 'a'.repeat(64) };

  test('exige PostgreSQL gestionado y los secretos, y escucha en todas las interfaces', () => {
    assert.throws(() => loadConfig(secrets), /DATABASE_URL es obligatoria/);
    assert.throws(() => loadConfig({ ...secrets, DATABASE_URL: 'postgres://db/fitgoal', DATA_ENCRYPTION_KEY: undefined }), /DATA_ENCRYPTION_KEY es obligatoria/);
    assert.throws(() => loadConfig({ ...secrets, DATABASE_URL: 'postgres://db/fitgoal', JWT_SECRET: 'corto' }), /JWT_SECRET/);
    const config = loadConfig({ ...secrets, DATABASE_URL: 'postgres://db/fitgoal', PORT: '10000', TRUST_PROXY: '1' });
    assert.deepEqual({ host: config.host, port: config.port, trustProxy: config.trustProxy, fictitious: config.allowFictitiousRegistration },
      { host: '0.0.0.0', port: 10000, trustProxy: true, fictitious: false });
  });

  test('/health informa el commit desplegado, para que la prueba de humo confirme la versión', async () => {
    const ctx = await createContext({ seed: false, config: { version: 'abc1234' } });
    assert.equal((await ctx.http.get('/health')).body.version, 'abc1234');
    await ctx.close();
    assert.equal(loadConfig({ ...secrets, DATABASE_URL: 'postgres://db/fitgoal', RENDER_GIT_COMMIT: '0123456789abcdef' }).version, '0123456');
  });

  test('acepta la clave de cifrado en base64, como la genera Render', () => {
    const config = loadConfig({ ...secrets, DATABASE_URL: 'postgres://db/fitgoal', DATA_ENCRYPTION_KEY: Buffer.alloc(32, 7).toString('base64') });
    assert.equal(config.dataKey.length, 32);
  });
});

describe('PostgreSQL gestionado y PGlite entregan los mismos valores', () => {
  test('bigint llega como número y date como medianoche UTC, igual que en PGlite', async () => {
    const parse = (oid, text) => pgTypeParsers(pg.types).getTypeParser(oid, 'text')(text);
    const local = await createDatabase({ memory: true });
    const [row] = (await local.query("SELECT '2026-11-02'::date AS d, 9007199254740::bigint AS big, 1.5::numeric AS n, now() AS ts")).rows;
    await local.close();
    assert.deepEqual(parse(pg.types.builtins.DATE, '2026-11-02'), row.d);
    assert.equal(parse(pg.types.builtins.INT8, '9007199254740'), row.big);
    assert.equal(parse(pg.types.builtins.NUMERIC, '1.5'), row.n);
    assert.ok(parse(pg.types.builtins.TIMESTAMPTZ, '2026-11-02 12:00:00+00') instanceof Date && row.ts instanceof Date);
  });
});

describe('Consola del servidor: primera cuenta de un ambiente nuevo', () => {
  test('en una base sin cuentas, la consola crea la de administración, que entra y queda en la auditoría sin actor', async () => {
    const ctx = await createContext({ seed: false });
    assert.equal((await ctx.db.query('SELECT count(*)::int AS n FROM users')).rows[0].n, 0);
    const user = await createStaffAccount(ctx.db, { email: ' Admin@Piloto.cl ', password: 'Clave-del-piloto-2026', role: 'admin', via: 'consola' });
    assert.equal(user.email, 'admin@piloto.cl');
    const session = await ctx.login('admin@piloto.cl', 'Clave-del-piloto-2026');
    assert.equal((await ctx.as(session.accessToken).get('/api/admin/users')).status, 200);
    const [entry] = (await ctx.db.query("SELECT actor_id, detail FROM audit_log WHERE action = 'user.created'")).rows;
    assert.equal(entry.actor_id, null);
    assert.deepEqual(entry.detail, { role: 'admin', via: 'consola' });
    await assert.rejects(createStaffAccount(ctx.db, { email: 'admin@piloto.cl', password: 'Otra-clave-2026', role: 'admin' }), { code: 'EMAIL_IN_USE' });
    await assert.rejects(createStaffAccount(ctx.db, { email: 'persona@piloto.cl', password: 'Otra-clave-2026', role: 'user' }), { code: 'INVALID_ROLE' });
    await ctx.close();
  });

  test('npm run crear-cuenta genera una contraseña temporal válida y rechaza un rol desconocido', { skip: process.env.TEST_DATABASE_URL ? 'usa la base local en proceso' : false }, async () => {
    const dir = mkdtempSync(join(tmpdir(), 'fitgoal-consola-'));
    const env = { ...process.env, NODE_ENV: 'development', FITGOAL_DATA_DIR: join(dir, 'pgdata'), DATABASE_URL: '', FITGOAL_PASSWORD: '' };
    delete env.DATABASE_URL;
    try {
      const { stdout } = await run(process.execPath, ['src/create-account.js', 'preparador', 'preparador@piloto.cl'], { cwd: BACKEND, env });
      const password = stdout.match(/Contraseña temporal[^:]*: (\S+)/)?.[1];
      assert.ok(password && password.length >= 20, stdout);
      const db = await createDatabase({ dataDir: env.FITGOAL_DATA_DIR });
      const [row] = (await db.query("SELECT role, password_hash FROM users WHERE email = 'preparador@piloto.cl'")).rows;
      await db.close();
      assert.equal(row.role, 'trainer');
      assert.ok(await verifyPassword(row.password_hash, password));
      await assert.rejects(run(process.execPath, ['src/create-account.js', 'participante', 'otra@piloto.cl'], { cwd: BACKEND, env }), error => error.code === 2);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
