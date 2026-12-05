# Monitoring — migration Docker Compose → k3s (2026-12-03)

Stack de supervision du serveur : Prometheus, Alertmanager, Loki, Promtail,
Grafana, node-exporter (+ relais cAdvisor).

## Origine

Docker Compose : `stacks/monitoring/docker-compose.yml` (archivé dans
`stacks_archive/2026-12-02-k3s/monitoring/`).
Volumes Docker d'origine **conservés** (filet de rollback) :
`monitoring_prometheus_data`, `monitoring_loki_data`,
`monitoring_grafana_data`, `monitoring_alertmanager_data`.

## Objets impératifs (non versionnés)

Ces deux objets contiennent des valeurs sensibles et sont créés à la main
(comme `wordpress-secrets`) :

```sh
# Token Telegram d'Alertmanager (fichier 0600, jamais commité)
kubectl -n monitoring create secret generic monitoring-secrets \
  --from-file=telegram_bot_token=/opt/infrastructure/stacks/monitoring/secrets/telegram_bot_token \
  --from-literal=grafana-admin-password="$GF_ADMIN_PASSWORD"

# Config Alertmanager (copie du fichier live, chat_id Telegram non versionnés)
kubectl -n monitoring create configmap alertmanager-config \
  --from-file=alertmanager.yml=/opt/infrastructure/stacks/monitoring/alertmanager.yml
```

Voir `secret.example.yaml` pour la forme attendue (valeurs factices).

## Restauration des données

Les 4 PVC `local-path` sont restaurés depuis
`/home/hermes/backup-20261203-monitoring-k3s/*.tar.gz` avec
`tar -xzpf --numeric-owner` (uid/gid d'origine : prometheus/alertmanager
65534, loki 10001, grafana 472) avant le démarrage des Deployments.

## Datasources Grafana

La base `grafana.db` restaurée référence les anciens noms Docker
(`http://prometheus:9090`, `http://loki:3100`). Après démarrage, les
datasources sont repointées via l'API Grafana vers
`http://prometheus-service:9090` et `http://loki-service:3100`, puis
testées (`/api/datasources/:id/health`).

Réhydratation du 2026-12-05 : la datasource `prometheus-victoriametrics`
(`http://172.17.0.1:8428`) est morte (aucun serveur VictoriaMetrics dans
le cluster). Elle n'est référencée par aucun des 5 dashboards, mais reste
en base, non supprimée. Le dashboard `loki_stack_monitoring_quortex`
référençait ses datasources par nom (`Prometheus`, `Loki`) au lieu de l'uid :
les 22 panneaux ont été repointés vers les uid `cf9jgcodx260wd`
(prometheus) et `ef9jjdlg15p8gd` (loki) via `/api/dashboards/db`.

## Exposition publique

`stacks/traefik/monitoring-router.yml` : carrier `monk-carrier` (port hôte
8095) → `10.43.186.239:8080` (Service traefik k3s, entryPoint web) →
IngressRoute `grafana` → `grafana-service:3000`.
Le router porte `authentik-auth@docker` : SSO identique à l'exposition
Docker d'origine (`grafana.cavydev.com`).

Seul Grafana est exposé. Alertmanager, Prometheus et Loki restent en
ClusterIP, sans IngressRoute : aucun port nu sur l'hôte.

## Réhydratation du 2026-12-05

Les Deployments `prometheus` et `grafana` existaient en `replicas: 0` :
rien à recréer, un scale à 1 a suffi. Les PVC `prom-data` (6Gi) et
`grafana-data` (1Gi) étaient déjà `Bound` sur le nœud courant
(`vps-08e5631e`) : aucune affinité de PV périmée, recette de migration
PVC non applicable.

Ajout d'un job de scrape `loki` (`loki-service:3100`) : Loki exposait ses
métriques mais Prometheus ne les collectait pas, ce qui laissait le
dashboard `loki_stack_monitoring_quortex` vide côté Prometheus.

## Rollback

```sh
kubectl -n monitoring scale deploy --all --replicas=0
cd /opt/infrastructure/stacks_archive/2026-12-02-k3s/monitoring
docker compose -p monitoring up -d
docker start monk-carrier   # ou: docker compose -f stacks/traefik/monitoring-router.yml -p traefik-monitoring-router up -d
```
Les volumes Docker n'ont pas été supprimés : les conteneurs repartent sur
leurs données d'origine.
