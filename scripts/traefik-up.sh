#!/usr/bin/env bash
# Déploie Traefik sur le Swarm. Rejouable : relancer ne change rien.
#   1. crée le réseau overlay « proxy » s'il manque ;
#   2. crée le secret du tableau de bord s'il manque (mot de passe dans .secrets/) ;
#   3. copie l'image Traefik dans le registre local ;
#   4. déploie la stack et attend qu'elle soit en place.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TRAEFIK_VERSION="v3.6.2"
SECRET_NAME="traefik_dashboard_users"
PASSWORD_FILE="$ROOT/.secrets/traefik-dashboard-password"
DASHBOARD_USER="admin"

# Trouve un manager joignable pour piloter le Swarm.
manager=""
for n in manager1 manager2 manager3; do
  if [ "$(docker exec "lp-$n" docker info --format '{{.Swarm.ControlAvailable}}' 2>/dev/null)" = "true" ]; then
    manager="lp-$n"; break
  fi
done
[ -n "$manager" ] || { echo "ERREUR : aucun manager joignable, lancer cluster-up.sh"; exit 1; }
on() { docker exec "$manager" docker "$@"; }

echo "==> Réseau proxy"
if on network inspect proxy >/dev/null 2>&1; then
  echo "    déjà présent"
else
  on network create --driver overlay --attachable proxy >/dev/null
  echo "    créé"
fi

echo "==> Secret $SECRET_NAME"
if on secret inspect "$SECRET_NAME" >/dev/null 2>&1; then
  echo "    déjà présent"
else
  if [ ! -s "$PASSWORD_FILE" ]; then
    mkdir -p "$(dirname "$PASSWORD_FILE")"
    # On lit d'abord un bloc fini d'aléa : « tr < /dev/urandom | head » ferait
    # sortir tr en erreur (SIGPIPE), ce qui arrête le script avec pipefail.
    pw=$(LC_ALL=C tr -dc 'A-Za-z0-9' < <(head -c 1024 /dev/urandom))
    printf '%s' "${pw:0:24}" >"$PASSWORD_FILE"
    echo "    mot de passe généré dans .secrets/ (ignoré par Git)"
  fi
  # Empreinte bcrypt calculée par l'outil officiel d'Apache, dans un conteneur jetable.
  users=$(docker run --rm httpd:2.4-alpine htpasswd -nbB "$DASHBOARD_USER" "$(cat "$PASSWORD_FILE")" | tr -d '\r\n')
  printf '%s\n' "$users" | docker exec -i "$manager" docker secret create "$SECRET_NAME" - >/dev/null
  echo "    créé"
fi

echo "==> Image Traefik dans le registre local"
image=$("$ROOT/scripts/registry-mirror.sh" "traefik:${TRAEFIK_VERSION}")
echo "    $image"

echo "==> Déploiement de la stack traefik"
docker exec -i -e TRAEFIK_IMAGE="$image" "$manager" \
  docker stack deploy --detach=false --quiet -c - traefik \
  <"$ROOT/infra/traefik/traefik-stack.yml"

on service ls --filter name=traefik_
