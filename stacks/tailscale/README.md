# tailscale — nœud d'ancrage du tailnet (VPS)

Rôle : nœud Tailscale permanent sur le VPS public, point d'ancrage du tailnet privé
(`hermes-vps`). Il sert de présence stable dans le tailnet ; le but aval est un mesh
gaming PC fixe (hôte Sunlight) <-> PC portable (client Moonlight), qui se parlent en
peer-to-peer (WireGuard) via le tailnet.

Ce conteneur n'est **pas** un exit node, ni un subnet router, ni un serveur DERP :
- exit node / subnet router exigeraient `net.ipv4.ip_forward=1` sur l'hôte (impossible
  ici, pas de root) ;
- DERP auto-hébergé est un autre chantier (binaire `derper` + TLS public).

## URL / état de login

La première authentification doit être faite par Adam (compte Tailscale du tailnet).
L'URL d'auth est **éphémère** (elle expire, et change à chaque redémarrage du conteneur
tant que le nœud n'est pas authentifié). Pour la retrouver à tout moment :

```bash
sg docker -c "docker exec tailscale tailscale status"
# ou
sg docker -c "docker logs tailscale 2>&1 | tail -20"
```

Une fois connecté, l'état (identité du nœud) est persisté dans `./state`, donc plus
d'URL de login aux redémarrages (`TS_AUTH_ONCE=true`).

`TS_BOOT_TIMEOUT=24h` : par défaut l'entrypoint (`containerboot`) abandonne au bout de
60 s si le login interactif n'aboutit pas, arrête `tailscaled` et le conteneur repart
(crashloop) — avec une nouvelle URL à chaque cycle. On élargit donc la fenêtre à 24 h
pour laisser le temps de valider le login. Passé ce délai sans login, le conteneur
redémarre et l'URL change : relancer la commande `tailscale status` pour la nouvelle.
Avec une clé d'auth (`TS_AUTHKEY`) ce problème disparaîtrait, mais le login doit rester
manuel ici.

## Contenu

- `docker-compose.yml` — service `tailscale` (image `tailscale/tailscale:latest`).
- `state/` — état `tailscaled` (identité, clés). Ne pas versionner, ne pas supprimer :
  le supprimer = perdre le nœud et son IP 100.x.

## Détails techniques

- Réseau bridge par défaut (pas de `network_mode: host`).
- `/dev/net/tun` mappé + `NET_ADMIN` + `NET_RAW`.
- `TS_USERSPACE=false` : l'image active le userspace networking par défaut ; ici on
  passe le device tun et les caps, donc on tourne en mode noyau (`tailscale0`).
- `TS_ACCEPT_DNS` non défini (false) : le conteneur n'altère pas la résolution DNS.
- Aucune exposition publique : rien dans Traefik, aucun port publié sur l'hôte.

## Commandes utiles

```bash
cd /opt/infrastructure/stacks/tailscale
sg docker -c "docker compose up -d"
sg docker -c "docker compose logs -f"
sg docker -c "docker exec tailscale tailscale status"
sg docker -c "docker exec tailscale tailscale version"
sg docker -c "docker exec tailscale tailscale netcheck"      # NAT / DERP
sg docker -c "docker exec tailscale tailscale ip -4"
sg docker -c "docker exec tailscale tailscale logout"        # révoque le nœud
```

## Web UI locale (client web intégré, v1.104+)

L'image embarque `tailscale web` (UI de contrôle du daemon). Elle n'est **pas activée** :
par défaut elle écoute sur `localhost:8088` dans le conteneur, et l'exposer au tailnet
demande `tailscale serve`, qui exige un nœud déjà authentifié. Rien n'est publié sur
l'hôte (pas de port mappé, pas de Traefik).

Après login, pour l'activer **depuis le tailnet uniquement** :

```bash
sg docker -c "docker exec -d tailscale tailscale web --listen 0.0.0.0:8088"
sg docker -c "docker exec tailscale tailscale serve --bg 8088"
# -> https://hermes-vps.<ton-tailnet>.ts.net  (accessible seulement depuis le tailnet)
```

Ne jamais publier ce port sur l'hôte ni via Traefik : `tailscale serve` fournit déjà
TLS + contrôle d'accès par le tailnet.

## Clients (suite du chantier)

- PC fixe (hôte Sunlight) : installer Tailscale, se connecter **avec le même compte**,
  noter son IP 100.x. Activer MagicDNS pour obtenir `pc-fixe.<tailnet>.ts.net`.
- PC portable (Moonlight) : installer Tailscale + le même compte, puis ajouter l'hôte
  Moonlight par son IP `100.x` (ou son nom MagicDNS).
- Vérifier `tailscale ping <peer>` depuis chaque machine : `direct` attendu, `via DERP`
  = pas de P2P (NAT restrictif) et latence dégradée pour le streaming.

## Migration K3s (plus tard)

Cette stack est volontairement un simple Compose autonome. Si le cluster K3s reprend
les workloads, un `Deployment` + `StatefulSet` (ou l'opérateur Tailscale) pourra la
remplacer ; le PVC devra reprendre `./state` pour conserver l'identité du nœud, sinon
le VPS obtiendra une nouvelle IP 100.x et il faudra mettre à jour les clients.
