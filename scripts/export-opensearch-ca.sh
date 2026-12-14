#!/usr/bin/env bash
# =====================================================================
# Flash Sale B2C - Export the OpenSearch CA from the built/pulled image
# =====================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(dirname "$SCRIPT_DIR")"
cd "$DEPLOY_DIR"

OS_IMAGE="${OS_IMAGE:-ghcr.io/ngominhkhoi05/flash-sale-b2c-opensearch:3-local}"
OUT_DIR="$DEPLOY_DIR/secrets/opensearch"
OUT_FILE="$OUT_DIR/ca.pem"

echo "==> Exporting the OpenSearch CA from image '${OS_IMAGE}'"

if ! docker image inspect "$OS_IMAGE" >/dev/null 2>&1; then
    echo "Image '${OS_IMAGE}' not found locally. Pulling..."
    if ! docker pull "$OS_IMAGE"; then
        echo "ERROR: Could not find or pull '${OS_IMAGE}'."
        echo "Build locally with 'docker compose build opensearch' or check GHCR visibility."
        exit 1
    fi
fi

mkdir -p "$OUT_DIR"

TMP_CONTAINER=$(docker create "$OS_IMAGE" 2>/dev/null)
trap 'docker rm -f "$TMP_CONTAINER" >/dev/null 2>&1 || true' EXIT

if ! docker cp "$TMP_CONTAINER:/usr/share/opensearch/config/root-ca.pem" "$OUT_FILE" 2>/dev/null; then
    echo "ERROR: Could not read root-ca.pem from '${OS_IMAGE}'."
    exit 1
fi

chmod 644 "$OUT_FILE"

if ! head -1 "$OUT_FILE" | grep -q "BEGIN CERTIFICATE"; then
    echo "ERROR: ${OUT_FILE} is not a PEM certificate - aborting."
    rm -f "$OUT_FILE"
    exit 1
fi

echo "OK: CA exported to ${OUT_FILE}"
echo "Next step: ./scripts/build-truststore.sh"
