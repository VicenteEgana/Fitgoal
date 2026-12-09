# Imagen del job de respaldo y de la restauración de FitGoal (render.yaml, docs/despliegue.md).
# PostgreSQL 18 trae pg_dump, pg_restore y psql de la misma versión que la base del piloto.
FROM postgres:18-bookworm
RUN apt-get update \
 && apt-get install -y --no-install-recommends rclone gnupg ca-certificates \
 && rm -rf /var/lib/apt/lists/*
COPY destino.sh respaldo.sh restaurar.sh /usr/local/bin/
RUN chmod 755 /usr/local/bin/respaldo.sh /usr/local/bin/restaurar.sh
USER postgres
WORKDIR /tmp
# Sin el entrypoint de la imagen: este contenedor no levanta un servidor, solo ejecuta el respaldo o la restauración.
ENTRYPOINT []
CMD ["respaldo.sh"]
