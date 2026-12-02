#!/usr/bin/env bash
# ============================================================
# pre-commit-secret-scan.sh
# Scans ONLY staged added/modified files for secrets with Trivy.
# Fail-open if trivy is unavailable, so commits are never blocked
# by a missing tool. Fail-closed (exit 1) on a real secret hit.
# Installed as .git/hooks/pre-commit (symlink to this file).
# Bypass (not recommended): git commit --no-verify
# ============================================================
set -uo pipefail

cd "$(git rev-parse --show-toplevel 2>/dev/null)" || exit 0

# Staged added/copied/modified files, excluding docs.
# Use -z-safe loop to support odd filenames.
files=$(git diff --cached --name-only --diff-filter=ACM | grep -vE '\.(md|txt)$' || true)
[ -z "$files" ] && exit 0

if ! command -v trivy >/dev/null 2>&1; then
  echo "[pre-commit] trivy not found — secret scan SKIPPED (fail-open). Install trivy to enable." >&2
  exit 0
fi

fail=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  [ -f "$f" ] || continue
  out=$(trivy fs --scanners secret --skip-db-update --skip-check-update --format json --timeout 2m "$f" 2>/dev/null)
  if printf '%s' "$out" | grep -q '"RuleID"'; then
    # Report file + secret type only, never the value itself.
    types=$(printf '%s' "$out" | grep -oE '"Title":[[:space:]]*"[^"]+"' | sed -E 's/"Title":[[:space:]]*"//; s/"$//' | sort -u | paste -sd ', ' -)
    echo "[pre-commit] BLOCKED: secret detected in $f (type: ${types:-REDACTED})" >&2
    fail=1
  fi
done <<< "$files"

if [ "$fail" -ne 0 ]; then
  echo "[pre-commit] Commit aborted: remove the secret (or git commit --no-verify, not recommended)." >&2
  exit 1
fi
exit 0
