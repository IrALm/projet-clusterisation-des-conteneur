# Étape 3 · Le reverse proxy unique : Traefik (S1)

Objectif : un seul point d'entrée HTTP. HAProxy, sur le PC, envoie le trafic vers Traefik sur chacun des 3 nœuds. Traefik route selon le nom de domaine : `app.localhost` pour la production, `pr-N.localhost` pour chaque preview. Si un nœud tombe, le site continue de répondre.

Prérequis : l'[étape 2](etape-02-cluster.md).

## 1. Le chemin d'une requête

```mermaid
flowchart LR
  B["🌐 Navigateur<br/>whoami.localhost"] -->|"127.0.0.1:80"| LB["HAProxy<br/>contrôle GET /ping :8082"]
  LB --> T1["Traefik<br/>manager1"] & T2["Traefik<br/>manager2"] & T3["Traefik<br/>manager3"]
  T1 & T2 & T3 -->|"réseau overlay proxy<br/>selon le nom de domaine"| S["Répliques du service<br/>sur les 3 nœuds"]
```

1. Le navigateur résout `*.localhost` vers `127.0.0.1` : aucun fichier hosts à modifier.
2. HAProxy choisit un nœud dont le Traefik répond à `/ping`.
3. Traefik lit le nom de domaine et envoie la requête à une réplique saine du service, sur n'importe quel nœud, via le réseau overlay `proxy`.

## 2. Ce qui est créé

| Fichier | Rôle |
|---|---|
| [infra/traefik/traefik-stack.yml](../infra/traefik/traefik-stack.yml) | Stack Swarm de Traefik |
| [scripts/traefik-up.sh](../scripts/traefik-up.sh) | Réseau `proxy`, secret du tableau de bord, image, déploiement. Rejouable |
| [scripts/registry-mirror.sh](../scripts/registry-mirror.sh) | Copie une image publique dans le registre local et renvoie sa référence par digest |
| [infra/test/whoami-stack.yml](../infra/test/whoami-stack.yml) | Service de test : 3 répliques, une par nœud |
| [infra/haproxy/haproxy.cfg.tftpl](../infra/haproxy/haproxy.cfg.tftpl) | Modifié : contrôle de santé HTTP sur Traefik |
| [scripts/cluster-up.sh](../scripts/cluster-up.sh) | Modifié : appelle `traefik-up.sh` à la fin |

| Objet dans le Swarm | Nom |
|---|---|
| Réseau overlay *attachable* | `proxy` |
| Secret | `traefik_dashboard_users` |
| Stack / service | `traefik` / `traefik_traefik` (mode global, 3/3) |

## 3. Les décisions de cette étape

| Décision | Pourquoi |
|---|---|
| **Traefik v3.6.2**, provider `swarm` | Il lit les labels des **services** Swarm, pas ceux des conteneurs. Version exacte, jamais `latest`. |
| **Mode global, ports en mode host** | Une instance par nœud. HAProxy parle directement au Traefik de chaque nœud. Pas de double saut par le « routing mesh » du Swarm, et l'IP du client est conservée. |
| **Réseau `proxy` créé par le script**, pas par la stack | Les stacks de prod et de preview le déclarent `external`. Supprimer la stack Traefik ne casse pas leur réseau. |
| **`exposedByDefault=false`** | Un service n'est publié que s'il porte `traefik.enable=true`. Rien n'est exposé par accident. |
| **Image copiée dans le registre local**, déployée par digest | Le cluster ne tire que du registre local : pas de limite de téléchargement Docker Hub, et une reconstruction possible sans Docker Hub. |
| **Santé sur un port dédié (8082)** | Le contrôle ne passe pas par les routes de l'appli. Ce port n'est joignable que sur le réseau du lab, pas depuis le PC. HAProxy retire un nœud dont Traefik ne répond plus, même si la machine répond encore. |
| **Tableau de bord sur `traefik.localhost`, mot de passe en secret Docker** | Utile pour la démo et le dépannage, sans être ouvert. Le mot de passe est généré au premier lancement et gardé dans `.secrets/`, ignoré par Git. Le secret ne contient que son empreinte bcrypt. |
| **Mise à jour de Traefik un nœud à la fois, en `stop-first`** | En mode host, deux Traefik ne peuvent pas tenir le port 80 du même nœud. Pendant le remplacement, HAProxy envoie le trafic aux 2 autres. |
| **Relecture du Swarm toutes les 5 s, abandon d'une connexion après 2 s, contrôle de santé de chaque réplique** | Corrections issues de la mesure de panne (§7). |
| **Journaux d'accès en JSON** | Pour compter les requêtes en erreur à l'étape 10. |
| **Socket Docker monté en lecture seule** | Traefik en a besoin pour découvrir les services. **Limite** : l'accès au socket, même en lecture seule, donne presque les droits root sur le nœud. À traiter à l'étape 11 avec un proxy de socket. |

## 4. Déployer

Tout est inclus dans la commande unique :

```bash
./scripts/cluster-up.sh
```

Pour ne (re)déployer que Traefik sur un cluster existant :

```bash
./scripts/traefik-up.sh
```

Ce que fait `traefik-up.sh` :

1. trouve un manager joignable parmi les 3 nœuds ;
2. crée le réseau overlay `proxy` s'il manque ;
3. crée le secret `traefik_dashboard_users` s'il manque. Si `.secrets/traefik-dashboard-password` n'existe pas, il génère un mot de passe de 24 caractères. L'empreinte bcrypt est calculée avec `htpasswd` dans un conteneur `httpd:2.4-alpine` jetable ;
4. copie `traefik:v3.6.2` dans le registre local (`registry-mirror.sh`) ;
5. déploie la stack et attend qu'elle ait convergé.

### Les mêmes étapes, à la main

```bash
# Réseau
docker exec lp-manager1 docker network create --driver overlay --attachable proxy

# Secret du tableau de bord
mkdir -p .secrets
printf '%s' 'mon-mot-de-passe' > .secrets/traefik-dashboard-password
docker run --rm httpd:2.4-alpine htpasswd -nbB admin "$(cat .secrets/traefik-dashboard-password)" \
  | docker exec -i lp-manager1 docker secret create traefik_dashboard_users -

# Image dans le registre local
IMG=$(./scripts/registry-mirror.sh traefik:v3.6.2); echo "$IMG"

# Déploiement : la stack est envoyée au nœud sur l'entrée standard
docker exec -i -e TRAEFIK_IMAGE="$IMG" lp-manager1 \
  docker stack deploy --detach=false -c - traefik < infra/traefik/traefik-stack.yml
```

## 5. Publier un service derrière Traefik

Tout service à publier doit être sur le réseau `proxy` et porter ces labels **dans `deploy.labels`** (labels du service, pas du conteneur) :

```yaml
services:
  monservice:
    networks: [proxy]
    deploy:
      labels:
        - traefik.enable=true
        - traefik.http.routers.monservice.rule=Host(`monservice.localhost`)
        - traefik.http.routers.monservice.entrypoints=web
        - traefik.http.services.monservice.loadbalancer.server.port=80
        # Contrôle de santé de chaque réplique par Traefik
        - traefik.http.services.monservice.loadbalancer.healthcheck.path=/
        - traefik.http.services.monservice.loadbalancer.healthcheck.interval=2s
        - traefik.http.services.monservice.loadbalancer.healthcheck.timeout=1s
networks:
  proxy:
    external: true
```

Exemple avec le service de test :

```bash
IMG=$(./scripts/registry-mirror.sh traefik/whoami:v1.10.3)
docker exec -i -e WHOAMI_IMAGE="$IMG" lp-manager1 \
  docker stack deploy --detach=false -c - whoami < infra/test/whoami-stack.yml

docker exec lp-manager1 docker service ps whoami_whoami     # une réplique par nœud
```

Pour le supprimer : `docker exec lp-manager1 docker stack rm whoami`.

## 6. Vérifier

```bash
# Traefik tourne sur les 3 nœuds
docker exec lp-manager1 docker service ls

# Les réponses viennent de répliques différentes (Hostname change)
for i in 1 2 3 4 5 6; do curl -s http://whoami.localhost/ | grep Hostname; done

# Un nom inconnu : 404 renvoyé par Traefik (et non 503 par HAProxy)
curl -s -o /dev/null -w "%{http_code}\n" http://inconnu.localhost/

# HAProxy voit les 3 Traefik en bonne santé : UP / L7OK
curl -s "http://127.0.0.1:8404/;csv" | cut -d, -f1,2,18,37 | grep swarm

# Tableau de bord : 401 sans mot de passe, 200 avec
curl -s -o /dev/null -w "%{http_code}\n" http://traefik.localhost/dashboard/
curl -s -o /dev/null -w "%{http_code}\n" -u "admin:$(cat .secrets/traefik-dashboard-password)" http://traefik.localhost/dashboard/

# Le port de santé n'est pas joignable depuis le PC : doit échouer
curl -s -m 3 http://127.0.0.1:8082/ping || echo "injoignable : OK"
```

Dans un navigateur :

- tableau de bord Traefik : <http://traefik.localhost/dashboard/>, utilisateur `admin`, mot de passe dans `.secrets/traefik-dashboard-password` ;
- statistiques HAProxy : <http://127.0.0.1:8404/>.

> Sous Windows, `curl` essaie d'abord IPv6 pour `*.localhost`, ce qui ralentit chaque requête. Pour une boucle de mesure, forcer l'adresse : `curl --resolve whoami.localhost:80:127.0.0.1 http://whoami.localhost/`.

## 7. Mesure : arrêter un nœud sous charge

Boucle de requêtes pendant 50 s ; on arrête manager3 à t+10 s :

```bash
cat > /tmp/loop.sh <<'EOF'
end=$(( $(date +%s) + $1 )); ok=0; ko=0; start=$(date +%s)
while [ $(date +%s) -lt $end ]; do
  c=$(curl -s -m 5 --resolve whoami.localhost:80:127.0.0.1 -o /dev/null -w "%{http_code}" http://whoami.localhost/)
  if [ "$c" = 200 ]; then ok=$((ok+1)); else ko=$((ko+1)); echo "t+$(( $(date +%s)-start ))s -> $c"; fi
done
echo "OK=$ok ERREURS=$ko"
EOF

bash /tmp/loop.sh 50 > /tmp/loop.out &
sleep 10; docker stop lp-manager3
wait; cat /tmp/loop.out

docker start lp-manager3     # le nœud revient, sa réplique aussi
```

### Résultats

| | Réglages par défaut de Traefik | Après correction |
|---|---|---|
| Requêtes réussies en 50 s | 65 | **444** |
| Erreurs | 6 | **5** |
| Forme de l'erreur | requête bloquée 5 s (délai du test) | **504 en 2 s** |
| Durée de la perturbation | plus de 33 s | **environ 16 s** |

**Ce qui se passe.** HAProxy retire bien manager3 en 4 s environ. Mais les Traefik de manager1 et manager2 continuent d'envoyer une partie des requêtes à la réplique whoami qui était sur manager3, tant que le Swarm n'a pas déclaré le nœud « Down ». Avec les réglages par défaut, Traefik relisait le Swarm toutes les 15 s et attendait 30 s avant d'abandonner une connexion.

**Corrections appliquées :**

- `--providers.swarm.refreshSeconds=5` ;
- `--serversTransport.forwardingTimeouts.dialTimeout=2s` ;
- contrôle de santé de chaque réplique par Traefik (labels `loadbalancer.healthcheck.*`).

**Ce qui reste, et pourquoi on ne le corrige pas ici.** Une requête déjà envoyée vers la réplique morte échoue au lieu d'être renvoyée ailleurs. Relancer automatiquement les requêtes (middleware `retry`) supprimerait ces erreurs. Mais pour un POST d'achat, une requête relancée pourrait **acheter deux fois** la même paire. À traiter à l'étape 10 (S4), en limitant la relance aux requêtes sans effet de bord. Le sujet exige 0 erreur pendant une **mise à jour** ; pour une **panne**, il demande d'expliquer ce qui continue et ce qui s'arrête.

**Retour du nœud.** Après `docker start lp-manager3`, le nœud revient en environ 20 s. La réplique whoami qui attendait (une seule par nœud autorisée) y est replacée automatiquement.

## 8. Reconstruction

```bash
./scripts/cluster-down.sh
./scripts/cluster-up.sh       # 40 s, Traefik compris
```

Le réseau `proxy` et le secret sont recréés. Le mot de passe reste le même, car il est relu depuis `.secrets/`. Les stacks applicatives (ici whoami) disparaissent avec les nœuds : elles seront redéployées par l'agent (étape 9).

## 9. Opérations courantes

```bash
# Journaux de Traefik (accès en JSON)
docker exec lp-manager1 docker service logs --tail 20 traefik_traefik

# Changer le mot de passe du tableau de bord.
# Un secret Docker ne se modifie pas : il faut retirer la stack, le secret, puis relancer.
docker exec lp-manager1 docker stack rm traefik
sleep 10
docker exec lp-manager1 docker secret rm traefik_dashboard_users
rm .secrets/traefik-dashboard-password
./scripts/traefik-up.sh            # nouveau mot de passe généré
```

> Changer le mot de passe coupe le site pendant quelques secondes, le temps de retirer et redéployer Traefik. Une rotation sans coupure passerait par un secret au nom versionné (`traefik_dashboard_users_v2`) : à faire si le besoin se présente.

## 10. Dépannage

| Symptôme | Cause | Solution |
|---|---|---|
| `503 Service Unavailable` sur tous les noms | HAProxy ne voit aucun Traefik en bonne santé | `docker exec lp-manager1 docker service ps traefik_traefik`, puis la page <http://127.0.0.1:8404/> |
| `404 page not found` sur un nom attendu | Le service n'a pas `traefik.enable=true`, n'est pas sur le réseau `proxy`, ou ses labels sont sur le conteneur au lieu de `deploy.labels` | `docker exec lp-manager1 docker service inspect <service> --format '{{json .Spec.Labels}}'` |
| Quelques 404 juste après un déploiement | Traefik n'a pas encore relu la nouvelle config (relecture toutes les 5 s) | Normal pendant une seconde ou deux |
| Une tâche Traefik « Rejected » après le redémarrage d'un nœud | Le port 80 du nœud était encore tenu par l'ancienne tâche | Le Swarm réessaie seul. Vérifier que l'état final est `Running` |
| `traefik-up.sh` s'arrête sans message | Une commande a échoué avec `set -e` | Relancer avec `bash -x ./scripts/traefik-up.sh` |

## 11. Limites de cette étape

- **HTTP seulement**, pas de HTTPS : non demandé par le sujet, et tout reste sur `127.0.0.1`.
- **Socket Docker dans Traefik**, en lecture seule mais quasi root sur le nœud. Étape 11.
- **Quelques erreurs pendant une panne de nœud** (environ 16 s de perturbation). Étape 10.
- **Ping avant la config** : un Traefik qui vient de redémarrer répond à `/ping` avant d'avoir lu toutes les routes. Pendant une mise à jour de Traefik lui-même, quelques 404 sont possibles. Les mises à jour de l'appli ne redémarrent pas Traefik.
