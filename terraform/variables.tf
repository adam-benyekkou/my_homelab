variable "hcloud_token" {
  description = "Token API Hetzner Cloud (via TF_VAR_hcloud_token)"
  type        = string
  sensitive   = true
}

variable "location" {
  description = "Datacenter Hetzner"
  type        = string
  default     = "nbg1"
}

variable "server_type" {
  description = "Type de serveur"
  type        = string
  default     = "cpx42"
}

variable "enable_firewall" {
  description = "Créer et attacher un firewall Hetzner"
  type        = bool
  default     = false
}

variable "allowed_inbound_tcp" {
  description = "Ports TCP entrants autorisés (IPv4 et IPv6)"
  type        = list(number)
  default     = [22, 80, 443, 2222, 8210]
}

variable "enable_delete_protection" {
  description = "Protection contre la suppression du serveur"
  type        = bool
  default     = true
}

variable "enable_rebuild_protection" {
  description = "Protection contre le rebuild du serveur"
  type        = bool
  default     = true
}
