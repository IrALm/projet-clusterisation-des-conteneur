#!/usr/bin/env bash
# Détruit les nœuds et le répartiteur (« tout a brûlé »).
# Le réseau et le registre, avec ses images, sont conservés.
#   --all : détruit aussi le socle (réseau et registre ; le volume d'images est supprimé).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

destroy() {
  echo "==> Terraform : destruction de la couche $1"
  ( cd "$ROOT/infra/terraform/$1" \
    && terraform init -input=false >/dev/null \
    && terraform destroy -input=false -auto-approve )
}

destroy cluster
if [ "${1:-}" = "--all" ]; then
  destroy socle
fi
