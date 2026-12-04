# Étape 6 · Des images propres et des tests (S2)

Objectif : des images backend et front multi-étapes, non root, minimales et reproductibles ; les tests fournis lancés dans les conditions de la CI ; au moins trois tests ajoutés, dont un qui protège un comportement important.

Prérequis : l'[étape 5](etape-05-preview.md).

## 1. Ce qui change

| Fichier | Rôle |
|---|---|
| [lastpair/backend/Dockerfile](../lastpair/backend/Dockerfile) | Multi-étapes. Image finale sur Alpine nue, avec seulement le binaire `node` |
| [lastpair/backend/.dockerignore](../lastpair/backend/.dockerignore) | Exclut `node_modules`, `.env`, `test`... |
| [lastpair/frontend/Dockerfile](../lastpair/frontend/Dockerfile) | Construction Vite, puis nginx non root avec vidange à l'arrêt |
| [lastpair/frontend/.dockerignore](../lastpair/frontend/.dockerignore) | Exclut `node_modules`, `dist`, `.env`, `test`... |
| [lastpair/frontend/nginx-run.sh](../lastpair/frontend/nginx-run.sh) | **Nouveau** : retarde l'arrêt de nginx (voir §5) |
| [lastpair/frontend/nginx.conf](../lastpair/frontend/nginx.conf) | `/healthz` répond 503 pendant la vidange |
| [lastpair/compose.test.yml](../lastpair/compose.test.yml) | **Nouveau** : PostgreSQL et Redis jetables pour les tests d'intégration |
| [lastpair/backend/test/integration/added.test.js](../lastpair/backend/test/integration/added.test.js) | **Nouveau** : les tests ajoutés |
| [infra/stacks/app.yml](../infra/stacks/app.yml) | `SHUTDOWN_DELAY_MS=10000` pour l'api, délais d'arrêt allongés |

## 2. Les images

### Backend

```
Étape « deps »  (node:24.15.0-alpine@sha256:...)
  npm ci --omit=dev --ignore-scripts          → node_modules de production
Image finale    (alpine:3.23.4@sha256:...)
  apk add libstdc++ ; utilisateur node (1000)
  COPY node (le binaire seul), node_modules, src, migrations
  USER node
```

### Front

```
Étape « build »  (node:24.15.0-alpine@sha256:...)
  npm ci --ignore-scripts ; npm run build     → dist/
Image finale     (nginxinc/nginx-unprivileged:1.29.3-alpine@sha256:...)
  nginx.conf, nginx-run.sh, dist/
  USER 101 ; STOPSIGNAL SIGTERM ; CMD nginx-run.sh
```

### Les décisions

| Décision | Pourquoi |
|---|---|
| **Multi-étapes** | Les outils de construction (npm, compilateur Vite, dépendances de dev) ne sont jamais dans l'image finale. |
| **Image finale backend sur Alpine nue** | Supprimer npm avec `rm` dans une couche ajoutée **ne réduit pas la taille** : les fichiers restent dans la couche du dessous (mesuré : 268 → 265 Mo seulement). En partant d'une Alpine nue et en copiant seulement `node`, npm, npx, yarn, corepack et les en-têtes C n'y sont jamais. |
| **Même version d'Alpine que l'image node** (3.23.4) | Le binaire `node` est compilé pour cette version de musl et de libstdc++. Vérifier avec `cat /etc/alpine-release` dans l'image node. |
| **Images de base figées par tag + digest** | Construction reproductible. Personne ne peut changer l'image de base sous le même tag. |
| **`npm ci --ignore-scripts`** | Un paquet compromis ne peut rien exécuter pendant l'installation. Aucune de nos dépendances n'en a besoin (vérifié : la construction et les tests passent). |
| **Code possédé par root, exécuté par `node`** | L'appli ne peut pas modifier son propre code (`touch /app/src/x` : `Permission denied`). |
| **`.dockerignore`** | Ni `.env`, ni `node_modules` du PC, ni tests dans le contexte de construction. |
| **Labels OCI** (`version`, `revision`, `source`) | On sait d'où vient une image en production : `docker inspect` donne le commit. |

### Mesures

| | 0.1.0 (étape 4) | 0.2.x |
|---|---|---|
| Backend | 268 Mo | **228 Mo** (−15 %) |
| Front | 80,6 Mo | 80,6 Mo (déjà en deux étapes) |
| npm / npx / yarn / corepack dans le backend | présents | **absents** |
| Utilisateur | `node` / `nginx` | `node` / `nginx` (101) |

Le binaire `node` pèse à lui seul 120 Mo : c'est le plancher avec Alpine.

## 3. Construire et vérifier les images

Git Bash, racine du dépôt :

```bash
VERSION=0.2.1
SHA=$(git rev-parse HEAD)

docker build --build-arg VERSION=$VERSION --build-arg GIT_SHA=$SHA -t localhost:5000/lastpair/backend:$VERSION lastpair/backend
docker build --build-arg VERSION=$VERSION --build-arg GIT_SHA=$SHA -t localhost:5000/lastpair/front:$VERSION lastpair/frontend

# Taille
docker images --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep lastpair/

# Non root
docker run --rm localhost:5000/lastpair/backend:$VERSION id              # uid=1000(node)
docker run --rm --entrypoint id localhost:5000/lastpair/front:$VERSION   # uid=101(nginx)

# Aucun outil de paquets, ni test, ni .env ; code en lecture seule
docker run --rm localhost:5000/lastpair/backend:$VERSION sh -c '
  for b in npm npx yarn corepack; do command -v $b >/dev/null && echo "$b PRÉSENT"; done
  ls /app; ls /app/test /app/.env 2>&1; touch /app/src/x'

# Les dépendances se chargent
docker run --rm localhost:5000/lastpair/backend:$VERSION node -e "import('pg').then(()=>import('redis')).then(()=>console.log('modules OK'))"

# Labels
docker inspect localhost:5000/lastpair/backend:$VERSION --format '{{json .Config.Labels}}'

# Publier dans le registre local
docker push localhost:5000/lastpair/backend:$VERSION
docker push localhost:5000/lastpair/front:$VERSION
```

## 4. Les tests

### 4.1 Ce qui existe

| Suite | Commande | Besoin | Nombre |
|---|---|---|---|
| Lint backend et front | `npm run lint` | rien | — |
| Unitaires backend | `npm test` (dans `backend/`) | rien | 12 |
| Front | `npm test` (dans `frontend/`) | le dépôt entier (un test lit `backend/src/payment.js`) | 13 |
| Intégration backend | `npm run test:integration` | PostgreSQL et Redis, **base dédiée, sans worker** | 14 fournis + **4 ajoutés** |

### 4.2 Lancer tous les tests en local

Depuis `lastpair/`, dans Git Bash :

```bash
# Lint
(cd backend && npm run lint) && (cd frontend && npm run lint)

# Unitaires et front
(cd backend && npm test)
(cd frontend && npm test)

# Intégration : PostgreSQL et Redis jetables (ports 55432 et 56379, données en mémoire)
docker compose -f compose.test.yml up -d --wait
(cd backend && DB_PORT=55432 REDIS_PORT=56379 DB_PASSWORD=test npm run test:integration); echo "code de sortie : $?"
docker compose -f compose.test.yml down
```

> `compose.test.yml` n'utilise **jamais** la base de développement : autres ports, autre projet Compose (`lastpair-test`), données en `tmpfs` effacées à l'arrêt. Les tests d'intégration ajoutent des données : il leur faut une base à eux.

### 4.3 Les tests ajoutés

Dans [added.test.js](../lastpair/backend/test/integration/added.test.js) :

| Test | Ce qu'il protège | Résultat |
|---|---|---|
| **A stopping replica says it is not ready, while staying alive** | La mise à jour sans erreur (S4). Pendant son arrêt, une réplique répond 503 sur `/health/ready` mais reste en vie, pour qu'on cesse de lui envoyer du trafic avant qu'elle ne ferme. | ✅ |
| **Without LOAD_TEST, test buyers cannot be created, even by an admin** | La production (S5). La route qui fabrique des comptes n'existe pas hors test de charge. | ✅ |
| **An error never sends the stack trace to the client** | La sécurité (S5). Une erreur ne doit pas dévoiler les chemins et le code du serveur. | ⚠ `todo` : défaut connu |
| **Nobody can read the order of somebody else** | **Le comportement important** : une commande contient le nom et l'adresse de l'acheteur. | ⚠ `todo` : défaut connu (IDOR) |

**Pourquoi deux tests `todo`.** Ces deux tests décrivent le bon comportement, et l'appli actuelle ne le respecte pas. Node les exécute et affiche leur échec, mais un test `todo` ne fait pas échouer la suite : la CI reste verte. Toutes les corrections de sécurité sont regroupées à l'étape 11, entre les scans « avant » et « après ». À ce moment-là, on retire `todo` et les deux tests passent au vert. Le test prouve le défaut, puis prouve sa correction.

Ce que montrent les échecs aujourd'hui :

```
⚠ an error never sends the stack trace to the client # défaut connu, corrigé à l'étape 11
  '{"error":"Unexpected end of JSON input","stack":"SyntaxError: ... at parse (C:\\Users\\...\\node_modules\\body-parser\\lib\\types\\json.js:93:21) ...'
⚠ nobody can read the order of somebody else # défaut connu (IDOR), corrigé à l'étape 11
  200 !== 404
```

La trace dévoile le chemin complet du serveur et ses dépendances. Un autre compte obtient 200 sur une commande qui n'est pas la sienne.

### 4.4 Résultats

| Suite | Résultat |
|---|---|
| Lint backend et front | ✅ |
| Unitaires backend | 12 / 12 ✅ |
| Front | 13 / 13 ✅ |
| Intégration | 18 tests : **16 ✅, 0 échec, 2 `todo`**, code de sortie **0** |

## 5. Mise à jour sans erreur : deux corrections trouvées en mesurant

Pendant la mise à jour de la production en 0.2.0, une boucle de requêtes sur `app.localhost/api/drops` a relevé **2 erreurs 502**. Les journaux d'accès de Traefik montrent d'où elles viennent :

```bash
for n in 1 2 3; do
  docker exec lp-manager$n sh -c 'docker logs $(docker ps -q --filter name=traefik_traefik) 2>&1' \
    | grep '"DownstreamStatus":50' | grep -o '"OriginStatus":[0-9]*\|"ServiceName":"[^"]*"\|"time":"[^"]*"'
done
```

### 5.1 Côté api : la vidange était trop courte

`OriginStatus: 502` sur `prod-front` : c'est **nginx** qui n'a pas pu joindre l'api. Le front joint l'api par l'adresse virtuelle du service Swarm. À l'arrêt, l'api se déclarait « pas prête » puis fermait **2 s** plus tard (`SHUTDOWN_DELAY_MS`), mais le Swarm met parfois plus longtemps à retirer la réplique de cette adresse sur tous les nœuds.

**Correction** : `SHUTDOWN_DELAY_MS=10000` dans la stack, et `stop_grace_period: 20s`.

### 5.2 Côté front : nginx coupait tout de suite

Une mise à jour forcée du front seul donnait **3 erreurs 502**. Au signal d'arrêt, nginx cesse aussitôt d'accepter les connexions, alors que Traefik lui en envoie encore pendant 2 à 5 s.

**Correction** : [nginx-run.sh](../lastpair/frontend/nginx-run.sh). À la réception de `SIGTERM` :

1. `/healthz` répond 503, et Traefik retire la réplique (contrôle toutes les 2 s) ;
2. nginx continue de servir pendant 8 s ;
3. nginx s'arrête proprement (`SIGQUIT`).

Vérification sur un conteneur seul :

```bash
docker run -d --name drain-test -p 127.0.0.1:18080:8080 localhost:5000/lastpair/front:0.2.1
docker stop -t 15 drain-test & sleep 1
curl -s -w " (%{http_code})\n" http://127.0.0.1:18080/healthz           # draining (503)
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:18080/        # 200 : sert encore
wait; docker inspect drain-test --format '{{.State.ExitCode}}'          # 0, après ~9 s
docker rm drain-test
```

### 5.3 Mesures

Boucle de requêtes pendant chaque mise à jour (script de mesure : voir l'[étape 3, §7](etape-03-traefik.md)) :

| Mise à jour | Requêtes | Erreurs |
|---|---|---|
| 0.1.0 → 0.2.0 (sans les corrections) | 1574 | 2 |
| api forcée, avec vidange de 10 s (×2) | 1039 et 1023 | **0** et **0** |
| front forcé, **sans** vidange nginx | 716 | 3 |
| 0.2.0 → 0.2.1 (les répliques **remplacées** n'avaient pas encore la vidange) | 1168 | 3 |
| front forcé, avec vidange | 900 | **0** |
| api forcée, avec vidange | 889 | **0** |

> **À retenir.** Une correction de l'arrêt ne vaut qu'à partir de la mise à jour **suivante** : ce sont les anciennes répliques qui s'arrêtent, avec leur ancien comportement. La montée vers 0.2.1 a donc encore donné 3 erreurs. Toutes les mises à jour suivantes, entre versions qui ont la vidange : 0 erreur.

La preuve complète, pendant une vraie ruée et avec un rollback, est l'objet de l'étape 10.

## 6. Déployer la nouvelle version

```bash
VERSION=0.2.1
BACKEND_IMAGE=registry:5000/lastpair/backend@$(./scripts/registry-digest.sh lastpair/backend $VERSION)
FRONT_IMAGE=registry:5000/lastpair/front@$(./scripts/registry-digest.sh lastpair/front $VERSION)

# 1. Migrations d'abord (aucune nouvelle ici, le job le confirme)
docker exec -i --env-file infra/env/prod.env -e VERSION=$VERSION -e BACKEND_IMAGE="$BACKEND_IMAGE" lp-manager1 \
  docker stack deploy --detach=true -c - prod-migrate < infra/stacks/migrate.yml
until st=$(docker exec lp-manager1 docker service ps prod-migrate_migrate --format '{{.CurrentState}}' | head -1); \
      echo "$st" | grep -qE "^(Complete|Failed|Rejected)"; do sleep 2; done; echo "job : $st"
docker exec lp-manager1 docker stack rm prod-migrate

# 2. Production
docker exec -i --env-file infra/env/prod.env -e VERSION=$VERSION \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - prod-app < infra/stacks/app.yml

# 3. Preview pr-1
docker exec -i --env-file infra/env/preview.env -e ENV=pr-1 -e APP_ENV=preview-1 -e VERSION=$VERSION -e DOMAIN=pr-1.localhost \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - pr-1-app < infra/stacks/app.yml

curl -s http://app.localhost/api/version      # "version":"0.2.1"
curl -s http://pr-1.localhost/api/version     # "version":"0.2.1"
```

Ruée en 0.2.1 (avec `LOAD_TEST` activé le temps du test, voir l'[étape 4, §6](etape-04-production.md)) : `paid: 100`, `consistent: true`, `OK: no overselling`.

## 7. Limites de cette étape

- **Deux défauts de sécurité connus et prouvés par des tests `todo`**, pas encore corrigés : étape 11.
- **Le commit affiché par `/api/version` vaut `unknown`** : `GIT_SHA` sera fourni par la CI (étape 7). Le label `revision` de l'image, lui, est déjà renseigné.
- **Le front fait toujours 80 Mo** : c'est la taille de nginx et Alpine. Une image `scratch` avec un serveur statique serait plus petite, mais on perdrait le proxy `/api` de nginx.
- **Le binaire node (120 Mo) domine l'image backend.** Une image « distroless » ne ferait pas mieux, et nous priverait du shell utilisé par le job de migration et les healthchecks.
