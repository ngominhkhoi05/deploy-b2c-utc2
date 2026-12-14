#!/usr/bin/env bash
# =====================================================================
# Flash Sale B2C - Health check (run on VPS)
# =====================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(dirname "$SCRIPT_DIR")"
cd "$DEPLOY_DIR"

OS_IMAGE="${OS_IMAGE:-ghcr.io/ngominhkhoi05/flash-sale-b2c-opensearch:3-local}"
SITE_URL=$(grep '^NEXT_PUBLIC_SITE_URL=' .env 2>/dev/null | cut -d= -f2- || echo "https://vibe-mart-utc2.canluaz.io.vn")
REDIS_PASSWORD=$(grep '^REDIS_PASSWORD=' redis.env 2>/dev/null | cut -d= -f2- || true)

if [ -n "$REDIS_PASSWORD" ]; then
    REDIS_CMD="docker exec flash-sale-b2c-redis redis-cli -a $REDIS_PASSWORD --no-auth-warning"
else
    REDIS_CMD="docker exec flash-sale-b2c-redis redis-cli"
fi

echo "================================================="
echo "  Flash Sale B2C - Health Check"
echo "  Site: $SITE_URL"
echo "  Time: $(date)"
echo "================================================="
echo ""

echo "> Docker containers:"
docker compose ps
echo ""

echo "> Redis status:"
$REDIS_CMD ping 2>&1 || echo "FAIL: Redis not responding"
echo ""

echo "> Image Embedding (direct :8000):"
curl -s -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" \
    "http://localhost:8000/health" 2>&1 || echo "FAIL: Image Embedding not responding"
echo ""

echo "> OpenSearch (direct :9200):"
OS_HTTP=$(curl -s -k -o /dev/null -w "%{http_code}" \
    "https://localhost:9200" 2>/dev/null || echo "000")
if [ "$OS_HTTP" = "401" ] || [ "$OS_HTTP" = "200" ]; then
    echo "HTTP $OS_HTTP (OpenSearch responding)"
elif [ "$OS_HTTP" = "000" ]; then
    echo "FAIL: OpenSearch not responding -> full-text search falls back to DB LIKE"
else
    echo "WARN: OpenSearch returned HTTP $OS_HTTP"
fi
echo ""

echo "> OpenSearch TLS (hostname 'opensearch' + backend CA):"
CA_FILE="./secrets/opensearch/ca.pem"
TRUSTSTORE_FILE="./secrets/opensearch/truststore.p12"

if [ ! -f "$CA_FILE" ]; then
    echo "FAIL: CA file not found: ${CA_FILE} (run ./scripts/export-opensearch-ca.sh)"
elif [ ! -f "$TRUSTSTORE_FILE" ]; then
    echo "FAIL: truststore not found: ${TRUSTSTORE_FILE} (run ./scripts/build-truststore.sh)"
else
    HAS_CA=$(docker run --rm \
        -v "$DEPLOY_DIR/${TRUSTSTORE_FILE#./}:/truststore.p12:ro" \
        --entrypoint sh \
        eclipse-temurin:25-jre-jammy -c "
            keytool -list -keystore /truststore.p12 -storetype PKCS12 -storepass changeit 2>/dev/null \
                | grep -c 'fs-search-ca'
        " 2>/dev/null | tr -d '[:space:]')

    TLS_HTTP=$(docker run --rm \
        --network flash-sale-net \
        --env-file "$DEPLOY_DIR/.env" \
        -v "$DEPLOY_DIR/${CA_FILE#./}:/ca.pem:ro" \
        --entrypoint sh \
        "$OS_IMAGE" -c '
            curl --cacert /ca.pem -s -o /dev/null -w "%{http_code}" \
                -u "admin:${OPENSEARCH_INITIAL_ADMIN_PASSWORD}" \
                https://opensearch:9200/_cluster/health 2>/dev/null
        ' 2>/dev/null | tr -d '[:space:]')

    if [ "${HAS_CA:-0}" -lt 1 ]; then
        echo "FAIL: backend truststore does NOT contain alias fs-search-ca"
    elif [ "${TLS_HTTP:-000}" = "200" ]; then
        echo "OK: TLS handshake succeeded (HTTP 200 via hostname 'opensearch')"
    else
        echo "FAIL: TLS handshake failed (HTTP ${TLS_HTTP:-000})"
    fi
fi
echo ""

echo "> Backend /actuator/health (direct :8080):"
curl -s -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" \
    "http://localhost:8080/actuator/health" 2>&1 || echo "FAIL: Backend not responding"
echo ""

echo "> Frontend via Nginx (localhost:80):"
curl -s -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" \
    "http://localhost/" 2>&1 || echo "FAIL: Frontend not responding"
echo ""

echo "> Backend API via Nginx (/api/v1/products):"
curl -s -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" \
    "http://localhost/api/v1/products" 2>&1 || echo "FAIL: API not responding"
echo ""

echo "> WebSocket endpoint (/ws/info):"
curl -s -o /dev/null -w "HTTP %{http_code} (%{time_total}s)\n" \
    "http://localhost/ws/info" 2>&1 || echo "FAIL: WebSocket not responding"
echo ""

echo "> Memory & Swap:"
free -h
echo ""

echo "> Disk usage:"
df -h / | tail -1
echo ""

echo "> Docker volumes:"
docker system df -v 2>&1 | grep -E "(VOLUME|flash-sale)" || echo "  (none found)"
echo ""

echo "Health check complete."
