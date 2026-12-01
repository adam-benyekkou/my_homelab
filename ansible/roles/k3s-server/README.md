# k3s-server

Versionne l'installation **k3s single-node déjà présente** sur
`serveradamautomate` (v1.37.2+k3s1, service `k3s.service`). Ce rôle ne
réinstalle rien si `/usr/local/bin/k3s` existe : sur le serveur actuel, un run
doit être **no-op**.

## Ce que fait le rôle

1. `curl` (prérequis du script officiel).
2. Installation par le script officiel **uniquement si `/usr/local/bin/k3s`
   est absent**, avec exactement `server --disable traefik` et
   `INSTALL_K3S_VERSION` épinglé (`k3s_version`).
3. État du service systemd (`started` + `enabled`) — l'unité est celle créée
   par le script, elle n'est **jamais réécrite** par Ansible.
4. Kubeconfig non-root : `~/.kube` en `0700`, `~/.kube/config` en `0600`,
   copies conformes de `/etc/rancher/k3s/k3s.yaml` pour `cavydev` et `hermes`.
5. Bloc `# BEGIN/END K3S-KUBECONFIG` dans les `~/.bashrc` (idempotent par
   marker via `blockinfile`).

## Pourquoi `--disable traefik`

Le Traefik **Docker** d'Adam garde 80/443 et les certificats Let's Encrypt.
Le Traefik **in-cluster** (déployé par ArgoCD, voir `k8s/system/traefik`)
n'écoute que 8080/8443 pour ne pas entrer en conflit. `--disable traefik`
laisse aussi `servicelb` (klipper-lb) en place, qui fournit l'IP du Service
`LoadBalancer` de Traefik in-cluster.

## Variables utiles

| Variable | Défaut | Rôle |
|---|---|---|
| `k3s_version` | `v1.37.2+k3s1` | version épinglée (`INSTALL_K3S_VERSION`) |
| `k3s_disable` | `["traefik"]` | composants embarqués désactivés |
| `k3s_kubeconfig_users` | `[cavydev, hermes]` | comptes recevant le kubeconfig |

## Vérifier sans appliquer

```bash
cd /opt/infrastructure
ansible-playbook playbooks/system.yml --syntax-check
ansible-playbook playbooks/system.yml --check --diff --limit local_server
```

`site.yml` importe `maintenance.yml` (dist-upgrade + reboot éventuel) : ne
jamais le lancer en `--check` pour valider ce rôle, utiliser `system.yml`.

## Mise à jour de k3s

Non automatisée : changer `k3s_version` puis relancer l'installateur est une
opération planifiée (cordon/drain, redémarrage de l'API). Le rôle signale
simplement l'écart de version en `debug` (jamais `changed`).
