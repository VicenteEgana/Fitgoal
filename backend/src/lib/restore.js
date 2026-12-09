// Después de restaurar un respaldo: vuelve a aplicar lo que la persona pidió o revocó después de la copia (informe ES2, 3.4 y 6.2).
// Un respaldo de hasta cuatro semanas conserva datos que ya se eliminaron. Al restaurarlo, esas eliminaciones se reaplican desde una
// base de referencia más reciente: la base dañada, si todavía se puede leer, o un respaldo posterior restaurado aparte.
import { eraseUser } from '../modules/datarights.js';
import { audit, eraseForPurpose } from './records.js';

/** Finalidades cuya revocación borra datos (src/lib/records.js, eraseForPurpose). */
const ERASING_PURPOSES = ['datos_corporales', 'datos_nutricionales', 'seguimiento_progreso', 'evaluacion_piloto'];

/**
 * Reaplica en la base restaurada, en una sola transacción y sin repetir lo ya aplicado:
 *  1. las cuentas eliminadas en la referencia (solicitud de eliminación o plazo de conservación);
 *  2. los bloqueos de la referencia (derecho de bloqueo);
 *  3. los consentimientos registrados después de la copia, y el borrado de cada finalidad revocada en ese lapso.
 * Las cuentas creadas después de la copia no existen en la restaurada: sus datos se perdieron con ella y no hay nada que borrar.
 * Un desbloqueo posterior a la copia no se reaplica (la restauración nunca amplía un tratamiento): se informa para revisarlo a mano.
 * @returns {Promise<{ accountsErased: number, accountsBlocked: number, consentsCopied: number, purposesErased: number, unblockedToReview: string[] }>}
 */
export async function reapplyErasures({ restored, reference, config, at = new Date() }) {
  const result = { accountsErased: 0, accountsBlocked: 0, consentsCopied: 0, purposesErased: 0, unblockedToReview: [] };
  const referenceUsers = (await reference.query('SELECT id, status, deleted_at, enrolled_at FROM users')).rows;
  const referenceConsents = (await reference.query(
    `SELECT c.user_id, c.purpose, c.policy_version, c.granted, c.recorded_at
       FROM consents c JOIN users u ON u.id = c.user_id WHERE u.status <> 'deleted' ORDER BY c.recorded_at, c.id`)).rows;

  await restored.transaction(async tx => {
    const current = new Map((await tx.query('SELECT id, status, enrolled_at FROM users FOR UPDATE')).rows.map(row => [row.id, row]));
    const log = (action, entityId, detail = {}) => audit(tx, at, { action, entityType: 'user', entityId, detail: { motivo: 'restauracion', ...detail } });

    for (const user of referenceUsers) {
      const restoredUser = current.get(user.id);
      if (!restoredUser || restoredUser.status === 'deleted') continue;
      if (user.status === 'deleted') {
        await eraseUser(tx, config, user.id, user.deleted_at ?? at);
        restoredUser.status = 'deleted';
        await log('restore.account_erased', user.id);
        result.accountsErased += 1;
      } else if (user.status === 'blocked' && restoredUser.status === 'active') {
        await tx.query("UPDATE users SET status = 'blocked', session_version = session_version + 1, updated_at = $2 WHERE id = $1", [user.id, at]);
        await tx.query('UPDATE auth_sessions SET revoked_at = $2 WHERE user_id = $1 AND revoked_at IS NULL', [user.id, at]);
        await log('restore.account_blocked', user.id);
        result.accountsBlocked += 1;
      } else if (user.status === 'active' && restoredUser.status === 'blocked') {
        result.unblockedToReview.push(user.id);
      }
    }

    const latest = new Map((await tx.query('SELECT user_id, purpose, max(recorded_at) AS at FROM consents GROUP BY user_id, purpose')).rows
      .map(row => [`${row.user_id}/${row.purpose}`, new Date(row.at).getTime()]));
    const revoked = new Map();
    const finalState = new Map();
    for (const consent of referenceConsents) {
      const key = `${consent.user_id}/${consent.purpose}`;
      finalState.set(key, consent.granted);
      if (current.get(consent.user_id)?.status === 'deleted' || !current.has(consent.user_id)) continue;
      if (new Date(consent.recorded_at).getTime() <= (latest.get(key) ?? -Infinity)) continue;
      await tx.query('INSERT INTO consents (user_id, purpose, policy_version, granted, recorded_at) VALUES ($1, $2, $3, $4, $5)',
        [consent.user_id, consent.purpose, consent.policy_version, consent.granted, consent.recorded_at]);
      result.consentsCopied += 1;
      if (!consent.granted && ERASING_PURPOSES.includes(consent.purpose)) revoked.set(key, consent);
    }
    // Aunque la persona haya vuelto a autorizar después, lo que entregó antes de revocar no vuelve: se borra igual.
    for (const { user_id: userId, purpose } of revoked.values()) {
      await eraseForPurpose(tx, config, userId, purpose);
      await log('restore.consent_revoked', userId, { purpose });
      result.purposesErased += 1;
    }
    // Si volvió a inscribirse en el piloto después de revocar, conserva su fecha de inscripción vigente (K2 y K3).
    for (const user of referenceUsers) {
      if (user.enrolled_at && revoked.has(`${user.id}/evaluacion_piloto`) && finalState.get(`${user.id}/evaluacion_piloto`) === true) {
        await tx.query('UPDATE users SET enrolled_at = $2 WHERE id = $1', [user.id, user.enrolled_at]);
      }
    }
  });
  return result;
}
