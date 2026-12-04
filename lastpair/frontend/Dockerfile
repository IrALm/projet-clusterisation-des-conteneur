# Image front : construction Vite, puis fichiers statiques servis par nginx non root.
#
# Construction (depuis lastpair/frontend) :
#   docker build --build-arg VERSION=0.2.0 --build-arg GIT_SHA=$(git rev-parse HEAD) -t ... .

# Images de base figées par tag ET digest, écrites dans les FROM (Dependabot).

# --- Étape 1 : construction -------------------------------------------------
FROM node:24.15.0-alpine@sha256:d1b3b4da11eefd5941e7f0b9cf17783fc99d9c6fc34884a665f40a06dbdfc94f AS build
WORKDIR /app
COPY package.json package-lock.json ./
# --ignore-scripts : un paquet compromis ne peut rien exécuter à l'installation.
RUN npm ci --ignore-scripts
COPY index.html vite.config.js ./
COPY public ./public
COPY src ./src
RUN npm run build

# --- Étape 2 : image finale : nginx et les fichiers construits, rien d'autre ---
# nginx 1.30 : branche stable. (1.29.3 embarquait OpenSSL 3.5.4, faille CRITICAL
# CVE-2026-31789 : bloquée par le scan de la CI.)
FROM nginxinc/nginx-unprivileged:1.30.6-alpine@sha256:f5116ed4606f3eb015dd4a8e28cb9b351476dc0ad4bc6e9f93b19cec130cdf03

# Une image de base vieillit dès sa publication : des failles sont découvertes
# ensuite dans ses paquets. On applique les correctifs publiés depuis par Alpine,
# et on retire curl, inutile ici (le healthcheck utilise wget).
USER root
RUN apk upgrade --no-cache && apk del --no-cache curl
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --chmod=755 nginx-run.sh /usr/local/bin/nginx-run.sh
COPY --from=build /app/dist /usr/share/nginx/html

ARG VERSION=dev
ARG GIT_SHA=unknown
LABEL org.opencontainers.image.title="lastpair-front" \
      org.opencontainers.image.description="LastPair : interface web" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.source="https://github.com/IrALm/projet-clusterisation-des-conteneur"

# nginx-unprivileged tourne déjà sous l'utilisateur nginx (uid 101) ; on le rend explicite.
USER 101
EXPOSE 8080
# Arrêt retardé pour vider la réplique avant de couper (voir nginx-run.sh).
STOPSIGNAL SIGTERM
CMD ["/usr/local/bin/nginx-run.sh"]
