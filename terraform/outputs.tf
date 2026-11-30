output "server_ip" {
  description = "IPv4 publique du serveur"
  value       = hcloud_server.vps.ipv4_address
}

output "server_status" {
  description = "Statut du serveur"
  value       = hcloud_server.vps.status
}
