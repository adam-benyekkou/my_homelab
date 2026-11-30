# Le serveur existe déjà : import-first, jamais de recréation
import {
  to = hcloud_server.vps
  id = "116825470"
}

resource "hcloud_server" "vps" {
  name        = "cavydevautomate"
  server_type = var.server_type
  image       = "debian-13"
  location    = var.location

  delete_protection  = var.enable_delete_protection
  rebuild_protection = var.enable_rebuild_protection

  # ssh_keys volontairement omis (à ajouter seulement pour un rebuild futur)
  lifecycle {
    ignore_changes = [image, ssh_keys, user_data]
  }
}

# Firewall optionnel, désactivé par défaut
resource "hcloud_firewall" "vps" {
  count = var.enable_firewall ? 1 : 0
  name  = "cavydevautomate-fw"

  # Une règle par port
  dynamic "rule" {
    for_each = toset([for p in var.allowed_inbound_tcp : tostring(p)])
    content {
      direction  = "in"
      protocol   = "tcp"
      port       = rule.value
      source_ips = ["0.0.0.0/0", "::/0"]
    }
  }
}

resource "hcloud_firewall_attachment" "vps" {
  count       = var.enable_firewall ? 1 : 0
  firewall_id = hcloud_firewall.vps[0].id
  server_ids  = [hcloud_server.vps.id]
}
