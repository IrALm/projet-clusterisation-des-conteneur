#!/usr/bin/env bash
# Le cluster en une commande : socle, puis nœuds et répartiteur, puis Swarm,
# puis Traefik.
# Rejouable : sur un cluster déjà en place, rien ne change.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
start=$(date +%s)

apply() {
  echo "==> Terraform : couche $1"
  ( cd "$ROOT/infra/terraform/$1" \
    && terraform init -input=false >/dev/null \
    && terraform apply -input=false -auto-approve )
}

apply socle
apply cluster
"$ROOT/scripts/swarm-join.sh"
"$ROOT/scripts/traefik-up.sh"

echo
echo "Cluster prêt en $(( $(date +%s) - start )) s"
echo "Statistiques du répartiteur : http://127.0.0.1:8404/"
