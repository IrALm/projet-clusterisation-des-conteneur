# Image front : construction Vite, puis fichiers statiques servis par nginx non root.
# Version simple de l'étape 4. L'étape 6 ajoute le .dockerignore et les vérifications.
FROM node:24.15.0-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY index.html vite.config.js ./
COPY public ./public
COPY src ./src
RUN npm run build

# nginx-unprivileged : tourne sans root, écoute le port 8080 (celui de nginx.conf).
FROM nginxinc/nginx-unprivileged:1.29.3-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
