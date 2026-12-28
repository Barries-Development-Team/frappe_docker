#!/usr/bin/env bash
# Renders gitops/bullwheel.yaml from the fork's compose files and gitops/bullwheel.env.
set -euo pipefail

dry_run=false
case "${1:-}" in
"") ;;
--dry-run) dry_run=true ;;
*)
  echo "Usage: $0 [--dry-run]"
  echo "  --dry-run  Show what would change without writing the file."
  exit 2
  ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")/.."
output=gitops/bullwheel.yaml

# The committed file is the rollback copy, so don't overwrite changes that aren't in it.
if [[ "$dry_run" == false && -n "$(git -C gitops status --porcelain -- bullwheel.yaml)" ]]; then
  echo "ERROR: $output has uncommitted changes. Commit them in the gitops repo first." >&2
  exit 1
fi

rendered=$(mktemp gitops/.bullwheel.XXXXXX)
trap 'rm -f "$rendered"' EXIT

# Paths stay relative, so production finds proxy.conf next to its compose file.
docker compose \
  --project-name bullwheel \
  --env-file gitops/bullwheel.env \
  -f compose.yaml \
  -f overrides/compose.mariadb.yaml \
  -f overrides/compose.redis.yaml \
  -f overrides/compose.nginxproxy.yaml \
  -f overrides/compose.nginxproxy-ssl.yaml \
  -f bullwheel-build/compose.production.yaml \
  config --no-path-resolution >"$rendered"

if diff -u "$output" "$rendered"; then
  echo "No changes."
elif [[ "$dry_run" == false ]]; then
  cat "$rendered" >"$output"
  echo "Updated $output. Review the changes above, then commit it in the gitops repo."
fi
