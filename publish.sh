#!/bin/bash
# Build userlandhost-base as a multi-arch image and push it. Needs docker buildx.
# See README.md. Tags :<VERSION> (arg 1, or `git describe`) and :latest.
#   REPO=docker.io/<user>/userlandhost-base ./publish.sh [v0.1.0]
# Env: REPO (required); PLATFORMS; PUSH=0 (build only); REGISTRY_USER + REGISTRY_PASSWORD (non-interactive login); SKIP_LOGIN=1.

set -Eeuo pipefail

DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

REPO="${REPO:?set REPO=<registry>/<namespace>/userlandhost-base (e.g. docker.io/me/userlandhost-base or ghcr.io/me/userlandhost-base)}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
PUSH="${PUSH:-1}"
VERSION="${1:-$(git -C "$DIR" describe --tags --always 2>/dev/null || echo dev)}"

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
# Registry host = first path segment of REPO; a bare Docker Hub name like "me/userlandhost-base" (no host) logs in to docker.io.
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

echo "building ${REPO}"
echo "  version   : ${VERSION}"
echo "  platforms : ${PLATFORMS}"
echo "  push      : ${PUSH}"

docker buildx build \
    --builder "$BUILDER" \
    --platform "$PLATFORMS" \
    -t "${REPO}:${VERSION}" \
    -t "${REPO}:latest" \
    "${out[@]}" \
    "$DIR/base"

if [ "$PUSH" = 1 ]; then
    echo
    echo "pushed ${REPO}:${VERSION} and ${REPO}:latest — manifest:"
    docker buildx imagetools inspect "${REPO}:${VERSION}"
fi
