#!/bin/bash

set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

docker build "$@" --target gateway  -t userlandhost-gateway-base:latest  "$ROOT/base"
docker build "$@" --target instance -t userlandhost-instance-base:latest "$ROOT/base"

echo "built userlandhost-gateway-base:latest and userlandhost-instance-base:latest"
