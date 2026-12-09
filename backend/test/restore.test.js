import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { createDatabase } from '../src/db.js';
import { reapplyErasures } from '../src/lib/restore.js';
import { createContext, participantWithProfile, POLICY, PROFILE } from './helpers.js';

// La copia de la base se toma con la base en proceso (PGlite); con PostgreSQL, la restauración se ensaya con docs/despliegue.md.
const skip = process.env.TEST_DATABASE_URL ? 'la copia de la base usa PGlite' : false;

describe('Restauración de un respaldo: se reaplican las eliminaciones posteriores a la copia (SLA-3, Ley 21.719)', { skip }, () => {
  test('la base restaurada vuelve a borrar cuentas, bloqueos y datos revocados después del respaldo, una sola vez', async () => {
    const ctx = await createContext();
    const body = { ...PROFILE, weightKg: 70.5, heightCm: 172 };
    const deleted = await participantWithProfile(ctx, { profile: body });
    const revoking = await participantWithProfile(ctx, { profile: body });
    const blocked = await participantWithProfile(ctx, { profile: body });
    const untouched = await participantWithProfile(ctx, { profile: body });
    const idOf = async person => (await ctx.db.query('SELECT id FROM users WHERE email = $1', [person.email])).rows[0].id;

    const ids = { deleted: await idOf(deleted), revoking: await idOf(revoking), blocked: await idOf(blocked), untouched: await idOf(untouched) };

    // Respaldo de las 02:00.
    const backup = await ctx.db.snapshot();
    ctx.advanceDays(1);
    for (const person of [deleted, revoking, blocked]) await ctx.reauth(person);
    const adminApi = await ctx.demo('admin');

    // Después de la copia: una eliminación resuelta, un bloqueo, una revocación de datos corporales y una cuenta nueva.
    const erasure = (await deleted.api.post('/api/data-requests').send({ type: 'eliminacion' })).body.request;
    assert.equal((await adminApi.post(`/api/admin/data-requests/${erasure.id}/resolve`).send({ outcome: 'resuelta' })).status, 200);
    const block = (await blocked.api.post('/api/data-requests').send({ type: 'bloqueo' })).body.request;
    assert.equal((await adminApi.post(`/api/admin/data-requests/${block.id}/resolve`).send({ outcome: 'resuelta' })).status, 200);
    assert.equal((await revoking.api.post('/api/consents').send({ purpose: 'datos_corporales', granted: false, policyVersion: POLICY })).status, 201);
    const late = await participantWithProfile(ctx, { profile: body });

    const restored = await createDatabase({ memory: true, loadDataDir: backup });
    ids.late = await idOf(late);
    const userIn = async (db, id) => (await db.query('SELECT status, email FROM users WHERE id = $1', [id])).rows[0];
    const bodyIn = async (db, id) => (await db.query('SELECT count(*)::int AS n FROM profile_versions WHERE user_id = $1 AND (height_cm IS NOT NULL OR weight_kg IS NOT NULL)', [id])).rows[0].n;
    assert.equal((await userIn(restored, ids.deleted)).status, 'active', 'la copia todavía tiene la cuenta eliminada');
    assert.equal(await bodyIn(restored, ids.revoking), 1, 'y la estatura y el peso revocados');

    const result = await reapplyErasures({ restored, reference: ctx.db, config: ctx.config, at: ctx.clock.current });
    assert.deepEqual({ ...result, unblockedToReview: result.unblockedToReview.length }, { accountsErased: 1, accountsBlocked: 1, consentsCopied: 1, purposesErased: 1, unblockedToReview: 0 });

    const erased = await userIn(restored, ids.deleted);
    assert.equal(erased.status, 'deleted');
    assert.match(erased.email, /^eliminado-/);
    assert.equal((await restored.query('SELECT count(*)::int AS n FROM profile_versions WHERE user_id = $1', [ids.deleted])).rows[0].n, 0);
    assert.equal((await userIn(restored, ids.blocked)).status, 'blocked');
    assert.equal(await bodyIn(restored, ids.revoking), 0, 'la revocación vuelve a borrar la estatura y el peso');
    const [consent] = (await restored.query("SELECT granted FROM consents WHERE user_id = $1 AND purpose = 'datos_corporales' ORDER BY recorded_at DESC LIMIT 1", [ids.revoking])).rows;
    assert.equal(consent.granted, false, 'y su revocación queda registrada');
    assert.equal(await bodyIn(restored, ids.untouched), 1, 'lo que nadie pidió borrar se conserva');
    assert.equal(await userIn(restored, ids.late), undefined, 'la cuenta creada después de la copia no existe en ella');
    const actions = (await restored.query("SELECT action FROM audit_log WHERE action LIKE 'restore.%' ORDER BY action")).rows.map(row => row.action);
    assert.deepEqual(actions, ['restore.account_blocked', 'restore.account_erased', 'restore.consent_revoked']);

    const again = await reapplyErasures({ restored, reference: ctx.db, config: ctx.config, at: ctx.clock.current });
    assert.deepEqual([again.accountsErased, again.accountsBlocked, again.consentsCopied, again.purposesErased], [0, 0, 0, 0], 'reaplicar dos veces no repite nada');
    await restored.close();
    await ctx.close();
  });
});
