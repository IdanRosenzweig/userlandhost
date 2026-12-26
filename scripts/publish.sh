#!/usr/bin/env bash
# builds the base images for several architectures and pushes them. needs docker buildx.
#
#   REPO=docker.io/<user>/userlandhost scripts/publish.sh [v0.1.0]
#
# REPO is a prefix: the images are <REPO>-gateway-base and <REPO>-instance-base, tagged with the version and "latest".
# the version is the first argument, or what git describe says.
# optional: PLATFORMS, BUILDER, PUSH=0 (only build), SKIP_LOGIN=1, REGISTRY_USER and REGISTRY_PASSWORD (login without a prompt).
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
repo=${REPO:?set REPO to a prefix like docker.io/me/userlandhost}
platforms=${PLATFORMS:-linux/amd64,linux/arm64}
push=${PUSH:-1}
builder=${BUILDER:-userlandhost-builder}
version=${1:-$(git -C "$root" describe --tags --always 2> /dev/null || echo dev)}

# prepare_builder: the default builder of Docker cannot always build for several platforms at once
prepare_builder() {
  docker buildx inspect "$builder" > /dev/null 2>&1 && return
  echo "creating the buildx builder '$builder'"
  docker buildx create --name "$builder" --driver docker-container --bootstrap > /dev/null
}

# find_registry: prints the registry of REPO. a name without a host belongs to Docker Hub.
find_registry() {
  local first=${repo%%/*}
  case "$first" in
    *.* | *:* | localhost) echo "$first" ;;
    *) echo docker.io ;;
  esac
}

log_in() {
  local registry
  registry=$(find_registry)
  echo "logging in to $registry"
  if [ -n "${REGISTRY_USER:-}" ] && [ -n "${REGISTRY_PASSWORD:-}" ]; then
    docker login "$registry" --username "$REGISTRY_USER" --password-stdin <<< "$REGISTRY_PASSWORD"

  else
    docker login "$registry"
  fi
}

# build_role role: builds and pushes one of the two images
build_role() {
  local image=$repo-$1-base output=--push
  [ "$push" = 1 ] || output=--output=type=cacheonly
  echo "building $image:$version for $platforms"
  docker buildx build --builder "$builder" --platform "$platforms" --target "$1" --tag "$image:$version" --tag "$image:latest" "$output" "$root/base"
  [ "$push" != 1 ] || docker buildx imagetools inspect "$image:$version"
}

main() {
  prepare_builder
  if [ "$push" = 1 ] && [ "${SKIP_LOGIN:-0}" != 1 ]; then
    log_in
  fi

  build_role gateway
  build_role instance
}

main
