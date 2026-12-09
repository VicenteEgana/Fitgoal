#!/usr/bin/env bash
# Respaldo diario de FitGoal (cron «fitgoal-respaldo» de render.yaml; SLA-3 y Tabla 54 del informe):
#   1. pg_dump de la base del piloto;   2. verifica que la copia se lee y trae el modelo completo;
#   3. la cifra con AES-256 (OpenPGP simétrico, con control de integridad) y comprueba que se descifra igual;
#   4. la sube fuera de Render, a diarios/ y, los domingos, también a semanales/;
#   5. conserva las 7 diarias y las 4 semanales más recientes (por cantidad: un día sin respaldo no borra copias buenas).
# Si un paso falla, el job termina con error y Render avisa: se reintenta el mismo día (incidente P2 si vuelve a fallar).
set -euo pipefail

: "${DATABASE_URL:?Falta DATABASE_URL}"
: "${BACKUP_PASSPHRASE:?Falta BACKUP_PASSPHRASE}"
source "$(dirname "$0")/destino.sh"

KEEP_DAILY=${KEEP_DAILY:-7}
KEEP_WEEKLY=${KEEP_WEEKLY:-4}
MIN_TABLES=${MIN_TABLES:-20}
stamp=$(date -u +%Y%m%dT%H%M%SZ)
name="fitgoal-$stamp.dump.gpg"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

log "Copia de la base (pg_dump $(pg_dump --version | awk '{print $NF}'))"
pg_dump --format=custom --no-owner --no-privileges --dbname="$DATABASE_URL" --file="$work/fitgoal.dump"

tables=$(pg_restore --list "$work/fitgoal.dump" | grep -c ' TABLE public ' || true)
if (( tables < MIN_TABLES )); then
  log "ERROR: la copia trae $tables tablas y el modelo tiene al menos $MIN_TABLES."
  exit 1
fi

log "Cifrado AES-256"
gpg --batch --yes --quiet --pinentry-mode loopback --passphrase-fd 3 --symmetric --cipher-algo AES256 \
  --s2k-mode 3 --s2k-digest-algo SHA512 --s2k-count 65011712 --compress-algo none \
  --output "$work/$name" "$work/fitgoal.dump" 3<<<"$BACKUP_PASSPHRASE"
if ! gpg --batch --quiet --pinentry-mode loopback --passphrase-fd 3 --decrypt "$work/$name" 3<<<"$BACKUP_PASSPHRASE" | cmp -s - "$work/fitgoal.dump"; then
  log 'ERROR: la copia cifrada no se descifra igual al original.'
  exit 1
fi

log 'Copia fuera de Render'
rclone copyto --retries 3 "$work/$name" "$REMOTE/diarios/$name"
if [[ $(date -u +%u) == 7 || ${FORCE_WEEKLY:-0} == 1 ]]; then
  rclone copyto --retries 3 "$work/$name" "$REMOTE/semanales/$name"
fi

prune() {
  local dir=$1 keep=$2 files count
  files=$(list_backups "$dir")
  [[ -z $files ]] && return 0
  count=$(wc -l <<<"$files")
  (( count <= keep )) && return 0
  while read -r old; do
    rclone deletefile "$REMOTE/$dir/$old"
    log "Rotación: se borra $dir/$old"
  done < <(head -n $((count - keep)) <<<"$files")
}
prune diarios "$KEEP_DAILY"
prune semanales "$KEEP_WEEKLY"

log "Respaldo listo: diarios/$name ($(wc -c <"$work/$name") bytes cifrados, $tables tablas)"
