# Image backend : une seule image pour l'api, le worker et les migrations.
# Version simple de l'étape 4. L'étape 6 la rend multi-étapes, avec un .dockerignore.
FROM node:24.15.0-alpine

ENV NODE_ENV=production
WORKDIR /app

# Dépendances de production seulement, dans une couche à part (cache).
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

# On ne copie que le code utile : ni node_modules du PC, ni tests, ni .env.
COPY src ./src
COPY migrations ./migrations

# Utilisateur non root fourni par l'image node.
USER node
EXPOSE 3000
CMD ["node", "src/api.js"]
