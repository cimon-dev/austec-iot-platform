# HƯỚNG DẪN CHUYỂN HẠ TẦNG PRODUCTION, CẤU HÌNH ĐỘNG & DEPLOY LÊN APP STORE / GOOGLE PLAY (AUSTEC IoT)

> **Mục tiêu tài liệu:** Lộ trình hoàn chỉnh đưa toàn bộ hệ sinh thái **Austec IoT** từ môi trường thử nghiệm hiện tại (*Render + Vercel + Supabase + EMQX Public + VPS MediaMTX rời*) sang **hạ tầng Server thực tế + Tên miền riêng + Phát hành chính thức trên Google Play Store & Apple App Store**.

---

## PHẦN 1: KIẾN TRÚC HẠ TẦNG PRODUCTION (ĐƯA TẤT CẢ VỀ SERVER THỰC TẾ)

**Câu trả lời ngắn gọn:** **ĐÚNG!** Khi vận hành thương mại thực tế, bạn nên đưa **TOÀN BỘ 5 thành phần** về server riêng của mình để làm chủ bảo mật, tốc độ độ trễ thấp tại Việt Nam, không bị Render ngủ đông, không bị giới hạn Supabase, và đặc biệt là **khóa bảo mật MQTT Broker** (trên `broker.emqx.io` công cộng bất kỳ ai cũng có thể nghe lén hoặc gửi lệnh phá thiết bị!).

### 1.1. Mô hình đề xuất (Chạy Docker Compose + Reverse Proxy HTTPS)

Bạn có thể bắt đầu với **1 Server Linux Ubuntu 22.04/24.04 đặt tại Việt Nam** (khuyến nghị tối thiểu **4 vCPU / 8 GB RAM / 80–100 GB NVMe**, băng thông không giới hạn) — sau này khi có trên 15–20 camera xem đồng thời thì chỉ cần tách riêng dịch vụ `MediaMTX` sang 1 VPS video riêng mà không ảnh hưởng gì nhờ cấu hình tên miền động!

| Tên miền phụ (Subdomain) | Dịch vụ chạy phía sau | Cổng nội bộ | Cổng public mở Firewall | Ghi chú |
|---|---|---|---|---|
| `https://<domain>` | Trang giới thiệu + Chính sách bảo mật (`/privacy`) + Xóa tài khoản (`/delete-account`) | `3000` (hoặc static) | `80, 443` | **Bắt buộc** để duyệt Google Play & App Store |
| `https://admin.<domain>` | **Web Admin (Next.js)** | `3000` | `443` (HTTPS) | Thay thế Vercel |
| `https://api.<domain>` | **Backend Node.js (REST API + WebSocket `/ws/chat`)** | `4000` | `443` (HTTPS/WSS) | Thay thế Render |
| `mqtt.<domain>` | **EMQX MQTT Broker nội bộ (Private)** | `1883`, `8883`, `8083` | `1883` (ESP32), `8883` (TLS), `443` (WSS nếu cần) | **Bật `$SYS` realtime + Username/Password + ACL**! **KHÔNG mở** port Dashboard `18083` ra ngoài (chỉ truy cập qua SSH tunnel) |
| `https://media.<domain>` | **MediaMTX + FFmpeg** | `8554`, `8889`, `8888`, `8189/udp` | `8554` (RTSP từ ESP32), `443` (WebRTC/HLS qua HTTPS), `8189/udp` (WebRTC ICE) | Thay thế VPS MediaMTX lẻ (`103.82.135.110`) |
| *(Nội bộ Docker)* | **PostgreSQL 16** | `5432` | **ĐÓNG HOÀN TOÀN** | Chỉ cho container `backend` kết nối qua mạng nội bộ Docker (`postgres-db:5432`) |

### 1.2. Cấu hình Tên miền (DNS Records)
Tại nhà cung cấp tên miền (Cloudflare, Mắt Bão, PA Việt Nam, Tenten... — khuyến nghị quản lý DNS qua **Cloudflare** chế độ **DNS Only / đám mây xám** cho `mqtt` và `media` vì Cloudflare Proxy không truyền TCP 1883 / RTSP 8554 / WebRTC UDP!):

```text
Type   Name     Content (IP Server)   Proxy Status
----   ------   -------------------   -----------------------
A      @        <SERVER_PUBLIC_IP>    Proxied hoặc DNS Only
A      admin    <SERVER_PUBLIC_IP>    DNS Only (hoặc Proxied)
A      api      <SERVER_PUBLIC_IP>    DNS Only (WebSocket ổn định nhất)
A      mqtt     <SERVER_PUBLIC_IP>    BẮT BUỘC DNS Only (Tắt Proxy)
A      media    <SERVER_PUBLIC_IP>    BẮT BUỘC DNS Only (Tắt Proxy)
```

### 1.3. Bảo mật Reverse Proxy (Nginx / Caddy) + SSL miễn phí (Let's Encrypt)
- Dùng **Caddy** (tự động cấp & gia hạn SSL Let's Encrypt 100%, cấu hình chỉ ~30 dòng) hoặc **Nginx + Certbot**.
- Lưu ý quan trọng khi cấu hình Proxy:
  1. `api.<domain>`: bắt buộc hỗ trợ nâng cấp **WebSocket** (`Upgrade` / `Connection: upgrade`) và `proxy_read_timeout 3600s` cho `/ws/chat`.
  2. `media.<domain>`: chuyển tiếp HTTP/HTTPS cho cổng WebRTC (`8889`) và HLS (`8888`), để Mobile App (đặc biệt **iOS**) chạy WebRTC hoàn toàn qua **HTTPS** thay vì HTTP trần!
  3. **Tường lửa UFW trên Ubuntu:**
     ```bash
     ufw allow 22/tcp        # SSH (khuyến nghị đổi port hoặc dùng SSH Key)
     ufw allow 80/tcp        # HTTP (redirect HTTPS)
     ufw allow 443/tcp       # HTTPS (Web, API, WSS, MediaMTX WebRTC/HLS)
     ufw allow 1883/tcp      # MQTT cho mạch ESP32
     ufw allow 8883/tcp      # MQTTS (TLS cho firmware tương lai)
     ufw allow 8554/tcp      # RTSP từ Camera ESP32-CAM
     ufw allow 8189/udp      # WebRTC ICE MediaMTX
     ufw enable
     # TUYỆT ĐỐI KHÔNG MỞ: 5432 (Postgres), 4000 (Backend nội bộ), 3000 (Web), 18083 (EMQX Dashboard)
     ```

### 1.4. Chuyển dữ liệu từ Supabase sang PostgreSQL nội bộ & Sao lưu tự động
1. **Export từ Supabase (giữ nguyên toàn bộ user, thiết bị, quyền, lịch sử, `zalo_oa_tokens`):**
   ```bash
   pg_dump "$SUPABASE_DATABASE_URL" --no-owner --no-privileges -Fc -f austec_backup.dump
   ```
2. **Import vào PostgreSQL mới trên Server:**
   ```bash
   pg_restore --no-owner --no-privileges -d "postgresql://austec_admin:<STRONG_PASS>@127.0.0.1:5432/austec_iot_db" austec_backup.dump
   ```
3. **Backup tự động hằng ngày (Cron 03:00 sáng):**
   - Nén `pg_dump` hằng ngày và đồng bộ tự động ra ngoài server (Cloudflare R2 / AWS S3 / Google Drive qua `rclone`), giữ lại tối thiểu 14–30 ngày gần nhất.

---

## PHẦN 2: KIỂM TOÁN CÁC BIẾN ĐANG FIX CỨNG & KẾ HOẠCH CẤU HÌNH ĐỘNG 100%

Qua kiểm tra toàn bộ mã nguồn hiện tại, đây là **danh sách chính xác mọi chỗ đang có URL/Host mặc định cũ** cần chuyển sang cấu hình động trước khi lên server thực tế:

| Thành phần | File hiện tại | Giá trị đang fix cứng / fallback | Cách chuyển sang Cấu Hình Động |
|---|---|---|---|
| **Mobile App — API Base** | `mobile-app/lib/core/constants/api_config.dart` (dòng 11, 127, 214, 219) | `https://austec-backend.onrender.com`, chữ `'Render Cloud'` | Đổi `defaultValue` sang `https://api.<domain>` và luôn build qua `--dart-define=CLOUD_BACKEND_URL=https://api.<domain>`. Sửa nhãn hiển thị thành `'Austec Cloud'`. |
| **Mobile App — BLE MQTT Broker** | `mobile-app/lib/core/services/ble_provisioning_service.dart` (dòng 351–357) | Fallback sang `'broker.emqx.io'` và lấy host từ `ApiConfig.baseUrl` | **Bắt buộc nâng cấp:** Đọc `mqttHost` & `mqttPort` động từ API **`GET /api/config/runtime`** của Backend (ví dụ `mqtt.<domain>:1883`) thay vì đoán từ `ApiConfig.baseUrl`! Khi đó dù `api.<domain>` và `mqtt.<domain>` ở 2 server khác nhau, BLE Onboarding vẫn truyền đúng broker cho ESP32 mà không cần build lại App! |
| **Web Admin — API Base** | `web-admin/src/context/apiConfig.ts` (dòng 1) | `DEFAULT_CLOUD_API_URL = "https://austec-backend.onrender.com"` | Build production với `NEXT_PUBLIC_API_URL=https://api.<domain>` và đổi fallback về `https://api.<domain>`. |
| **Backend — MQTT Gateway** | `backend/src/services/mqtt.gateway.ts` (dòng 484–492) | Fallback `mqtt://broker.emqx.io:1883`, **chưa truyền `username`/`password`** | Cấu hình `MQTT_BROKER_URL=mqtt://emqx:1883` trong `backend/.env` + bổ sung `MQTT_USERNAME`, `MQTT_PASSWORD`, `MQTT_PRIVATE_SYS_MODE=true` vào `mqtt.connect(...)` để khóa EMQX nội bộ và bật chế độ `$SYS` realtime! |
| **Backend — PostgreSQL SSL** | `backend/src/core/database/postgres.client.ts` (dòng 32–49) & `postgres.service.ts` | Tự bật `ssl` nếu host khác `127.0.0.1`/`localhost`/`postgres-db` | Bổ sung biến `DATABASE_SSL=true|false` để linh hoạt cho cả Postgres nội bộ lẫn Postgres Managed Cloud. |
| **Backend — Settings & Mặc định** | `backend/src/modules/settings/settings.repository.ts`, `settings.service.ts`, `web-admin/src/app/admin/settings/page.tsx` | Mặc định `broker.emqx.io` | Đọc giá trị mặc định từ `process.env.PUBLIC_MQTT_HOST` / `MQTT_BROKER_URL`. |
| **Backend — MediaMTX** | `backend/mediamtx/mediamtx.yml` & `device-operations.controller.ts` (dòng 1564–1580) | Trả `http://${mediaHost}:8889/live/...` | Hỗ trợ biến `MEDIAMTX_PUBLIC_WEBRTC_BASE_URL=https://media.<domain>` (để chạy WebRTC qua **HTTPS 443** chuẩn Store/iOS!), còn RTSP vẫn trả `rtsp://media.<domain>:8554/...`. |
| **Backend — CORS & OAuth** | `backend/src/index.ts`, Google Cloud Console, Zalo OA | Cho phép domain Vercel/Render | Cập nhật `CORS_ORIGIN=https://admin.<domain>,https://<domain>` trong `backend/.env`, cập nhật Google OAuth Origins. |

### 2.1. Đề xuất kiến trúc "Runtime Config API" (Chống phải build lại App khi đổi server phụ)
Thêm 1 endpoint công khai nhẹ trên Backend: **`GET /api/config/runtime`** (cache 5 phút trên Mobile):
```json
{
  "success": true,
  "mqtt": {
    "host": "mqtt.austec.vn",
    "port": 1883,
    "tlsPort": 8883
  },
  "media": {
    "webrtcBaseUrl": "https://media.austec.vn",
    "hlsBaseUrl": "https://media.austec.vn/hls",
    "rtspHost": "media.austec.vn",
    "rtspPort": 8554
  },
  "support": {
    "hotline": "1900xxxx",
    "privacyUrl": "https://austec.vn/privacy",
    "deleteAccountUrl": "https://austec.vn/delete-account"
  },
  "appVersion": {
    "minSupported": "2.18.0",
    "latest": "2.18.0"
  }
}
```
→ Mobile App chỉ cố định **1 địa chỉ gốc duy nhất** là `https://api.<domain>`. Sau này nếu bạn đổi IP VPS MediaMTX hay tách VPS MQTT riêng, chỉ cần sửa 1 dòng trong `backend/.env` là toàn bộ điện thoại khách hàng tự cập nhật ngay lập tức!

### 2.2. Danh sách biến `backend/.env` chuẩn Production
```env
NODE_ENV=production
PORT=4000
PUBLIC_API_URL=https://api.<domain>
CORS_ORIGIN=https://admin.<domain>,https://<domain>

# PostgreSQL nội bộ
DATABASE_URL=postgresql://austec_admin:<STRONG_PASSWORD>@postgres-db:5432/austec_iot_db
DATABASE_SSL=false

# Private EMQX Broker
MQTT_BROKER_URL=mqtt://emqx:1883
MQTT_USERNAME=austec_backend
MQTT_PASSWORD=<STRONG_MQTT_PASS>
PUBLIC_MQTT_HOST=mqtt.<domain>
PUBLIC_MQTT_PORT=1883
MQTT_PRIVATE_SYS_MODE=true

# MediaMTX
MEDIAMTX_HOST=media.<domain>
MEDIAMTX_PUBLIC_WEBRTC_BASE_URL=https://media.<domain>
STREAM_SERVER_PORT_RTSP=8554
STREAM_SERVER_PORT_WEBRTC=8889
STREAM_SERVER_PORT_HLS=8888
MEDIAMTX_AUTH_URL=http://backend:4000/api/devices/camera/media/auth
MEDIAMTX_HOOK_BASE_URL=http://backend:4000/api/devices/camera/media/hook

# JWT & Step-Up Security (đổi secret mới hoàn toàn cho Production!)
JWT_SECRET=<RANDOM_64_CHAR_HEX>
STEPUP_JWT_SECRET=<RANDOM_64_CHAR_HEX>
OTP_EXPIRES_MINUTES=5

# Email SMTP & Zalo ZNS (Production)
SMTP_HOST=smtp.gmail.com
SMTP_PORT=465
SMTP_USER=...
SMTP_PASS=...
ZALO_OTP_ENABLED=true
ZALO_APP_ID=544819158528267010
ZALO_APP_SECRET=...
ZALO_OA_ID=3645874945199975542
ZALO_ZNS_OTP_TEMPLATE_ID=674276
ZALO_ZNS_MODE=production
```

---

## PHẦN 3: 5 "BẪY BỊ TỪ CHỐI STORE" ĐÃ PHÁT HIỆN TRONG CODE (PHẢI XỬ LÝ TRƯỚC KHI NỘP)

Trước khi build bản nộp lên Google Play & App Store, kiểm tra code thực tế của dự án cho thấy có **5 điểm chắc chắn bị từ chối nếu không xử lý trước**:

1. **[ANDROID — NGHIÊM TRỌNG] Quyền `REQUEST_INSTALL_PACKAGES` trong `AndroidManifest.xml` (dòng 19):**
   - Hiện app dùng `ota_update` để tải file `.apk` tự cài đè. **Google Play cấm tuyệt đối** quyền `REQUEST_INSTALL_PACKAGES` với app thương mại thông thường (trừ trình duyệt/quản lý tệp) và sẽ **từ chối tự động ngay khi upload**.
   - **Cách xử lý:** Gỡ `REQUEST_INSTALL_PACKAGES` và `ota_update` khỏi bản phát hành Google Play (cập nhật ứng dụng thực hiện trực tiếp qua Google Play Store / `in_app_update`, hoặc dùng Shorebird cho bản vá nhỏ).
2. **[ANDROID — BẮT BUỘC] Ký số Release đang dùng khóa `debug` (`mobile-app/android/app/build.gradle.kts` dòng 31):**
   - Google Play từ chối mọi file `.aab` ký bằng debug key.
   - **Cách xử lý:** Tạo khóa sản xuất `austec-upload.jks` bằng `keytool`, cấu hình `android/key.properties` (nhớ thêm vào `.gitignore` và **sao lưu file `.jks` + mật khẩu ở tối thiểu 2 nơi an toàn** — mất file này là rất phiền khi update app!), và build bằng lệnh `flutter build appbundle --release` (xuất `.aab`, không dùng `.apk`).
3. **[iOS — NGHIÊM TRỌNG] App Store Guideline 4.8 — Có Google Sign-In nhưng chưa có Sign in with Apple:**
   - Trong `pubspec.yaml` có `google_sign_in`. Quy định cứng của Apple: *Mọi ứng dụng có đăng nhập bằng bên thứ 3 (Google/Facebook) BẮT BUỘC phải cung cấp thêm tùy chọn **"Đăng nhập bằng Apple" (`sign_in_with_apple`)** ngang hàng*, nếu không sẽ bị từ chối ở vòng Review.
   - **Cách xử lý:** Tích hợp thêm `sign_in_with_apple` (chỉ cần hiện trên iOS) + 1 endpoint xác thực Apple Identity Token trên Backend (hoặc tạm ẩn nút Google Sign-In trên iOS nếu chưa muốn triển khai Apple Sign-In ngay).
4. **[iOS — CHỨC NĂNG & QUYỀN] Lưu ảnh chụp Camera & `NSAppTransportSecurity` trên iOS:**
   - `Info.plist` đang thiếu khóa **`NSPhotoLibraryAddUsageDescription`** (bắt buộc để lưu ảnh chụp màn hình camera vào Photos trên iOS) và `ios/Runner/AppDelegate.swift` chưa có `MethodChannel('vn.austec.smarthome/gallery')` dùng `PHPhotoLibrary` (hiện mới cài trên Android `MainActivity.kt`).
   - Khi đã chạy API & MediaMTX qua **HTTPS**, nên thu hẹp `NSAllowsArbitraryLoads` xuống chỉ cho phép mạng cục bộ (`NSAllowsLocalNetworking = true` cho SoftAP `192.168.4.1`) để qua kiểm duyệt bảo mật Apple mượt mà.
5. **[CẢ 2 STORE — BẮT BUỘC] Trang Chính sách bảo mật, Xóa tài khoản & Tài khoản Demo Review:**
   - **Privacy Policy URL**: `https://<domain>/privacy` (công khai, giải thích rõ lý do dùng Bluetooth, Vị trí khi ghép nối, Camera quét QR, Lưu ảnh, SĐT/Email OTP).
   - **Account Deletion**: Phải có nút **"Xóa tài khoản vĩnh viễn"** ngay trong Cài đặt tài khoản trên App (có xác thực OTP) **VÀ** một đường dẫn web `https://<domain>/delete-account` để điền vào form Data Safety của Google Play.
   - **Tài khoản Demo cho Reviewer**: Apple/Google review **không có thiết bị phần cứng thật** trên bàn họ! Tạo sẵn 1 tài khoản demo (`reviewer@austec.vn`) đã gắn sẵn vài thiết bị mẫu (cửa cuốn, công tơ, ổ cắm, camera) + đính kèm **video quay thực tế 1–2 phút** thao tác ghép nối Bluetooth & điều khiển mạch thật trong mục *App Review Notes*.

---

## PHẦN 4: QUY TRÌNH DEPLOY CHI TIẾT LÊN GOOGLE PLAY & APP STORE

### 4.1. Phát hành lên Google Play Store (Android)

1. **Đăng ký Google Play Console (`play.google.com/console`):**
   - Phí mở tài khoản: **$25** (1 lần duy nhất).
   - **Khuyên dùng tài khoản Tổ chức / Doanh nghiệp (Organization)** cho Công ty Austec (cần mã số **D-U-N-S** — đăng ký miễn phí tại Dun & Bradstreet Việt Nam mất ~5–10 ngày): **Lợi ích lớn nhất** là **KHÔNG bị bắt buộc 12 người thử nghiệm liên tục 14 ngày** như tài khoản cá nhân mới!
2. **Tạo Upload Keystore & cấu hình ký số (`build.gradle.kts`):**
   ```bash
   keytool -genkey -v -keystore austec-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias austec
   ```
   - Tạo `mobile-app/android/key.properties` (tuyệt đối không commit lên Git) và cấu hình `signingConfigs.create("release")` trong `build.gradle.kts`.
3. **Build file `.aab` chuẩn Production:**
   ```bash
   cd mobile-app
   flutter build appbundle --release \
     --dart-define=CLOUD_BACKEND_URL=https://api.<domain>
   ```
   - File đầu ra: `mobile-app/build/app/outputs/bundle/release/app-release.aab`.
   - Bật **Play App Signing** (Google quản lý khóa phát hành, bạn giữ khóa Upload Key).
4. **Khai báo trên Google Play Console:**
   - **Store Listing:** Tên app (*Austec Smart Home* / *Austec Green Technology*), mô tả ngắn (≤ 80 ký tự), mô tả đầy đủ, Icon `512×512 PNG`, Feature Graphic `1024×500 PNG`, tối thiểu 4 ảnh chụp màn hình điện thoại đẹp.
   - **App Content:** Điền Privacy Policy URL, Content Rating (IARC), Target Audience (18+ hoặc 13+), **Data Safety** (khai báo Email, SĐT, Vị trí chính xác khi ghép nối, Ảnh/Video người dùng chọn gửi CSKH, Dữ liệu mã hóa đường truyền HTTPS, hỗ trợ xóa tài khoản), App Access (điền tài khoản Demo Reviewer).
   - **Internal Testing → Production:** Đẩy `.aab` lên Internal Testing cài thử trên máy thật qua link Play Store → kiểm tra đăng nhập, BLE, MQTT, Camera, Chụp ảnh, Zalo OTP → gửi duyệt **Production** (thường duyệt trong 1–3 ngày làm việc).

---

### 4.2. Phát hành lên Apple App Store (iOS)

1. **Đăng ký Apple Developer Program (`developer.apple.com`):**
   - Phí: **$99 / năm** (cũng nên đăng ký loại **Organization** bằng cùng mã D-U-N-S của công ty để tên nhà phát hành hiển thị tên Công ty Austec uy tín hơn).
2. **Môi trường build iOS:**
   - Cần **máy Mac cài Xcode mới nhất** (hoặc dùng dịch vụ cloud build như **Codemagic** / **GitHub Actions macOS runner** nếu bạn chỉ dùng Windows).
3. **Thiết lập trên Apple Developer Portal & App Store Connect (`appstoreconnect.apple.com`):**
   - Tạo **App ID** khớp Bundle Identifier: `vn.austec.smarthome.app` (bật capabilities: *Sign in with Apple*, *Access WiFi Information*, *Push Notifications* nếu dùng).
   - Tạo bản ghi App mới trên App Store Connect với Bundle ID trên.
   - Kiểm tra `Info.plist`: đủ mô tả tiếng Việt rõ ràng cho Bluetooth, Location, Local Network, Camera, Photo Library (Read + Add), Microphone, Face ID.
4. **Build & Upload lên TestFlight:**
   ```bash
   cd mobile-app
   flutter build ipa --release \
     --dart-define=CLOUD_BACKEND_URL=https://api.<domain>
   ```
   - Mở `build/ios/archive/Runner.xcarchive` bằng Xcode (hoặc dùng app *Transporter*) để upload lên **TestFlight**.
5. **Test nội bộ qua TestFlight & Gửi duyệt App Store:**
   - Cài trực tiếp lên iPhone thật qua ứng dụng **TestFlight**, test kỹ: BLE ghép nối, Camera WebRTC HTTPS, Chụp màn hình lưu Photos, Đăng nhập Apple/Google, OTP Zalo/Gmail, Xóa tài khoản.
   - Chuẩn bị ảnh chụp màn hình iPhone (`6.9"` / `6.5"` — ví dụ `1290×2796` hoặc `1320×2868`), điền **App Review Information** (tài khoản Demo + link video YouTube unlisted quay cảnh ghép nối & điều khiển thiết bị phần cứng thật để Reviewer Apple thấy ngay giá trị thật của app IoT!).
   - Bấm **Submit for Review** (thường duyệt trong 24–48 giờ).

---

## PHẦN 5: LỘ TRÌNH THỰC HIỆN THEO THỨ TỰ AN TOÀN NHẤT

| Giai đoạn | Việc cần làm | Kết quả đạt được |
|---|---|---|
| **Bước 1: Chuẩn hóa cấu hình động trong code** | Thêm `GET /api/config/runtime`, hỗ trợ `MQTT_USERNAME/PASSWORD` + `DATABASE_SSL`, bỏ fallback `onrender.com` / `broker.emqx.io`, thêm iOS Gallery channel + Apple Sign-In + nút Xóa tài khoản, tách bỏ `REQUEST_INSTALL_PACKAGES` cho bản Store | Code sẵn sàng 100% cho mọi domain/server và đạt chuẩn duyệt Store |
| **Bước 2: Dựng Server thực tế + Tên miền** | Mua/trỏ DNS 5 subdomain → dựng Docker Compose (`postgres-db`, `emqx`, `mediamtx`, `backend`, `web-admin`) + Caddy/Nginx SSL → migrate dữ liệu từ Supabase → bật backup DB hằng ngày | Hệ thống chạy độc lập hoàn toàn trên server riêng, hết phụ thuộc Render/Vercel/EMQX public |
| **Bước 3: Cập nhật Firmware & Test thực tế** | Test ghép nối BLE mới (mạch nhận `mqtt.<domain>:1883` + user/pass nếu bật ACL) và Camera push `rtsp://media.<domain>:8554/raw/{hwId}` | Toàn bộ thiết bị thật hoạt động ổn định trên server riêng |
| **Bước 4: Ký số & Nộp Store** | Tạo Upload Keystore Android + tài khoản Google Play / Apple Developer (Organization) → build `.aab` & `.ipa` trỏ `https://api.<domain>` → test Internal/TestFlight → Submit Review | Ứng dụng chính thức có mặt trên Google Play & App Store |
