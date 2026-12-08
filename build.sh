#!/bin/bash

set -Eeuo pipefail

DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

docker build "$@" -t userlandhost-base:latest "$DIR/base"

echo "built userlandhost-base:latest"
