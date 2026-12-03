# Maintenance Runbook

A homelab on one 100 GB NVMe VPS is a disk-space problem wearing a DevOps costume. This document
is the operating policy: what is bounded, what cleans itself up, and what must never be automated.

Current baseline: ~30 containers on 6 vCPU / 12 GB RAM / 100 GB NVMe (OVH VPS-3, migrated from
Hetzner on 2026-12-03). Disk usage figures to be re-baselined after the migration.

---

## 1. Log policy

**Container logs** — the Docker daemon sets a global ceiling in `/etc/docker/daemon.json`:

```json
{ "log-driver": "json-file", "log-opts": { "max-size": "50m", "max-file": "3" } }
```

Every container is capped at 3 × 50 MB. A chatty service (cAdvisor is the classic offender)
cannot fill the disk, and no per-service override is needed.

**Application logs** — services log to stdout/stderr only. Persisted logs are shipped to Loki by
Promtail, which discovers containers through the Docker API. Nothing writes log files inside a
container: files in a container are invisible to rotation and survive as dead weight in the
writable layer.

**Journal** — `journalctl --vacuum-time=7d` weekly. A week of history is enough; anything worth
keeping is already in Loki.

**Prune log** — `/var/log/docker-prune.log`, rotated weekly by logrotate (`rotate 8`, compressed).

---

## 2. Weekly cleanup (Sunday, root cron in `/etc/cron.d/docker-prune`)

| Time | Command | Why |
| :--- | :--- | :--- |
| 04:15 | `docker image prune -f` | Removes dangling (`<none>`) images only |
| 04:25 | `docker container prune -f --filter until=24h` | Keeps a container stopped 10 minutes ago for debugging |
| 04:35 | `docker builder prune -f --filter until=168h` | Keeps the last week of build cache so rebuilds stay fast |
| 04:45 | `apt-get autoremove -y && apt-get autoclean -y` | Package cache hygiene |
| 05:00 | `journalctl --vacuum-time=7d` | Journal bound |

**Deliberately not automated**

- `docker system prune -a` — would delete the base images of every stopped stack.
- `--volumes` — a named volume holds data, and "no container is using it" is not proof it is
  useless. Volume cleanup is manual, after inspection.
- `docker network prune` — would break stacks started with `docker run` on a named network.

Manual volume review when disk pressure appears:

```bash
docker system df -v                       # per-volume size
docker volume ls
docker volume inspect <name>              # check the com.docker.compose.project label
# back it up first, then remove; never bulk-delete
```

Named volumes currently in use: `monitoring_*` (prometheus, grafana, loki, alertmanager),
`uptime-kuma_uptime_kuma_data`, `blog_wordpress_data`, `blog_wordpress_db_data`,
`mobility-arep-internship_mobility_data`. `vault_vault_data` is retired with HashiCorp Vault
(2026-12-03) — inspect and clean it up manually like any other unused volume.

---

## 3. Backup hygiene

- **Daily 03:30** — `backup.sh`: SQLite dumps (verified), named volume tarballs, metadata, then a
  single `restic backup` to the off-site repository.
- **Retention** — `restic forget --keep-last 7 --prune` runs in the *same* invocation: at most
  seven daily snapshots, never a separate "prune later" job that can drift.
- **Watchdog 08:00** — `check_age.sh` alerts on Telegram if the newest snapshot is older than
  36 h, missing, or if restic fails. One alert per 24 h maximum.
- **Monthly** — `restic check` for repository integrity. A backup never restored is a hypothesis,
  so a restore drill (README §7) is part of the quarterly review.

The script fails closed: missing credentials abort the run. A silent zero-byte success is worse
than a loud failure.

---

## 4. Updating a stack

1. Confirm a recent snapshot if the stack holds data.
2. Note the current image tag so rollback is one line.
3. `docker compose pull && docker compose up -d` — one stack at a time, never the whole host.
4. Check: container healthy, router reachable, Grafana CPU/memory for 15 min, Loki for new errors.
5. Rollback: set the previous tag, `docker compose up -d`.

Images are pinned where it matters (Loki and Promtail `2.9.3`, Authentik `2024.12.1`,
Alertmanager `v0.35.0`, Dockge `1`); `latest` is used only where an upgrade is tolerable and
reversible.

---

## 5. Rules for adding a service

1. **Logs to stdout** — no files, no rotation to maintain.
2. **No published host port** — join `proxy-network`, route through Traefik labels. Loopback
   binding (`127.0.0.1:<port>`) only for admin tooling that must not go through the proxy.
3. **Auth decided explicitly** — add `authentik-auth@docker` unless public access is the point.
4. **Data in a named volume or a bind mount under the stack directory** — never in the container
   layer. Anything under `data/` must be git-ignored and reachable by the backup job.
5. **Secrets in `.env`** (mode 600) or Ansible Vault. Nothing inline, nothing committed
   (HashiCorp Vault retired 2026-12-03, décision Adam).
6. **Check the cost** — after 24 h, look at the container's CPU and disk in Grafana. A service
   idling at 15 % of a core gets fixed or removed.

---

## 6. Periodic checklist

| Frequency | Task |
| :--- | :--- |
| Weekly | Skim Grafana disk/CPU, confirm the prune log has no errors, confirm Uptime Kuma is green |
| Weekly | `restic snapshots --tag hermes-daily` returns a fresh snapshot |
| Monthly | `restic check`, review open Dependabot PRs, clear leftover `*.bak-*` files in stacks |
| Quarterly | Restore drill into a scratch directory; review public routers vs. SSO routers |
| On change | Update this file and the README inventory in the same commit |

---

## 7. Ansible — périmètre réel

Ansible manages the **host configuration only**. `ansible/playbooks/site.yml` runs `system.yml`
(`system-essentials`, `security-hardening`, `docker-runtime`, `maintenance`) then
`maintenance.yml` (dist-upgrade + conditional reboot — plan a window). No stack is deployed by
Ansible: `stacks/*/docker-compose.yml` remains the source of truth for containers.

| Managed by Ansible | Written to |
| :--- | :--- |
| SSH posture (password auth kept by choice, root denied, rate limiting) | `/etc/ssh/sshd_config.d/10-hardening.conf` |
| Firewall allow-list | ufw: 22/80/81/443 + 9120/9119 from `172.22.0.0/16` |
| fail2ban | `/etc/fail2ban/jail.local` |
| journald ceiling | `/etc/systemd/journald.conf.d/99-hermes-cap.conf` |
| Docker log rotation | `/etc/docker/daemon.json` (50m × 3) |
| Docker prune schedule | `/etc/cron.d/docker-prune` |

Deliberately **outside** Ansible:

- Hermes cron jobs — `cleanup-caches` daily 04:30, `cleanup-docker` Sunday 04:45 (`no_agent`),
  daily `builder prune --max-used-space 8GB` at 04:15. Not duplicated in `roles/maintenance`.
- Compose stacks, `cloud-init` (`50-cloud-init.conf`), and `backup-b2.sh` (root crontab 04:00).

Consequence for §1 and §2 above: the live `/etc/cron.d/docker-prune` contains **only** the three
Docker prune lines (04:15 / 04:25 / 04:35). The weekly `apt-get autoremove` and the
`journalctl --vacuum-time=7d` rows no longer exist on the host — journald is bounded by the
drop-in, and the package cache is handled by `unattended-upgrades` + `maintenance.yml`.

## 8. Pre-commit secret scan

`.git/hooks/pre-commit` → `scripts/pre-commit-secret-scan.sh`: runs Trivy secret scan on staged files and blocks on a hit; fail-open if Trivy is absent. Bypass at your own risk: `git commit --no-verify`.
