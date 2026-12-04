# Image backend : une seule image pour l'api, le worker et les migrations
# (seule la commande change). Multi-étapes, non root, sans gestionnaire de paquets.
#
# Construction (depuis lastpair/backend) :
#   docker build --build-arg VERSION=0.2.0 --build-arg GIT_SHA=$(git rev-parse HEAD) -t ... .

# Images de base figées par tag ET digest : la construction est reproductible,
# et personne ne peut changer l'image de base sous le même tag. Elles sont écrites
# directement dans les FROM pour que Dependabot sache les mettre à jour.

# --- Étape 1 : dépendances de production ---------------------------------
FROM node:24.15.0-alpine@sha256:d1b3b4da11eefd5941e7f0b9cf17783fc99d9c6fc34884a665f40a06dbdfc94f AS deps
WORKDIR /app
COPY package.json package-lock.json ./
# --ignore-scripts : un paquet compromis ne peut rien exécuter à l'installation.
RUN npm ci --omit=dev --ignore-scripts && npm cache clean --force

# --- Étape 2 : image finale -----------------------------------------------
# On part d'une Alpine nue (même version que l'image node) et on n'y copie que
# le binaire node. npm, npx, yarn, corepack, les en-têtes C et la documentation
# ne servent pas à l'exécution : ils ne sont jamais dans l'image finale.
# (Les supprimer avec « rm » dans une couche ajoutée ne réduirait pas la taille :
# ils resteraient dans la couche du dessous.)
# Même version d'Alpine que celle de l'image node (cat /etc/alpine-release).
FROM alpine:3.23.4@sha256:5b10f432ef3da1b8d4c7eb6c487f2f5a8f096bc91145e68878dd4a5019afde11

# apk upgrade : correctifs de sécurité publiés par Alpine depuis l'image de base.
RUN apk upgrade --no-cache \
 && apk add --no-cache libstdc++ \
 && addgroup -g 1000 node \
 && adduser -u 1000 -G node -s /bin/sh -D node
COPY --from=deps /usr/local/bin/node /usr/local/bin/node

ENV NODE_ENV=production
WORKDIR /app

# Fichiers en lecture seule pour l'utilisateur qui exécute l'appli (root possède,
# node lit) : l'appli ne peut pas modifier son propre code.
COPY --from=deps /app/node_modules ./node_modules
COPY package.json ./
COPY src ./src
COPY migrations ./migrations

ARG VERSION=dev
ARG GIT_SHA=unknown
LABEL org.opencontainers.image.title="lastpair-backend" \
      org.opencontainers.image.description="LastPair : api, worker et migrations" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.source="https://github.com/IrALm/projet-clusterisation-des-conteneur"

USER node
EXPOSE 3000
CMD ["node", "src/api.js"]
