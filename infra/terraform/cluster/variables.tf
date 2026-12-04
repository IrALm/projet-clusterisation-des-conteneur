variable "docker_host" {
  description = "Démon Docker du PC. Docker Desktop sous Windows : npipe. Linux ou WSL : unix:///var/run/docker.sock."
  type        = string
  default     = "npipe:////./pipe/docker_engine"
}

variable "network_name" {
  description = "Réseau créé par la couche socle."
  type        = string
  default     = "lp-lab"
}

variable "dind_image" {
  description = "Image des nœuds, alignée sur la version de Docker du PC."
  type        = string
  default     = "docker:28.5.1-dind"
}

variable "haproxy_image" {
  description = "Image du répartiteur."
  type        = string
  default     = "haproxy:3.0-alpine"
}

variable "node_memory_mb" {
  description = "Mémoire maximale de chaque nœud, en Mo."
  type        = number
  default     = 2560
}

variable "http_port" {
  description = "Port HTTP du PC qui reçoit le trafic web."
  type        = number
  default     = 80
}
