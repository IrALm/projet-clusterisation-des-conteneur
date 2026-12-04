#!/bin/sh
# Lance nginx et retarde son arrêt, pour une mise à jour sans erreur.
#
# Sans ça, nginx cesse d'accepter des connexions dès le signal d'arrêt, alors
# que Traefik lui en envoie encore pendant 2 à 5 s. Mesuré à l'étape 6 :
# 3 erreurs 502 pendant une mise à jour du front.
#
# À la réception de SIGTERM :
#   1. /healthz répond 503 : Traefik retire cette réplique (contrôle toutes les 2 s) ;
#   2. nginx continue de servir pendant DRAIN_SECONDS ;
#   3. nginx s'arrête proprement (SIGQUIT : il termine les requêtes en cours).
nginx -g 'daemon off;' &
pid=$!

drain() {
  touch /tmp/draining
  sleep "${DRAIN_SECONDS:-8}"
  kill -QUIT "$pid"
}
trap drain TERM INT

# Le premier « wait » est interrompu par le signal ; le second attend la fin de nginx.
wait "$pid"
wait "$pid"
