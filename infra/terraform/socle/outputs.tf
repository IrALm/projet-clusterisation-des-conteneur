output "network_name" {
  value = docker_network.lab.name
}

output "registry_push" {
  description = "Adresse où pousser depuis le PC."
  value       = "localhost:5000"
}

output "registry_pull" {
  description = "Adresse où les nœuds tirent les images."
  value       = "registry:5000"
}
