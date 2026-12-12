#!/bin/bash
# Build the userlandhost base images as multi-arch images and push them. Needs docker buildx.
# Builds both role images from the one base/ context: <REPO>-gateway-base and <REPO>-instance-base.
# See README.md. Tags :<VERSION> (arg 1, or `git describe`) and :latest.
#   REPO=docker.io/<user>/userlandhost scripts/publish.sh [v0.1.0]
# Env: REPO (required, a prefix); PLATFORMS; PUSH=0 (build only); REGISTRY_USER + REGISTRY_PASSWORD (non-interactive login); SKIP_LOGIN=1.

set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

REPO="${REPO:?set REPO=<registry>/<namespace>/userlandhost (e.g. docker.io/me/userlandhost or ghcr.io/me/userlandhost); the gateway/instance images are pushed as <REPO>-gateway-base and <REPO>-instance-base}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
PUSH="${PUSH:-1}"
VERSION="${1:-$(git -C "$ROOT" describe --tags --always 2>/dev/null || echo dev)}"

# Multi-platform builds need the docker-container driver (the default "docker" driver cannot emit a multi-arch manifest).
# Create a dedicated builder once.
BUILDER=userlandhost-builder
if ! docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
    echo "creating buildx builder '$BUILDER' (docker-container driver)"
    docker buildx create --name "$BUILDER" --driver docker-container --bootstrap >/dev/null
fi

out=(--push)
[ "$PUSH" = 1 ] || out=(--output=type=cacheonly)

# --- registry login (only when pushing) -----------------------------------
# Registry host = first path segment of REPO; a bare Docker Hub name like "me/userlandhost" (no host) logs in to docker.io.
if [ "$PUSH" = 1 ] && [ "${SKIP_LOGIN:-0}" != 1 ]; then
    registry="${REPO%%/*}"
    case "$registry" in
        *.*|*:*|localhost) ;;         # looks like a host[:port]
        *) registry="docker.io" ;;    # bare Docker Hub shorthand
    esac
    if [ -n "${REGISTRY_USER:-}" ] && [ -n "${REGISTRY_PASSWORD:-}" ]; then
        echo "logging in to ${registry} as ${REGISTRY_USER} (non-interactive)"
        printf '%s' "${REGISTRY_PASSWORD}" \
            | docker login "$registry" -u "${REGISTRY_USER}" --password-stdin
    else
        echo "logging in to ${registry} (set REGISTRY_USER + REGISTRY_PASSWORD to script this)"
        docker login "$registry"
    fi
fi

echo "building from ${REPO}"
echo "  version   : ${VERSION}"
echo "  platforms : ${PLATFORMS}"
echo "  push      : ${PUSH}"

build_target() {
    target="$1"
    image="${REPO}-${target}-base"
    echo "building ${image} (target ${target})"
    docker buildx build \
        --builder "$BUILDER" \
        --platform "$PLATFORMS" \
        --target "$target" \
        -t "${image}:${VERSION}" \
        -t "${image}:latest" \
        "${out[@]}" \
        "$ROOT/base"
    if [ "$PUSH" = 1 ]; then
        echo "pushed ${image}:${VERSION} and ${image}:latest"
        docker buildx imagetools inspect "${image}:${VERSION}"
    fi
}

build_target gateway
build_target instance
