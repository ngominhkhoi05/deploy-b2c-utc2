#!/usr/bin/env bash
# =====================================================================
# Flash Sale B2C - Deploy stack on VPS (Ubuntu)
# =====================================================================

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(dirname "$SCRIPT_DIR")"
cd "$DEPLOY_DIR"

OS_IMAGE="${OS_IMAGE:-ghcr.io/ngominhkhoi05/flash-sale-b2c-opensearch:3-local}"

echo "=================================================="
echo "  Flash Sale B2C - Deploy"
echo "  Working dir: $DEPLOY_DIR"
echo "=================================================="

detect_editor() {
    if [ -n "${EDITOR:-}" ] && command -v "$EDITOR" >/dev/null 2>&1; then
        echo "$EDITOR"
        return 0
    fi
    if command -v nano >/dev/null 2>&1; then
        echo "nano"
        return 0
    fi
    echo "vi"
}

if [ ! -f ".env" ]; then
    _ED="$(detect_editor)"
    echo "ERROR: Missing .env. Copy from .env.example and fill real values:"
    echo "  cp .env.example .env && ${_ED} .env"
    exit 1
fi

if [ ! -f "redis.env" ]; then
    echo "ERROR: Missing redis.env. Copy from redis.env.example:"
    echo "  cp redis.env.example redis.env && $(detect_editor) redis.env"
    exit 1
fi

echo "==> Preparing OpenSearch truststore for backend..."
if ! ./scripts/export-opensearch-ca.sh; then
    echo "ERROR: Failed to export OpenSearch CA."
    exit 1
fi

if ! ./scripts/build-truststore.sh; then
    echo "ERROR: Failed to build backend truststore."
    exit 1
fi

echo "==> Starting Docker Compose stack..."
if ! docker compose up -d; then
    echo ""
    echo "ERROR: docker compose up failed."
    echo "  - Check logs: docker compose logs --tail=50"
    echo "  - If 'incorrect label com.docker.compose.network', remove stale network:"
    echo "      docker network rm flash-sale-net && ./scripts/deploy.sh"
    exit 1
fi

echo ""
echo "==> Container status:"
docker compose ps

RUNNING=$(docker compose ps --status running -q | wc -l | tr -d ' ')
# 6 services: redis, opensearch, image-embedding, backend, frontend, nginx.
EXPECTED=6

echo ""
if [ "$RUNNING" -lt "$EXPECTED" ]; then
    echo "=================================================="
    echo "  WARNING: Deploy incomplete ($RUNNING/$EXPECTED containers running)."
    echo "=================================================="
    echo "Check logs:"
    echo "  docker compose logs --tail=50 opensearch"
    echo "  docker compose logs --tail=50 backend"
    echo "  docker compose logs --tail=50 image-embedding"
    echo "  docker compose logs --tail=50 frontend"
    echo ""
    echo "If backend is still 'starting', wait and check again:"
    echo "  sleep 30 && docker compose ps && ./scripts/check-health.sh"
    exit 1
fi

echo ""
echo "==> Verifying TLS backend <-> OpenSearch..."
TLS_HTTP=$(docker run --rm \
    --network flash-sale-net \
    --env-file "$DEPLOY_DIR/.env" \
    -v "$DEPLOY_DIR/secrets/opensearch/ca.pem:/ca.pem:ro" \
    --entrypoint sh \
    "$OS_IMAGE" -c '
        curl --cacert /ca.pem -s -o /dev/null -w "%{http_code}" \
            -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
            https://opensearch:9200/_cluster/health 2>/dev/null
    ' 2>/dev/null | tr -d '[:space:]')

if [ "${TLS_HTTP:-000}" = "200" ]; then
    echo "OK: TLS backend <-> OpenSearch verified (HTTP 200 via hostname 'opensearch')"
else
    echo ""
    echo "=================================================="
    echo "  WARNING: TLS to OpenSearch FAILED (HTTP ${TLS_HTTP:-000})"
    echo "=================================================="
    echo "Run:"
    echo "  ./scripts/export-opensearch-ca.sh"
    echo "  ./scripts/build-truststore.sh"
    echo "  docker compose up -d --force-recreate backend"
    exit 1
fi

echo "=================================================="
echo "  Deploy complete! ($RUNNING/$EXPECTED containers running)"
echo "=================================================="
echo ""
echo "Next steps:"
echo "  - Health check:   ./scripts/check-health.sh"
echo "  - Logs backend:   docker compose logs -f backend"
echo "  - Logs FE:        docker compose logs -f frontend"
echo "  - Reindex OpenSearch (run once after initial deploy with ADMIN_TOKEN):"
echo "      curl -X POST http://localhost:8080/api/v1/admin/search/reindex -H \"Authorization: Bearer \$ADMIN_TOKEN\""
echo "  - Reindex Image Search (run once if products already exist):"
echo "      curl -X POST http://localhost:8080/api/v1/admin/products/image-search/reindex -H \"Authorization: Bearer \$ADMIN_TOKEN\""
