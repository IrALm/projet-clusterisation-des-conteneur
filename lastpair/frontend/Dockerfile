# Image front : construction Vite, puis fichiers statiques servis par nginx non root.
#
# Construction (depuis lastpair/frontend) :
#   docker build --build-arg VERSION=0.2.0 --build-arg GIT_SHA=$(git rev-parse HEAD) -t ... .

# Images de base figées par tag ET digest.
ARG NODE_IMAGE=node:24.15.0-alpine@sha256:d1b3b4da11eefd5941e7f0b9cf17783fc99d9c6fc34884a665f40a06dbdfc94f
ARG NGINX_IMAGE=nginxinc/nginx-unprivileged:1.29.3-alpine@sha256:5aea7cc516b419e3526f47dd1531be31a56a046cfe44754d94f9383e13e2ee99

# --- Étape 1 : construction -------------------------------------------------
FROM ${NODE_IMAGE} AS build
WORKDIR /app
COPY package.json package-lock.json ./
# --ignore-scripts : un paquet compromis ne peut rien exécuter à l'installation.
RUN npm ci --ignore-scripts
COPY index.html vite.config.js ./
COPY public ./public
COPY src ./src
RUN npm run build

# --- Étape 2 : image finale : nginx et les fichiers construits, rien d'autre ---
FROM ${NGINX_IMAGE}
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
