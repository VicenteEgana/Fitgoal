# syntax=docker/dockerfile:1
# FitGoal · imagen del piloto (Render, render.yaml). Un solo servicio: la API y, en /app/, la app web compilada.
# La app Android se compila aparte y apunta a la dirección pública del servicio (docs/despliegue.md).
#
#   docker build -t fitgoal .
#   docker run -p 3000:3000 -e PORT=3000 -e DATABASE_URL=... -e JWT_SECRET=... -e PSEUDONYM_SECRET=... -e DATA_ENCRYPTION_KEY=... fitgoal

# 1. App web (Flutter), la misma versión que la integración continua.
FROM ghcr.io/cirruslabs/flutter:3.47.6 AS web
WORKDIR /src/mobile
COPY mobile/pubspec.yaml mobile/pubspec.lock ./
RUN flutter pub get
COPY mobile/ ./
# API_BASE_URL vacía: la app llama al mismo origen que la sirve, así la imagen no depende de la dirección del servicio.
# Sin DEMO_MODE: no se ofrece crear cuentas de demostración.
RUN flutter build web --release --base-href=/app/ --no-web-resources-cdn --dart-define=API_BASE_URL=

# 2. Dependencias de producción de la API (Argon2 trae su binario para Linux).
FROM node:24-bookworm-slim AS deps
WORKDIR /srv/backend
COPY backend/package.json backend/package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund

# 3. Imagen final: solo lo que se ejecuta, con un usuario sin privilegios.
FROM node:24-bookworm-slim
ENV NODE_ENV=production
WORKDIR /srv/backend
COPY --from=deps /srv/backend/node_modules ./node_modules
COPY backend/package.json ./
COPY backend/src ./src
COPY backend/migrations ./migrations
# src/app.js sirve ../../mobile/build/web en /app/.
COPY --from=web /src/mobile/build/web /srv/mobile/build/web
USER node
# Render entrega el puerto en PORT (10000 por defecto); la API escucha en 0.0.0.0 en producción.
EXPOSE 10000
CMD ["node", "src/server.js"]
