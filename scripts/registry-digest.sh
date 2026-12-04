#!/usr/bin/env bash
# Affiche le digest d'une image tel que le registre local l'a enregistré.
#   ./scripts/registry-digest.sh test/whoami v1   ->   sha256:...
# À utiliser pour déployer « registry:5000/<dépôt>@<digest> ».
# Ne pas prendre le digest affiché par « docker inspect » sur le PC : Docker
# Desktop peut réécrire le manifeste au moment du push, le digest change.
set -euo pipefail

repo=${1:?usage: registry-digest.sh <dépôt> <tag>}
tag=${2:?usage: registry-digest.sh <dépôt> <tag>}

curl -fsSI \
  -H "Accept: application/vnd.oci.image.index.v1+json" \
  -H "Accept: application/vnd.oci.image.manifest.v1+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.list.v2+json" \
  -H "Accept: application/vnd.docker.distribution.manifest.v2+json" \
  "http://localhost:5000/v2/${repo}/manifests/${tag}" \
  | awk 'tolower($1) == "docker-content-digest:" { print $2 }' | tr -d '\r'
