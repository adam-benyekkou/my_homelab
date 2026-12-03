# Security Model

Defence in depth on a single node: the perimeter is narrow, identity is centralised, secrets never
reach Git, and the CI pipeline assumes I will eventually make a mistake.

Layer by layer, from the outside in.

---

## 1. Perimeter

- **UFW** — default deny inbound. Open: `22` (SSH), `80`, `443` (Traefik).
- **Fail2ban** — SSH brute-force protection with automatic bans.
- **SSH** — key-only authentication, password login disabled, root login disabled.
- **Unattended upgrades** — security patches installed daily without manual intervention.
- **CrowdSec removed** — it was decommissioned; traces (including a Prometheus scrape target) have
  been cleaned up. Fail2ban and UFW cover the same ground at this scale.

Nothing else listens on a public interface. Administrative endpoints (Alertmanager, SearXNG)
bind to `127.0.0.1` and are reached over an SSH tunnel, or not at all. (HashiCorp Vault was
retired on 2026-12-03, décision Adam — its `code.`/`vault.` DNS records were deleted and the
stack was archived rather than migrated.)

## 2. Ingress and identity

- **One ingress** — Traefik is the only process binding :80/:443. Every service is a router
  discovered from Docker labels, with `providers.docker.exposedbydefault=false`, so an unlabelled
  container is unreachable from the internet by construction.
- **SSO by default** — Authentik (with MFA) gates the administrative surfaces: Traefik dashboard,
  Dockge, Grafana, Homarr, FreshRSS, Filestash. Enforcement happens at the proxy via a
  forward-auth middleware, not inside each application, so a misconfigured app cannot opt itself
  out of authentication.
- **Public by intention** — blog, status page, Sible, Whisp and the project demos are
  exposed without SSO. Each is a deliberate router; the list is reviewed quarterly.
- **TLS** — ACME TLS-ALPN-01 per router, auto-renewed, keys stored in a git-ignored `acme.json`.

## 3. Secrets

- **Never in Git.** `.env`, `*.env`, `certs/`, `letsencrypt/`, `*.pem`, `*.key`, `*.tfvars` and
  Terraform state are all git-ignored. This repository uses placeholders only.
- **Deploy-time** secrets (B2 credentials, restic password, bootstrap values) belong in Ansible
  Vault or an operator-supplied env file, never in `group_vars`.
- **Runtime** secrets live in per-stack `.env` files with mode 600. (HashiCorp Vault was retired
  on 2026-12-03, décision Adam; runtime secret storage is now `.env` only.)
- **File-based injection where possible** — Alertmanager reads its Telegram bot token from a 0600
  file mounted read-only (`bot_token_file`), so it never appears in `alertmanager.yml`, in
  `docker inspect`, or in a process listing.
- **Backup repository** is encrypted client-side by restic; the storage provider sees ciphertext
  and opaque object names only.

## 4. Container hardening

- Traefik mounts the Docker socket **read-only** with `no-new-privileges:true`.
- Only cAdvisor runs privileged — it needs cgroup visibility; everything else runs unprivileged.
- Databases (PostgreSQL, MariaDB, Redis) have no published ports and sit on stack-private
  networks, reachable only by their own application.
- Images are pinned by version where behaviour matters; `latest` is limited to services whose
  upgrade is reversible and monitored.
- Container logs are capped (3 × 50 MB), so log flooding cannot exhaust the disk.

## 5. CI/CD security pipeline

Tiered GitHub Actions gates, in `.github/workflows/security.yml`:

| Tier | Trigger | Checks |
| :--- | :--- | :--- |
| 1 — Immediate | every push | **Gitleaks** over full history (secrets, private keys) |
| 2 — Deep | pull request | **Checkov** (Terraform/Ansible policy), **Trivy** (IaC and Compose misconfiguration), **dependency review** (known CVEs block the merge) |
| 3 — Continuous | weekly | full repo audit plus a **Syft** SBOM, so new CVEs in old code surface without a commit |

Linting runs alongside: `docker compose config`, `terraform fmt`/`validate`, `ansible-lint`,
`shellcheck`. Dependabot keeps Actions and base images current.

## 6. Backup and recovery as a security control

Ransomware and fat-finger deletions are the realistic threat to a personal platform. Controls:

- Backups are **off-host** and encrypted; the host cannot rewrite history silently.
- The job **fails closed** on missing credentials rather than writing an empty snapshot.
- A watchdog alerts when the newest snapshot is older than 36 h — backups that stop are detected
  within a day and a half, not at restore time.
- Restore is documented and drilled, not improvised.

## 7. Known limitations

- Single node: no HA. A host loss means rebuild from Terraform + Ansible + restic.
- Monitoring is internal-only by design, which means a total outage is detected by Uptime Kuma
  (external) rather than by Prometheus.
- The public/SSO split is enforced by convention and labels, not by policy-as-code; a review
  checklist item stands in for that.

---

If you spot what looks like a real credential, domain or IP address in this public repository,
treat it as a vulnerability and open an issue.
