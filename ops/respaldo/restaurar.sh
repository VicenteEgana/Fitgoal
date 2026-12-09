#!/usr/bin/env bash
# Restaura un respaldo de FitGoal en una base NUEVA y vacía (nunca encima de la del piloto) y muestra los conteos del acta.
#   restaurar.sh                       → la copia diaria más reciente
#   restaurar.sh fitgoal-<fecha>.dump.gpg   restaurar.sh semanales/fitgoal-<fecha>.dump.gpg
# Variables: TARGET_DATABASE_URL (base vacía), BACKUP_PASSPHRASE y el destino de destino.sh.
# Después hay que reaplicar las eliminaciones posteriores a la copia: npm run reaplicar-eliminaciones (docs/despliegue.md).
set -euo pipefail

: "${TARGET_DATABASE_URL:?Falta TARGET_DATABASE_URL: la base nueva donde se restaura}"
: "${BACKUP_PASSPHRASE:?Falta BACKUP_PASSPHRASE}"
source "$(dirname "$0")/destino.sh"

wanted=${1:-ultimo}
if [[ $wanted == ultimo ]]; then
  wanted=$(list_backups diarios | tail -n 1)
  [[ -n $wanted ]] || { log 'ERROR: no hay copias en diarios/.'; exit 1; }
fi
[[ $wanted == */* ]] || wanted="diarios/$wanted"
name=$(basename "$wanted")

existing=$(psql "$TARGET_DATABASE_URL" -Atc "SELECT count(*) FROM information_schema.tables WHERE table_schema = 'public'")
if (( existing > 0 )); then
  log "ERROR: la base destino ya tiene $existing tablas. Restaura siempre en una base nueva y vacía."
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
started=$(date +%s)

log "Descarga de $wanted"
rclone copyto --retries 3 "$REMOTE/$wanted" "$work/$name"
gpg --batch --quiet --pinentry-mode loopback --passphrase-fd 3 --decrypt --output "$work/fitgoal.dump" "$work/$name" 3<<<"$BACKUP_PASSPHRASE"

log 'Restauración (una sola transacción: queda completa o no queda)'
pg_restore --no-owner --no-privileges --exit-on-error --single-transaction --dbname="$TARGET_DATABASE_URL" "$work/fitgoal.dump"

# Antigüedad de la copia (RPO) y duración de la restauración (parte del RTO), para el acta.
taken=$(sed -E 's/^fitgoal-([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})Z.*/\1-\2-\3T\4:\5:\6Z/' <<<"$name")
log "Copia tomada el $taken; restaurada en $(( $(date +%s) - started )) s. Conteos:"
psql "$TARGET_DATABASE_URL" -At -F ': ' -c "
  SELECT 'cuentas', count(*) FROM users UNION ALL
  SELECT 'perfiles', count(*) FROM profile_versions UNION ALL
  SELECT 'rutinas de participantes', count(*) FROM user_plans UNION ALL
  SELECT 'consentimientos', count(*) FROM consents UNION ALL
  SELECT 'rutinas del catálogo', count(*) FROM routine_templates UNION ALL
  SELECT 'auditoría', count(*) FROM audit_log"
log 'Siguiente paso obligatorio: reaplicar las eliminaciones posteriores a la copia (npm run reaplicar-eliminaciones).'
