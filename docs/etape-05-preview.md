# Étape 5 · Une preview, à la main (S1)

Objectif : déployer une preview `pr-1.localhost` **à côté** de la production, avec **les mêmes fichiers de stack**, puis la supprimer sans laisser de trace. Ce qu'on fait ici à la main deviendra les scripts `preview-up` et `preview-down` à l'étape 8.

Prérequis : l'[étape 4](etape-04-production.md), avec la production en place.

## 1. Production et preview côte à côte

```mermaid
flowchart TB
  T["Traefik"] -->|"app.localhost"| PF["prod-app_front ×2"]
  T -->|"pr-1.localhost"| QF["pr-1-app_front ×1"]
  subgraph PROD["Production · réseaux prod_web, prod_data"]
    PF --> PA["api ×2"] --> PDB[("db, redis<br/>manager1")]
    PW["worker"] --> PDB
  end
  subgraph PR1["Preview pr-1 · réseaux pr-1_web, pr-1_data"]
    QF --> QA["api ×1"] --> QDB[("db, redis<br/>manager3")]
    QW["worker"] --> QDB
  end
```

| | Production | Preview `pr-1` |
|---|---|---|
| Stacks | `prod-data`, `prod-migrate`, `prod-app` | `pr-1-data`, `pr-1-migrate`, `pr-1-app` |
| Domaine / nom affiché | `app.localhost` / `production` | `pr-1.localhost` / `preview-1` |
| Réseaux | `prod_web`, `prod_data` | `pr-1_web`, `pr-1_data` |
| Secrets (valeurs différentes) | `prod_db_password`... | `pr-1_db_password`... |
| Volumes | `prod_db-data`, `prod_redis-data` | `pr-1_db-data`, `pr-1_redis-data` |
| Nœud de la base | manager1 (`lastpair.db=true`) | manager3 (`lastpair.preview-db=true`) |
| Répliques api / front / worker | 2 / 2 / 1 | 1 / 1 / 1 |
| Réglages | [infra/env/prod.env](../infra/env/prod.env) + défauts des stacks | [infra/env/preview.env](../infra/env/preview.env) |

Le seul objet partagé est le réseau `proxy`, où ne se trouvent que Traefik et les fronts.

## 2. Ce que la seconde copie a révélé

| Conflit | Modification |
|---|---|
| Limites de ressources écrites en dur dans les stacks | Passées en variables (`API_CPU`, `DB_MEMORY`...), avec les valeurs de production par défaut |
| Une preview n'a besoin que d'une réplique | `API_REPLICAS`, `FRONT_REPLICAS`, `WORKER_REPLICAS` existaient déjà |
| La base d'une preview irait sur manager1, à côté de celle de la production | Nouvelle étiquette `lastpair.preview-db=true` sur **manager3**, posée par `swarm-join.sh`. Les previews passent `DB_PLACEMENT` |
| Une limite plafonne une preview mais ne garantit rien à la production | **Réservations** CPU et mémoire pour l'api et la base de production. 0 pour les previews |
| Une vingtaine de variables à passer à chaque commande | Fichiers de réglages versionnés `infra/env/*.env`, passés avec `docker exec --env-file`. Aucun secret dedans |

Ce qui n'a **pas** posé de conflit, grâce aux choix de l'étape 4 : routeurs Traefik (nommés `${ENV}-front`), réseaux, volumes et secrets (préfixés par `${ENV}`), et le nom `api` (le front le résout sur son seul réseau `<ENV>_web`).

### Les nœuds et leur rôle

| Nœud | Porte | Conséquence |
|---|---|---|
| manager1 | base et Redis de **production** | On ne le remplace jamais pour une démo |
| manager2 | aucune base | **C'est lui qu'on remplace** pour la preuve M4 (étape 13) |
| manager3 | bases et Redis des **previews** | Le perdre coupe les previews, pas la production |

## 3. Déployer une preview, pas à pas

Dans Git Bash, depuis la racine du dépôt. Pour une autre preview, ne changer que les trois premières lignes.

### 3.1 Variables

```bash
ENV=pr-1
APP_ENV=preview-1
DOMAIN=pr-1.localhost
VERSION=0.1.0

BACKEND_IMAGE=registry:5000/lastpair/backend@$(./scripts/registry-digest.sh lastpair/backend $VERSION)
FRONT_IMAGE=registry:5000/lastpair/front@$(./scripts/registry-digest.sh lastpair/front $VERSION)
POSTGRES_IMAGE=$(./scripts/registry-mirror.sh postgres:17.7-alpine)
REDIS_IMAGE=$(./scripts/registry-mirror.sh redis:7.4.7-alpine)
```

### 3.2 Secrets propres à la preview

```bash
gen() { local v; v=$(LC_ALL=C tr -dc 'A-Za-z0-9' < <(head -c 1024 /dev/urandom)); printf '%s' "${v:0:32}"; }

mkdir -p .secrets/$ENV
for s in db_password redis_password admin_token; do
  [ -s .secrets/$ENV/$s ] || gen > .secrets/$ENV/$s
done
printf 'requirepass %s\nappendonly yes\ndir /data\n' "$(cat .secrets/$ENV/redis_password)" > .secrets/$ENV/redis_conf

for s in db_password redis_password admin_token redis_conf; do
  docker exec lp-manager1 docker secret inspect ${ENV}_$s >/dev/null 2>&1 \
    || docker exec -i lp-manager1 docker secret create ${ENV}_$s - < .secrets/$ENV/$s
done
```

### 3.3 Données

```bash
docker exec -i --env-file infra/env/preview.env \
  -e ENV=$ENV -e POSTGRES_IMAGE="$POSTGRES_IMAGE" -e REDIS_IMAGE="$REDIS_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-data < infra/stacks/data.yml

# Attendre que la base soit saine (elle est sur manager3)
until docker exec lp-manager3 docker ps --filter name=$ENV-data_db --format '{{.Status}}' | grep -q healthy; do sleep 2; done
echo "base prête"
```

### 3.4 Migrations et données de départ

```bash
docker exec -i -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e BACKEND_IMAGE="$BACKEND_IMAGE" lp-manager1 \
  docker stack deploy --detach=true -c - $ENV-migrate < infra/stacks/migrate.yml

until st=$(docker exec lp-manager1 docker service ps $ENV-migrate_migrate --format '{{.CurrentState}}' | head -1); \
      echo "$st" | grep -qE "^(Complete|Failed|Rejected)"; do sleep 2; done; echo "job : $st"

docker exec lp-manager1 docker service logs --raw $ENV-migrate_migrate
docker exec lp-manager1 docker stack rm $ENV-migrate
```

### 3.5 Application

```bash
docker exec -i --env-file infra/env/preview.env \
  -e ENV=$ENV -e APP_ENV=$APP_ENV -e VERSION=$VERSION -e DOMAIN=$DOMAIN \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - $ENV-app < infra/stacks/app.yml
```

Durée mesurée : **90 à 98 s** de bout en bout.

> Les variables passées avec `-e` l'emportent sur celles du fichier `--env-file`.

### La production avec son fichier de réglages

Depuis cette étape, la production peut aussi se déployer avec son fichier :

```bash
docker exec -i --env-file infra/env/prod.env -e VERSION=$VERSION \
  -e BACKEND_IMAGE="$BACKEND_IMAGE" -e FRONT_IMAGE="$FRONT_IMAGE" lp-manager1 \
  docker stack deploy --detach=false -c - prod-app < infra/stacks/app.yml
```

> ⚠️ **Modifier les ressources de la stack `data` redémarre la base.** La base est en `stop-first` : un seul PostgreSQL à la fois sur un volume. Ajouter les réservations de production a donc provoqué une courte coupure de la base. Ce genre de changement se fait hors des heures de vente.

## 4. Vérifier

```bash
R="--resolve app.localhost:80:127.0.0.1 --resolve pr-1.localhost:80:127.0.0.1"

# Les deux environnements répondent, chacun avec son nom
curl -s $R http://pr-1.localhost/api/version      # "env":"preview-1"
curl -s $R http://app.localhost/api/version       # "env":"production"

# Placement : base de la preview sur manager3, appli répartie
docker exec lp-manager1 docker stack ps pr-1-data --format '{{.Name}} {{.Node}} {{.CurrentState}}'
docker exec lp-manager1 docker stack ps pr-1-app --filter desired-state=running --format '{{.Name}} {{.Node}} {{.CurrentState}}'

# Ressources appliquées
docker exec lp-manager1 docker service inspect pr-1-app_api prod-app_api \
  --format '{{.Spec.Name}} limites={{json .Spec.TaskTemplate.Resources.Limits}} réservations={{json .Spec.TaskTemplate.Resources.Reservations}}'
```

### Séparation des données

```bash
# Le jeton admin de la production est refusé par la preview : 401
curl -s $R -o /dev/null -w "%{http_code}\n" -H "x-admin-token: $(cat .secrets/prod/admin_token)" http://pr-1.localhost/api/admin/audit

# Un drop créé sur la preview n'apparaît pas en production : 0
curl -s $R -X POST -H "x-admin-token: $(cat .secrets/pr-1/admin_token)" -H "content-type: application/json" \
  -d '{"name":"Seulement en preview","price_cents":1000,"stock":5,"opens_at":"2026-12-04T00:00:00Z"}' http://pr-1.localhost/api/admin/drops
curl -s $R http://app.localhost/api/drops | grep -c "Seulement en preview"
```

### Isolation réseau (premier contrôle, preuve complète à l'étape 11)

```bash
export MSYS_NO_PATHCONV=1
N=$(docker exec lp-manager1 docker service ps pr-1-app_api --filter desired-state=running --format '{{.Node}}' | head -1)
C=$(docker exec lp-$N docker ps -q --filter name=pr-1-app_api | head -1)
PRODDB_IP=$(docker exec lp-manager1 docker exec $(docker exec lp-manager1 docker ps -q --filter name=prod-data_db) hostname -i | tr ' ' '\n' | head -1)

for target in db prod-data_db "$PRODDB_IP"; do
  docker exec lp-$N docker exec $C node -e "const s=require('net').connect({port:5432,host:'$target',timeout:3000});s.on('connect',()=>{console.log('$target -> JOIGNABLE');process.exit()});s.on('timeout',()=>{console.log('$target -> délai dépassé');process.exit()});s.on('error',e=>{console.log('$target -> '+e.code);process.exit()})"
done
```

| Cible, depuis l'api de la preview | Résultat | Signification |
|---|---|---|
| `db` | JOIGNABLE | C'est la base **de la preview**, la seule que ce nom désigne pour elle |
| `prod-data_db` | `ENOTFOUND` | Le nom de la base de production n'existe pas pour la preview |
| IP de la base de production (`10.0.2.22`) | `ENETUNREACH` | Même en connaissant l'adresse, le réseau `prod_data` est inaccessible |

### La production n'est pas gênée

Une boucle de requêtes sur `app.localhost/api/drops` pendant tout le déploiement de la preview (98 s) : **0 erreur**.

## 5. Supprimer une preview, sans laisser de trace

### 5.1 Inventaire : tout ce qui appartient à un environnement

À lancer avant et après la suppression. Après, toutes les lignes doivent être vides.

```bash
E=pr-1
echo "stacks    : $(docker exec lp-manager1 docker stack ls --format '{{.Name}}' | grep "^$E-" | tr '\n' ' ')"
echo "services  : $(docker exec lp-manager1 docker service ls --format '{{.Name}}' | grep "^$E-" | tr '\n' ' ')"
echo "réseaux   : $(docker exec lp-manager1 docker network ls --format '{{.Name}}' | grep "^${E}_" | tr '\n' ' ')"
echo "secrets   : $(docker exec lp-manager1 docker secret ls --format '{{.Name}}' | grep "^${E}_" | tr '\n' ' ')"
echo "configs   : $(docker exec lp-manager1 docker config ls --format '{{.Name}}' | grep "^${E}_" | tr '\n' ' ')"
for n in manager1 manager2 manager3; do
  echo "volumes $n    : $(docker exec lp-$n docker volume ls --format '{{.Name}}' | grep "^${E}_" | tr '\n' ' ')"
  echo "conteneurs $n : $(docker exec lp-$n docker ps -a --format '{{.Names}}' | grep "^$E-" | tr '\n' ' ')"
done
echo "routeurs Traefik : $(curl -s -u "admin:$(cat .secrets/traefik-dashboard-password)" http://traefik.localhost/api/http/routers | grep -o "\"name\":\"$E-[^\"]*\"" | tr '\n' ' ')"
```

Inventaire constaté avec `pr-1` en place :

| Objet | Où | Éléments |
|---|---|---|
| Stacks | Swarm | `pr-1-app`, `pr-1-data` |
| Services | Swarm | api, front, worker, db, redis |
| Réseaux | Swarm | `pr-1_web`, `pr-1_data` |
| Secrets | Swarm | 4 |
| Configs | Swarm | aucune |
| Conteneurs | **les 3 nœuds** | répartis selon le placement |
| Volumes | **sur un nœud**, ici manager3 | `pr-1_db-data`, `pr-1_redis-data` |
| Routeur | Traefik | `pr-1-front@swarm` |

> **Pourquoi les volumes se nettoient nœud par nœud.** Un volume Docker n'est pas un objet du Swarm : il appartient au nœud où une tâche l'a créé. `docker stack rm` ne le supprime pas, et `docker volume rm` lancé sur manager1 ne voit pas ceux de manager3. Si une base a été replacée sur un autre nœud au cours de sa vie, il peut rester des volumes à plusieurs endroits : il faut donc **parcourir les 3 nœuds**.

### 5.2 Suppression, dans l'ordre

```bash
ENV=pr-1

# 1. Les stacks : services et réseaux. Traefik retire le routeur de lui-même.
docker exec lp-manager1 docker stack rm $ENV-app $ENV-data

# 2. Attendre que les conteneurs soient partis de tous les nœuds
#    (un volume encore utilisé ne peut pas être supprimé)
for n in manager1 manager2 manager3; do
  until [ -z "$(docker exec lp-$n docker ps -aq --filter name=^$ENV-)" ]; do sleep 2; done
done
until [ -z "$(docker exec lp-manager1 docker network ls -q --filter name=^${ENV}_)" ]; do sleep 2; done

# 3. Les secrets
docker exec lp-manager1 docker secret rm ${ENV}_db_password ${ENV}_redis_password ${ENV}_redis_conf ${ENV}_admin_token

# 4. Les volumes, sur CHAQUE nœud
for n in manager1 manager2 manager3; do
  vols=$(docker exec lp-$n docker volume ls -q --filter name=^${ENV}_)
  [ -n "$vols" ] && docker exec lp-$n docker volume rm $vols
done

# 5. Les mots de passe locaux
rm -rf .secrets/$ENV
```

Puis relancer l'inventaire (5.1) : tout est vide. `pr-1.localhost` répond alors 404 (aucun routeur).

### 5.3 Recréer

On relance les commandes de la section 3. Mesuré : recréée en **90 s**, avec une base neuve (seulement les 3 drops de démo, sans le drop « Seulement en preview » créé avant).

## 6. Le cahier des charges des scripts de l'étape 8

| `preview-up <N>` | `preview-down <N>` |
|---|---|
| Secrets s'ils manquent | Stacks `app` et `data` |
| Stack `data`, attendre la base saine | Attendre la disparition des conteneurs **sur les 3 nœuds** |
| Job `migrate`, attendre `Complete`, s'arrêter sur `Failed`, le supprimer | Secrets |
| Stack `app` | Volumes **sur les 3 nœuds** |
| Rejouable : sur une preview existante, ne fait que la mettre à jour | Rejouable : sur une preview absente, ne fait rien et ne renvoie pas d'erreur |

## 7. Capacité

Mémoire utilisée avec la production et une preview :

| Nœud | Utilisée / limite |
|---|---|
| manager1 | 470 Mo / 2,5 Go |
| manager2 | 412 Mo / 2,5 Go |
| manager3 | 488 Mo / 2,5 Go |

Une preview coûte environ 400 Mo. On peut donc en faire tourner plusieurs en même temps.

## 8. Limites de cette étape

- **Les réservations ne protègent pas vraiment en Docker-in-Docker.** Le Swarm croit que chaque nœud a la mémoire et les CPU du PC entier (16 Go, 16 CPU), alors qu'un nœud est limité à 2,5 Go. Les réservations sont calculées sur cette capacité imaginaire. Ce qui protège réellement la production, ce sont les **limites** de chaque service de preview. Sur de vrais nœuds, les réservations feraient leur travail.
- **Toutes les bases de preview sont sur manager3** : le perdre coupe toutes les previews (la production continue).
- **Les données d'une preview sont jetables** : elles disparaissent avec elle, par conception.
- **Les previews utilisent encore les images de la production** (0.1.0). Elles auront leurs propres images avec la CI (étape 7).
