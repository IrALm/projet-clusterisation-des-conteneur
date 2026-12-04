# Couche « cluster » : ce qu'on peut détruire et recréer à volonté.
#   - les 3 nœuds Docker-in-Docker, futurs managers Swarm ;
#   - le répartiteur HAProxy, seul point d'entrée HTTP depuis le PC.
# Le réseau et le registre viennent de la couche « socle », appliquée avant.

terraform {
  required_version = ">= 1.6"

  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.6"
    }
  }
}

provider "docker" {
  host = var.docker_host
}

# Le réseau est créé par la couche socle : ici on ne fait que le lire.
data "docker_network" "lab" {
  name = var.network_name
}

locals {
  subnet = tolist(data.docker_network.lab.ipam_config)[0].subnet

  # Nom du nœud dans le Swarm => adresse IP fixe sur le réseau du lab.
  # Les IP fixes gardent l'adresse Swarm et la config du répartiteur stables,
  # même quand un nœud est remplacé.
  nodes = {
    manager1 = cidrhost(local.subnet, 11)
    manager2 = cidrhost(local.subnet, 12)
    manager3 = cidrhost(local.subnet, 13)
  }
}

resource "docker_image" "dind" {
  name         = var.dind_image
  keep_locally = true
}

resource "docker_container" "node" {
  for_each = local.nodes

  name       = "lp-${each.key}"
  hostname   = each.key
  image      = docker_image.dind.image_id
  privileged = true # obligatoire pour Docker-in-Docker (limite assumée, voir BILAN-CHOIX §6)
  restart    = "unless-stopped"
  memory     = var.node_memory_mb
  # Sans swap. Le fixer évite aussi que Terraform voie une différence à chaque
  # relance (Docker mettrait sinon 2 fois la mémoire par défaut).
  memory_swap = var.node_memory_mb

  # Le démon du nœud n'écoute que sur son socket unix : aucun port TCP n'est
  # ouvert, on le pilote avec « docker exec ». On n'utilise pas le script
  # d'entrée de l'image (dockerd-entrypoint.sh), qui ajoute toujours un port
  # TCP (2375 sans TLS). On refait seulement ce qu'il faisait d'utile :
  #   - effacer les fichiers PID d'une exécution précédente, sinon un nœud
  #     arrêté puis redémarré (panne simulée) refuse de repartir ;
  #   - lancer « dind », qui prépare les cgroups, puis dockerd.
  # init = true : un vrai processus init en PID 1, qui récupère les zombies.
  env  = ["DOCKER_TLS_CERTDIR="]
  init = true
  entrypoint = [
    "sh", "-c",
    "rm -f /var/run/docker.pid /var/run/docker/containerd/containerd.pid && exec dind dockerd \"$@\"",
    "--",
  ]

  command = [
    "--host=unix:///var/run/docker.sock",
    "--insecure-registry=registry:5000",
  ]

  networks_advanced {
    name         = data.docker_network.lab.name
    ipv4_address = each.value
  }

  # /var/lib/docker est un volume anonyme déclaré par l'image :
  # il survit à un arrêt (panne simulée) et disparaît avec le conteneur.
  # Remplacer un nœud avec « terraform apply -replace » donne donc un nœud neuf.
}

resource "docker_image" "haproxy" {
  name         = var.haproxy_image
  keep_locally = true
}

resource "docker_container" "lb" {
  name    = "lp-lb"
  image   = docker_image.haproxy.image_id
  restart = "unless-stopped"

  networks_advanced {
    name         = data.docker_network.lab.name
    ipv4_address = cidrhost(local.subnet, 4)
  }

  # Trafic web : app.localhost, pr-N.localhost.
  ports {
    internal = 80
    external = var.http_port
    ip       = "127.0.0.1"
  }

  # Page de statistiques : état de chaque nœud vu par le répartiteur.
  ports {
    internal = 8404
    external = 8404
    ip       = "127.0.0.1"
  }

  upload {
    file    = "/usr/local/etc/haproxy/haproxy.cfg"
    content = templatefile("${path.module}/../../haproxy/haproxy.cfg.tftpl", { nodes = local.nodes })
  }

  depends_on = [docker_container.node]
}
