// Crea una cuenta de administración, preparador o nutricionista desde la consola del servidor.
// En un ambiente nuevo (el piloto en Render) no hay ninguna cuenta: así se crea la primera de administración, y con ella
// o con este mismo comando, las del preparador y la nutricionista. Los participantes se registran solos en la app.
//
//   npm run crear-cuenta -- admin persona@dominio.cl
//
// La contraseña se toma de FITGOAL_PASSWORD; si no está, se genera una temporal y se muestra una sola vez en la consola.
// Quien la recibe debe cambiarla en la app (menú de la cuenta) al entrar por primera vez.
import { loadConfig } from './config.js';
import { createDatabase, migrate } from './db.js';
import { randomToken } from './lib/security.js';
import { createStaffAccount } from './modules/admin.js';

const ROLES = { admin: 'admin', administracion: 'admin', preparador: 'trainer', trainer: 'trainer', nutricionista: 'nutritionist', nutritionist: 'nutritionist' };
const [roleArgument, email] = process.argv.slice(2);
const role = ROLES[roleArgument?.toLowerCase()];
if (!role || !email) {
  console.error('Uso: npm run crear-cuenta -- <admin|preparador|nutricionista> <correo>');
  process.exit(2);
}

const config = loadConfig();
const db = await createDatabase({ databaseUrl: config.databaseUrl, dataDir: config.dataDir });
const generated = !process.env.FITGOAL_PASSWORD;
const password = process.env.FITGOAL_PASSWORD || randomToken(15);
try {
  await migrate(db);
  const user = await createStaffAccount(db, { email, password, role, via: 'consola' });
  console.log(`Cuenta creada: ${user.email} (${user.role}).`);
  if (generated) console.log(`Contraseña temporal (cámbiala al entrar; no vuelve a mostrarse): ${password}`);
} catch (error) {
  console.error(`No se creó la cuenta: ${error.message}`);
  process.exitCode = 1;
} finally {
  await db.close();
}
