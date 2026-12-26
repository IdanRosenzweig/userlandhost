#!/usr/bin/env bash
# builds everything under the tag "e2e" and runs test/e2e.sh in a container.
# it uses the Docker daemon of this machine, but touches only what it created itself.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
socket=${DOCKER_SOCKET:-/var/run/docker.sock}

# build target: builds one image of the tests
build() { docker build --quiet --file "$repo/test/e2e.Dockerfile" --target "$1" --tag "userlandhost_e2e_$1:e2e" "$repo/test"; }

"$repo/test/check_docs.sh"
ULH_TAG=e2e "$repo/scripts/build.sh" --quiet
for target in driver gateway instance instance_command; do
  build "$target"
done

exec docker run --rm --init --volume "$socket:/var/run/docker.sock" userlandhost_e2e_driver:e2e
