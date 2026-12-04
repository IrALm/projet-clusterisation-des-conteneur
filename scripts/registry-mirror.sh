#!/usr/bin/env bash
# Copie une image publique dans le registre local et affiche la référence
# à déployer, par digest :
#   ./scripts/registry-mirror.sh traefik:v3.6.2
#   -> registry:5000/mirror/traefik@sha256:...
# Rejouable : si le registre a déjà ce tag, rien n'est téléchargé.
# Le cluster ne tire que du registre local : pas de limite Docker Hub, et une
# reconstruction reste possible même si Docker Hub est indisponible.
set -euo pipefail

src=${1:?usage: registry-mirror.sh <image:tag>}
name=${src%:*}
tag=${src##*:}
[ "$name" != "$src" ] || { echo "ERREUR : préciser un tag exact, jamais latest" >&2; exit 1; }
[ "$tag" != "latest" ] || { echo "ERREUR : latest est interdit" >&2; exit 1; }

repo="mirror/${name}"
here="$(cd "$(dirname "$0")" && pwd)"

digest=$("$here/registry-digest.sh" "$repo" "$tag" 2>/dev/null || true)
if [ -z "$digest" ]; then
  docker pull -q --platform linux/amd64 "$src" >&2
  docker tag "$src" "localhost:5000/${repo}:${tag}"
  docker push -q "localhost:5000/${repo}:${tag}" >&2
  digest=$("$here/registry-digest.sh" "$repo" "$tag")
fi

echo "registry:5000/${repo}@${digest}"
