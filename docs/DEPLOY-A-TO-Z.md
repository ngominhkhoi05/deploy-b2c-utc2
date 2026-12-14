# Hướng dẫn Deploy từ A → Z (VPS Ubuntu 24 + GHCR + Cloudflare Tunnel)

> **Domain**: `https://vibe-mart-utc2.canluaz.io.vn`  
> **Cấu hình VPS mục tiêu**: Ubuntu 24.04 LTS — 4 GB RAM / 4 vCPU / 40 GB Disk  
> **Kiến trúc**: Build image trên GitHub Actions → lưu tại GHCR → VPS chỉ `pull` & chạy **6 containers** (`redis`, `opensearch`, `image-embedding`, `backend`, `frontend`, `nginx`) + **Supabase Cloud DB** + **Cloudflare Tunnel**.

---

## Mục lục

1. [Bước 1: Build sẵn 4 image lên GHCR & mở Public](#bước-1-build-sẵn-4-image-lên-ghcr--mở-public)
2. [Bước 2: Tạo SSH Key trên VPS & gắn GitHub Secrets](#bước-2-tạo-ssh-key-trên-vps--gắn-github-secrets)
3. [Bước 3: Chạy `bootstrap.sh` & cấu hình `.env` trên VPS](#bước-3-chạy-bootstrapsh--cấu-hình-env-trên-vps)
4. [Bước 4: Cấu hình Cloudflare Tunnel](#bước-4-cấu-hình-cloudflare-tunnel)
5. [Bước 5: Kiểm tra & Reindex dữ liệu tìm kiếm lần đầu](#bước-5-kiểm-tra--reindex-dữ-liệu-tìm-kiếm-lần-đầu)
6. [Bước 6: Vận hành & CI/CD hằng ngày](#bước-6-vận-hành--cicd-hằng-ngày)
7. [Bước 7: Thêm / sửa biến môi trường (`.env`) sau này](#bước-7-thêm--sửa-biến-môi-trường-env-sau-này)
8. [Bước 8: Xử lý sự cố thường gặp](#bước-8-xử-lý-sự-cố-thường-gặp)

---

## Bước 1: Build sẵn 4 image lên GHCR & mở Public

Làm bước này **trên trình duyệt GitHub** trước khi chạy script trên VPS:

1. Vào repo `https://github.com/ngominhkhoi05/deploy-b2c-utc2` → tab **Actions** → chọn workflow **Deploy to VPS (GHCR)**.
2. Bấm **Run workflow**:
   - `target`: chọn **`all`**
   - `skip_vps_deploy`: tích **`true`** (chỉ build & đẩy 4 image lên GHCR, chưa SSH vào VPS)
   - Bấm **Run workflow** và chờ job `build-images` hoàn tất xanh.
3. Vào trang cá nhân GitHub → tab **Packages** (`https://github.com/ngominhkhoi05?tab=packages`). Lần đầu push, GitHub mặc định để package ở chế độ Private — hãy chuyển **cả 4 package** sang **Public** (chỉ làm 1 lần duy nhất):
   - `flash-sale-b2c-backend`
   - `flash-sale-b2c-frontend`
   - `flash-sale-b2c-opensearch`
   - `flash-sale-b2c-image-embedding`
   - *Cách đổi*: bấm vào từng package → **Package settings** (bên phải) → cuộn xuống **Danger Zone** → **Change visibility** → chọn **Public**.

> Sau khi 4 package là Public, VPS Ubuntu chỉ cần `docker compose pull` mà không cần `docker login ghcr.io`.

---

## Bước 2: Tạo SSH Key trên VPS & gắn GitHub Secrets

### 2.1. Tạo SSH key cho GitHub Actions trên VPS

SSH vào VPS Ubuntu 24 mới bằng quyền `root` và chạy:

```bash
ssh-keygen -t ed25519 -C "github-actions-deploy" -f ~/.ssh/github_deploy -N ""
cat ~/.ssh/github_deploy.pub >> ~/.ssh/authorized_keys
chmod 600 ~/.ssh/authorized_keys
cat ~/.ssh/github_deploy
```

Copy **toàn bộ** nội dung private key vừa in ra (gồm cả dòng `-----BEGIN OPENSSH PRIVATE KEY-----` và `-----END OPENSSH PRIVATE KEY-----`).

### 2.2. Cấu hình Secrets trên GitHub

1. Vào repo `ngominhkhoi05/deploy-b2c-utc2` → **Settings → Secrets and variables → Actions → New repository secret**, thêm 3 secret:
   - `VPS_HOST`: IP public của VPS mới
   - `VPS_USER`: `root`
   - `VPS_SSH_KEY`: toàn bộ private key đã copy ở bước 2.1
2. Kiểm tra trên 2 repo `ngominhkhoi05/flash-sale-b2c-UTC2` và `ngominhkhoi05/flash-sale-b2c-fe` (**Settings → Secrets and variables → Actions**):
   - Phải có secret `DEPLOY_REPO_TOKEN` (là GitHub Personal Access Token còn hạn, có quyền kích hoạt `repository_dispatch` sang `ngominhkhoi05/deploy-b2c-utc2` — ví dụ Classic PAT tick scope `repo`, hoặc Fine-grained PAT cấp `Contents: Read and write` cho repo `deploy-b2c-utc2`).

---

## Bước 3: Chạy `bootstrap.sh` & cấu hình `.env` trên VPS

### 3.1. Chạy lần 1 để cài đặt hạ tầng & tạo file mẫu

Trên VPS (`root`):

```bash
mkdir -p /opt/flash-sale
git clone https://github.com/ngominhkhoi05/deploy-b2c-utc2.git /opt/flash-sale/deploy-b2c-utc2
cd /opt/flash-sale/deploy-b2c-utc2
chmod +x scripts/*.sh
./scripts/bootstrap.sh
```

Lần chạy đầu tiên, `bootstrap.sh` sẽ tự động:
- Cài `git`, `curl`, `ufw`, **Docker Engine + Docker Compose plugin**.
- Tạo **Swap 4 GB** tại `/swapfile` (bảo vệ VPS 4 GB RAM khỏi bị quá tải).
- Bật UFW firewall (`22/tcp` vào, `443/tcp` ra cho Cloudflare Tunnel).
- Clone 2 repo `flash-sale-b2c-UTC2` (`dev`) và `flash-sale-b2c-fe` (`dev`) vào `/opt/flash-sale/` ngang hàng với `deploy-b2c-utc2`.
- Tạo `.env` từ `.env.example` và `redis.env` từ `redis.env.example`, sau đó dừng lại để bạn điền thông tin thật.

### 3.2. Điền biến môi trường vào `.env` (và `redis.env`)

Mở file `.env`:

```bash
vi /opt/flash-sale/deploy-b2c-utc2/.env
```

> **Lưu ý cú pháp**: Không viết `# comment` ở phía sau dấu `=` trên cùng một dòng. Nếu muốn bỏ trống biến nào không dùng, để trống hoàn toàn sau dấu `=` (không giữ lại `<...>`).

Bảng giải thích chi tiết các biến cần điền trong `.env`:

| Nhóm | Biến | Giá trị / Cách lấy |
|---|---|---|
| **Runtime** | `SPRING_PROFILES_ACTIVE` | Giữ `prod` |
| | `TZ` | Giữ `Asia/Ho_Chi_Minh` |
| | `JAVA_OPTS` | Giữ `-Xmx768m -Xms256m -XX:+UseG1GC` (tối ưu cho VPS 4 GB RAM) |
| **Database (Supabase)** | `DB_HOST` | Host Supabase (vd `aws-0-ap-southeast-1.pooler.supabase.com`) |
| | `DB_PORT` | `6543` (Transaction Pooler) hoặc `5432` (Direct) |
| | `DB_NAME` | `postgres` |
| | `DB_USERNAME` | `postgres.<project-ref>` lấy trong Supabase Dashboard → Settings → Database |
| | `DB_PASSWORD` | Mật khẩu DB Supabase |
| | `DB_POOL_MAX_SIZE`, `DB_POOL_MIN_IDLE` | Giữ `20` và `5` |
| **Redis** | `REDIS_HOST`, `REDIS_PORT` | Giữ `redis` và `6379` |
| | `REDIS_PASSWORD` | Để trống nếu không đặt password, hoặc đặt password mạnh và **điền giống hệt** vào file `redis.env` |
| **JWT** | `JWT_SECRET` | Tạo trên VPS: `openssl rand -base64 64 \| tr -d '\n'` (tối thiểu 32 ký tự) |
| | `JWT_EXPIRATION_MS`, `JWT_REFRESH_EXPIRATION_MS` | Giữ `3600000` (1h) và `604800000` (7 ngày) |
| **CORS** | `CORS_ALLOWED_ORIGINS` | Giữ `https://vibe-mart-utc2.canluaz.io.vn,http://localhost:3000` |
| **Cloudinary** | `CLOUDINARY_CLOUD_NAME`, `CLOUDINARY_API_KEY`, `CLOUDINARY_API_SECRET` | Lấy tại `https://console.cloudinary.com/` (cần để upload/xóa ảnh) |
| | `CLOUDINARY_FOLDER` | Giữ `flash-sale-b2c/prod` |
| **Google OAuth2** | `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET` | Lấy tại Google Cloud Console → Credentials (Web application). Authorized redirect URIs phải có `https://vibe-mart-utc2.canluaz.io.vn/auth/google/callback` |
| | `OAUTH2_REDIRECT_URI` | Giữ `https://vibe-mart-utc2.canluaz.io.vn/auth/google/callback` |
| **ZaloPay** | `ZALOPAY_APP_ID`, `ZALOPAY_KEY1`, `ZALOPAY_KEY2`, `ZALOPAY_ENDPOINT` | Giữ cấu hình Sandbox có sẵn (hoặc thay bằng merchant thật) |
| | `ZALOPAY_CALLBACK_URL` | Giữ `https://vibe-mart-utc2.canluaz.io.vn/api/v1/payments/zalopay/callback` |
| **OpenSearch** | `OPENSEARCH_INITIAL_ADMIN_PASSWORD` | Đặt mật khẩu mạnh (8–100 ký tự, có hoa + thường + số + ký tự đặc biệt; yếu sẽ làm container exit 1) |
| | `OPENSEARCH_PASSWORD` | **Bắt buộc giống hệt** `OPENSEARCH_INITIAL_ADMIN_PASSWORD` |
| | `OPENSEARCH_JAVA_OPTS` | Giữ `-Xms512m -Xmx512m` (tối ưu cho VPS 4 GB RAM) |
| | `OPENSEARCH_HOST`, `OPENSEARCH_USERNAME`, `OPENSEARCH_INDEX_ALIAS` | Giữ `https://opensearch:9200`, `admin`, `products` |
| | `SEARCH_CURSOR_SECRET` | Tạo trên VPS: `openssl rand -base64 48 \| tr -d '\n'` |
| **Image Search** | `IMAGE_EMBEDDING_URL` | Giữ `http://image-embedding:8000` |
| **Frontend (tham khảo build-arg)** | `NEXT_PUBLIC_*` | Giữ đúng cho domain `vibe-mart-utc2.canluaz.io.vn` |

Nếu bạn đặt `REDIS_PASSWORD` trong `.env`, mở `redis.env` điền y hệt:

```bash
vi /opt/flash-sale/deploy-b2c-utc2/redis.env
```

### 3.3. Chạy `bootstrap.sh` lần 2 để kéo image & bật stack

```bash
cd /opt/flash-sale/deploy-b2c-utc2
./scripts/bootstrap.sh
```

Script sẽ kiểm tra `.env` hợp lệ, kéo đủ 6 image từ GHCR/Docker Hub về VPS (không build nặng trên VPS), xuất CA từ image OpenSearch, build `secrets/opensearch/truststore.p12`, khởi động cả 6 container và kiểm tra TLS `backend ↔ opensearch`.

---

## Bước 4: Cấu hình Cloudflare Tunnel

1. Vào [Cloudflare Dashboard](https://dash.cloudflare.com/) → **Networking → Tunnels** (hoặc **Zero Trust → Networks → Tunnels**):
   - Xóa tunnel cũ (nếu còn tunnel của VPS cũ đã offline) và bấm **Create a tunnel** → chọn **Cloudflared** → đặt tên (vd `b2c-utc2` hoặc `vibe-mart-utc2-vps`).
   - Copy **Tunnel Token** trong lệnh `cloudflared service install <TOKEN>`.
2. Vào **Cloudflare Dashboard → DNS → Records** của `canluaz.io.vn`:
   - Nếu vẫn còn bản ghi cũ cho `vibe-mart-utc2` (trỏ IP hoặc tunnel cũ), xóa bản ghi đó đi trước. *(Không cần tạo tay lại — bước thêm route bên dưới sẽ tự tạo bản ghi CNAME mới.)*
3. Quay lại màn hình chi tiết Tunnel vừa tạo (đảm bảo đã cài `cloudflared` ở bước 4.7 và trạng thái báo **Healthy**):
   - Bấm **`+ Add route`** (hoặc sang tab **`Routes`**) → chọn **Published application** (tên mới của *Public Hostname*):
   - **Subdomain**: `vibe-mart-utc2`
   - **Domain**: `canluaz.io.vn`
   - **Path (optional)**: để trống
   - **Service URL**: **`http://127.0.0.1:80`** *(bắt buộc dùng `http://` và cổng `80` vì kết nối nội bộ từ `cloudflared` tới Nginx trên cùng VPS không có TLS)*
   - Bấm **Add route**.
4. Vào **SSL/TLS → Overview** của `canluaz.io.vn`:
   - Nếu domain `canluaz.io.vn` đang để **`Full`**, **giữ nguyên `Full`** (Cloudflare Tunnel vẫn hoạt động bình thường với `Full` mà không làm ảnh hưởng các subdomain khác dùng chung `canluaz.io.vn`). Chỉ đổi sang **Flexible** (qua nút **`Configure`** ở góc trên bên phải) hoặc tạo rule riêng cho `vibe-mart-utc2.canluaz.io.vn` nếu gặp lỗi redirect/SSL.
5. Vào **Network**: bật **WebSockets** sang **ON**.
6. Vào **SSL/TLS → Edge Certificates → Minimum TLS Version**: chọn **TLS 1.2**.
7. Trên VPS Ubuntu 24, cài `cloudflared` và chạy dưới dạng systemd service:

```bash
mkdir -p --mode=0755 /usr/share/keyrings
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
  | tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null

echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared $(lsb_release -cs) main" \
  | tee /etc/apt/sources.list.d/cloudflared.list

apt-get update && apt-get install -y cloudflared
cloudflared service install <TUNNEL_TOKEN_MOI>
systemctl status cloudflared
```

---

## Bước 5: Kiểm tra & Reindex dữ liệu tìm kiếm lần đầu

1. Kiểm tra toàn bộ hệ thống trên VPS:

```bash
cd /opt/flash-sale/deploy-b2c-utc2
./scripts/check-health.sh
```

2. Mở trình duyệt vào `https://vibe-mart-utc2.canluaz.io.vn` để xác nhận FE + API + WebSocket hoạt động.
3. Đăng nhập tài khoản **Admin** để lấy JWT token (`$ADMIN_TOKEN`), rồi chạy trên VPS để nạp index tìm kiếm cho dữ liệu đã có trong Supabase:

```bash
# Reindex OpenSearch (full-text search)
curl -X POST http://localhost:8080/api/v1/admin/search/reindex \
  -H "Authorization: Bearer $ADMIN_TOKEN"

# Reindex Image Search (pgvector + CLIP)
curl -X POST http://localhost:8080/api/v1/admin/products/image-search/reindex \
  -H "Authorization: Bearer $ADMIN_TOKEN"
```

---

## Bước 6: Vận hành & CI/CD hằng ngày

- **Cập nhật code Backend hoặc Frontend**: chỉ cần push / merge PR vào nhánh `dev` của repo tương ứng.
  - GitHub Actions tự build image trên runner của GitHub → đẩy lên GHCR → SSH vào VPS chỉ pull đúng image đó → restart đúng container đó (`--no-deps`) → xóa image thừa.
  - VPS 4 GB RAM không phải biên dịch Java hay Next.js.
- **Cập nhật cấu hình trong `deploy-b2c-utc2`**: push lên `main`.
- **Deploy thủ công bất kỳ lúc nào**: vào GitHub Actions của `deploy-b2c-utc2` → **Deploy to VPS (GHCR) → Run workflow** (chọn `target`).
- **Lệnh kiểm tra nhanh trên VPS**:
  ```bash
  cd /opt/flash-sale/deploy-b2c-utc2
  ./scripts/check-health.sh
  docker compose ps
  docker compose logs -f --tail=100 backend
  docker compose logs -f --tail=100 frontend
  ```

---

## Bước 7: Thêm / sửa biến môi trường (`.env`) sau này

Tùy biến dùng cho **Backend** hay **Frontend** mà thao tác khác nhau:

### 7.1. Biến cho Backend (Spring Boot — đọc runtime)
Service `backend` nạp toàn bộ `/opt/flash-sale/deploy-b2c-utc2/.env`, nên **không cần build lại image**:

1. Sửa trực tiếp file `.env` trên VPS:
   ```bash
   vi /opt/flash-sale/deploy-b2c-utc2/.env
   ```
2. **Recreate** container (bắt buộc dùng `--force-recreate`, vì `docker compose restart` không nạp lại `.env` mới):
   ```bash
   cd /opt/flash-sale/deploy-b2c-utc2
   docker compose up -d --force-recreate backend
   ```
3. *(Tùy chọn)* Thêm tên biến mẫu (không ghi secret thật) vào `.env.example` trong `deploy-b2c-utc2` và push lên `main`.

> Lưu ý: 4 biến `REDIS_HOST`, `REDIS_PORT`, `OPENSEARCH_HOST`, `IMAGE_EMBEDDING_URL` đang được cố định trong `docker-compose.yml`. Riêng `REDIS_PASSWORD` phải sửa giống nhau ở cả `.env` lẫn `redis.env` rồi chạy `docker compose up -d --force-recreate redis backend`.

### 7.2. Biến cho Frontend (`NEXT_PUBLIC_*` — đọc lúc build / build-time)
Sửa `.env` trên VPS **không có tác dụng** với `NEXT_PUBLIC_*` vì Next.js nhúng cứng vào bundle JS lúc build image:

1. Thêm `ARG TEN_BIEN=` và `ENV TEN_BIEN=$TEN_BIEN` vào `docker/frontend.Dockerfile`.
2. Thêm `TEN_BIEN=...` vào mục `build-args:` của step **Build & push Frontend image** trong `.github/workflows/deploy-dev.yml` (và cập nhật `.env.example` để đồng bộ).
3. Push lên nhánh `main` của `deploy-b2c-utc2` → GitHub Actions tự rebuild image Frontend, đẩy lên GHCR và cập nhật VPS.

*(Không đặt secret vào `NEXT_PUBLIC_*` vì mọi trình duyệt đều đọc được. Nếu cần biến server-side Next.js không có prefix `NEXT_PUBLIC_`, khai báo `env_file` hoặc `environment` cho service `frontend` trong `docker-compose.yml` rồi `--force-recreate frontend`.)*

---

## Bước 8: Xử lý sự cố thường gặp

| Triệu chứng | Nguyên nhân phổ biến | Cách xử lý |
|---|---|---|
| `docker compose pull` báo `denied` / `unauthorized` | Package GHCR vẫn đang ở chế độ Private | Vào GitHub → Packages → chuyển cả 4 package sang **Public** |
| `opensearch` exit 1 ngay lần boot đầu | `OPENSEARCH_INITIAL_ADMIN_PASSWORD` quá yếu | Đặt mật khẩu mạnh hơn (hoa + thường + số + ký tự đặc biệt), chạy `docker compose down -v && ./scripts/deploy.sh` |
| Đã sửa `OPENSEARCH_INITIAL_ADMIN_PASSWORD` trong `.env` nhưng backend báo 401 | OpenSearch chỉ đọc mật khẩu ở lần khởi tạo volume đầu tiên | Chạy `docker compose down -v && ./scripts/deploy.sh` (lưu ý xóa volume `opensearch-data` và cần reindex lại) |
| Tìm kiếm toàn văn không bỏ dấu / sai xếp hạng | Lỗi TLS truststore hoặc chưa reindex | Chạy `./scripts/export-opensearch-ca.sh && ./scripts/build-truststore.sh && docker compose up -d --force-recreate backend`, rồi gọi API reindex |
| Cloudflare báo `502 Bad Gateway` hoặc `521` | `nginx` chưa chạy hoặc Service URL sai (`https://` hoặc sai port) | Kiểm tra `curl http://127.0.0.1/` trên VPS và đảm bảo Tunnel route trỏ **`http://127.0.0.1:80`** |
| `ERR_TOO_MANY_REDIRECTS` | Cấu hình SSL/TLS xung đột redirect HTTP↔HTTPS | Vào Cloudflare → SSL/TLS → bấm **Configure** chọn **Flexible** (hoặc tạo rule riêng cho `vibe-mart-utc2.canluaz.io.vn`) |
| WebSocket `/ws` không kết nối được | Cloudflare chưa bật WebSockets | Vào Cloudflare → Network → bật **WebSockets ON** |
| Google login báo lỗi redirect URI / 401 | Thiếu URI trên Google Console hoặc sai `.env` | Kiểm tra Authorized redirect URIs có `https://vibe-mart-utc2.canluaz.io.vn/auth/google/callback` |
| Upload ảnh báo `CLOUDINARY_FAILED` | Thiếu biến `CLOUDINARY_*` trong `.env` | Điền đủ 3 biến Cloudinary rồi chạy `docker compose up -d --force-recreate backend` |
| Gần đầy 40 GB disk sau nhiều lần cập nhật | Image/cache Docker cũ tích tụ | Chạy `docker image prune -af` trên VPS |
