# Étape 2 · Le cluster en code (S1, M4)

Objectif : créer en **une commande** un Swarm de 3 managers sur le PC, avec un registre local et un répartiteur, et pouvoir relancer cette commande sans rien casser.

## 1. Ce qui est créé

```mermaid
flowchart LR
  PC["💻 PC<br/>navigateur · docker push"]
  subgraph LAB["Réseau lp-lab · 172.30.0.0/24"]
    LB["lp-lb · HAProxy<br/>172.30.0.4"]
    REG[("lp-registry<br/>alias registry · 172.30.0.5")]
    M1["lp-manager1<br/>172.30.0.11<br/>lastpair.db=true"]
    M2["lp-manager2<br/>172.30.0.12"]
    M3["lp-manager3<br/>172.30.0.13"]
  end
  PC -->|"127.0.0.1:80"| LB
  PC -->|"127.0.0.1:8404 stats"| LB
  PC -->|"localhost:5000 push"| REG
  LB --> M1 & M2 & M3
  M1 & M2 & M3 -->|"registry:5000 pull"| REG
```

| Couche Terraform | Ressources | Cycle de vie |
|---|---|---|
| `infra/terraform/socle` | réseau `lp-lab`, registre `lp-registry`, volume `lp-registry-data` | Créée une fois, **survit** à la reconstruction des nœuds |
| `infra/terraform/cluster` | nœuds `lp-manager1` à `3` (Docker-in-Docker), répartiteur `lp-lb` | Détruite et recréée à volonté (« tout a brûlé ») |

| Fichier | Rôle |
|---|---|
| [infra/terraform/socle/](../infra/terraform/socle/) | Réseau et registre |
| [infra/terraform/cluster/](../infra/terraform/cluster/) | Nœuds et répartiteur |
| [infra/haproxy/haproxy.cfg.tftpl](../infra/haproxy/haproxy.cfg.tftpl) | Modèle de config HAProxy, rempli par Terraform avec les IP des nœuds |
| [scripts/cluster-up.sh](../scripts/cluster-up.sh) | **La commande unique** : socle, cluster, puis Swarm |
| [scripts/swarm-join.sh](../scripts/swarm-join.sh) | Forme le Swarm, rejouable |
| [scripts/cluster-down.sh](../scripts/cluster-down.sh) | Détruit les nœuds (et le socle avec `--all`) |
| [scripts/registry-digest.sh](../scripts/registry-digest.sh) | Donne le digest d'une image dans le registre local |

## 2. Les décisions de cette étape

| Décision | Pourquoi |
|---|---|
| **Deux couches Terraform** | Détruire les nœuds ne doit pas faire perdre les images. Le registre vit dans le socle. |
| **IP fixes** pour les nœuds | L'adresse Swarm et la config du répartiteur ne changent pas quand un nœud est remplacé. |
| **Nœuds sans port TCP** | Le démon Docker de chaque nœud n'écoute que sur son socket unix. On le pilote avec `docker exec`. L'image DinD ouvre normalement le port 2375 **sans authentification** : on contourne son script d'entrée pour l'éviter. |
| **Registre en HTTP, publié sur 127.0.0.1 uniquement** | Personne d'autre que le PC ne peut pousser. Les nœuds l'acceptent via `--insecure-registry registry:5000`. |
| **Push vers `localhost:5000`, pull depuis `registry:5000`** | Ce sont deux noms pour le même registre. On déploie par digest, et le digest est identique quel que soit le nom. |
| **HAProxy** plutôt que nginx | Contrôles de santé actifs dans la version gratuite : un nœud en panne est retiré en 4 s, sans attendre qu'une requête échoue. |
| **Réessai uniquement sur échec de connexion** (`retry-on conn-failure`) | La requête n'est alors jamais partie, on peut la renvoyer à un autre nœud. Réessayer après une réponse vide pourrait **acheter deux fois** la même paire. |
| **Base sur manager1** (étiquette `lastpair.db=true`) | La preuve M4 remplacera manager2 ou manager3, jamais le nœud qui porte les données. |
| **Nœuds limités à 2,5 Go, sans swap** | 3 nœuds tiennent dans la mémoire du PC, et un nœud ne peut pas faire ramer les autres. |
| **Noms préfixés `lp-`** | D'anciens conteneurs de TP (`lab-manager1`, `tp5-manager1`) existent sur le PC. |

## 3. Prérequis

| Outil | Version testée | Vérifier |
|---|---|---|
| Docker Desktop (moteur WSL2) | 28.5.1 | `docker version` |
| Terraform | 1.16.5 | `terraform -version` |
| Git Bash (fourni avec Git pour Windows) | — | `bash --version` |
| curl | — | `curl --version` |

> ⚠️ **Lancer les scripts depuis Git Bash.** Dans PowerShell, `bash` peut ouvrir le bash de WSL, où Terraform n'est pas installé et où le chemin du démon Docker est différent.

Ports utilisés sur le PC, tous sur `127.0.0.1` : **80** (web), **5000** (registre), **8404** (stats HAProxy). Vérifier qu'ils sont libres :

```bash
netstat -ano | grep LISTENING | grep -E ":(80|5000|8404) "
```

Si le port 80 est pris, choisir un autre port : `TF_VAR_http_port=8080 ./scripts/cluster-up.sh`.

## 4. Créer le cluster

Depuis la racine du dépôt, dans Git Bash :

```bash
./scripts/cluster-up.sh
```

> Depuis l'[étape 3](etape-03-traefik.md), cette commande déploie aussi Traefik à la fin.

Ce que fait la commande :

1. `terraform init` puis `terraform apply` sur `socle` : réseau et registre.
2. `terraform init` puis `terraform apply` sur `cluster` : 3 nœuds et le répartiteur.
3. `swarm-join.sh` :
   1. attend que le démon de chaque nœud réponde ;
   2. trouve un manager actif, sinon fait `swarm init` sur manager1 ;
   3. pour chaque nœud hors du Swarm : retire une ancienne entrée à son nom, puis le fait rejoindre en manager ;
   4. pose l'étiquette `lastpair.db=true` sur manager1.

Résultat attendu à la fin :

```
ID                            HOSTNAME   STATUS    AVAILABILITY   MANAGER STATUS   ENGINE VERSION
z62smeubmfw6oqjf14jk8ueiy *   manager1   Ready     Active         Leader           28.5.1
svgkkd5wa7iv8a9udzhhej6ie     manager2   Ready     Active         Reachable        28.5.1
wn0yjho05j0ovisj0a63fpxo5     manager3   Ready     Active         Reachable        28.5.1

Cluster prêt en 18 s
```

### Mesures (PC du binôme, 16 cœurs, 16 Go)

| Situation | Durée |
|---|---|
| Première création, images téléchargées | **45 s** |
| Reconstruction des nœuds, images en cache | **18 s** |
| Relance sur un cluster déjà en place | **10 s**, aucun changement |

### Lancer les étapes à la main (pour comprendre ou dépanner)

```bash
cd infra/terraform/socle
terraform init
terraform plan        # montre ce qui va être créé
terraform apply

cd ../cluster
terraform init
terraform plan
terraform apply

cd ../../..
./scripts/swarm-join.sh
```

## 5. Vérifier

```bash
# Les 3 managers, un leader
docker exec lp-manager1 docker node ls

# L'étiquette de la base
docker exec lp-manager1 docker node inspect manager1 --format '{{ .Spec.Labels }}'

# Aucun port 2375/2376 ouvert dans un nœud : on ne doit voir que 2377 et 7946 (Swarm)
docker exec lp-manager2 netstat -tln

# Relancer ne change rien : « No changes » deux fois, puis « déjà dans le Swarm »
./scripts/cluster-up.sh

# État des nœuds vus par le répartiteur (navigateur) :
#   http://127.0.0.1:8404/
# Tant que Traefik n'est pas déployé (étape 3), les 3 serveurs sont DOWN
# et http://app.localhost/ répond 503 : c'est normal.
curl -s "http://127.0.0.1:8404/;csv" | cut -d, -f1,2,18 | grep swarm
```

### Tester le registre

```bash
# 1. Pousser une image depuis le PC
docker pull traefik/whoami:v1.10.3
docker tag traefik/whoami:v1.10.3 localhost:5000/test/whoami:v1
docker push localhost:5000/test/whoami:v1

# 2. Lire le digest TEL QUE LE REGISTRE L'A ENREGISTRÉ
D=$(./scripts/registry-digest.sh test/whoami v1); echo "$D"

# 3. Le tirer depuis un nœud, par digest
docker exec lp-manager2 docker pull registry:5000/test/whoami@$D

# 4. Lister le contenu du registre
curl -s http://localhost:5000/v2/_catalog
```

> ⚠️ **Piège du digest.** Ne pas prendre le digest donné par `docker inspect` sur le PC. Docker Desktop réécrit le manifeste au moment du push, donc le digest dans le registre est différent. On a obtenu `manifest unknown` en le faisant. Toujours utiliser `registry-digest.sh`.

## 6. Simuler une panne de nœud

```bash
docker stop lp-manager3
sleep 15
docker exec lp-manager1 docker node ls     # manager3 : Down / Unreachable, le cluster répond toujours

docker start lp-manager3
sleep 20
docker exec lp-manager1 docker node ls     # manager3 : Ready / Reachable, revenu tout seul
```

2 managers sur 3 forment toujours une majorité : le cluster reste pilotable. Un nœud arrêté garde ses données (son `/var/lib/docker` n'est supprimé qu'avec le conteneur), il revient donc dans le Swarm de lui-même.

## 7. Remplacer un nœud par un nœud neuf

Avant-goût de la preuve M4 (étape 13, où on le fera proprement et sous ruée) :

```bash
cd infra/terraform/cluster
terraform apply -replace='docker_container.node["manager2"]'
cd ../../..
./scripts/swarm-join.sh
```

Le script affiche `retrait de l'ancienne entrée ...` puis `rejoint le Swarm en manager`.

> ⚠️ **Toujours relancer `swarm-join.sh` après un remplacement, et ne jamais laisser l'ancienne entrée.** Juste après le remplacement, l'ancien manager2 apparaît encore « Ready » pendant quelques secondes. Dans une première version, le script ne retirait que les entrées « Down » : il a laissé l'ancienne et le Swarm a compté **4 managers dont un fantôme**. La majorité est passée à 3 sur 4, et l'arrêt de manager3 a fait **perdre le quorum** : `The swarm does not have a leader`. Le script retire maintenant toute entrée qui porte le nom du nœud qui rejoint.

## 8. Détruire

```bash
# Les nœuds et le répartiteur seulement. Le registre et ses images restent.
./scripts/cluster-down.sh

# Tout, y compris le réseau, le registre et le volume des images.
./scripts/cluster-down.sh --all
```

Reconstruire ensuite avec `./scripts/cluster-up.sh`. On a vérifié qu'une image poussée avant `cluster-down.sh` se tire toujours par digest après la reconstruction.

## 9. Dépannage

| Symptôme | Cause | Solution |
|---|---|---|
| Un nœud est `Restarting` et ses journaux disent `delete /var/run/docker.pid` | Ancien fichier PID après un arrêt brutal | Déjà corrigé : la commande de démarrage efface ces fichiers. Voir `docker logs lp-manager3`. |
| `The swarm does not have a leader` | Majorité perdue (fantôme, ou 2 nœuds arrêtés) | Redémarrer les nœuds arrêtés (`docker start lp-managerN`). En dernier recours : `./scripts/cluster-down.sh && ./scripts/cluster-up.sh`. |
| `manifest unknown` au pull | Mauvais digest | Utiliser `./scripts/registry-digest.sh`. |
| `port is already allocated` | Port 80, 5000 ou 8404 pris | `TF_VAR_http_port=8080 ./scripts/cluster-up.sh`, ou libérer le port. |
| Terraform propose des changements à chaque relance | Valeur par défaut ajoutée par Docker et non fixée dans le code | Lire le `terraform plan` et fixer l'attribut. Exemple déjà traité : `memory_swap`. |
| Erreurs de chemin du type `C:/Program Files/Git/usr/...` | Git Bash convertit les chemins commençant par `/` | Préfixer la commande : `MSYS_NO_PATHCONV=1 docker exec ...` |

## 10. Limites de cette étape

- Les nœuds sont des conteneurs **privilégiés** : isolation plus faible qu'une VM.
- Le registre est en HTTP sans authentification, mais seulement joignable depuis le PC et le réseau du lab.
- L'état Terraform est local, sur le PC. Il n'est pas versionné (il est ignoré par Git).
- Tous les nœuds sont managers : un nœud compromis contrôle tout le cluster (risque assumé, BILAN-CHOIX §3).
