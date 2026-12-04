# Étape 4 · La production, à la main (S1)

Objectif : `app.localhost` sert LastPair depuis le cluster, avec une base et un Redis propres à la production. Une ruée passe et l'audit reste cohérent.

Le déploiement se fait ici **à la main**, commande par commande, pour comprendre chaque pièce. Ces commandes deviendront des scripts à l'étape 8.

Prérequis : les étapes [2](etape-02-cluster.md) et [3](etape-03-traefik.md), c'est-à-dire un cluster démarré avec `./scripts/cluster-up.sh`.

## 1. Architecture d'un environnement

```mermaid
flowchart LR
  T["Traefik<br/>(3 nœuds)"] -->|"réseau proxy<br/>app.localhost"| F["front ×2<br/>nginx :8080"]
  F -->|"réseau prod_web<br/>/api"| A["api ×2<br/>:3000"]
  A -->|"réseau prod_data"| DB[("db<br/>PostgreSQL")]
  A -->|"réseau prod_data"| R[("redis")]
  W["worker ×1"] -->|"réseau prod_data"| DB & R
  M["job migrate<br/>(une fois)"] -.->|"réseau prod_data"| DB
```

| Réseau | Qui y est | Particularité |
|---|---|---|
| `proxy` | Traefik et **les fronts seulement** | Partagé par tous les environnements |
| `prod_web` | front, api | `internal` : aucune sortie vers Internet |
| `prod_data` | api, worker, db, redis, job migrate | `internal` : aucune sortie vers Internet |

> **Pourquoi l'api n'est jamais sur `proxy`.** Le nginx du front envoie `/api` à un service nommé `api`, résolu par le DNS de Docker sur **tous** les réseaux du conteneur. Si les api de la production et d'une preview étaient toutes deux sur `proxy`, le nom `api` pourrait désigner l'une ou l'autre : une preview pourrait parler à l'api de production. Le front ne trouve donc `api` que sur le réseau `<ENV>_web` de son propre environnement.

## 2. Ce qui est créé

| Fichier | Rôle |
|---|---|
| [lastpair/backend/Dockerfile](../lastpair/backend/Dockerfile) | Image backend (api, worker, migrations), non root. Version simple, reprise à l'étape 6 |
| [lastpair/frontend/Dockerfile](../lastpair/frontend/Dockerfile) | Construction Vite, puis nginx non root sur le port 8080 |
| [infra/stacks/data.yml](../infra/stacks/data.yml) | PostgreSQL, Redis et le réseau `<ENV>_data` |
| [infra/stacks/migrate.yml](../infra/stacks/migrate.yml) | Job unique : migrations puis données de départ |
| [infra/stacks/app.yml](../infra/stacks/app.yml) | api, worker, front, le réseau `<ENV>_web` et les labels Traefik |

Les **trois fichiers de stack sont communs à tous les environnements**. Seules les variables changent :

| Variable | Production | Rôle |
|---|---|---|
| `ENV` | `prod` | Préfixe des stacks, réseaux, volumes, secrets, routeurs Traefik |
| `APP_ENV` | `production` | Nom affiché par l'appli |
| `VERSION` | `0.1.0` | Version affichée |
| `DOMAIN` | `app.localhost` | Nom servi par Traefik |
| `BACKEND_IMAGE`, `FRONT_IMAGE` | `registry:5000/lastpair/...@sha256:...` | Images, **toujours par digest** |
| `POSTGRES_IMAGE`, `REDIS_IMAGE` | `registry:5000/mirror/...@sha256:...` | Images de données, copiées dans le registre local |
| `API_REPLICAS`, `FRONT_REPLICAS`, `WORKER_REPLICAS` | 2, 2, 1 (défauts) | Nombre de répliques |
| `DB_PLACEMENT` | `node.labels.lastpair.db == true` (défaut) | Nœud de la base |
| `LOAD_TEST` | `false` (défaut) | `true` seulement le temps d'une ruée |

## 3. Les décisions de cette étape

| Décision | Pourquoi |
|---|---|
| **Trois stacks par environnement : `data`, `migrate`, `app`** | C'est ce qui garantit l'ordre exigé par S3 : migrations **une seule fois, avant** les nouvelles répliques. Mettre à jour l'appli ne touche jamais à la base. |
| **Migrations en `replicated-job`, sans relance automatique** | Le job tourne une fois. S'il échoue, il reste en échec, et on ne déploie pas l'appli. `migrate.js` pose en plus un verrou en base. |
| **`seed.js` dans le même job** | Il ne fait rien si la base contient déjà des drops : on peut le rejouer sans risque. |
| **Une image backend pour trois usages** | api, worker et migrations : seule la commande change. Une seule image à construire, scanner et signer. |
| **Secrets Docker par environnement** (`prod_db_password`...) | Rien dans Git, ni dans les variables visibles avec `docker service inspect`. L'appli lit les fichiers grâce aux variables `*_FILE`. |
| **Redis configuré par un secret** (`prod_redis_conf`, qui contient `requirepass`) | Avec `--requirepass` en argument, le mot de passe serait visible dans la liste des processus. |
| **Base et Redis placés sur manager1** | Leurs volumes sont propres à un nœud. La base doit toujours revenir là où sont ses données. |
| **Réseaux `internal`** | Ni l'api ni la base ne peuvent sortir vers Internet : un code malveillant ne peut pas exfiltrer de données directement. |
| **api ×2, front ×2, sur des nœuds différents** (`spread`) | S4 exige au moins 2 répliques. La perte d'un nœud ne coupe pas le service. |
| **Healthchecks** : api `/health/ready`, front `/healthz`, db `pg_isready`, redis `PING` | Le Swarm ne compte une réplique comme prête que si elle répond. |
| **Mise à jour `start-first`, `failure_action: rollback`** | La nouvelle réplique démarre avant l'arrêt de l'ancienne. Si elle n'est pas saine dans les 20 s, retour automatique. À prouver à l'étape 10. |
| **Arrêt propre** (`stop_grace_period`) | L'api se déclare « pas prête », attend 2 s que Traefik l'oublie, puis termine ses requêtes. |
| **Limites CPU et mémoire sur chaque service** | Une preview ne pourra pas affamer la production (S1). |
| **`LOAD_TEST=false` par défaut** | La route qui crée des acheteurs de test est un défaut de sécurité (S5). On ne l'active que le temps d'une ruée, explicitement. |

## 4. Déployer la production, pas à pas

Toutes les commandes se lancent **dans Git Bash, depuis la racine du dépôt**.

> Depuis l'[étape 5](etape-05-preview.md), les réglages de la production sont aussi dans [infra/env/prod.env](../infra/env/prod.env), utilisable avec `docker exec --env-file`. Les commandes ci-dessous restent valables.

### 4.1 Variables de la session

```bash
ENV=prod
APP_ENV=production
VERSION=0.1.0
DOMAIN=app.localhost
```

### 4.2 Construire et pousser les images

```bash
docker build -t localhost:5000/lastpair/backend:$VERSION lastpair/backend
docker push localhost:5000/lastpair/backend:$VERSION

docker build -t localhost:5000/lastpair/front:$VERSION lastpair/frontend
docker push localhost:5000/lastpair/front:$VERSION

# Références par digest, telles que le registre les a enregistrées
BACKEND_IMAGE=registry:5000/lastpair/backend@$(./scripts/registry-digest.sh lastpair/backend $VERSION)
FRONT_IMAGE=registry:5000/lastpair/front@$(./scripts/registry-digest.sh lastpair/front $VERSION)
echo "$BACKEND_IMAGE"; echo "$FRONT_IMAGE"

# Vérifier que les images tournent sans root
docker run --rm localhost:5000/lastpair/backend:$VERSION id                    # uid=1000(node)
docker run --rm --entrypoint id localhost:5000/lastpair/front:$VERSION         # uid=101(nginx)
```

### 4.3 Créer les secrets de l'environnement

Les valeurs sont aléatoires (32 caractères) et gardées dans `.secrets/<ENV>/`, ignoré par Git. Rejouable : un secret existant n'est pas recréé.

```bash
gen() { local v; v=$(LC_ALL=C tr -dc 'A-Za-z0-9' < <(head -c 1024 /dev/urandom)); printf '%s' "${v:0:32}"; }

mkdir -p .secrets/$ENV
for s in db_password redis_password admin_token; do
  [ -s .secrets/$ENV/$s ] || gen > .secrets/$ENV/$s
done
printf 'requirepass %s\nappendonly yes\ndir /data\n' "$(cat .secrets/$ENV/redis_password)" > .secrets/$ENV/redis_conf

for s in db_password redis_password admin_token redis_conf; do
  docker exec lp-manager1 docker secret inspect ${ENV}_$s >/dev/null 2>&1 \
    && echo "${ENV}_$s déjà présent" \
    || docker exec -i lp-manager1 docker secret create ${ENV}_$s - < .secrets/$ENV/$s
done

docker exec lp-manager1 docker secret ls
```

### 4.4 Déployer les données

```bash
POSTGRES_IMAGE=$(./scripts/registry-mirror.sh postgres:17.7-alpine)
REDIS_IMAGE=$(./scripts/registry-mirror.sh redis:7.4.7-alpine)

docker exec -i -e ENV=$ENV -e POSTGRES_IMAGE="$POSTGRES_IMAGE" -e REDIS_IMAGE="$REDIS_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-data < infra/stacks/data.yml

# Attendre « (healthy) » pour les deux
docker exec lp-manager1 docker ps --filter name=$ENV-data --format '{{.Names}} {{.Status}}'
```

### 4.5 Jouer les migrations, une seule fois

```bash
docker exec -i -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e BACKEND_IMAGE="$BACKEND_IMAGE" lp-manager1 \
  docker stack deploy --detach=true -c - $ENV-migrate < infra/stacks/migrate.yml

# Attendre la fin du job
until st=$(docker exec lp-manager1 docker service ps $ENV-migrate_migrate --format '{{.CurrentState}}' | head -1); \
      echo "$st" | grep -qE "^(Complete|Failed|Rejected)"; do sleep 2; done; echo "job : $st"

# Lire ce qu'il a fait
docker exec lp-manager1 docker service logs --raw $ENV-migrate_migrate

# Supprimer le job terminé (sinon un nouveau déploiement ne le relancerait pas)
docker exec lp-manager1 docker stack rm $ENV-migrate
```

> ⛔ **Si le job affiche `Failed`, on s'arrête là** : on lit les journaux, on corrige, et on ne déploie pas l'appli.

Première fois : `migration applied` ×4, puis `seed done` avec `existing: 0`. Relancé : seulement `database up to date`, puis `existing: 4`, donc rien n'est fait.

### 4.6 Déployer l'application

```bash
docker exec -i -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e DOMAIN=$DOMAIN \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-app < infra/stacks/app.yml

docker exec lp-manager1 docker stack ps $ENV-app --filter desired-state=running
```

Le premier déploiement prend environ 1 minute : chaque réplique doit être déclarée saine avant que la suivante démarre.

## 5. Vérifier

```bash
# Toutes les tâches tournent, api et front sur 2 nœuds différents
docker exec lp-manager1 docker stack ps prod-app --filter desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}'

# L'appli répond
curl -s http://app.localhost/api/version        # {"env":"production","version":"0.1.0",...}
curl -s http://app.localhost/api/drops          # les 3 drops de démo
```

Dans un navigateur : <http://app.localhost>.

### Isolation réseau

```bash
export MSYS_NO_PATHCONV=1   # Git Bash : ne pas réécrire les chemins

# Depuis un front : la base et Redis n'existent pas, l'api oui
FRONT=$(docker exec lp-manager1 docker ps -q --filter name=prod-app_front | head -1)
docker exec lp-manager1 docker exec $FRONT sh -c '
  nc -z -w 2 db 5432    && echo "db JOIGNABLE !"    || echo "db : injoignable (attendu)"
  nc -z -w 2 redis 6379 && echo "redis JOIGNABLE !" || echo "redis : injoignable (attendu)"
  wget -q -T 2 -O /dev/null http://api:3000/health/ready && echo "api : joignable (attendu)"'

# Depuis une api : la base oui, Internet non
API_NODE=$(docker exec lp-manager1 docker service ps prod-app_api --filter desired-state=running --format '{{.Node}}' | head -1)
API=$(docker exec lp-$API_NODE docker ps -q --filter name=prod-app_api | head -1)
docker exec lp-$API_NODE docker exec $API node -e "require('net').connect(5432,'db').on('connect',()=>{console.log('db : joignable (attendu)');process.exit()}).on('error',e=>console.log('db',e.code))"
docker exec lp-$API_NODE docker exec $API node -e "fetch('https://registry.npmjs.org',{signal:AbortSignal.timeout(3000)}).then(()=>console.log('Internet JOIGNABLE !'),()=>console.log('Internet : injoignable (attendu)'))"
```

> ⚠️ **Ne pas tester avec `nslookup`** : celui de busybox (dans les images alpine) sort sans erreur même quand le nom n'existe pas. On a cru à une fuite pour cette raison. `nc` répond, lui, `bad address 'db'`.

### Aucun secret visible

```bash
# 0 attendu : aucune valeur de secret dans la définition des services
docker exec lp-manager1 docker service inspect prod-app_api prod-data_db prod-data_redis \
  | grep -c -F -e "$(cat .secrets/prod/db_password)" -e "$(cat .secrets/prod/redis_password)" -e "$(cat .secrets/prod/admin_token)"

# .secrets/ est ignoré par Git
git check-ignore -v .secrets/prod/db_password
```

## 6. La ruée

La ruée crée des acheteurs de test : il faut **activer `LOAD_TEST` le temps du test**, puis le désactiver.

```bash
# 1. Activer : redéployer l'appli avec LOAD_TEST=true (mise à jour progressive, sans coupure)
docker exec -i -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e DOMAIN=$DOMAIN \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" -e LOAD_TEST=true lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-app < infra/stacks/app.yml

# 2. La ruée : 1000 acheteurs pour 100 paires, à travers HAProxy, Traefik et le front
cd lastpair
ADMIN_TOKEN="$(cat ../.secrets/prod/admin_token)" node scripts/rush.mjs http://app.localhost 1000 100
cd ..

# 3. Désactiver : même commande qu'en 4.6, sans LOAD_TEST
docker exec -i -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e DOMAIN=$DOMAIN \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-app < infra/stacks/app.yml

# 4. Vérifier que la route de test a disparu : 404 attendu
curl -s -o /dev/null -w "%{http_code}\n" -X POST -H "x-admin-token: $(cat .secrets/prod/admin_token)" \
  -H "content-type: application/json" -d '{"count":1}' http://app.localhost/api/admin/test-buyers
```

### Résultats mesurés

```
drop 4: 100 pairs, 1000 buyers
5430 ms { 'orders 201': 107, 'address 200': 100, 'delivery 200': 100, 'cancel 204': 7,
          'tokens 201': 100, 'pay 202': 100, 'orders 409 sold_out': 893 }
{ stock: 100, remaining: 0, reserved: 0, pending: 0, paid: 100, cancelled: 7, consistent: true }
OK: no overselling
```

**Premier aperçu de l'étape 10.** Pendant le redéploiement qui désactive `LOAD_TEST` (mise à jour progressive de l'api et du worker), une boucle de requêtes sur `/api/drops` a donné **907 requêtes, 0 erreur**.

## 7. Rejouer sans rien casser

| Action rejouée | Résultat constaté |
|---|---|
| Création des secrets | « déjà présent » |
| `docker stack deploy` de `data` ou `app` avec les mêmes variables | Aucune tâche redémarrée (8 tâches avant, 8 après) |
| Job de migration | `database up to date`, `existing: 4` : rien n'est modifié |

## 8. Opérations courantes

```bash
# Journaux
docker exec lp-manager1 docker service logs --tail 20 prod-app_api
docker exec lp-manager1 docker service logs --tail 20 prod-app_worker

# Audit du stock
curl -s -H "x-admin-token: $(cat .secrets/prod/admin_token)" http://app.localhost/api/admin/audit

# Se connecter à la base (sur manager1, le nœud de la base)
DB=$(docker exec lp-manager1 docker ps -q --filter name=prod-data_db)
docker exec -it lp-manager1 docker exec -it $DB psql -U lastpair lastpair

# Mettre l'appli à l'échelle temporairement
docker exec lp-manager1 docker service scale prod-app_api=3

# Tout retirer (les volumes de données restent sur manager1)
docker exec lp-manager1 docker stack rm prod-app
docker exec lp-manager1 docker stack rm prod-data
```

## 9. Dépannage

| Symptôme | Cause probable | Commande utile |
|---|---|---|
| `Gateway Timeout` ou `404` sur `app.localhost` juste après le déploiement | Les répliques du front ne sont pas encore saines | `docker exec lp-manager1 docker service ps prod-app_front` |
| `502 Bad Gateway` sur `/api/...` | Le front ne joint pas l'api (api pas prête, ou absente du réseau `prod_web`) | `docker exec lp-manager1 docker service ps prod-app_api --no-trunc` |
| Une tâche api redémarre en boucle | Base injoignable ou mauvais mot de passe | `docker exec lp-manager1 docker service logs prod-app_api` |
| Job de migration `Failed` | Erreur SQL ou base injoignable | `docker exec lp-manager1 docker service logs --raw prod-migrate_migrate` |
| `secret not found` au déploiement | Secrets de l'environnement non créés | Refaire 4.3 |
| La base reste `Pending` | Aucun nœud étiqueté `lastpair.db=true` | `./scripts/swarm-join.sh` repose l'étiquette |

## 10. Limites de cette étape

- **Les données de production sont perdues** si les nœuds sont détruits (`cluster-down.sh`) : les volumes vivent dans le nœud. Limite assumée (BILAN-CHOIX §6). Une sauvegarde serait l'objet du module M2.
- **La base n'a qu'une réplique, sur manager1** : si manager1 tombe, la production ne peut plus vendre (étape 10).
- **Réseaux overlay non chiffrés.** Le chiffrement IPsec des overlays n'a pas été activé. Tout reste à l'intérieur d'un seul PC.
- **Images encore simples** : pas de `.dockerignore`, image backend de 268 Mo. Étape 6.
- **Les défauts de sécurité de l'appli ne sont pas encore corrigés.** Étape 11.
