#!/bin/bash
#
# Build userlandhost-base as a multi-arch image and push it to a container
# registry (Docker Hub, GitHub Container Registry, or any OCI registry).
#
# Prerequisites
#   - docker buildx (ships with modern Docker Desktop / Engine).
#
# The script logs in to the target registry before pushing. Give credentials via
# REGISTRY_USER + REGISTRY_PASSWORD to run unattended (piped through
# --password-stdin, never placed on the command line); otherwise it falls back to
# an interactive `docker login` prompt. Pass SKIP_LOGIN=1 if you are already
# authenticated. No credential is stored by this script.
#
# Usage
#   REPO=docker.io/<user>/userlandhost-base ./publish.sh            # tag = git describe + latest
#   REPO=ghcr.io/<user>/userlandhost-base   ./publish.sh v0.1.0     # tag = v0.1.0 + latest
#
# Environment
#   REPO              (required) full image repository, <registry>/<namespace>/<name>.
#   PLATFORMS         (optional) default "linux/amd64,linux/arm64".
#   PUSH              (optional) "1" (default) to push; "0" to build only (no registry).
#   REGISTRY_USER     (optional) username for non-interactive login.
#   REGISTRY_PASSWORD (optional) password/token for non-interactive login.
#   SKIP_LOGIN        (optional) "1" to skip login (already authenticated).
#
# The image is tagged :<VERSION> and :latest. VERSION is the first argument, or
# `git describe` if omitted.

set -Eeuo pipefail

DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

REPO="${REPO:?set REPO=<registry>/<namespace>/userlandhost-base (e.g. docker.io/me/userlandhost-base or ghcr.io/me/userlandhost-base)}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
PUSH="${PUSH:-1}"
VERSION="${1:-$(git -C "$DIR" describe --tags --always 2>/dev/null || echo dev)}"

# Multi-platform builds need the docker-container driver (the default "docker"
# driver cannot emit a multi-arch manifest). Create a dedicated builder once.
BUILDER=userlandhost-builder
if ! docker buildx inspect "$BUILDER" >/dev/null 2>&1; then
    echo "creating buildx builder '$BUILDER' (docker-container driver)"
    docker buildx create --name "$BUILDER" --driver docker-container --bootstrap >/dev/null
fi

out=(--push)
[ "$PUSH" = 1 ] || out=(--output=type=cacheonly)

# --- registry login (only when pushing) -----------------------------------
# Registry host = first path segment of REPO; a bare Docker Hub name like
# "me/userlandhost-base" (no host) logs in to docker.io.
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
