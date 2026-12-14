#!/usr/bin/env bash
# =====================================================================
# Flash Sale B2C - First-time Bootstrap & Deploy (Ubuntu 24.04 VPS)
# =====================================================================
# Usage (run as root on VPS):
#   git clone https://github.com/ngominhkhoi05/deploy-b2c-utc2.git /opt/flash-sale/deploy-b2c-utc2
#   cd /opt/flash-sale/deploy-b2c-utc2
#   chmod +x scripts/*.sh
#   ./scripts/bootstrap.sh
# =====================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(dirname "$SCRIPT_DIR")"
PARENT_DIR="$(dirname "$DEPLOY_DIR")"
cd "$DEPLOY_DIR"

BE_REPO_URL="https://github.com/ngominhkhoi05/flash-sale-b2c-UTC2.git"
FE_REPO_URL="https://github.com/ngominhkhoi05/flash-sale-b2c-fe.git"
BE_DIR="$PARENT_DIR/flash-sale-b2c-UTC2"
FE_DIR="$PARENT_DIR/flash-sale-b2c-fe"

echo "=================================================="
echo "  Flash Sale B2C - VPS Bootstrap"
echo "  Deploy dir: $DEPLOY_DIR"
echo "  Parent dir: $PARENT_DIR"
echo "=================================================="

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: Please run this script as root (e.g. sudo ./scripts/bootstrap.sh)."
    exit 1
fi

# ─── 1. Base packages + Docker Engine + Compose plugin ──────────────────
echo ""
echo "==> [1/7] Checking base tools and Docker..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y git curl ca-certificates gnupg ufw

if ! command -v docker >/dev/null 2>&1; then
    echo "Installing Docker Engine + Compose plugin..."
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
    chmod a+r /etc/apt/keyrings/docker.asc
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
        > /etc/apt/sources.list.d/docker.list
    apt-get update -y
    apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    systemctl enable --now docker
else
    echo "Docker already installed: $(docker --version)"
fi

if ! docker compose version >/dev/null 2>&1; then
    echo "ERROR: 'docker compose' plugin not available."
    exit 1
fi

# ─── 2. Swap 4GB (critical for 4GB RAM VPS) ─────────────────────────────
echo ""
echo "==> [2/7] Checking swap..."
if [ -z "$(swapon --show --noheadings)" ]; then
    if [ ! -f /swapfile ]; then
        echo "Creating 4GB swapfile at /swapfile..."
        fallocate -l 4G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=4096 status=progress
        chmod 600 /swapfile
        mkswap /swapfile
    fi
    swapon /swapfile
    if ! grep -q '^/swapfile ' /etc/fstab; then
        echo '/swapfile none swap sw 0 0' >> /etc/fstab
    fi
    echo "Swap enabled:"
    free -h
else
    echo "Swap already active:"
    swapon --show
fi

# ─── 3. UFW Firewall (Cloudflare Tunnel needs outbound 443 + inbound SSH) ─
echo ""
echo "==> [3/7] Checking UFW firewall..."
if ufw status | grep -q "Status: inactive"; then
    ufw allow 22/tcp
    ufw allow out 443/tcp
    ufw --force enable
    echo "UFW enabled (22/tcp in, 443/tcp out)."
else
    echo "UFW already active (skipping to avoid overwriting custom rules)."
fi

# ─── 4. Clone / sync sibling BE & FE repos ──────────────────────────────
echo ""
echo "==> [4/7] Syncing sibling backend & frontend repos..."
if [ -d "$BE_DIR/.git" ]; then
    echo "Updating backend repo ($BE_DIR)..."
    git -C "$BE_DIR" fetch origin dev
    git -C "$BE_DIR" checkout dev
    git -C "$BE_DIR" pull --ff-only origin dev
else
    echo "Cloning backend repo to $BE_DIR..."
    git clone -b dev "$BE_REPO_URL" "$BE_DIR"
fi

if [ -d "$FE_DIR/.git" ]; then
    echo "Updating frontend repo ($FE_DIR)..."
    git -C "$FE_DIR" fetch origin dev
    git -C "$FE_DIR" checkout dev
    git -C "$FE_DIR" pull --ff-only origin dev
else
    echo "Cloning frontend repo to $FE_DIR..."
    git clone -b dev "$FE_REPO_URL" "$FE_DIR"
fi

# ─── 5. Prepare .env & redis.env and validate values ─────────────────────
echo ""
echo "==> [5/7] Checking .env and redis.env..."
CREATED_ENV=0
if [ ! -f ".env" ]; then
    cp .env.example .env
    CREATED_ENV=1
fi
if [ ! -f "redis.env" ]; then
    cp redis.env.example redis.env
    CREATED_ENV=1
fi

if [ "$CREATED_ENV" -eq 1 ]; then
    echo ""
    echo "=================================================="
    echo "  Created .env and/or redis.env from templates."
    echo "=================================================="
    echo "Next step: fill real values into $DEPLOY_DIR/.env (and redis.env if using Redis password),"
    echo "then re-run: ./scripts/bootstrap.sh"
    exit 0
fi

get_env_val() {
    local file="$1" key="$2"
    grep -E "^${key}=" "$file" 2>/dev/null | head -1 | cut -d= -f2- || true
}

REQUIRED_KEYS=(
    DB_HOST
    DB_USERNAME
    DB_PASSWORD
    JWT_SECRET
    OPENSEARCH_INITIAL_ADMIN_PASSWORD
    OPENSEARCH_PASSWORD
    SEARCH_CURSOR_SECRET
)

MISSING_OR_PLACEHOLDER=()
for k in "${REQUIRED_KEYS[@]}"; do
    val="$(get_env_val .env "$k")"
    if [ -z "$val" ] || [[ "$val" == *"<"* ]] || [[ "$val" == *">"* ]]; then
        MISSING_OR_PLACEHOLDER+=("$k")
    fi
done

if grep -qE '^[^#].*<.*>' .env; then
    while IFS= read -r line; do
        key="${line%%=*}"
        case " ${MISSING_OR_PLACEHOLDER[*]} " in
            *" $key "*) ;;
            *) MISSING_OR_PLACEHOLDER+=("$key (still contains placeholder <...>)") ;;
        esac
    done < <(grep -E '^[^#].*<.*>' .env)
fi

if [ "${#MISSING_OR_PLACEHOLDER[@]}" -gt 0 ]; then
    echo ""
    echo "ERROR: .env is incomplete. Please update these keys in $DEPLOY_DIR/.env:"
    for item in "${MISSING_OR_PLACEHOLDER[@]}"; do
        echo "  - $item"
    done
    echo ""
    echo "Edit with: vi $DEPLOY_DIR/.env"
    echo "Then re-run: ./scripts/bootstrap.sh"
    exit 1
fi

OS_INIT_PW="$(get_env_val .env OPENSEARCH_INITIAL_ADMIN_PASSWORD)"
OS_PW="$(get_env_val .env OPENSEARCH_PASSWORD)"
if [ "$OS_INIT_PW" != "$OS_PW" ]; then
    echo "ERROR: OPENSEARCH_INITIAL_ADMIN_PASSWORD and OPENSEARCH_PASSWORD in .env must match."
    exit 1
fi

REDIS_PW_ENV="$(get_env_val .env REDIS_PASSWORD)"
REDIS_PW_FILE="$(get_env_val redis.env REDIS_PASSWORD)"
if [ "$REDIS_PW_ENV" != "$REDIS_PW_FILE" ]; then
    echo "ERROR: REDIS_PASSWORD in .env and redis.env do not match."
    exit 1
fi

# ─── 6. Pull GHCR + registry images ─────────────────────────────────────
echo ""
echo "==> [6/7] Pulling Docker images from GHCR / Docker Hub..."
if ! docker compose pull; then
    echo ""
    echo "ERROR: docker compose pull failed."
    echo "If GHCR returned 'denied' / 'unauthorized', make sure these 4 packages"
    echo "on GitHub (https://github.com/ngominhkhoi05?tab=packages) are set to Public"
    echo "(or run 'docker login ghcr.io' on this VPS):"
    echo "  - flash-sale-b2c-backend"
    echo "  - flash-sale-b2c-frontend"
    echo "  - flash-sale-b2c-opensearch"
    echo "  - flash-sale-b2c-image-embedding"
    exit 1
fi

# ─── 7. Deploy stack via deploy.sh ──────────────────────────────────────
echo ""
echo "==> [7/7] Running deploy.sh..."
chmod +x "$DEPLOY_DIR"/scripts/*.sh
./scripts/deploy.sh
