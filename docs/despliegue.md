# Despliegue del piloto en Render

Cómo poner FitGoal en el ambiente del piloto descrito en el informe ES2 (Tabla 32, secciones 3.6, 6.1 y 6.2): qué se despliega, qué hay que decidir antes, el paso a paso, el respaldo diario y el ensayo de restauración. Todo lo que está aquí está en el repositorio. Lo que depende de cuentas, pagos o decisiones del equipo está marcado como **decisión**.

## Qué se despliega

| Pieza | Definida en | Especificación |
|---|---|---|
| `fitgoal-api` | `render.yaml`, `Dockerfile` | Una imagen Docker con la API (Node.js 24) y la app web en `/app/`. Instancia *starter* (0,5 CPU y 512 MB) en Virginia. Comprobación de salud en `/health`. |
| `fitgoal-db` | `render.yaml` | PostgreSQL 18 gestionado, *basic-256mb* (0,1 CPU, 256 MB, 1 GB), en Virginia y sin acceso desde Internet (`ipAllowList: []`). |
| `fitgoal-respaldo` | `render.yaml`, `ops/respaldo/` | Job diario a las 05:00 UTC (02:00 en Chile en horario de verano): `pg_dump`, verificación, cifrado AES-256 y copia fuera de Render. Guarda 7 copias diarias y 4 semanales. |
| Despliegue continuo | `.github/workflows/ci.yml` | Con cada cambio en `master` y todas las pruebas aprobadas, la CI llama al enlace de despliegue de Render y comprueba en `/health` que responde el commit nuevo. |

La API aplica las migraciones al arrancar. En producción exige `DATABASE_URL` y los tres secretos, no crea datos de demostración y no permite registrar cuentas ficticias. La app web llama al mismo origen que la sirve, y la API admite ese origen detrás del proxy (`TRUST_PROXY=1`).

## Antes de empezar

1. **Decisión: presupuesto.** La API, la base y el job deben ser instancias pagadas, porque la gratuita se suspende por inactividad. Confirma las tarifas al contratar.
2. **Decisión: almacenamiento de los respaldos.** Cualquier servicio compatible con S3 sirve (Cloudflare R2, Backblaze B2, AWS S3), pero debe estar **fuera de Virginia**. Crea un depósito privado y una clave de acceso limitada a ese depósito, con permiso para leer, escribir y borrar objetos. Anota el *endpoint*, la región, el depósito y la clave.
3. **Secretos que se generan fuera de Render.** Guárdalos primero en el gestor de contraseñas de los responsables. Si se pierden, se pierden los datos.

   ```powershell
   node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"      # DATA_ENCRYPTION_KEY: cifra los datos de salud
   node -e "console.log(require('crypto').randomBytes(32).toString('base64url'))" # BACKUP_PASSPHRASE: cifra los respaldos
   ```

   Render genera `JWT_SECRET` y `PSEUDONYM_SECRET` (`generateValue`). Si `PSEUDONYM_SECRET` cambia, los eventos de uso anteriores ya no se pueden relacionar con nadie. Tampoco se pueden borrar los de una persona, así que no lo cambies durante el piloto.
4. **Decisiones del tratamiento de datos.** Por defecto, el piloto no registra peso en cuentas reales. `WEIGHT_TRACKING_ENABLED=1` lo activa una vez resuelto el art. 16 bis con el docente. La alimentación queda visible; si no hay nutricionista que responda por las pautas, `FITGOAL_NUTRITION=off` la oculta.

## Paso a paso

1. **Crear el Blueprint.** En Render, ve a *New → Blueprint*, elige este repositorio y la rama `master`. Render lee `render.yaml` y pide los valores marcados `sync: false`: `DATA_ENCRYPTION_KEY`, `BACKUP_PASSPHRASE` y `BACKUP_S3_*`.
2. **Primer despliegue.** Render compila la imagen (app Flutter y API) en unos minutos y arranca el servicio. `https://<servicio>.onrender.com/health` debe responder `{"ok":true,"database":"up","version":"<commit>"}`, y `https://<servicio>.onrender.com/app/` debe mostrar el inicio de sesión.
3. **Cuentas del equipo.** Un ambiente nuevo no tiene cuentas. Entra a la consola del servicio (*fitgoal-api → Shell*) y ejecuta:

   ```bash
   npm run crear-cuenta -- admin <correo-de-administración>
   npm run crear-cuenta -- preparador <correo-del-preparador>
   npm run crear-cuenta -- nutricionista <correo-de-la-nutricionista>
   ```

   Cada comando muestra una contraseña temporal una sola vez. Quien la recibe la cambia en la app desde el menú de la cuenta, en *Cambiar contraseña*. La creación queda en la auditoría como `user.created` con `via: consola`.

   La consola solo es indispensable para la primera cuenta de administración. Con ella, las demás cuentas del equipo también se pueden crear en la app, en *Administración → Cuentas → Nueva cuenta*; esas quedan en la auditoría como `user.created`, con el correo de quien las creó.
4. **Catálogo.** En producción no se cargan los datos de demostración. El preparador y la nutricionista crean y aprueban el contenido real antes de abrir el piloto (Tabla 50).
5. **Despliegue continuo.** En *fitgoal-api → Settings → Deploy Hook*, copia el enlace. En GitHub, ve a *Settings → Environments*, crea el ambiente `piloto` y agrega el secreto `RENDER_DEPLOY_HOOK_URL` y la variable `PILOT_URL` con la dirección del servicio. Desde ese momento, cada cambio unido a `master` se despliega solo si pasan todas las pruebas. El trabajo «Despliegue al piloto» espera hasta 20 minutos a que `/health` informe el commit nuevo y comprueba que una ruta protegida responda 401 sin sesión. Sin el secreto, el trabajo no hace nada.
6. **Sondeo externo.** En UptimeRobot, crea un monitor de palabra clave sobre `https://<servicio>.onrender.com/health`, que busque `"database":"up"` cada 5 minutos y avise al responsable de operación.
7. **App Android.** Compílala apuntando al servicio y sin modo de demostración, y súbela a la prueba interna de Google Play:

   ```powershell
   cd mobile
   flutter build appbundle --release --dart-define=API_BASE_URL=https://<servicio>.onrender.com
   ```

8. **Primer respaldo.** Ve a *fitgoal-respaldo → Trigger Run*. El registro debe terminar con `Respaldo listo: diarios/fitgoal-<fecha>.dump.gpg`. Si el job falla, Render lo marca y avisa. Se reintenta el mismo día, y si vuelve a fallar es un incidente P2.
9. **Ensayo de restauración** (condición para iniciar el piloto): ver la sección siguiente.

## Respaldo

`ops/respaldo/respaldo.sh` hace esto todos los días:

1. Copia la base con `pg_dump` en formato *custom*, sin dueños ni privilegios.
2. Rechaza la copia si no trae las tablas del modelo.
3. La cifra con AES-256 (OpenPGP simétrico, con control de integridad) y comprueba que se descifra igual al original.
4. La sube a `diarios/` y, los domingos, también a `semanales/`.
5. Borra las más antiguas hasta dejar 7 diarias y 4 semanales. Cuenta copias, no días: un día sin respaldo no borra copias buenas.

La clave del respaldo (`BACKUP_PASSPHRASE`) es distinta de la de los datos de salud (`DATA_ENCRYPTION_KEY`). Esta última nunca entra a la base ni a los respaldos, así que una copia restaurada solo se puede usar con la clave guardada en el gestor de contraseñas.

En cada cambio, la integración continua ensaya el ciclo completo con PostgreSQL 18 y una carpeta como destino. Ese trabajo se llama «Ensayo de respaldo y restauración»: respalda, restaura en una base nueva, compara los conteos y reaplica las eliminaciones.

## Restaurar

`ops/respaldo/restaurar.sh` restaura **siempre en una base nueva y vacía**, y se niega a escribir sobre una base que ya tiene tablas. La restauración ocurre en una sola transacción, y al final el script muestra la antigüedad de la copia (RPO), lo que tardó y los conteos de cuentas, perfiles, rutinas, consentimientos, catálogo y auditoría.

Después hay que **reaplicar las eliminaciones**. Una copia puede tener hasta cuatro semanas y conservar datos que las personas ya pidieron borrar. `npm run reaplicar-eliminaciones` lee una base de referencia más reciente y aplica en la restaurada las cuentas eliminadas, los bloqueos y las revocaciones de consentimiento posteriores a la copia, cada una con su registro en la auditoría (`restore.*`). La referencia es la base dañada, si todavía se puede leer, o el respaldo más reciente restaurado aparte. Lo que pasó después de la última copia disponible se pierde junto con ella (RPO de 24 horas). Un desbloqueo posterior a la copia no se reaplica, porque la restauración nunca amplía un tratamiento: el comando lo informa para revisarlo a mano.

### Ensayo antes del piloto (acta para el informe)

1. Crea una base temporal **fitgoal-ensayo** (PostgreSQL 18, Virginia, sin acceso público).
2. En *fitgoal-respaldo → Environment*, agrega `TARGET_DATABASE_URL` con la dirección interna de fitgoal-ensayo. En *Settings → Command*, escribe `restaurar.sh` y pulsa *Trigger Run*. Anota lo que muestra el registro: la copia usada, cuándo se tomó, cuánto tardó y los conteos.
3. En *fitgoal-api → Shell*, reaplica las eliminaciones usando la base del piloto como referencia (la referencia va primero, para que tome la dirección actual):

   ```bash
   REFERENCE_DATABASE_URL="$DATABASE_URL" DATABASE_URL="<dirección interna de fitgoal-ensayo>" npm run reaplicar-eliminaciones
   ```

4. Compara los conteos del paso 2 con los del piloto. Diferencias esperables: lo registrado después de la copia y lo reaplicado en el paso 3.
5. Deja el job como estaba: borra `TARGET_DATABASE_URL` y deja vacío el comando, para que vuelva a `respaldo.sh`. Elimina fitgoal-ensayo.
6. Registra en el acta la fecha, los responsables, la copia usada, el RPO (antigüedad de la copia), el RTO (tiempo total del ensayo, con meta de 4 horas) y el resultado.

### Ante una pérdida real

Sigue los mismos pasos 1 a 3, pero con una base nueva definitiva en lugar de fitgoal-ensayo. Luego, en *fitgoal-api → Environment*, cambia `DATABASE_URL` por la dirección interna de la base nueva y vuelve a desplegar. La mantención horaria vuelve a aplicar sola los plazos de conservación. Si se usó la recuperación a un punto en el tiempo de Render, igual hay que reaplicar las eliminaciones desde la base dañada.

## Probar la imagen en un equipo con Docker

```powershell
docker build -t fitgoal .
docker run --rm -p 3000:3000 -e PORT=3000 -e DATABASE_URL=postgres://... -e JWT_SECRET=... -e PSEUDONYM_SECRET=... -e DATA_ENCRYPTION_KEY=... fitgoal
```

Este equipo no tiene Docker. La imagen se compila por primera vez en Render, o en la integración continua para la del respaldo.
