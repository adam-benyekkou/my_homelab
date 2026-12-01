# k8s/ — le cluster k3s en GitOps

Tout ce qui tourne **dans** k3s est décrit ici et appliqué par ArgoCD. Les
conteneurs Docker historiques restent dans `stacks/` : les deux mondes
coexistent pendant la migration, ils ne se partagent aucun port public.

```
k8s/
├── system/                     # socle : ce qui fait tourner le cluster
│   ├── argocd/                 # install.yaml pinnée (v3.6.3) + notes
│   └── traefik/                # Application ArgoCD + values (8080/8443)
└── apps/                       # applications métier (phase 2 — vide)
```

## Règles

- **Versions pinnées, toujours.** Pas de `stable`, pas de `latest` : un
  manifeste ou un chart bouge par un commit relu, jamais par un `pull`.
- **Aucun secret en clair** dans ce dossier. Les Secrets se créent par
  `kubectl create secret …` (les exemples ne portent que des placeholders).
- **Un namespace par composant** (`argocd`, `traefik`, …) pour que
  l'ownership ArgoCD et le `prune` restent lisibles.
- Une Application par composant, vivant à côté de son composant
  (`k8s/system/<composant>/application.yaml`). La racine app-of-apps viendra
  avec le lot 1.

## Amorçage d'un cluster neuf

```bash
export KUBECONFIG=$HOME/.kube/config
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f k8s/system/argocd/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=180s
# puis le Secret de dépôt (voir k8s/system/argocd/argocd-install-notes.md)
kubectl apply -f k8s/system/traefik/application.yaml
```

## Contexte de la migration

- k3s v1.37.2+k3s1, single-node, `--disable traefik`, installé et versionné
  par le rôle Ansible `k3s-server` (`ansible/roles/k3s-server`).
- Traefik **Docker** garde 80/443 et Let's Encrypt ; le Traefik **in-cluster**
  écoute 8080/8443. Bascule finale : `k8s/system/traefik/README.md`.
