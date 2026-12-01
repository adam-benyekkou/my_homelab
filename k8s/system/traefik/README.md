# Traefik in-cluster (namespace `traefik`)

Traefik déployé **dans k3s** par ArgoCD (Application `system-traefik`), à côté du
Traefik **Docker** qui reste l'entrée publique. Ce README explique le pourquoi
des ports et le plan de bascule finale.

## Version épinglée

| Élément | Valeur |
|---|---|
| Chart Helm | `traefik` **42.4.3** (appVersion **v3.7.20**) |
| Repo chart | `https://traefik.github.io/charts` |
| Namespace | `traefik` |
| Application ArgoCD | `system-traefik` (project `default`) |

`targetRevision: 42.4.3` est volontaire : les mises à jour de chart doivent
passer par un commit, pas par un `latest`.

## Pourquoi 8080 / 8443 et pas 80 / 443

Le serveur a **déjà** un Traefik Docker (`stacks/traefik`) qui :

- écoute 80/443 sur l'hôte,
- porte les certificats Let's Encrypt (`acme.json`),
- sert tous les vhosts actuels (`*.cavydev.com`, blog, dashboard…).

Deux processus ne peuvent pas bind le même port hôte. Tant que le Traefik
Docker est le point d'entrée public, le Traefik in-cluster doit donc vivre sur
d'autres ports :

| Service in-cluster | Port conteneur | Port hôte (svclb) | Usage |
|---|---|---|---|
| `web` | 8000 | **8080** | HTTP des routes Kubernetes |
| `websecure` | 8443 | **8443** | entrée TLS désactivée pour l'instant |

`service.type: LoadBalancer` : k3s garde `servicelb` (klipper-lb) actif
(`--disable traefik` ne le désactive pas) et publie 8080/8443 sur l'hôte via des
pods `svclb-traefik-*`.

TLS : `ports.websecure.http.tls.enabled: false`. Aucun ACME, aucun
cert-manager, aucun certificat dans cette phase — le TLS public est assuré par
le Traefik Docker. Le port 8443 sert donc à valider le routage, pas à servir du
HTTPS de production.

## Admission webhook : ce que dit le chart 42.x

Le chart Traefik **ne fournit plus de mutating admission webhook** : vérifié
dans `values.yaml` et `templates/` des charts **42.4.3** et **37.2.0** (seul
subsiste le webhook de Traefik Hub, `hub.apimanagement.admission`, hub
désactivé ici). La validation des CRD est portée par le schéma OpenAPI des CRD
(`crds/`), pas par un webhook. Il n'y a donc **rien à activer** : une clé
`admissionWebhooks.*` dans des values modernes est ignorée par le chart.

## Décision assumée : pas de double point d'entrée public

8080/8443 **ne doivent pas** être joignables depuis Internet : ufw est en
`deny incoming` par défaut et rien n'ouvre ces ports. Vérification externe
faite avec check-host.net (voir le rapport de migration). Attention : un
`curl http://46.224.199.225:8080/` **depuis le serveur** ne prouve rien — l'IP
publique est sur `eth0/32`, la route part en `local dev lo` et le paquet ne
sort jamais de l'hôte.

## Plan de bascule finale (phase ultérieure)

1. Router le trafic public vers le Traefik in-cluster : dans le Traefik Docker,
   remplacer les routeurs par un reverse-proxy unique vers
   `http://<svc-traefik>:8080` (ou `https://…:8443`), en gardant le TLS Docker.
2. Ou, plus radical : arrêter le Traefik Docker, publier le Traefik in-cluster
   sur 80/443 (`exposedPort: 80 / 443`), installer cert-manager + un
   `certificatesResolvers` ACME, et migrer `acme.json`.
3. Dans les deux cas : supprimer ce couplage de ports, mettre à jour
   `values.yaml`, et vérifier par check-host.net avant/après.

Aucune de ces étapes n'est faite ici : c'est une décision d'Adam, elle coupe
l'accès aux vhosts existants.

## Vérifier

```bash
export KUBECONFIG=/home/hermes/.kube/config
kubectl -n argocd get application system-traefik           # Synced / Healthy
kubectl -n traefik get pods,svc
ss -tln | grep -E ':8080|:8443'
curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8080/   # 404 = Traefik répond
```
