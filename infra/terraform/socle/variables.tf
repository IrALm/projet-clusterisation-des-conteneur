variable "docker_host" {
  description = "Démon Docker du PC. Docker Desktop sous Windows : npipe. Linux ou WSL : unix:///var/run/docker.sock."
  type        = string
  default     = "npipe:////./pipe/docker_engine"
}

variable "network_name" {
  description = "Nom du réseau du lab, repris par la couche cluster."
  type        = string
  default     = "lp-lab"
}

variable "subnet" {
  description = "Sous-réseau du lab. .1 passerelle, .4 répartiteur, .5 registre, .11 à .13 nœuds."
  type        = string
  default     = "172.30.0.0/24"
}

variable "registry_image" {
  description = "Image du registre, version figée."
  type        = string
  default     = "registry:2.8.3"
}
