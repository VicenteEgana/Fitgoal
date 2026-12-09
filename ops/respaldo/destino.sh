# Destino de los respaldos (se incluye desde respaldo.sh y restaurar.sh). Define REMOTE para rclone:
#  - BACKUP_REMOTE: una ruta o un remoto de rclone ya configurado (el ensayo de la integración continua usa una carpeta);
#  - si no, un almacenamiento compatible con S3 fuera de Render (Cloudflare R2, Backblaze B2, AWS S3...) con BACKUP_S3_*.
# Las credenciales viajan como variables de entorno: no se escriben en ningún archivo.

log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*"; }

export GNUPGHOME="${GNUPGHOME:-$(mktemp -d)}"
chmod 700 "$GNUPGHOME"

if [[ -n ${BACKUP_REMOTE:-} ]]; then
  REMOTE=$BACKUP_REMOTE
else
  : "${BACKUP_S3_ENDPOINT:?Falta BACKUP_S3_ENDPOINT}" "${BACKUP_S3_BUCKET:?Falta BACKUP_S3_BUCKET}"
  : "${BACKUP_S3_ACCESS_KEY_ID:?Falta BACKUP_S3_ACCESS_KEY_ID}" "${BACKUP_S3_SECRET_ACCESS_KEY:?Falta BACKUP_S3_SECRET_ACCESS_KEY}"
  export RCLONE_CONFIG_DESTINO_TYPE=s3
  export RCLONE_CONFIG_DESTINO_PROVIDER=Other
  export RCLONE_CONFIG_DESTINO_ENDPOINT=$BACKUP_S3_ENDPOINT
  export RCLONE_CONFIG_DESTINO_REGION=${BACKUP_S3_REGION:-auto}
  export RCLONE_CONFIG_DESTINO_ACCESS_KEY_ID=$BACKUP_S3_ACCESS_KEY_ID
  export RCLONE_CONFIG_DESTINO_SECRET_ACCESS_KEY=$BACKUP_S3_SECRET_ACCESS_KEY
  # El depósito lo crea el equipo con su regla de acceso: la clave del respaldo solo necesita leer, escribir y borrar objetos.
  export RCLONE_CONFIG_DESTINO_NO_CHECK_BUCKET=true
  REMOTE="destino:$BACKUP_S3_BUCKET"
fi

# Copias de un directorio del destino, de la más antigua a la más reciente (el nombre lleva la fecha y hora UTC).
list_backups() {
  { rclone lsf --files-only "$REMOTE/$1" 2>/dev/null || true; } | { grep -E '^fitgoal-[0-9]{8}T[0-9]{6}Z\.dump\.gpg$' || true; } | sort
}
