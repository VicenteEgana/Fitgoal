// Paso obligatorio después de restaurar un respaldo (docs/despliegue.md, «Restaurar»): reaplica en la base restaurada las
// eliminaciones, bloqueos y revocaciones de consentimiento que constan en una base de referencia más reciente.
//
//   DATABASE_URL=<base restaurada> REFERENCE_DATABASE_URL=<base de referencia> npm run reaplicar-eliminaciones
//
// La referencia es la base dañada si todavía se puede leer o, si no, el respaldo más reciente restaurado en otra base.
// Se ejecuta con los mismos secretos del servicio (PSEUDONYM_SECRET identifica los eventos de uso que hay que borrar).
import { loadConfig } from './config.js';
import { createDatabase } from './db.js';
import { reapplyErasures } from './lib/restore.js';

const config = loadConfig();
const referenceUrl = process.env.REFERENCE_DATABASE_URL;
if (!config.databaseUrl || !referenceUrl) {
  console.error('Faltan DATABASE_URL (base restaurada) y REFERENCE_DATABASE_URL (base de referencia más reciente).');
  process.exit(2);
}
if (referenceUrl === config.databaseUrl) {
  console.error('La referencia debe ser otra base: la restaurada no sabe lo que pasó después de la copia.');
  process.exit(2);
}

const restored = await createDatabase({ databaseUrl: config.databaseUrl });
const reference = await createDatabase({ databaseUrl: referenceUrl, pool: { max: 1 } });
try {
  const result = await reapplyErasures({ restored, reference, config });
  console.log(`Cuentas eliminadas: ${result.accountsErased} · bloqueadas: ${result.accountsBlocked} · consentimientos copiados: ${result.consentsCopied} · finalidades borradas: ${result.purposesErased}`);
  if (result.unblockedToReview.length) console.log(`Revisar a mano (desbloqueadas después de la copia): ${result.unblockedToReview.join(', ')}`);
} finally {
  await Promise.all([restored.close(), reference.close()]);
}
