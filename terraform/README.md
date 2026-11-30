# Terraform – Hetzner (cavydevautomate)

Config import-first du serveur Hetzner existant (id `116825470`, cpx42, debian-13, nbg1, IPv4 `46.224.199.225`). Ne jamais recréer le serveur.

## Token

Fourni par l'environnement, jamais dans un fichier :

```bash
export TF_VAR_hcloud_token="..."   # token stocké dans le gestionnaire de secrets
```

## Utilisation

```bash
terraform init
terraform plan      # le bloc import rattache le serveur 116825470 au state
terraform apply
```

L'import est déclaré dans `main.tf` (`import { to = hcloud_server.vps, id = "116825470" }`) : le premier `plan`/`apply` l'exécute. Vérifier que le plan n'annonce ni destroy ni replace.

## Notes

- Le state est local (`terraform.tfstate`) : à ne jamais commiter (voir `.gitignore`).
- Le firewall est optionnel (`enable_firewall`, `false` par défaut).
- DNS `cavydev.com` : géré chez Cloudflare, hors scope Terraform.
- `ssh_keys` : à ajouter au resource uniquement pour un rebuild futur (ignoré dans `lifecycle`).
