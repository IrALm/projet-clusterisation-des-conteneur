output "nodes" {
  description = "Nom Swarm => adresse IP sur le réseau du lab."
  value       = local.nodes
}

output "node_containers" {
  description = "Noms des conteneurs à utiliser avec « docker exec »."
  value       = [for c in docker_container.node : c.name]
}

output "lb_stats" {
  value = "http://127.0.0.1:8404/"
}
