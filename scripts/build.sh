#!/usr/bin/env bash
# builds the base images for this machine. further arguments go to docker build.
#
#   scripts/build.sh                  tags them "latest"
#   ULH_TAG=next scripts/build.sh     tags them "next"
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tag=${ULH_TAG:-latest}

for role in gateway instance; do
  docker build "$@" --target "$role" --tag "userlandhost-$role-base:$tag" "$repo/base"
  echo "built userlandhost-$role-base:$tag"
done
