# Couche « socle » : ce qui doit survivre à la reconstruction des nœuds.
#   - le réseau du lab, partagé par les nœuds, le registre et le répartiteur ;
#   - le registre local, d'où les nœuds tirent les images.
# Détruire la couche « cluster » ne touche à rien de tout ça.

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

resource "docker_network" "lab" {
  name   = var.network_name
  driver = "bridge"

  ipam_config {
    subnet  = var.subnet
    gateway = cidrhost(var.subnet, 1)
  }
}

resource "docker_image" "registry" {
  name         = var.registry_image
  keep_locally = true
}

# Les images poussées sont stockées dans ce volume nommé :
# elles survivent à la recréation du conteneur du registre.
resource "docker_volume" "registry" {
  name = "lp-registry-data"
}

resource "docker_container" "registry" {
  name    = "lp-registry"
  image   = docker_image.registry.image_id
  restart = "unless-stopped"

  env = ["REGISTRY_STORAGE_DELETE_ENABLED=true"]

  networks_advanced {
    name         = docker_network.lab.name
    ipv4_address = cidrhost(var.subnet, 5)
    aliases      = ["registry"]
  }

  # Publié uniquement sur la boucle locale du PC : on y pousse depuis le PC,
  # personne d'autre sur le réseau ne peut y accéder.
  ports {
    internal = 5000
    external = 5000
    ip       = "127.0.0.1"
  }

  volumes {
    volume_name    = docker_volume.registry.name
    container_path = "/var/lib/registry"
  }
}
