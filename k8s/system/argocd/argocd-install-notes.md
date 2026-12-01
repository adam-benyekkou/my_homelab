# ArgoCD — installation et notes d'exploitation

## Version installée

| Élément | Valeur |
|---|---|
| Version ArgoCD | **v3.6.3** (dernière stable au 2026-12-01, publiée le 2026-11-24) |
| Manifeste | `install.yaml`, copie **verbatim** de `https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.3/manifests/install.yaml` |
| SHA-256 du fichier | `22b404352546b3bd000cd8354de793e8ca748fc8f3b2798cefe397dc4cafef27` |
| Taille | 2 117 024 octets / 37 260 lignes / 60 objets Kubernetes |
| Namespace | `argocd` (créé avant l'apply : `install.yaml` ne contient pas l'objet Namespace) |
| Images | `quay.io/argoproj/argocd:v3.6.3`, `ghcr.io/dexidp/dex:v2.46.0`, `public.ecr.aws/docker/library/redis:8.10.1-alpine` |

### Pourquoi v3.6.3 et pas v2.14/v2.15

La consigne initiale mentionnait `v2.14.11` « ou la dernière 2.14.x/2.15.x ».
Constat au 2026-12-01 :

- **2.15 n'existe pas** : `https://raw.githubusercontent.com/argoproj/argo-cd/v2.15.4/manifests/install.yaml` → HTTP **404** ;
- `v2.14.11` existe encore (HTTP 200, 1 424 681 octets) mais la branche 2.14
  est **EOL** (plus de correctifs de sécurité) ;
- la dernière stable publiée est **v3.6.3**, avec les branches maintenues
  3.6 / 3.5 / 3.4.

Installer une 2.14 EOL sur un cluster fraîchement monté n'a aucun intérêt :
le manifeste retenu est donc **v3.6.3**, version stable courante. Le pin reste
strict (`install.yaml` versionné dans ce dépôt, jamais `curl | kubectl apply`
depuis `stable`).

## Installation réelle (déjà faite)

```bash
export KUBECONFIG=/home/hermes/.kube/config
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f k8s/system/argocd/install.yaml
kubectl -n argocd rollout status deploy/argocd-server --timeout=180s
kubectl -n argocd get pods
```

## Accès (ClusterIP par défaut : port-forward obligatoire)

`argocd-server` est un Service **ClusterIP** : rien n'est exposé sur l'hôte.
Commande d'accès pour Adam :

```bash
# terminal 1
kubectl -n argocd port-forward svc/argocd-server 8099:80
# terminal 2 (navigateur)
#   http://localhost:8099
```

Le mot de passe initial de `admin` est dans
`kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`
— à changer immédiatement après la première connexion, et **jamais** dans un
rapport ni dans ce dépôt.

Exposition publique : **non décidée**. La voie propre est une route Traefik
Docker → `port-forward`/socat, ou l'exposition via le Traefik in-cluster une
fois la bascule des ports faite. À trancher par Adam.

`argocd` CLI n'est pas installé sur le serveur ; tout passe par `kubectl`.

## Accès au dépôt Git

Le dépôt `adam-benyekkou/my_homelab` est **public** : ArgoCD peut cloner en
anonyme. Un credential est malgré tout configuré (token GitHub, scope `repo`)
pour ne pas dépendre de la visibilité et éviter le rate-limit anonyme :

```bash
kubectl -n argocd create secret generic argocd-repo-github \
  --from-literal=type=git \
  --from-literal=url=https://github.com/adam-benyekkou/my_homelab.git \
  --from-literal=username=adam-benyekkou \
  --from-literal=password="$GITHUB_TOKEN"
kubectl -n argocd label secret argocd-repo-github \
  argocd.argoproj.io/secret-type=repository
```

Le token vit **uniquement** dans le Secret du cluster : il n'est jamais écrit
dans ce dépôt (voir `repo-secret.example.yaml`, valeurs factices).

## Ordre de reprise après une réinstallation

1. `kubectl apply -f k8s/system/argocd/install.yaml`
2. recréer le Secret de dépôt (commande ci-dessus)
3. `kubectl apply -f k8s/system/traefik/application.yaml`
4. `kubectl -n argocd get application system-traefik -w`

Les Applications vivent dans `k8s/system/<composant>/application.yaml` — la
racine app-of-apps viendra quand les apps du lot 1 arriveront (phase 2).
