#!/usr/bin/env bash
# Build the template workload's two images (the gateway and instance targets of
# its one Dockerfile). Copy and adjust the names/path for your own workload.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

docker build --target gateway  -t userlandhost-template-gateway:latest  "$DIR/template"
docker build --target instance -t userlandhost-template-instance:latest "$DIR/template"
