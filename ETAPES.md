# Étapes du projet LastPair · module M4

Chaque étape se termine par ce qu'on doit pouvoir montrer avant de passer à la suivante. Les choix qui fondent ce déroulé sont décrits dans [BILAN-CHOIX.md](BILAN-CHOIX.md).

## Étape 0 · Préparer le terrain

- Démarrer Docker Desktop, passer Node en version 24.15 ou plus.
- Créer le dépôt GitHub **public** à partir du modèle LastPair, et ajouter le binôme comme collaborateur.
- Protéger `main` : passage obligatoire par une PR, une relecture, des contrôles verts.
- Demander au prof si le déploiement en modèle pull compte comme un CD complet. En cas de refus, repli sur l'option A.
- ✔️ **Fin d'étape** : le dépôt est prêt, `main` est protégée, et chaque modification passe par une PR.

## Étape 1 · Faire tourner LastPair en local

- Lancer la base et Redis avec `compose.dev.yml`, jouer les migrations et les données de départ, lancer l'API, le worker et le front.
- Lancer une ruée avec `rush.mjs`, puis lire l'audit du stock.
- Comprendre le parcours d'achat et l'invariant : stock = restantes + réservées + en paiement + payées.
- ✔️ **Fin d'étape** : `OK: no overselling` en local.

## Étape 2 · Construire les images (S2) et corriger l'application (S5)

- Écrire les Dockerfiles multi-étapes et non root : une image backend (pour l'API, le worker et les migrations) et une image front. Ajouter les `.dockerignore`.
- Corriger les défauts de sécurité repérés :
  - un utilisateur peut lire la commande d'un autre ;
  - l'API renvoie la trace d'erreur au client ;
  - `lodash` est en version vulnérable ;
  - le jeton admin est faible ;
  - CORS est ouvert à tous ;
  - `LOAD_TEST` est activé par défaut.
- Ajouter au moins 3 tests, dont un qui protège contre la lecture de la commande d'autrui.
- ✔️ **Fin d'étape** : les deux images se construisent et tournent sans root, et les tests passent.

## Étape 3 · Mettre en place la CI chez GitHub (S2, S3)

- Workflow de PR : lint, tests unitaires, tests d'intégration avec PostgreSQL et Redis, build, scan Trivy, publication dans GHCR par digest.
- Actions épinglées par SHA, permissions minimales, contrôles obligatoires sur `main`.
- ✔️ **Fin d'étape** : une PR affiche tous ses contrôles en vert. C'est la première vraie PR du binôme.

## Étape 4 · Le cluster en code (M4, S1, S6)

- Terraform crée sur le PC : le réseau du lab, les 3 nœuds Docker-in-Docker (configurés pour accepter le registre local), le registre local et le répartiteur nginx ou HAProxy.
- Un script rejouable forme le Swarm : init, puis jonction des 2 autres nœuds en managers, puis étiquette sur le nœud qui portera la base.
- Ajouter `tflint` et `trivy config` à la CI.
- Mesurer le temps de création depuis zéro.
- ✔️ **Fin d'étape** : `docker node ls` affiche 3 managers, et relancer Terraform ou le script ne change rien.

## Étape 5 · Le point d'entrée : Traefik

- Traefik en mode global sur les 3 nœuds, en mode host, branché sur un réseau overlay `proxy`.
- Le répartiteur du PC envoie le trafic vers les 3 Traefik. Les noms utilisés sont en `*.localhost`.
- ✔️ **Fin d'étape** : un service de test répond via son nom, même quand un nœud est arrêté.

## Étape 6 · La production, d'abord à la main (S1, S4)

- Une seule `stack.yml`, paramétrée par environnement, version et domaine.
- Secrets propres à la production, réseaux séparés, limites de ressources, healthchecks, arrêt propre.
- Migrations jouées une seule fois, avant les nouvelles répliques. Images déployées par digest.
- Mises à jour progressives (`start-first`) avec rollback automatique.
- ✔️ **Fin d'étape** : `app.localhost` fonctionne, une ruée passe et l'audit reste cohérent.

## Étape 7 · Une preview, d'abord à la main, puis en scripts

- Déployer une seconde copie `pr-1` à côté de la production. Chaque conflit révèle ce qu'il faut paramétrer.
- En tirer deux scripts rejouables :
  - `preview-up` : crée la preview avec ses données de départ ;
  - `preview-down` : supprime les services, réseaux, secrets, configs **et volumes sur les 3 nœuds**.
- ✔️ **Fin d'étape** : créer, recréer et supprimer une preview ne laisse aucun reste, même si on relance deux fois.

## Étape 8 · L'agent de déploiement (S3)

- Un agent sur le PC interroge GitHub à intervalle régulier :
  - PR ouverte ou nouveau commit : il crée ou met à jour la preview, puis commente son URL sur la PR ;
  - PR fermée ou fusionnée : il supprime la preview ;
  - fusion dans `main` : il crée une version numérotée et met à jour la production sans interruption ;
  - PR qui touche l'infrastructure : il calcule le `terraform plan` et le poste en commentaire.
- Il ne déploie que les PR d'auteurs autorisés. Son jeton a une portée minimale et reste hors de Git.
- Il **rend compte à GitHub** via l'API Deployments : la PR affiche « Deployed to pr-N » avec le lien de la preview, et l'historique apparaît dans l'onglet Environments du dépôt.
- Il **démarre tout seul** : il tourne comme un service qui redémarre automatiquement (par exemple un conteneur avec une politique de redémarrage), même après un redémarrage du PC.
- ✔️ **Fin d'étape** : une PR complète, de l'ouverture à la fusion, se déroule sans aucune commande manuelle, et chaque déploiement est visible dans GitHub.

## Étape 9 · Prouver la résilience (S4)

- Une mise à jour pendant une ruée : **0 requête en erreur**, mesurée.
- Une version volontairement défectueuse : rollback automatique.
- Un nœud arrêté : écrire ce qui continue, ce qui s'arrête (la base) et la procédure pour repartir.
- ✔️ **Fin d'étape** : les sorties de la ruée et de l'audit sont sauvegardées comme preuves.

## Étape 10 · Prouver la sécurité (S5)

- Montrer qu'une preview **ne peut pas** joindre la base de production : une tentative de connexion depuis une preview échoue.
- Scans Trivy et `npm audit` avant et après les corrections.
- Détection de secrets dans le dépôt.
- Analyse écrite : ce que le code d'une PR non relue pourrait atteindre, et ce qui l'en empêche.
- ✔️ **Fin d'étape** : chaque point de S5 a une preuve associée.

## Étape 11 · La preuve du module M4

- Remplacer un nœud pendant que la ruée tourne : rétrograder, vider, retirer, recréer avec `terraform apply -replace`, réintégrer en manager, rééquilibrer. L'audit reste cohérent.
- Tout détruire puis tout reconstruire : compter les commandes et les minutes.
- Montrer un `terraform plan` en commentaire d'une PR, et qu'une relance ne change rien.
- ✔️ **Fin d'étape** : la réponse chiffrée à la question de M4 (« tant de commandes, tant de minutes »).

## Étape 12 · Au moins 3 PR passées par une preview

- Elles viennent naturellement à partir de l'étape 8 : corrections de sécurité, tests, fonctionnalités.
- Chaque membre du binôme doit en porter.
- ✔️ **Fin d'étape** : l'historique Git montre le travail des deux membres.

## Étape 13 · La documentation

- **README** : reconstruire la plateforme de zéro.
- **Documentation de 2 à 4 pages** : schéma, choix, risques, limites. `BILAN-CHOIX.md` en est la base.
- **Runbook** : déployer, revenir en arrière, perdre un nœud, changer un secret, nettoyer une preview orpheline.
- **Fiche du module** (1 page) : la question, la réponse, les mesures, ce qu'un autre groupe peut réutiliser.

## Étape 14 · Le bonus (facultatif, +1 point au plus)

- **Expiration des previews inactives**, facile à ajouter dans l'agent. C'est le bonus le moins cher.

## Étape 15 · Préparer la soutenance (15 min + 5 min de questions)

- Un script minuté :
  - architecture et décisions (4 min) ;
  - le socle : une PR et sa preview, puis une ruée pendant une mise à jour avec un nœud arrêté (5 min) ;
  - la preuve M4 (4 min) ;
  - les limites (2 min).
- Garder une preview déjà déployée en secours.
- Répéter la démo plusieurs fois, et s'entraîner aux questions : **chacun doit savoir expliquer et réparer toute la plateforme**.

---

On peut avancer sur le module dès l'étape 4, puisque le cluster en code fait partie de M4. La documentation se remplit au fil de l'eau : chaque décision et chaque preuve s'écrivent au moment où on les obtient.
