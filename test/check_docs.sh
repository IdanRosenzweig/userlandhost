#!/usr/bin/env bash
# checks that README.md lists every setting with its real default.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
failed=0

while IFS='=' read -r key value; do
  shown="\`$value\`"
  [ -n "$value" ] || shown=empty
  if ! grep -qF "| \`$key\` | $shown |" "$repo/README.md"; then
    echo "README.md must list $key with the default $shown" >&2
    failed=1
  fi
done < <(grep -h '^ULH_' "$repo"/base/scripts/config_default.*)

[ "$failed" = 0 ] && echo "README.md lists every setting with its default"
