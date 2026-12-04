# Étapes du projet LastPair · module M4

Chaque étape se termine par ce qu'on doit pouvoir montrer avant de passer à la suivante. Les choix qui fondent ce déroulé sont décrits dans [BILAN-CHOIX.md](BILAN-CHOIX.md).

À partir de l'étape 2, on suit l'ordre du socle du sujet : S1, S2, S3, S4, S5, S6, puis le module, les livrables et la soutenance.

## ✅ Étape 0 · Préparer le terrain (fait)

- Docker Desktop, Node 24.15 ou plus, dépôt GitHub **public**, binôme collaborateur.
- `main` protégée : PR obligatoire et relecture. Les contrôles obligatoires s'ajoutent à l'étape 7, quand la CI existe.

## ✅ Étape 1 · Faire tourner LastPair en local (fait)

- `OK: no overselling` en local.

---

## S1 · Le cluster et les environnements

### ✅ Étape 2 · Le cluster en code (S1, M4) (fait · [documentation](docs/etape-02-cluster.md))

- Terraform crée sur le PC : le réseau du lab, les 3 nœuds Docker-in-Docker (configurés pour accepter le registre local), le registre local et le répartiteur nginx ou HAProxy.
- Un script rejouable forme le Swarm : init, puis jonction des 2 autres nœuds en managers, puis étiquette sur le nœud qui portera la base.
- Justifier par écrit : pourquoi 3 managers, où vont la production et les previews.
- Mesurer le temps de création depuis zéro.
- ✔️ **Fin d'étape** : `docker node ls` affiche 3 managers, et relancer Terraform ou le script ne change rien.

### ✅ Étape 3 · Le reverse proxy unique : Traefik (S1) (fait · [documentation](docs/etape-03-traefik.md))

- Traefik en mode global sur les 3 nœuds, en mode host, branché sur un réseau overlay `proxy`.
- Le répartiteur du PC envoie le trafic vers les 3 Traefik. Les noms utilisés sont en `*.localhost`.
- ✔️ **Fin d'étape** : un service de test répond via son nom, même quand un nœud est arrêté.

### ✅ Étape 4 · La production, à la main (S1) (fait · [documentation](docs/etape-04-production.md))

- Des Dockerfiles **simples** pour le backend et le front, juste pour avoir des images à déployer. Construction en local, envoi dans le registre local, avec un tag de version (jamais `latest`). Ils seront rendus propres à l'étape 6.
- Une seule `stack.yml`, paramétrée par environnement, version et domaine.
- La production a **sa base et son Redis**, ses réseaux et ses secrets Docker.
- Limites de ressources sur chaque service.
- Migrations jouées une seule fois, avant l'API.
- ✔️ **Fin d'étape** : `app.localhost` fonctionne, une ruée passe et l'audit reste cohérent.

### ✅ Étape 5 · Une preview, à la main (S1) (fait · [documentation](docs/etape-05-preview.md))

- Déployer une seconde copie `pr-1` avec la **même** `stack.yml`. Chaque conflit révèle ce qu'il faut paramétrer.
- La preview a sa propre base, son propre Redis, ses réseaux et ses secrets : rien de partagé avec la production.
- Limites plus basses que la production, pour qu'une preview n'affame pas la production.
- ✔️ **Fin d'étape** : `app.localhost` et `pr-1.localhost` tournent côte à côte, chacune avec ses données.

---

## S2 · Les images et les tests

### ✅ Étape 6 · Des images propres et des tests (S2) (fait · [documentation](docs/etape-06-images-tests.md))

- Rendre les Dockerfiles multi-étapes et non root : une image backend (pour l'API, le worker et les migrations) et une image front. Ajouter les `.dockerignore`.
- Ajouter au moins 3 tests, dont un qui protège un comportement important (par exemple : un utilisateur ne peut pas lire la commande d'un autre).
- Faire tourner les tests fournis, y compris ceux d'intégration avec PostgreSQL et Redis.
- ✔️ **Fin d'étape** : les deux images se construisent et tournent sans root, et les tests passent.

---

## S3 · La CI/CD

### 🟡 Étape 7 · La CI chez GitHub (S3) (écrite · à valider sur GitHub · [documentation](docs/etape-07-ci.md))

- Workflow de PR : lint, tests unitaires, tests d'intégration avec PostgreSQL et Redis, build, scan Trivy, publication dans GHCR par digest.
- Actions épinglées par SHA, permissions minimales.
- Ajouter les **contrôles obligatoires** à la protection de `main`, puis vérifier qu'un push direct est refusé.
- ✔️ **Fin d'étape** : une PR affiche tous ses contrôles en vert, et un contrôle rouge bloque la fusion.

### Étape 8 · Les scripts de preview (S3)

- Tirer de l'étape 5 deux scripts rejouables :
  - `preview-up` : crée ou met à jour la preview avec ses données de départ ;
  - `preview-down` : supprime les services, réseaux, secrets, configs **et volumes sur les 3 nœuds**.
- ✔️ **Fin d'étape** : créer, recréer et supprimer une preview ne laisse aucun reste, même si on relance deux fois.

### Étape 9 · L'agent de déploiement (S3)

- Un agent sur le PC interroge GitHub à intervalle régulier :
  - PR ouverte ou nouveau commit : il crée ou met à jour la preview, puis commente son URL sur la PR ;
  - PR fermée ou fusionnée : il supprime la preview ;
  - fusion dans `main` : il crée une version numérotée, joue les migrations une fois, puis met à jour la production sans interruption ;
  - PR qui touche l'infrastructure : il calcule le `terraform plan` et le poste en commentaire.
- Il copie les images de GHCR vers le registre local par digest.
- Il ne déploie que les PR d'auteurs autorisés. Son jeton a une portée minimale et reste hors de Git.
- Il **rend compte à GitHub** via l'API Deployments : la PR affiche « Deployed to pr-N » avec le lien de la preview.
- Il **démarre tout seul** : service qui redémarre automatiquement, même après un redémarrage du PC.
- ✔️ **Fin d'étape** : une PR complète, de l'ouverture à la fusion, se déroule sans aucune commande manuelle, et chaque déploiement est visible dans GitHub.

---

## S4 · La résilience de la production

### Étape 10 · Prouver la résilience (S4)

- Au moins 2 répliques de l'API et du front, healthchecks, arrêt propre.
- Mises à jour progressives (`start-first`) avec rollback automatique.
- Une mise à jour pendant une ruée : **0 requête en erreur**, mesurée.
- Une version volontairement défectueuse : rollback automatique.
- Un nœud arrêté : écrire ce qui continue, ce qui s'arrête (la base) et la procédure pour repartir.
- Réduire les erreurs pendant une panne de nœud (5 réponses 504 sur environ 16 s mesurées à l'étape 3) : relancer automatiquement les seules requêtes sans effet de bord, jamais un achat.
- ✔️ **Fin d'étape** : les sorties de la ruée et de l'audit sont sauvegardées comme preuves.

---

## S5 · La sécurité

### Étape 11 · Corriger et prouver la sécurité (S5)

- **Avant** : scans Trivy des images et `npm audit`, sauvegardés.
- Corriger les défauts de sécurité repérés (au moins quatre, corrigés ou acceptés par écrit) :
  - un utilisateur peut lire la commande d'un autre (test `todo` déjà écrit à l'étape 6 : retirer `todo`) ;
  - l'API renvoie la trace d'erreur au client (test `todo` déjà écrit à l'étape 6 : retirer `todo`) ;
  - `lodash` est en version vulnérable ;
  - le jeton admin est faible ;
  - CORS est ouvert à tous ;
  - `LOAD_TEST` est activé par défaut.
- **Après** : mêmes scans, pour comparer.
- Front : monter nginx en 1.30.7 dès sa sortie et retirer les exceptions de `lastpair/frontend/.trivyignore.yaml` (expirent le 2027-01-15). Rendre les HIGH bloquantes en CI.
- Aucun secret dans Git, les journaux ou les images : détection de secrets dans le dépôt.
- Montrer qu'une preview **ne peut pas** joindre la base de production : une tentative de connexion depuis une preview échoue.
- Analyse écrite : ce que le code d'une PR non relue pourrait atteindre, et ce qui l'en empêche.
- ✔️ **Fin d'étape** : chaque point de S5 a une preuve associée.

---

## S6 · L'infrastructure versionnée

### Étape 12 · Tout passe par Git et des PR (S6)

- Stacks, proxy, scripts et Terraform sont dans le dépôt et modifiés uniquement par PR.
- Ajouter `tflint` et `trivy config` à la CI.
- Un README qui permet de reconstruire la plateforme de zéro, testé en partant de rien.
- ✔️ **Fin d'étape** : quelqu'un qui suit le README obtient la plateforme complète.

---

## Après le socle

### Étape 13 · La preuve du module M4

- Remplacer un nœud pendant que la ruée tourne : rétrograder, vider, retirer, recréer avec `terraform apply -replace`, réintégrer en manager, rééquilibrer. L'audit reste cohérent.
- Tout détruire puis tout reconstruire : compter les commandes et les minutes.
- Montrer un `terraform plan` en commentaire d'une PR, et qu'une relance ne change rien.
- ✔️ **Fin d'étape** : la réponse chiffrée à la question de M4 (« tant de commandes, tant de minutes »).

### Étape 14 · Au moins 3 PR passées par une preview

- Elles viennent naturellement à partir de l'étape 9 : corrections de sécurité, tests, fonctionnalités.
- Chaque membre du binôme doit en porter.
- ✔️ **Fin d'étape** : l'historique Git montre le travail des deux membres.

### Étape 15 · La documentation

- **Documentation de 2 à 4 pages** : schéma, choix, risques, limites. `BILAN-CHOIX.md` en est la base.
- **Runbook** : déployer, revenir en arrière, perdre un nœud, changer un secret, nettoyer une preview orpheline.
- **Fiche du module** (1 page) : la question, la réponse, les mesures, ce qu'un autre groupe peut réutiliser.

### Étape 16 · Le bonus (facultatif, +1 point au plus)

- **Expiration des previews inactives**, facile à ajouter dans l'agent. C'est le bonus le moins cher.

### Étape 17 · Préparer la soutenance (15 min + 5 min de questions)

- Un script minuté :
  - architecture et décisions (4 min) ;
  - le socle : une PR et sa preview, puis une ruée pendant une mise à jour avec un nœud arrêté (5 min) ;
  - la preuve M4 (4 min) ;
  - les limites (2 min).
- Garder une preview déjà déployée en secours.
- Répéter la démo plusieurs fois, et s'entraîner aux questions : **chacun doit savoir expliquer et réparer toute la plateforme**.

---

La documentation se remplit au fil de l'eau : chaque décision et chaque preuve s'écrivent au moment où on les obtient.
