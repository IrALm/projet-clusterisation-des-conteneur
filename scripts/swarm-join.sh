#!/usr/bin/env bash
# Forme le Swarm de 3 managers à partir des nœuds créés par Terraform.
# Rejouable : chaque action vérifie d'abord l'état, relancer ne change rien.
#
#   1. attend que le démon Docker de chaque nœud réponde ;
#   2. trouve un manager actif, sinon initialise le Swarm sur manager1 ;
#   3. retire les anciennes entrées d'un nœud remplacé (statut Down) ;
#   4. fait rejoindre en manager chaque nœud qui n'est pas dans le Swarm ;
#   5. pose les étiquettes de placement des bases (production, previews).
set -euo pipefail

NODES=(manager1 manager2 manager3)
PREFIX="lp-"                 # nom du conteneur = lp-<nom du nœud>
DB_NODE="manager1"           # nœud qui porte la base de production
PREVIEW_DB_NODE="manager3"   # nœud qui porte les bases des previews
# manager2 ne porte aucune base : c'est lui qu'on remplace pour la preuve M4.

# Exécute une commande docker dans un nœud.
on() { local n=$1; shift; docker exec "${PREFIX}${n}" docker "$@"; }
swarm_state() { on "$1" info --format '{{.Swarm.LocalNodeState}}'; }
is_manager()  { [ "$(on "$1" info --format '{{.Swarm.ControlAvailable}}')" = "true" ]; }

echo "==> Attente des démons Docker des nœuds"
for n in "${NODES[@]}"; do
  for _ in $(seq 1 60); do
    on "$n" info >/dev/null 2>&1 && break
    sleep 1
  done
  on "$n" info >/dev/null 2>&1 || { echo "ERREUR : le démon de $n ne répond pas"; exit 1; }
  echo "    $n prêt"
done

echo "==> Recherche d'un manager actif"
leader=""
for n in "${NODES[@]}"; do
  if [ "$(swarm_state "$n")" = "active" ] && is_manager "$n"; then
    leader=$n; break
  fi
done

if [ -z "$leader" ]; then
  echo "    aucun Swarm : initialisation sur manager1"
  on manager1 swarm init --advertise-addr eth0 >/dev/null
  leader=manager1
else
  echo "    Swarm existant, piloté depuis $leader"
fi

token=$(on "$leader" swarm join-token -q manager)
addr=$(on "$leader" info --format '{{.Swarm.NodeAddr}}'):2377

for n in "${NODES[@]}"; do
  state=$(swarm_state "$n")
  if [ "$state" = "active" ]; then
    echo "==> $n : déjà dans le Swarm"
    continue
  fi

  # Un nœud recréé porte le même nom que l'ancien. Ce nœud-ci n'est pas dans
  # le Swarm : toute entrée à son nom est donc l'ancienne, quel que soit son
  # statut (Swarm met du temps à la voir « Down »). Si on la laissait, le Swarm
  # compterait 4 managers dont un fantôme : la majorité passerait à 3 sur 4,
  # et la moindre panne suivante ferait perdre le quorum.
  while read -r id host; do
    [ "$host" = "$n" ] || continue
    echo "==> $n : retrait de l'ancienne entrée $id"
    on "$leader" node demote "$id" >/dev/null 2>&1 || true
    on "$leader" node rm --force "$id" >/dev/null
  done < <(on "$leader" node ls --format '{{.ID}} {{.Hostname}}')

  # Un nœud dans un état intermédiaire (pending, error) repart de zéro.
  if [ "$state" != "inactive" ]; then
    on "$n" swarm leave --force >/dev/null 2>&1 || true
  fi

  echo "==> $n : rejoint le Swarm en manager"
  on "$n" swarm join --token "$token" "$addr" >/dev/null
done

label() { # label <nœud> <clé>
  echo "==> Étiquette $2=true sur $1"
  if on "$leader" node inspect "$1" --format "{{ index .Spec.Labels \"$2\" }}" | grep -qx true; then
    echo "    déjà posée"
  else
    on "$leader" node update --label-add "$2=true" "$1" >/dev/null
    echo "    posée"
  fi
}
label "$DB_NODE" lastpair.db
label "$PREVIEW_DB_NODE" lastpair.preview-db

echo
on "$leader" node ls
