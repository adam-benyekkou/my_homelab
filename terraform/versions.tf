terraform {
  required_version = ">= 1.5.0" # bloc import requis (1.5+)

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.59"
    }
  }
}

# Token fourni par l'env TF_VAR_hcloud_token (jamais en fichier)
provider "hcloud" {
  token = var.hcloud_token
}
