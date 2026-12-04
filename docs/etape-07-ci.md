# Étape 7 · La CI chez GitHub (S2, S3)

Objectif : chaque PR passe automatiquement lint, tests (dont l'intégration avec PostgreSQL et Redis), construction, scan et publication des images. Un contrôle rouge **bloque la fusion** dans `main`.

Prérequis : l'[étape 6](etape-06-images-tests.md). Dépôt **public** (choix B, voir BILAN-CHOIX §4).

## 1. Ce qui est créé

| Fichier | Rôle |
|---|---|
| [.github/workflows/ci.yml](../.github/workflows/ci.yml) | La CI |
| [.github/dependabot.yml](../.github/dependabot.yml) | PR automatiques de mise à jour : actions, paquets npm, images de base |
| Dockerfiles | Images de base écrites dans les `FROM` (et non plus dans un `ARG`), pour que Dependabot sache les mettre à jour |

## 2. Le déroulé d'un run

```mermaid
flowchart LR
  E["PR vers main<br/>ou push sur main"] --> L["lint"] & U["unit"] & I["integration<br/>PostgreSQL + Redis"]
  L & U & I --> B["images (backend)"] & F["images (front)"]
  B & F --> G[("GHCR<br/>ghcr.io/iralm/lastpair-*")]
```

| Job | Contenu | Durée indicative |
|---|---|---|
| `lint` | ESLint backend et front | ~1 min |
| `unit` | 12 tests unitaires backend, 13 tests front | ~1 min |
| `integration` | Services PostgreSQL 17.7 et Redis 7.4.7 **par digest**, puis 18 tests (16 ✅, 2 `todo`) | ~1 min |
| `images (backend)`, `images (front)` | Seulement si les 3 jobs précédents sont verts : construction, scan Trivy, publication | ~2-4 min |

Dans chaque job `images` :

1. **Construction** de l'image, chargée localement **sans être publiée**.
2. **Scan Trivy bloquant** : une vulnérabilité CRITICAL qui a un correctif fait échouer le job, et l'image n'est pas publiée.
3. **Rapport Trivy** HIGH et CRITICAL, pour information.
4. **Publication** dans GHCR, seulement pour une PR venant de ce dépôt ou un push sur `main`.
5. **Résumé** du run : la référence à déployer, **par digest**.

### Les tags

| Événement | Image publiée |
|---|---|
| PR n°12, commit `abc1234...` | `ghcr.io/iralm/lastpair-backend:pr-12-abc1234` |
| Push sur `main` | `ghcr.io/iralm/lastpair-backend:main-abc1234` |
| Version numérotée | Créée par l'agent lors d'une fusion (étape 9) |

Jamais `latest`. Une image par commit, jamais écrasée.

> **Ce qui est testé, ce qui est construit.** Pour une PR, les tests tournent sur le **commit de fusion** proposé par GitHub (la PR appliquée sur `main`) : on teste ce qui arriverait dans `main`. Les images sont construites depuis la **tête de la PR** : c'est ce que la preview affichera, et le tag porte ce commit.

## 3. Les décisions de sécurité

| Mesure | Ce qu'elle empêche |
|---|---|
| **Actions épinglées par SHA de 40 caractères**, avec la version en commentaire | Un tag (`v7`) peut être déplacé vers du code malveillant. Un SHA ne peut pas changer. C'est l'attaque qui a touché `tj-actions/changed-files` en 2025. |
| **Versions vieilles d'au moins 2 semaines** | `setup-node v7.2.0`, publiée 2 jours avant, a été écartée au profit de v7.1.0 : une version compromise est en général découverte dans les jours qui suivent. Dependabot applique la même règle (`cooldown: 7 jours`). |
| **`permissions: {}` au niveau du workflow** | Aucun job n'a de droit par défaut. Chacun reçoit `contents: read`, et seuls les jobs `images` reçoivent `packages: write`. |
| **Aucune publication pour une PR venant d'un fork** | Double protection : le jeton d'un fork est en lecture seule, et la condition `PUBLISH` l'interdit explicitement. Le code d'un inconnu est testé et scanné, mais aucune image n'en sort. |
| **`persist-credentials: false`** | Le jeton GitHub n'est pas laissé sur le disque, où le code testé pourrait le lire. |
| **Scan avant publication** | Une image vulnérable n'atteint jamais GHCR. |
| **`npm ci --ignore-scripts`** partout | Un paquet compromis ne s'exécute pas à l'installation, pas plus en CI que dans les images. |
| **Aucun secret dans le workflow** | Seul le `GITHUB_TOKEN` éphémère, fourni par GitHub pour la durée du run, sert à publier. |
| **Dependabot** | Épingler empêcherait sinon de recevoir les correctifs. |

> **Scan bloquant sur CRITICAL seulement, pour l'instant.** L'appli contient des dépendances vulnérables connues (`lodash 4.17.20`, signalée HIGH). Elles seront corrigées à l'étape 11. On y rendra alors les HIGH bloquantes, et les rapports de ce run et de celui-là feront le « avant / après » de S5.

## 4. Premier run : le scan a bloqué l'image front

Sur la première PR, le job `images (front)` a échoué au scan bloquant. C'est le comportement attendu : **l'image vulnérable n'a jamais été publiée**.

| Tentative | Image de base | Résultat du scan |
|---|---|---|
| 1 | `nginx-unprivileged:1.29.3-alpine` (Alpine 3.22.2, OpenSSL 3.5.4) | ❌ 2 CRITICAL : CVE-2026-31789 dans `libssl3` et `libcrypto3`, corrigées en 3.5.6 |
| 2 | `1.30.6-alpine`, branche stable, publiée le 2026-10-19 | ❌ 5 CRITICAL et 28 HIGH : failles publiées **depuis** la sortie de l'image (brotli, busybox, curl...) |
| 3 | `1.30.6-alpine` + `apk upgrade` + `apk del curl` | ❌ 4 CRITICAL, toutes dans **nginx lui-même**, corrigées en 1.30.7, mais **aucune image 1.30.7 n'est publiée** |
| 4 | Comme 3, avec les 4 failles **acceptées par écrit** | ✅ 0 CRITICAL bloquante, les 4 acceptées restent visibles dans le rapport |

### Ce qu'on en retient

1. **Une image de base vieillit dès sa publication.** Monter de version ne suffit pas durablement. Les Dockerfiles font donc `apk upgrade` à la construction : ils appliquent les correctifs publiés par Alpine depuis la sortie de l'image de base. Le backend suit le même principe, et il ne lui reste que `lodash` (HIGH, corrigé à l'étape 11).
2. **Retirer ce qui ne sert pas** : `curl` n'est pas utilisé dans le front (le healthcheck utilise `wget`), donc il est retiré, avec ses failles.
3. **Accepter par écrit, quand c'est justifié.** S5 permet qu'une faille soit « corrigée **ou acceptée par écrit** ». Les 4 failles restantes visent des fonctions que notre `nginx.conf` n'active pas :

| Faille | Condition pour être exploitable | Notre `nginx.conf` |
|---|---|---|
| CVE-2026-113425 | proxy mail | aucun bloc `mail` |
| CVE-2026-121810 | HTTP/3 (`listen ... quic`) | `listen 8080;` |
| CVE-2026-123007, CVE-2026-123633 | HTTP/2 | HTTP/1.1 seulement |

Les exceptions sont dans [lastpair/frontend/.trivyignore.yaml](../lastpair/frontend/.trivyignore.yaml), avec trois garde-fous :

- chacune porte sa **justification** ;
- elle ne vaut que pour **ce paquet dans cette version** (`purl` : `nginx@1.30.6-r1`). Une autre version de nginx ne serait pas couverte ;
- elle **expire le 2027-01-15** : passé cette date, la CI redevient rouge si nginx n'a pas été monté en 1.30.7. Dependabot ouvrira la PR dès la sortie de l'image.

Deux failles HIGH, non bloquantes, restent dans le rapport. L'une concerne le `resolver` de nginx, que nous utilisons, mais il n'interroge que le DNS interne de Docker (`127.0.0.11`). C'est une limite à suivre.

> **Contrepartie de `apk upgrade`** : deux constructions du même commit à des dates différentes peuvent donner des paquets Alpine différents. On échange un peu de reproductibilité contre des correctifs de sécurité. Le digest publié, lui, identifie exactement l'image déployée.

### Rejouer le scan de la CI en local

Même version de Trivy que la CI (0.70.0) :

```bash
docker build -t scan/front:test lastpair/frontend

# Le contrôle bloquant de la CI
MSYS_NO_PATHCONV=1 docker run --rm -v //var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache \
  -v "$(pwd -W)/lastpair/frontend:/cfg" aquasec/trivy:0.70.0 image --severity CRITICAL --ignore-unfixed \
  --exit-code 1 --ignorefile /cfg/.trivyignore.yaml --show-suppressed scan/front:test
echo $?    # 0 attendu

# Le rapport complet
MSYS_NO_PATHCONV=1 docker run --rm -v //var/run/docker.sock:/var/run/docker.sock -v trivy-cache:/root/.cache \
  aquasec/trivy:0.70.0 image --severity HIGH,CRITICAL scan/front:test
```

## 5. Vérifier le workflow en local

[actionlint](https://github.com/rhysd/actionlint) vérifie la syntaxe, les expressions, les permissions, et passe les scripts à shellcheck :

```bash
MSYS_NO_PATHCONV=1 docker run --rm -v "$(pwd -W):/repo" -w /repo rhysd/actionlint:1.7.7 -no-color
echo $?     # 0 : aucun problème
```

(`pwd -W` donne le chemin Windows du dépôt, nécessaire pour le monter dans Docker depuis Git Bash.)

### Retrouver le SHA d'une version d'action

```bash
r=actions/checkout; tag=v7.0.1
git ls-remote https://github.com/$r.git "refs/tags/$tag^{}" "refs/tags/$tag"     # le SHA du commit
curl -s https://api.github.com/repos/$r/commits/<sha> | grep -m1 '"date"'          # sa date
```

Versions retenues :

| Action | Version | SHA | Publiée le |
|---|---|---|---|
| `actions/checkout` | v7.0.1 | `3d3c42e5...` | 2026-07-17 |
| `actions/setup-node` | v7.1.0 | `949feb24...` | 2026-10-08 |
| `docker/setup-buildx-action` | v4.4.1 | `f87e5991...` | 2026-09-16 |
| `docker/login-action` | v4.8.0 | `8aa5831f...` | 2026-11-05 |
| `docker/build-push-action` | v7.4.0 | `c3c9e263...` | 2026-09-15 |
| `aquasecurity/trivy-action` | v0.36.0 | `ed142fd0...` | 2026-04-22 |

## 6. Ouvrir la PR (la première vraie PR du binôme)

La CI se déclenche sur les PR vers `main`. Une branche poussée sans PR ne lance rien.

```powershell
git add .
git commit -m "ci: lint, tests, images scannées et publiées dans GHCR (étape 7)"
git push
```

Puis sur GitHub : **Pull requests → New pull request**, base `main`, compare `docs/etapes-ordre-socle` → **Create pull request**. Les contrôles apparaissent en bas de la PR.

Suivre les runs sans `gh`, avec l'API publique :

```bash
curl -s "https://api.github.com/repos/IrALm/projet-clusterisation-des-conteneur/actions/runs?per_page=3" \
  | grep -E '"(name|head_branch|status|conclusion|html_url)"' | head -12
```

## 7. Réglages GitHub à faire une fois

### 7.1 Les paquets GHCR sont publics : vérifier

L'agent du PC (étape 9) doit pouvoir tirer les images **sans jeton**. Ce n'est pas une exigence du sujet : c'est ce qui évite de garder sur le PC un jeton de plus, qui donnerait accès en lecture à tous les paquets du compte. Le code étant déjà public, les images ne révèlent rien de plus, et elles ne contiennent aucun secret.

**Constaté au premier run : rien à faire.** Un paquet publié par la CI d'un dépôt **public** hérite de sa visibilité. Les deux paquets sont apparus en **Public** (page d'accueil du dépôt, colonne de droite, rubrique **Packages**).

> L'étiquette **Latest** affichée par GitHub n'est pas un tag : elle désigne seulement la version la plus récente. Aucun tag `latest` n'existe, la liste ci-dessous le prouve.

Vérifier sans aucun identifiant, et lister les tags :

```bash
for p in lastpair-backend lastpair-front; do
  t=$(curl -s "https://ghcr.io/token?scope=repository:iralm/$p:pull" | sed 's/.*"token":"\([^"]*\)".*/\1/')
  echo "$p : $(curl -s -H "Authorization: Bearer $t" https://ghcr.io/v2/iralm/$p/tags/list)"
done
```

Résultat après le premier run, et **preuve que le scan bloque** :

```
lastpair-backend : {"tags":["pr-1-fbe00f3","pr-1-a2f6f40"]}
lastpair-front   : {"tags":["pr-1-a2f6f40"]}
```

Sur le commit `fbe00f3`, le front avait une faille CRITICAL : son image **n'a jamais été publiée**. Le backend, sain, l'a été.

Si un paquet apparaissait **Private** (par exemple créé à la main) : page du paquet → **Package settings** → **Danger Zone → Change visibility → Public**. Dans **Manage Actions access**, le dépôt doit avoir le rôle **Write**.

### 7.2 Les contrôles obligatoires sur `main`

Les noms des contrôles n'apparaissent dans la liste **qu'après un premier run**.

**Settings → Rules → Rulesets** → la règle qui protège `main` (ou **Settings → Branches → Branch protection rules → main**) :

- ☑ **Require a pull request before merging**, avec **Required approvals : 1**.
- ☑ **Dismiss stale pull request approvals when new commits are pushed** : un commit ajouté après la relecture annule l'approbation.
- ☑ **Require status checks to pass**, et ajouter les 5 contrôles : `lint`, `unit`, `integration`, `images (backend)`, `images (front)`.
- ☑ **Require branches to be up to date before merging**.
- ☑ **Block force pushes**, et ne pas cocher **Allow deletions**.
- Ne **pas** autoriser le contournement (*bypass*), même pour les administrateurs.

### 7.3 Actions et contributions extérieures (dépôt public)

**Settings → Actions → General** :

- **Fork pull request workflows from outside collaborators** : ☑ **Require approval for all external contributors**. Un inconnu ne peut pas lancer la CI sans qu'un membre du binôme l'approuve.
- **Workflow permissions** : ☑ **Read repository contents and packages permissions**. C'est le défaut le plus strict ; le workflow demande lui-même `packages: write` là où il en a besoin.
- ☐ **Allow GitHub Actions to create and approve pull requests** : décoché.

### 7.4 Sécurité du dépôt (gratuit pour un dépôt public)

**Settings → Code security** : activer **Dependabot alerts**, **Dependabot security updates**, **Secret scanning** et **Push protection**. Push protection refuse un push qui contient un secret reconnu (jeton, clé...). Ça sert aussi pour S5.

## 8. Prouver que `main` est protégée

À faire **après** 7.2, et à garder comme preuve (captures d'écran) :

```powershell
# 1. Un push direct sur main est refusé
git switch main
git pull
git commit --allow-empty -m "test : push direct interdit"
git push                      # attendu : « protected branch hook declined » / « push declined due to repository rule violations »
git reset --hard origin/main  # annuler le commit de test en local
```

2. **Une PR rouge ne peut pas être fusionnée** : sur une branche de test, faire échouer un test, ouvrir une PR, et constater que le bouton **Merge** est grisé (« Required statuses must pass »). Fermer ensuite la PR sans la fusionner, et supprimer la branche.
3. **Une PR non relue ne peut pas être fusionnée** : le bouton reste grisé tant que le binôme n'a pas approuvé.

## 9. Lire un échec

| Contrôle rouge | Où regarder |
|---|---|
| `lint` | La ligne ESLint indiquée. En local : `npm run lint` |
| `unit` | Le test en échec. En local : `npm test` |
| `integration` | Le test en échec. En local : voir l'[étape 6, §4.2](etape-06-images-tests.md) |
| `images (...)` à l'étape « Scan Trivy (bloquant) » | Le tableau Trivy : paquet, CVE, version corrigée. Mettre à jour la dépendance ou l'image de base |
| `images (...)` à l'étape « Publication » | Paquet GHCR existant mais sans accès Write pour ce dépôt (7.1, point 4) |

## 10. Limites de cette étape

- **Le déploiement n'est pas fait par la CI** : les runners GitHub ne voient pas le cluster du PC. C'est l'agent qui s'en chargera (étape 9).
- **Scan bloquant sur CRITICAL seulement** jusqu'à l'étape 11.
- **Pas de signature des images** (cosign) : ce serait le module M3, non retenu.
- **Dependabot ne met pas à jour les digests écrits dans les stacks** (`infra/stacks`) ni dans `compose.test.yml` et le workflow : à vérifier à la main de temps en temps.
