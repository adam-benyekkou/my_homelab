# Homelab — Infrastructure as Code

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

A single-node, self-hosted platform running ~30 containers on one OVH VPS (VPS-3,
159.173.149.163), migrated from Hetzner Cloud on 2026-12-03.
Everything here is reproducible from Git: declarative stacks, Ansible roles, Terraform for the
host, CI linting. The one exception is the live backup job described in §7 — it runs from
`~/.hermes/backup/` on the host and is not versioned here.

The goal is not "a VPS with Docker on it" but a small production-shaped platform: one ingress
point, central SSO, no service published directly to the internet, bounded logs, bounded disk,
and restorable backups. It is also my lab for practising DevOps/SRE work — every change lands
through the same pipeline a team would use.

> **Note on data in this repository**
> This repo is public and contains **no** real hostnames, e-mail addresses, credentials, bucket
> names or account IDs. Anything environment-specific is a placeholder: `<your-domain>`,
> `<server-ip>`, `<acme-email>`, `<telegram-chat-id>`. Real values live only in untracked `.env`
> files on the host and in Ansible Vault. Documented exception since 2026-12-03: the server IP of
> the OVH migration appears in §1 (explicit decision, see the migration note there).

---

## 1. Platform at a glance

| Item | Value |
| :--- | :--- |
| Provider / location | OVH, VPS-3 — migrated from Hetzner Cloud `nbg1` on 2026-12-03 |
| Compute | 6 vCPU, 12 GB RAM, 100 GB NVMe |
| OS | Debian 13.6 (trixie) |
| Container runtime | Docker Engine 29.x + Compose v5.0.2 (`docker compose version`) |
| Orchestration | Docker Compose (system and edge stacks) + K3s (app workloads) |
| GitOps | ArgoCD on a single-node K3s cluster, manifests in k8s/ |
| Ingress | Traefik v2.11 (HTTP→HTTPS redirect, ACME TLS-ALPN) |
| Identity | Authentik 2024.12 (forward-auth on Traefik) |
| Secrets | Ansible Vault (deploy secrets); HashiCorp Vault retired 2026-12-03 (see §9) |
| Observability | Prometheus, Grafana, Loki, Promtail, cAdvisor, node-exporter, Alertmanager, Uptime Kuma (K3s) |
| Backups | restic → Backblaze B2, daily 03:30, `--keep-last 7` |
| Host firewall | UFW + Fail2ban, unattended security upgrades |
| Last audit | 2026-12-02 (K3s migration inventory) |
| Migration | Hetzner → OVH VPS-3 (159.173.149.163) completed 2026-12-03; every service migrated except code-server and HashiCorp Vault — both abandoned on 03/12/2026, décision Adam, DNS records deleted |

---

## 2. Architecture

Only three ports are reachable from the internet: **22** (SSH), **80** and **443** (Traefik).
Everything else is either on an internal Docker network or bound to `127.0.0.1`.

```mermaid
flowchart TD
    U["Client / browser"] -->|"HTTPS 443"| NET["Public DNS and TLS ACME"]
    NET --> TR["Traefik v2.11 - routers from Docker labels"]

    TR -->|"forward-auth"| AK["Authentik server - SSO and MFA"]
    AK --- AKW["Authentik worker"]
    AK --- AKDB["PostgreSQL 16"]
    AK --- AKRD["Redis"]

    TR --> EDGE["Edge and ops - Traefik dashboard, Dockge, Grafana"]
    TR --> APPS["Applications - WordPress"]
    TR -->|"docker-to-k3s carriers"| K3S["K3s cluster - FreshRSS, Homarr, SearXNG, Uptime Kuma, ArgoCD"]
    TR --> TOOLS["Project demos - Sible, Whisp, Portfolio, Mobility, Dredge"]

    subgraph DATA["Persistent data"]
        MDB["MariaDB 11 - WordPress"]
        VOLS["Named Docker volumes - grafana, loki, prometheus, alertmanager, uptime-kuma"]
    end

    APPS --> MDB
    EDGE --> VOLS

    subgraph OBS["Observability - internal only"]
        PROM["Prometheus"]
        LOKI["Loki"]
        PT["Promtail"]
        CAD["cAdvisor"]
        NE["node-exporter"]
        AM["Alertmanager - 127.0.0.1:9093"]
    end

    CAD --> PROM
    NE --> PROM
    PROM --> AM
    PT --> LOKI
    AM -->|"Telegram alerts"| TG["On-call channel"]
```

The proxy layer is deliberately dumb: Traefik discovers routers from container labels
(`providers.docker.exposedbydefault=false`), so a stack is routed by declaring labels, not by
editing a central config file. Services that need authentication opt in with
`traefik.http.routers.<name>.middlewares=authentik-auth@docker`.

---

## 3. Service inventory

Ports below are **container-internal**. Nothing in the "Exposure" column is reachable from
outside the host except SSH (22), 80 and 443.

| Service | Role | Image / tech | Port | Exposure |
| :--- | :--- | :--- | :--- | :--- |
| Traefik | Reverse proxy, TLS termination, ACME | `traefik:v2.11` | 80, 443 | public |
| Authentik server | SSO / IdP, forward-auth outpost | `ghcr.io/goauthentik/server:2024.12.1` | 9000 | public (login only) |
| Authentik worker | Background tasks, outposts | same image | — | internal |
| Authentik DB | PostgreSQL for Authentik | `postgres:16-alpine` | 5432 | internal |
| Authentik Redis | Cache / session store | `redis:alpine` | 6379 | internal |
| Whisp | Secret-sharing app | `ghcr.io/<your-gh-org>/whisp-secret` | 8000 | public |
| Sible | Ansible orchestration UI | `ghcr.io/<your-gh-org>/sible` | 8000 | public |
| Dockge | Compose stack manager | `louislam/dockge:1` | 5001 | SSO |
| Grafana | Dashboards | `grafana/grafana` | 3000 | SSO |
| Prometheus | Metrics TSDB (7 d / 5 GB cap) | `prom/prometheus` | 9090 | internal |
| Alertmanager | Alert routing to Telegram | `prom/alertmanager:v0.35.0` | 9093 | loopback only |
| Loki | Log store | `grafana/loki:2.9.3` | 3100 | internal |
| Promtail | Log shipper (Docker SD) | `grafana/promtail:2.9.3` | 9080 | internal |
| cAdvisor | Container metrics | `gcr.io/cadvisor/cadvisor` | 8080 | internal |
| node-exporter | Host metrics | `prom/node-exporter` | 9100 | internal |
| WordPress | Blog | `wordpress:latest` | 80 | public |
| MariaDB | Database for WordPress | `mariadb:11` | 3306 | internal |
| Portfolio | Angular site behind nginx | `ghcr.io/<your-gh-org>/my-portfolio` | 80 | public |
| Mobility demo | Flask app | `ghcr.io/<your-gh-org>/mobility-arep-internship` | 8050 | public |
| Dredge demo | FastAPI demo | `ghcr.io/<your-gh-org>/dredge-demo` | 8000 | public (see §10) |

Retired on 2026-12-03, décision Adam: **code-server** (remote IDE — was defined but never
deployed) and **HashiCorp Vault** (app secrets store). No migration was performed; their stacks
are archived in `stacks_archive/2026-12-03-retire-code-vault/`, their DNS records were deleted,
and deploy-time secrets remain in Ansible Vault. Runtime secret storage is per-stack `.env` only.

### K3s workloads (ArgoCD)

| Workload | Namespace | Manifests | Exposed by |
| :--- | :--- | :--- | :--- |
| FreshRSS | `freshrss` | `k8s/apps/freshrss` | `freshrss-carrier` -> Docker Traefik |
| Homarr | `homarr` | `k8s/apps/homarr` | `homarr-carrier` -> Docker Traefik |
| SearXNG | `searxng` | `k8s/apps/searxng` | `searxng-carrier` -> Docker Traefik |
| Uptime Kuma + docker-gateway | `uptime-kuma` | `k8s/apps/uptime-kuma` | `kuma-carrier` -> Docker Traefik |
| ArgoCD | `argocd` | `k8s/system/argocd` | `argocd-carrier` -> Docker Traefik |
| Traefik (cluster) | `traefik` | `k8s/system/traefik` | none (ingress) |

Health of the whole node is visible on Uptime Kuma; metrics and alerts stay internal by design,
so the monitoring plane cannot be used as a foothold.

---

## 4. Repository layout

```text
.
├── README.md                  # this file
├── SECURITY.md                # security model, layer by layer
├── MAINTENANCE.md             # log / disk / backup maintenance runbook
├── ansible.cfg
├── requirements.yml           # Ansible Galaxy collections
├── .env.example               # placeholder template for stack env files
├── .github/workflows/         # CI: lint-docker, lint-iac, lint-scripts, security
├── terraform/                 # Hetzner server, import-first (state is never committed)
├── ansible/
│   ├── inventory/             # group_vars / host_vars (vault-encrypted when sensitive)
│   ├── playbooks/             # site, system, maintenance, bootstrap, welcome
│   └── roles/                 # docker-runtime, maintenance, security-hardening,
│                              # system-essentials, vault-secrets
├── scripts/                   # setup_infra.sh (stack skeleton), get-docker.sh
├── stacks/                    # one directory per Compose stack
│   ├── authentik/             # SSO
│   ├── blog/                  # WordPress + MariaDB
│   ├── dockge/
│   ├── freshrss/              # data only - compose archived (K3s)
│   ├── greenroots/            # e-commerce project (defined, not deployed)
│   ├── homarr/                # data only - compose archived (K3s)
│   ├── mobility-arep-internship/
│   ├── monitoring/            # Prometheus, Grafana, Loki, Promtail, cAdvisor, Alertmanager
│   ├── my-portfolio/
│   ├── n8n/                   # workflow automation (app commented out, see §9)
│   ├── sible/
│   ├── traefik/
│   ├── uptime-kuma/           # data only - compose archived (K3s)
│   └── whisp/
├── k8s/                       # K3s manifests (apps + system), synced by ArgoCD
└── stacks_archive/            # archived Compose stacks (rollback reference)
```

### Ansible — périmètre réel

The playbooks describe the **host**, not the workloads. `playbooks/site.yml` chains
`system.yml` (roles `system-essentials`, `security-hardening`, `docker-runtime`, `maintenance`)
and `maintenance.yml` (dist-upgrade + reboot if flagged — schedule it). It never deploys a
stack: everything that runs in a container is owned by `stacks/` and `docker compose`.

What Ansible actually manages today:

| Area | File written by Ansible |
| :--- | :--- |
| SSH posture | `/etc/ssh/sshd_config.d/10-hardening.conf` (password auth **kept** by choice, `PermitRootLogin no`, MaxAuthTries 3, LoginGraceTime 20, MaxStartups 10:30:60, PerSourceMaxStartups 3, PerSourceNetBlockSize 32:64) |
| Firewall | ufw default deny + 22/80/81/443, plus 9120/9119 restricted to `172.22.0.0/16` |
| fail2ban | `/etc/fail2ban/jail.local` (systemd backend, nftables, recidive 1w, bantime.increment) |
| journald | `/etc/systemd/journald.conf.d/99-hermes-cap.conf` (500M / 200M / 50M per file) |
| Docker | `/etc/docker/daemon.json` (50m × 3), `/etc/cron.d/docker-prune` |

What lives **outside** Ansible, deliberately:

- **Hermes crons** — `cleanup-caches` daily 04:30, `cleanup-docker` Sunday 04:45 (both
  `no_agent`), plus a daily `builder prune --max-used-space 8GB` at 04:15. Not modelled in
  Ansible; do not duplicate them in `roles/maintenance`.
- **Compose stacks** — `stacks/*/docker-compose.yml` is the source of truth for every
  container, including Traefik and Authentik. The former `edge-proxy`, `observability`,
  `watchtower` and `backup` roles were removed because they duplicated (or contradicted) it.
- **cloud-init** — `50-cloud-init.conf` keeps `PasswordAuthentication yes`; it is not managed
  here and must not be fought with a line in `sshd_config`.
- **Backups** — `backup-b2.sh` via root crontab at 04:00, not a playbook.

Check without touching anything:

```bash
ansible-playbook playbooks/site.yml --check --diff
```

### Stack conventions

- One directory per stack, one `docker-compose.yml` (or `compose.yaml`), plus the config files
  that stack mounts (`prometheus.yml`, `loki-config.yml`, `alertmanager.yml`, …).
- Runtime data is **never** committed: `.env`, `data/`, `*_data/`, `certs/`, `letsencrypt/` are
  git-ignored. Each stack carries its own `.env` on the host.
- All stacks join the external `proxy-network`. Databases get a second, stack-private network
  (`blog_wordpress_internal`, `n8n_automation_network`).
- Public routing is declared with Traefik labels inside the stack itself — no central routing
  table to drift out of sync.
- Application images are built in their own repositories and pulled by tag; the stack
  directories hold only deployment concerns (env, volumes, labels, healthchecks).

---

## 5. Network and reverse proxy

**Networks**

| Network | Purpose |
| :--- | :--- |
| `proxy-network` (external, bridge) | Shared ingress network — Traefik plus every routed container |
| `blog_wordpress_internal` | WordPress ↔ MariaDB |
| `n8n_automation_network` | n8n ↔ its PostgreSQL (currently unused, see §9) |

**Ingress rules**

- `web` (:80) redirects permanently to `websecure` (:443).
- Certificates are issued per router with the `myresolver` ACME resolver (TLS-ALPN-01,
  auto-renewed, stored in `stacks/traefik/letsencrypt/acme.json` — git-ignored).
- The Traefik dashboard has its own router, restricted to `/api` and `/dashboard` and protected
  by Authentik. The Authentik outpost callback path (`/outpost.goauthentik.io/`) has a separate,
  unauthenticated router to avoid redirect loops.
- The Docker socket is mounted **read-only** into Traefik, with `no-new-privileges`.
- Host-published ports across the node: `22`, `80`, `443`, plus the loopback
  binding for Alertmanager (`127.0.0.1:9093`) — the Vault binding is gone with its
  2026-12-03 retirement.

---

## 6. Security model

Layers, from the outside in — details in [`SECURITY.md`](SECURITY.md):

1. **Perimeter** — UFW default-deny inbound except 22/80/443; Fail2ban on SSH; password
   authentication disabled; unattended security upgrades enabled.
2. **Identity** — Authentik SSO with MFA in front of administrative surfaces (Traefik dashboard,
   Dockge, Grafana, Homarr, FreshRSS). Public-by-design services (blog, status page,
   project demos, Sible, Whisp) are explicit choices: each is a deliberate router without
   the `authentik-auth` middleware, not an oversight.
3. **Secrets** — no credential is committed. Deploy-time secrets use Ansible Vault; runtime
   secrets live in `.env` files (mode 600) — the HashiCorp Vault store was retired on
   2026-12-03, décision Adam. Alertmanager reads its bot token
   from a `0600` file mounted read-only (`bot_token_file`), never from the YAML.
4. **Supply chain** — GitHub Actions: Gitleaks on push, Checkov + Trivy + dependency review on
   pull requests, weekly full audit with a Syft SBOM. Dependabot keeps Actions and images
   current.
5. **Least privilege** — `no-new-privileges` on edge containers; only cAdvisor runs privileged
   (it needs cgroup access); databases are unreachable from outside their stack network.

Nothing sensitive is published here. If you find something that looks like a real credential,
domain or address in this repository, treat it as a bug and open an issue.

---

## 7. Backups and disaster recovery

```mermaid
flowchart LR
    CRON["cron 03:30 daily"] --> BK["backup.sh - flock single instance"]
    BK --> S1["SQLite consistent dump with integrity_check"]
    BK --> S2["Docker named volumes - tar.gz via throwaway alpine"]
    BK --> S3["Metadata - crontab, volume list"]
    S1 --> STAGE["staging directory"]
    S2 --> STAGE
    S3 --> STAGE
    STAGE --> RESTIC["restic backup - tag hermes-daily"]
    RESTIC --> B2["Backblaze B2 - encrypted repository"]
    RESTIC --> FORGET["restic forget --keep-last 7 --prune"]
    WATCH["cron 08:00 - check_age.sh"] -->|"no snapshot newer than 36 h"| TG["Telegram alert"]
    B2 -.->|"restic snapshots"| WATCH
```

**What is backed up**

- Every SQLite database under the service trees, dumped through the SQLite backup API (never by
  copying a live `.db`), each dump verified with `PRAGMA integrity_check`.
- All **named** Docker volumes, archived with a disposable `alpine` container (the Docker root
  is not readable by the backup user). Anonymous 64-hex volumes are skipped on purpose.
- Metadata: crontab, `docker volume ls`, local diffs of the agent install — enough to rebuild
  context, not just data.
- `/etc` on a best-effort basis: unreadable files are tolerated, and restic exit code 3 is
  treated as a warning rather than a failure.

**Retention** — `--keep-last 7` grouped by tag: at most 7 daily snapshots, older ones pruned in
the same run. Logs older than 30 days are purged; run logs are kept.

**Where the scripts live** — the `backup.sh` / `check_age.sh` pair referenced above is not in
this repository: it runs from `~/.hermes/backup/` on the host, wired into root cron at 03:30 and
08:00. What is committed is `ansible/playbooks/backup-restic.yml` and
`ansible/roles/backup/templates/backup-homelab.sh.j2`, which are a **legacy stub** (it only
tars `/home/<user>/homelab` with a weekly/monthly retention) and do **not** implement the
SQLite-dump / volume-archive pipeline described here. Treat §7 as documentation of the live
host job, not as something `git clone && ansible-playbook` reproduces.

**Failure handling** — `check_age.sh` runs at 08:00 and raises a Telegram alert if the newest
snapshot is older than 36 h, if the repository is unreadable, or if restic errors. It is
rate-limited to one alert per 24 h. The backup script fails closed: missing credentials abort
the run instead of writing a partial snapshot.

**Restore**

```bash
restic snapshots --tag hermes-daily
restic restore latest --target /tmp/restore
# SQLite: put the dumped file back in place, or replay it with sqlite3 .restore
# Volumes:
docker run --rm -v <volume>:/dst -v /tmp/restore/volumes:/src alpine \
  sh -c 'cd /dst && tar xzf /src/<volume>.tgz'
```

A monthly `restic check` validates repository integrity; a restore drill is the only real proof,
so it is done deliberately rather than assumed.

---

## 8. Observability and maintenance

- **Metrics** — node-exporter (host) and cAdvisor (containers, `--docker_only`, disk metrics
  disabled to keep CPU near zero). Prometheus scrapes every 60 s with bounded retention
  (7 days / 5 GB): the disk is small, and unbounded TSDB growth is how homelabs die.
- **Logs** — Promtail tails container stdout through the Docker API and ships to Loki. Container
  logs are capped at 3 × 50 MB by `/etc/docker/daemon.json`, so no noisy container can fill the
  disk.
- **Alerts** — Alertmanager to Telegram, split by severity (`critical` re-notifies hourly,
  `warning` every 4 h), with node rules for CPU, memory, disk and service availability.
- **Uptime** — Uptime Kuma probes the public endpoints and serves the status page.
- **Weekly hygiene** (Sunday, root cron) — `docker image prune` (dangling only),
  `docker container prune --filter until=24h`, `docker builder prune --filter until=168h`.
  Volume pruning is deliberately **not** automated: an unused named volume is data, not garbage.

Runbook, log policy and the rules for adding a service are in
[`MAINTENANCE.md`](MAINTENANCE.md).

---

## 9. Current state, gaps and honest notes

An audit that only lists successes is useless, so:

- **Backup credentials come from an untracked env file.** At the last audit the daily job
  aborted at the credential check — it failed *closed* rather than producing empty snapshots.
  Verify with `restic snapshots --tag hermes-daily` before trusting the retention claim.
- **CrowdSec is gone.** It was removed from the host; Fail2ban and UFW cover the perimeter now.
  The stale Prometheus scrape target pointing at `127.0.0.1:6060` was dropped in this revision.
- **n8n is decommissioned but its database still runs.** The `n8n` service is commented out in
  its compose file; an orphaned `postgres` container from that project is still up. Safe to stop
  once its data is confirmed unnecessary.
- **code-server and HashiCorp Vault were abandoned on 03/12/2026, décision Adam.** No migration:
  both stacks are archived in `stacks_archive/2026-12-03-retire-code-vault/` and their DNS
  records were deleted. Greenroots remains defined but not deployed; no container runs.
- **The Watchtower Ansible role is legacy.** No Watchtower container runs; images are updated
  manually through Dockge. Leftover `com.centurylinklabs.watchtower.enable=true` labels are inert
  (removed from `uptime-kuma`, still present in `blog`).
- **Terraform is import-first.** `terraform/` describes the existing server (`cavydevautomate`,
  `cpx42`, `debian-13`, `nbg1`) and attaches it through an `import` block; it must never
  recreate the host. Delete and rebuild protection default to on, and the Hetzner firewall is
  optional (`enable_firewall = false`, ports set by `allowed_inbound_tcp`). It still describes the
  former Hetzner host (`cpx42`, `nbg1`) and does not yet model the OVH VPS migrated on
  2026-12-03 — treat `terraform/` as legacy until reworked.
- **FreshRSS, Homarr, SearXNG and Uptime Kuma moved to the K3s cluster (ArgoCD).** Their
  Compose files are archived in `stacks_archive/2026-12-02-k3s/` with data folders kept in place
  as rollback; the old "SearXNG is unmanaged" note is obsolete.

---

## 10. Not yet versioned

Running on the host but absent from `stacks/`, listed for completeness rather than invented:

| Workload | Notes |
| :--- | :--- |
| `dredge-demo` | FastAPI demo running on the host; its Compose file now lives in `stacks/dredge-demo/` (untracked) |
| `sible-demo` | Staging variant of Sible with its own compose file, no public router |
| Private assistant stack | Personal service on `proxy-network` behind an Authentik outpost; intentionally not published |

---

## 11. Adding a service

1. `mkdir stacks/<name>` and write a compose file following the conventions in §4.
2. Put every variable in `.env` (start from [`.env.example`](.env.example)) — never inline.
3. Attach `proxy-network`; add a private network if the service needs a database.
4. Add Traefik labels: `traefik.enable=true`, a `Host(...)` rule using your own domain,
   `entrypoints=websecure`, `tls.certresolver=myresolver`, and
   `middlewares=authentik-auth@docker` unless public access is intentional.
5. Log to stdout only; never write log files inside the container.
6. Deploy with `docker compose up -d`, confirm it in the dashboard, then watch CPU and disk in
   Grafana for a day before calling it done.

---

## 12. CI

| Workflow | What it does |
| :--- | :--- |
| `lint-docker.yml` | Validates every Compose file (`docker compose config`) |
| `lint-iac.yml` | `terraform fmt` / `validate`, `ansible-lint` |
| `lint-scripts.yml` | `shellcheck` on `scripts/` |
| `security.yml` | Gitleaks on push; Checkov, Trivy and dependency review on PR; weekly Syft SBOM |

---

*Maintained by Adam Benyekkou — Support Engineer moving into DevOps/SRE.*
