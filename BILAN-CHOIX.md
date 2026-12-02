# Bilan des choix · Projet LastPair, module M4

## 1. L'architecture retenue

```mermaid
flowchart TB
  DEV["👥 Binôme<br/>PR et relecture"]:::people
  U["🌐 Navigateur<br/>app.localhost · pr-N.localhost"]:::people

  subgraph GH["☁️ GitHub · dépôt public, main protégée"]
    direction LR
    REPO["📁 Dépôt Git<br/>code · stacks · Terraform · agent"]:::github
    CI["⚙️ GitHub Actions<br/>lint · tests PostgreSQL + Redis · build<br/>scan · tflint · trivy"]:::github
    GHCR[("📦 GHCR<br/>images publiques")]:::github
    REPO --> CI --> GHCR
  end

  subgraph PC["💻 Le PC · tout en local, 0 €"]
    AGENT["🤖 Agent de déploiement · service auto-redémarré<br/>interroge GitHub · déploie<br/>rend compte via l'API Deployments<br/>commente l'URL et le terraform plan"]:::tool
    REG[("📦 Registre local<br/>images par digest")]:::tool
    TF["🏗️ Terraform<br/>crée et remplace les nœuds"]:::tool
    LB["⚖️ Répartiteur<br/>nginx ou HAProxy · port 80"]:::lb

    subgraph SW["🐳 Cluster Swarm · 3 managers Docker-in-Docker"]
      direction LR
      M1["manager1<br/>Traefik"]:::node
      M2["manager2<br/>Traefik"]:::node
      M3["manager3<br/>Traefik"]:::node
    end

    subgraph ENVS["🔒 Environnements isolés · base, Redis, réseaux et secrets propres"]
      direction LR
      PROD["Production · app.localhost<br/>front · api · worker<br/>PostgreSQL · Redis"]:::prod
      P12["Preview · pr-12.localhost<br/>front · api · worker<br/>PostgreSQL · Redis"]:::preview
      P15["Preview · pr-15.localhost<br/>front · api · worker<br/>PostgreSQL · Redis"]:::preview
    end
  end

  DEV --> REPO
  AGENT -->|"1 · consulte les PR et les versions"| REPO
  GHCR -->|"2 · copie par digest"| REG
  AGENT -->|"3 · déploie les stacks"| SW
  REG -->|"images"| SW
  TF -->|"crée · remplace"| SW
  U --> LB
  LB --> M1 & M2 & M3
  SW --> ENVS

  classDef people fill:#fbe3da,stroke:#2b0f1f,color:#2b0f1f
  classDef github fill:#24292f,stroke:#8b949e,color:#ffffff
  classDef tool fill:#fff4d6,stroke:#d99a00,color:#2b0f1f
  classDef lb fill:#2b0f1f,stroke:#ff4b23,color:#ffffff
  classDef node fill:#0b3d91,stroke:#4d86ff,color:#ffffff
  classDef prod fill:#ff4b23,stroke:#2b0f1f,color:#ffffff
  classDef preview fill:#1f3fd1,stroke:#0b1f7a,color:#ffffff
  style GH fill:#f6f8fa,stroke:#24292f
  style PC fill:#fffaf7,stroke:#ff4b23
  style SW fill:#e8f0ff,stroke:#1f3fd1
  style ENVS fill:#ffffff,stroke:#2b0f1f,stroke-dasharray: 5 5
```

**Légende des couleurs :**

- 🟥 vermillon : la production ;
- 🟦 bleu « tampon » : les previews (les couleurs de la charte LastPair) ;
- noir : GitHub ;
- jaune : les outils du PC ;
- bleu nuit : les nœuds du cluster.

## 2. Récapitulatif des décisions

| Sujet | ✅ Retenu | ❌ Écarté | En une phrase |
|---|---|---|---|
| Module | M4 : le cluster en une commande | M2, M1 | M4 recoupe S4 et S6 et donne une preuve visuelle |
| Hébergement | Tout en local, 0 € | Cloud payant | Le sujet accepte le local, le cloud coûte et expose le cluster |
| Nœuds | Docker-in-Docker, créés par Terraform | Vraies VM | Pas d'Hyper-V sur Windows 11 Home, VirtualBox trop lourd |
| **Managers** | **3 managers** | 1 manager + 2 workers, 2 managers | Voir le détail en §3 |
| Point d'entrée | Répartiteur sur le PC devant 3 Traefik | Traefik seul sur manager1 | Sans répartiteur, perdre manager1 coupe le site |
| **Dépôt et CI/CD** | **B : dépôt public, CI chez GitHub, agent qui tire les déploiements** | A, C, Gitea, GitLab | Voir le détail en §4 |
| Registre | GHCR public, recopié par digest dans un registre local | Paquets GHCR privés, registre en service Swarm | Gratuit, et le registre survit à la reconstruction des nœuds |
| Aperçu Terraform | Analyse statique chez GitHub, `plan` calculé par l'agent | `plan` lancé par la CI | La CI ne voit pas Docker sur le PC |

## 3. Détail : pourquoi 3 managers

### Les options comparées

| Critère | **1 manager + 2 workers** | **2 managers + 1 worker** | **✅ 3 managers** |
|---|---|---|---|
| Majorité Raft nécessaire | 1 | 2 | 2 |
| Pannes de manager tolérées | **0** | **0** | **1** |
| Si le manager (ou un manager) tombe | Cluster figé : plus de déploiement, de scale ni de réparation | Cluster figé, comme avec 1 manager | Le cluster continue, le leader est réélu (~30 s dans le TP2) |
| Démo « on arrête un nœud » | Seulement un worker | Seulement le worker | **N'importe quel nœud** (sauf celui de la base) |
| Traefik, qui doit voir l'API Swarm | Sur l'unique manager : s'il tombe, **tout le site est coupé** | Sur les 2 managers | Sur les 3 nœuds : le site survit à la perte d'un nœud |
| Remplacer un nœud (preuve M4) | **Facile** : on remplace un worker, sans toucher au quorum | Facile sur le worker, risqué sur un manager | **Délicat** : rétrograder, retirer, recréer, réintégrer comme manager |
| Fenêtre de risque pendant ce remplacement | Aucune | Aucune sur le worker | Pendant quelques minutes, plus aucune panne tolérée |
| Complexité du script de jonction | Simple (un jeton worker) | Moyenne | Moyenne (jeton manager, promotion et rétrogradation) |
| Sécurité | Un worker compromis **ne pilote pas** le cluster | Mitigé | Un nœud compromis = un manager compromis = **contrôle de tout le cluster** |
| Bonne pratique | Pas de managers dédiés possibles avec 3 nœuds | Nombre pair, déconseillé par le cours | Le choix standard du cours. Les managers exécutent aussi l'appli, faute de nœuds en plus |

### Avantages et inconvénients

**1 manager + 2 workers**

- ➕ Simple, et la preuve M4 se fait sans risque sur un worker.
- ➕ Un worker compromis ne donne pas le contrôle du cluster.
- ➖ Point de défaillance unique : le manager tombe, plus aucune action n'est possible, et Traefik tombe avec lui.
- ➖ On ne peut pas démontrer la perte de « n'importe quel » nœud.

**2 managers + 1 worker**

- ➕ Aucun, par rapport aux deux autres.
- ➖ Il faut 2 managers sur 2 pour la majorité : il tolère 0 panne, comme 1 manager, avec plus de complexité. C'est le piège classique du nombre pair.

**✅ 3 managers (retenu)**

- ➕ Tolère la perte de n'importe quel nœud, ce qui rend la démo du socle crédible.
- ➕ Le leader est réélu automatiquement, et Traefik tourne sur chaque nœud.
- ➕ C'est exactement ce que le cours enseigne : 3 managers tolèrent 1 panne.
- ➖ Remplacer un nœud, c'est remplacer un manager, avec une fenêtre de risque (**risque assumé**).
- ➖ Tous les nœuds ont le pouvoir de manager : la compromission d'un nœud est grave (**risque assumé**, confiné par l'absence d'accès au socket Docker dans les conteneurs applicatifs).
- ➖ Les managers exécutent aussi l'application, ce qui n'est pas idéal en vraie production mais impossible à éviter avec 3 nœuds.

## 4. Détail : dépôt, protection de `main` et CI/CD

### Les options comparées

| Critère | **A · Privé + runner dans WSL** | **✅ B · Public + CI chez GitHub + agent pull** | C · Organisation de l'école | D · Gitea / Forgejo en local | E · GitLab.com gratuit |
|---|---|---|---|---|---|
| Faisable pour nous | ✅ | ✅ | ❌ impossible | ✅ | ✅ |
| `main` protégée (exigence S3) | ❌ **Impossible gratuitement** en privé. Seulement un contrôle au déploiement | ✅ **Native** : PR, relecture, contrôles verts | ✅ | ✅ | 🟡 Branche protégée oui, approbations obligatoires payantes |
| Conforme aux contraintes du sujet | ✅ (privé car runner sur le PC) | ✅ (pas de runner sur le PC, donc le dépôt peut être public) | ✅ | ❌ Le prof ne voit ni le dépôt ni l'historique | 🟡 Le sujet est écrit pour GitHub |
| Où tournent lint, tests et build | Sur le PC (WSL) | Chez GitHub, gratuit et illimité | Chez GitHub | Sur le PC | Chez GitLab |
| Code non relu d'une PR (S5) | ❌ Il s'exécute sur le PC **avec accès à Docker**, donc à la production | ✅ Il est construit chez GitHub et n'arrive sur le PC que sous forme d'image, confinée dans sa preview | Comme A | Comme A | Comme B |
| Qui déploie | Le runner pousse directement | L'agent sur le PC interroge GitHub puis déploie | Le runner | Le runner | Runner sur le PC |
| Ouverture réseau | Le runner sort vers GitHub, rien n'entre | L'agent sort vers GitHub, rien n'entre | Idem A | Aucune | Idem A |
| Délai avant déploiement | Immédiat | Quelques dizaines de secondes (intervalle de consultation) | Immédiat | Immédiat | Immédiat |
| Travail en plus | Installer le runner dans WSL, écrire un contrôle au déploiement | **Écrire l'agent** : consulter les PR, déployer, commenter, nettoyer | Aucun | Installer et maintenir une forge | Migrer, réécrire la CI |
| Risque pour la note | Perte sur « `main` protégée » et sur S5 | Que le prof ne compte pas un déploiement tiré comme un CD complet | — | Élevé | Moyen |

### Avantages et inconvénients des deux finalistes

**A · Dépôt privé + runner dans WSL (écarté)**

- ➕ Colle littéralement au sujet : « la CI déploie ».
- ➕ Déploiement immédiat, pas d'agent à écrire.
- ➕ Seuls les collaborateurs ouvrent des PR, donc moins de code inconnu.
- ➖ **`main` n'est pas protégée.** On ne peut que bloquer le déploiement en production si le commit ne vient pas d'une PR fusionnée, approuvée et verte. **Faille de ce contrôle** : sans protection, un push direct sur `main` peut aussi modifier le workflow qui fait ce contrôle. Il faudrait le placer hors du dépôt, sur le runner.
- ➖ **Le runner exécute le code des PR avec accès à Docker** : le pire scénario de S5.
- ➖ Le PC doit faire tourner le runner en permanence, et il faut configurer WSL.

**✅ B · Dépôt public + CI chez GitHub + agent pull (retenu)**

- ➕ **`main` protégée nativement**, l'exigence S3 est remplie.
- ➕ **Aucun code non relu n'est exécuté par un runner sur le PC** : la meilleure réponse possible à la question de sécurité de S5.
- ➕ Machines GitHub gratuites et illimitées, avec PostgreSQL et Redis pour les tests d'intégration.
- ➕ GHCR gratuit pour des images publiques, ce qui règle aussi la question du stockage.
- ➕ Rien n'entre depuis Internet : l'agent ne fait que sortir vers GitHub. C'est le modèle « pull » d'outils comme Argo CD, un vrai argument d'architecture.
- ➖ **L'agent est du code en plus**, à écrire, à tester et à savoir expliquer.
- ➖ Délai de consultation : la preview apparaît avec un retard.
- ➖ **Dépôt public = n'importe qui peut ouvrir une PR depuis un fork.** Garde-fous :
  - les workflows lancés depuis un fork n'ont pas le droit de publier dans GHCR, donc aucune image ne sort de leur PR ;
  - l'agent ne déploie que les PR d'auteurs autorisés, ou portant un label posé par le binôme ;
  - une approbation est exigée avant d'exécuter les workflows des contributeurs extérieurs.
- ➖ Le code et ses défauts de sécurité sont visibles publiquement. Acceptable : aucun secret dans Git, et l'analyse de secrets de GitHub est active.
- ➖ **Risque d'interprétation** : le prof doit accepter le modèle pull comme CD complet. En cas de refus, repli sur A. Les deux réglages ci-dessous réduisent ce risque.

### Pourquoi l'agent n'est pas un « script lancé à la main »

Un script lancé à la main suppose qu'un humain le déclenche à chaque PR. L'agent, lui, détecte seul l'ouverture, la mise à jour, la fermeture ou la fusion d'une PR et agit sans intervention.

| | Scripts lancés à la main (−1 point) | Runner auto-hébergé (accepté) | Notre agent pull |
|---|---|---|---|
| Qui déclenche le déploiement ? | Un humain, à chaque PR | GitHub, automatiquement | L'agent, automatiquement |
| Action humaine par PR | Oui, à chaque fois | Aucune | Aucune |
| Mise en route | — | Installé et démarré une fois | Installé et démarré une fois |
| Sens de la communication | — | Le runner demande du travail à GitHub | L'agent interroge GitHub |

Un runner auto-hébergé ne reçoit pas non plus de connexion entrante : il interroge GitHub pour savoir s'il a du travail. L'agent fonctionne de la même manière. La seule différence est que le déploiement ne se voit pas dans l'onglet Actions. Deux réglages la suppriment :

1. **L'agent rend compte à GitHub.** Il passe par l'API Deployments de GitHub : la PR affiche « Deployed to pr-12 » avec un lien vers l'URL de la preview, et l'historique des déploiements apparaît dans l'onglet Environments du dépôt. Visuellement, on ne le distingue pas d'un CD classique.
2. **L'agent démarre tout seul.** Il tourne comme un service qui redémarre automatiquement, par exemple un conteneur avec une politique de redémarrage. Rien n'est à relancer à la main, même après un redémarrage du PC.

## 5. Couverture du socle et de M4

| Exigence | Couverture | Comment |
|---|---|---|
| **S1** · Cluster et environnements | ✅ | 3 managers justifiés, stack paramétrée, répartiteur + Traefik, base et Redis par environnement, limites de ressources |
| **S2** · Images et tests | ✅ | Dockerfiles multi-étapes non root, tests d'intégration chez GitHub avec PostgreSQL et Redis, 3 tests ajoutés |
| **S3** · CI/CD | ✅ sous réserve | Preview et URL en commentaire, mise à jour, nettoyage complet, versions, `main` protégée, images par digest, déploiements visibles dans GitHub via l'API Deployments. Réserve : accord du prof sur le modèle pull |
| **S4** · Résilience | ✅ | Répliques, healthchecks, arrêt propre, 0 erreur sous ruée, rollback, perte d'un nœud contournée |
| **S5** · Sécurité | ✅✅ | Pas de runner sur le PC, previews confinées, secrets par environnement, défauts de l'appli corrigés, scans, actions épinglées |
| **S6** · Infra versionnée | ✅✅ | Terraform, scripts, stacks et agent dans Git, passés par des PR |
| **M4** | ✅ | Nœuds et Swarm en code rejouable, tflint et trivy, `plan` en commentaire, nœud remplacé sous ruée, temps de reconstruction mesuré |

## 6. Limites et risques assumés

1. Un seul PC physique : la haute disponibilité est simulée.
2. « Tout a brûlé » = les 3 nœuds. Le registre, l'agent et l'état Terraform vivent sur le PC.
3. Les nœuds Docker-in-Docker sont en mode privilégié : isolation plus faible qu'une VM.
4. Les données de la base sont perdues lors d'une reconstruction complète, sauf à ajouter une sauvegarde légère.
5. La base de production est sur un seul nœud.
6. Remplacer un manager ouvre une fenêtre sans tolérance aux pannes.
7. Tous les nœuds sont managers : un nœud compromis contrôle le cluster.
8. L'agent consulte GitHub à intervalle fixe, son jeton est sur le PC (portée minimale, hors de Git).
9. Le code des previews n'est pas relu mais s'exécute, confiné.
10. Dépôt public : PR de forks possibles, filtrées par l'agent.
