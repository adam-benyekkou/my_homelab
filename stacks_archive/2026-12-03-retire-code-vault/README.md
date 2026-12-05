# Archive stacks retirées — 2026-12-03

code-server et HashiCorp Vault : abandonnés le 03/12/2026, décision Adam.
Pas de migration vers OVH VPS-3 ; les records DNS des deux hostnames ont été supprimés
de Cloudflare (re-lecture de la zone vérifiée après suppression).

Snapshot de rollback des records : `/home/hermes/cf-records-code-vault-avant-suppression.json`
sur le serveur (hors repo, contient les ids des records supprimés).

NE PAS lancer `docker compose up` depuis cette archive : ces services n'existent plus
(et le token Vault qu'ils portaient n'a pas été migré).

Rollback : recopier le compose dans `stacks/<service>/`, re-créer le record DNS à partir
du snapshot, puis `docker compose up -d`.
