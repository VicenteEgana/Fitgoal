import { mkdirSync, readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const MIGRATIONS_DIR = fileURLToPath(new URL('../migrations/', import.meta.url));

/**
 * Base de datos PostgreSQL con una interfaz única para dos motores:
 *  - DATABASE_URL definida → PostgreSQL gestionado (piloto en Render) mediante `pg`.
 *  - Sin DATABASE_URL → PGlite, el motor de PostgreSQL en proceso, para desarrollo local y pruebas.
 * Ambos ejecutan el mismo SQL y las mismas migraciones.
 */
export async function createDatabase({ databaseUrl = null, dataDir = null, memory = false, pool = {}, loadDataDir = null } = {}) {
  if (databaseUrl) return createPgDatabase(databaseUrl, pool);
  return createPgliteDatabase({ dataDir, memory, loadDataDir });
}

async function createPgliteDatabase({ dataDir, memory, loadDataDir }) {
  const { PGlite } = await import('@electric-sql/pglite');
  if (!memory && dataDir) mkdirSync(dataDir, { recursive: true });
  // loadDataDir parte de una copia de otra base en proceso (snapshot); las pruebas de restauración la usan como respaldo.
  const engine = memory ? new PGlite(loadDataDir ? { loadDataDir } : undefined) : new PGlite(dataDir);
  await engine.waitReady;
  const wrap = target => ({
    async query(text, params = []) {
      const result = await target.query(text, params);
      // PGlite informa affectedRows = 0 en las consultas SELECT: con filas devueltas, el conteo es el de filas.
      return { rows: result.rows, rowCount: result.rows.length > 0 ? result.rows.length : (result.affectedRows ?? 0) };
    },
  });
  return {
    kind: 'pglite',
    ...wrap(engine),
    exec: sql => engine.exec(sql),
    transaction: fn => engine.transaction(tx => fn(wrap(tx))),
    snapshot: () => engine.dumpDataDir('none'),
    close: () => engine.close(),
  };
}

/**
 * Tipos que `pg` entrega igual que PGlite, para que el código vea los mismos valores con los dos motores:
 *  - bigint (identidades de audit_log y usage_events) como número, no como texto;
 *  - date como medianoche UTC, no como medianoche de la zona horaria del proceso (que correría el día al formatearlo).
 * numeric sigue llegando como texto en ambos.
 */
export function pgTypeParsers(types) {
  return {
    getTypeParser(oid, format) {
      if (format !== 'binary' && oid === types.builtins.INT8) return value => Number(value);
      if (format !== 'binary' && oid === types.builtins.DATE) return value => new Date(`${value}T00:00:00Z`);
      return types.getTypeParser(oid, format);
    },
  };
}

async function createPgDatabase(connectionString, poolOptions) {
  const { default: pg } = await import('pg');
  const pool = new pg.Pool({ connectionString, max: 10, connectionTimeoutMillis: 5000, statement_timeout: 5000, types: pgTypeParsers(pg.types), ...poolOptions });
  // Una conexión inactiva que se corta (reinicio o mantenimiento de la base) emite «error» en el pool: sin este manejador, el proceso se cae.
  // El pool la descarta y abre otra en la siguiente consulta.
  pool.on('error', error => console.error(`Conexión a PostgreSQL perdida: ${error.message}`));
  const wrap = client => ({
    async query(text, params = []) {
      const result = await client.query(text, params);
      return { rows: result.rows, rowCount: result.rowCount ?? result.rows.length };
    },
  });
  return {
    kind: 'pg',
    ...wrap(pool),
    async exec(sql) {
      const client = await pool.connect();
      try { await client.query(sql); } catch (error) { await client.query('ROLLBACK').catch(() => {}); throw error; } finally { client.release(); }
    },
    async transaction(fn) {
      const client = await pool.connect();
      try {
        await client.query('BEGIN');
        const result = await fn(wrap(client));
        await client.query('COMMIT');
        return result;
      } catch (error) {
        await client.query('ROLLBACK').catch(() => {});
        throw error;
      } finally {
        client.release();
      }
    },
    close: () => pool.end(),
  };
}

/** Aplica en orden las migraciones SQL pendientes y las registra en schema_migrations. */
export async function migrate(db, dir = MIGRATIONS_DIR) {
  await db.exec('CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())');
  const applied = new Set((await db.query('SELECT name FROM schema_migrations')).rows.map(row => row.name));
  const files = readdirSync(dir, { withFileTypes: true }).filter(entry => entry.isFile() && entry.name.endsWith('.sql')).map(entry => entry.name).sort();
  const run = [];
  for (const file of files) {
    if (applied.has(file)) continue;
    await db.exec(readFileSync(join(dir, file), 'utf8'));
    await db.query('INSERT INTO schema_migrations (name) VALUES ($1)', [file]);
    run.push(file);
  }
  return run;
}

/**
 * Tablas y columnas que crean las migraciones y que faltan en la base («tabla» o «tabla.columna»): pasa con una base local
 * creada por una versión anterior del modelo.
 */
export async function missingSchema(db, dir = MIGRATIONS_DIR) {
  const expected = readdirSync(dir, { withFileTypes: true }).filter(entry => entry.isFile() && entry.name.endsWith('.sql'))
    .flatMap(entry => [...readFileSync(join(dir, entry.name), 'utf8').matchAll(/^CREATE TABLE (\w+) \(\r?\n([\s\S]*?)\r?\n\);/gm)])
    .map(([, table, body]) => ({ table, columns: [...body.matchAll(/^ {2}(?!CONSTRAINT\b)(\w+) /gm)].map(match => match[1]) }));
  const present = new Map();
  for (const row of (await db.query("SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = 'public'")).rows) {
    present.set(row.table_name, (present.get(row.table_name) ?? new Set()).add(row.column_name));
  }
  return expected.flatMap(({ table, columns }) => (present.has(table) ? columns.filter(column => !present.get(table).has(column)).map(column => `${table}.${column}`) : [table]));
}
