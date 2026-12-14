# Flash Sale B2C - Deployment Guide

> **Hướng dẫn đầy đủ từ A → Z (VPS mới + GHCR + Cloudflare Tunnel + .env)**: xem [docs/DEPLOY-A-TO-Z.md](docs/DEPLOY-A-TO-Z.md).
>
> Hướng dẫn triển khai **6 services** (`redis`, `opensearch`, `image-embedding`, `backend`, `frontend`, `nginx`) trên **1 VPS Ubuntu 24.04 (4 GB RAM / 4 vCPU / 40 GB Disk)** theo mô hình **GHCR + Cloudflare Tunnel** (`https://vibe-mart-utc2.canluaz.io.vn`). Database dùng **Supabase Cloud**.

---

## 1. Kiến trúc tổng thể

```text
User (HTTPS)
  │
  ▼
Cloudflare Edge ──(Tunnel)──▶ VPS Host (cloudflared)
                                  │
                                  ▼  http://127.0.0.1:80
                            [ nginx :80 ]
                              ├── /              ──▶ frontend (Next.js :3000)
                              ├── /api/*, /ws    ──▶ backend  (Spring Boot :8080)
                              └── /actuator/*    ──▶ backend  (:8080)
                                                       ├── redis (:6379)
                                                       ├── opensearch (:9200, TLS + truststore)
                                                       ├── image-embedding (:8000, CLIP)
                                                       └── Supabase Postgres / Cloudinary / ZaloPay
```

Bố cục thư mục trên VPS:
```text
/opt/flash-sale/
├── deploy-b2c-utc2/       (ngominhkhoi05/deploy-b2c-utc2, nhánh main)
├── flash-sale-b2c-UTC2/   (ngominhkhoi05/flash-sale-b2c-UTC2, nhánh dev)
└── flash-sale-b2c-fe/     (ngominhkhoi05/flash-sale-b2c-fe, nhánh dev)
```

---

## 2. Chuẩn bị trước khi lên VPS (trên GitHub)

1. Vào repo `ngominhkhoi05/deploy-b2c-utc2` → **Actions** → **Deploy to VPS (GHCR)** → **Run workflow**:
   - `target`: `all`
   - `skip_vps_deploy`: `true`
   - Chờ workflow build & push 4 image lên `ghcr.io/ngominhkhoi05/...`.
2. Vào GitHub cá nhân → tab **Packages** → chuyển **4 package** sau sang **Public** (chỉ làm 1 lần):
   - `flash-sale-b2c-backend`
   - `flash-sale-b2c-frontend`
   - `flash-sale-b2c-opensearch`
   - `flash-sale-b2c-image-embedding`

---

## 3. Cài đặt lần đầu trên VPS Ubuntu 24.04

SSH vào VPS bằng `root`:

```bash
mkdir -p /opt/flash-sale
git clone https://github.com/ngominhkhoi05/deploy-b2c-utc2.git /opt/flash-sale/deploy-b2c-utc2
cd /opt/flash-sale/deploy-b2c-utc2
chmod +x scripts/*.sh
./scripts/bootstrap.sh
```

Lần chạy đầu sẽ tự động:
- Cài `git`, `curl`, `ufw`, **Docker Engine + Compose plugin**.
- Tạo **Swap 4 GB** (`/swapfile`).
- Mở UFW (`22/tcp` inbound, `443/tcp` outbound).
- Clone `flash-sale-b2c-UTC2` (`dev`) và `flash-sale-b2c-fe` (`dev`) vào `/opt/flash-sale/`.
- Tạo `.env` từ `.env.example` và `redis.env` từ `redis.env.example`, rồi dừng lại để bạn điền biến thật.

Mở file `.env` điền các giá trị thật (Supabase DB, `JWT_SECRET`, `OPENSEARCH_INITIAL_ADMIN_PASSWORD`, `OPENSEARCH_PASSWORD`, `SEARCH_CURSOR_SECRET`, `CLOUDINARY_*`, `GOOGLE_*`, `ZALOPAY_*`):

```bash
vi /opt/flash-sale/deploy-b2c-utc2/.env
```

Sau khi điền xong, chạy lại:

```bash
cd /opt/flash-sale/deploy-b2c-utc2
./scripts/bootstrap.sh
```

Script sẽ kéo toàn bộ 6 image về, xuất OpenSearch CA, build `truststore.p12`, khởi động cả 6 container và xác minh TLS + healthcheck.

---

## 4. Cài Cloudflare Tunnel & Reindex lần đầu

1. Xem hướng dẫn cài `cloudflared` tại [docs/SSL.md](docs/SSL.md) (trỏ Public Hostname `vibe-mart-utc2.canluaz.io.vn` về `http://127.0.0.1:80`).
2. Nạp dữ liệu tìm kiếm lần đầu (thay `$ADMIN_TOKEN` bằng JWT admin):

```bash
# Reindex OpenSearch (full-text search)
curl -X POST http://localhost:8080/api/v1/admin/search/reindex \
  -H "Authorization: Bearer $ADMIN_TOKEN"

# Reindex Image Search (pgvector + CLIP)
curl -X POST http://localhost:8080/api/v1/admin/products/image-search/reindex \
  -H "Authorization: Bearer $ADMIN_TOKEN"
```

---

## 5. Kiểm tra & Vận hành hằng ngày

```bash
cd /opt/flash-sale/deploy-b2c-utc2
./scripts/check-health.sh
docker compose ps
docker compose logs -f backend
```

Xem chi tiết luồng CI/CD tự động ở [docs/ci-cd.md](docs/ci-cd.md).
