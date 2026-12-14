# SSL / HTTPS - Cloudflare Tunnel (Full Tunnel)

> **Owner**: `ngominhkhoi05/deploy-b2c-utc2`
> **Domain**: `vibe-mart-utc2.canluaz.io.vn`
> **Phương án**: Cloudflare Tunnel (`cloudflared` trên host Ubuntu → `http://127.0.0.1:80` → Nginx container)

---

## 1. Tổng quan

```text
+--------+    HTTPS     +-------------+   Tunnel (outbound)   +------------------------+
|  User  | -----------> |  Cloudflare | ---------------------> | VPS Host (Ubuntu 24)   |
+--------+              |  edge + CDN |    (cloudflared)       | -> 127.0.0.1:80 (nginx)|
                        +-------------+                        |    -> backend :8080    |
                                                               |    -> frontend :3000   |
                                                               +------------------------+
```

- VPS **không cần mở port 80/443** ra Internet (chỉ cần SSH `22/tcp` và outbound `443/tcp`).
- IP VPS được ẩn sau Cloudflare.
- Cloudflare tự cấp HTTPS cho người dùng cuối, còn Nginx chỉ lắng nghe `127.0.0.1:80`.

---

## 2. Tạo Tunnel trên Cloudflare Dashboard

1. Đăng nhập [Cloudflare Zero Trust](https://one.dash.cloudflare.com/) → **Networks** → **Tunnels** → **Create a tunnel**.
2. Chọn **Cloudflared** → đặt tên tunnel (ví dụ `vibe-mart-utc2-vps`) → **Save tunnel**.
3. Copy **Tunnel Token** trong lệnh `cloudflared service install <TOKEN>` (giữ bí mật, không commit lên Git).
4. Thêm **Public Hostname**:
   - **Subdomain**: `vibe-mart-utc2`
   - **Domain**: `canluaz.io.vn`
   - **Type**: `HTTP`
   - **URL**: `127.0.0.1:80` (lưu ý: `cloudflared` chạy trên host Ubuntu nên trỏ `127.0.0.1:80`, không dùng `nginx:80`).
5. Lưu Public Hostname.

> Nếu trước đây đã có bản ghi DNS `vibe-mart-utc2` trỏ IP VPS cũ, cần xoá bản ghi cũ trước khi lưu Public Hostname (hoặc cập nhật bản ghi CNAME sang `<tunnel-id>.cfargotunnel.com` và bật **Proxied** đám mây cam).

---

## 3. Cài đặt `cloudflared` trên VPS Ubuntu 24

```bash
mkdir -p --mode=0755 /usr/share/keyrings
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
  | tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null

echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared $(lsb_release -cs) main" \
  | tee /etc/apt/sources.list.d/cloudflared.list

apt-get update && apt-get install -y cloudflared
cloudflared service install <TUNNEL_TOKEN>
systemctl status cloudflared
```

---

## 4. Cấu hình SSL/TLS & Network trong Cloudflare Dashboard

1. **SSL/TLS → Overview**: chọn **Flexible** (vì Nginx sau tunnel dùng HTTP nội bộ cổng `127.0.0.1:80`; không chọn Full / Full Strict khi Nginx chưa cấu hình TLS).
2. **Network → WebSockets**: bật **ON** (bắt buộc cho `/ws` STOMP + SockJS).
3. **SSL/TLS → Edge Certificates → Minimum TLS Version**: `TLS 1.2`.

---

## 5. Kiểm tra hoạt động

```bash
# Trên VPS
systemctl status cloudflared
curl -i http://127.0.0.1/
curl -i http://127.0.0.1/actuator/health
curl -i http://127.0.0.1/ws/info
```

Trên trình duyệt:
- `https://vibe-mart-utc2.canluaz.io.vn/` → Trang chủ Next.js
- `https://vibe-mart-utc2.canluaz.io.vn/actuator/health` → `{"status":"UP"}`
- `https://vibe-mart-utc2.canluaz.io.vn/ws/info` → JSON thông tin SockJS
