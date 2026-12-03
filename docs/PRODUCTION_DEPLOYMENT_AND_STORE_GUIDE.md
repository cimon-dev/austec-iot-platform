# HƯỚNG DẪN KIỂM TRA TÀI KHOẢN, ĐỔI KEY BẢO MẬT, CHUYỂN HẠ TẦNG SERVER THỰC TẾ & DEPLOY APP STORE / GOOGLE PLAY (AUSTEC IoT)

> **Mục tiêu tài liệu:** Lộ trình thực chiến — đối chiếu trực tiếp với cấu hình hiện tại của `austec-iot-platform` — gồm 6 phần theo đúng thứ tự thực hiện:
> 1. **Kiểm tra trước 13 tài khoản & gói dịch vụ đang chạy** (biết chính xác cần đăng nhập vào đâu để check hạn gói, số dư, trạng thái).
> 2. **Quy trình đổi (Rotate) từng loại Key bảo mật** theo đúng thứ tự không làm gián đoạn hệ thống.
> 3. **Đưa toàn bộ hạ tầng về Server thực tế** (Backend, Web, PostgreSQL, EMQX Private MQTT, MediaMTX HTTPS, Caddy SSL).
> 4. **Bảng đối chiếu cấu hình động & các mục đã hoàn thành trong code**.
> 5. **Các lỗi chắn duyệt bắt buộc sửa trước khi nộp Google Play & Apple App Store**.
> 6. **Quy trình ký số, test nội bộ & phát hành chính thức lên 2 kho ứng dụng**.

---

## PHẦN 0A: DANH SÁCH 13 TÀI KHOẢN & GÓI DỊCH VỤ CẦN ĐĂNG NHẬP KIỂM TRA TRƯỚC

**Hãy đăng nhập và rà soát hết danh sách dưới đây TRƯỚC khi bắt đầu đổi key hay cắt chuyển server**, để chắc chắn mọi tài khoản/gói trả phí đều còn hoạt động, đúng quyền sở hữu và không có dịch vụ nào sắp hết hạn hay hết tiền nạp.

### Nhóm 1 — Hạ tầng đang chạy thực tế hiện tại (Ưu tiên kiểm tra đầu tiên)

| # | Dịch vụ & Link đăng nhập | Thông tin đang gắn trong dự án | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 1 | **Cloudflare**<br>https://dash.cloudflare.com | R2 Storage bucket `austec-media` (`pub-fd6df13a6cc4417c8cf0051aebc9758d.r2.dev`) | • Kiểm tra bucket `austec-media` còn hoạt động & thẻ thanh toán hợp lệ (R2 Free 10GB/tháng, Zero Egress).<br>• Kiểm tra danh sách **R2 API Tokens** để chuẩn bị thu hồi cặp key cũ và tạo cặp key mới (xem Phần 0B).<br>• Kiểm tra mục **Websites / DNS** nếu tên miền công ty đã hoặc sẽ quản lý DNS trên Cloudflare (để gắn `cdn.<domain>`). |
| 2 | **Supabase**<br>https://supabase.com/dashboard | Project PostgreSQL `nugqxcbxhxxfinmptwvi` (EU Central 1, pooler `:6543`) | • Kiểm tra trạng thái project đang **Active** (lưu ý: gói Free tự **Pause** sau 7 ngày không có traffic!).<br>• Kiểm tra dung lượng DB hiện tại (gói Free tối đa 500MB).<br>• Vào *Project Settings → Database* kiểm tra lại mật khẩu & lấy sẵn chuỗi **Direct Connection (`:5432`)** để xuất `pg_dump` khi chuyển sang VPS. |
| 3 | **Render**<br>https://dashboard.render.com | Backend `austec-backend.onrender.com` | • Kiểm tra gói đang dùng (**Free** bị ngủ đông sau 15 phút hay **Starter** trả phí) và trạng thái thẻ thanh toán.<br>• Mở mục **Environment** xem đủ các biến đang chạy live (`JWT_SECRET`, `STEPUP_JWT_SECRET`, `R2_*`, `MEDIAMTX_HOST`, `ZALO_*`, `SMTP_*`...) — vì khi đổi key trước lúc tắt Render, bạn phải cập nhật đồng bộ tại đây! |
| 4 | **Vercel**<br>https://vercel.com/dashboard | Frontend `web-admin` (gồm cả Admin Web `/admin` và Customer Web `/`) | • Kiểm tra gói (Hobby/Pro), trạng thái deploy mới nhất, custom domain (nếu có).<br>• Mở *Settings → Environment Variables* kiểm tra 3 biến `NEXT_PUBLIC_API_URL`, `NEXT_PUBLIC_WS_URL`, `NEXT_PUBLIC_GOOGLE_CLIENT_ID`. |
| 5 | **VPS MediaMTX cũ (CloudFly)**<br>Portal nhà cung cấp VPS `103.82.135.110` | Đang chạy MediaMTX (`MEDIAMTX_HOST=103.82.135.110`) | • Kiểm tra ngày hết hạn gói thuê, còn SSH được không, dịch vụ MediaMTX đang chạy ổn không.<br>• **Lưu ý:** Giữ VPS cũ chạy song song 7–14 ngày sau khi dựng server mới để chuyển dần các camera đang lắp ở nhà khách trước khi hủy gói cũ. |

### Nhóm 2 — Dịch vụ Đăng nhập Google & Gửi mã OTP (Gmail / Zalo ZNS)

| # | Dịch vụ & Link đăng nhập | Thông tin đang gắn trong dự án | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 6 | **Google Cloud Console**<br>https://console.cloud.google.com | OAuth 2.0 cho cả 3 nền tảng (`GOOGLE_WEB_CLIENT_ID`, `GOOGLE_ANDROID_CLIENT_ID`, `GOOGLE_IOS_CLIENT_ID`) | • Vào *APIs & Services → OAuth consent screen*: kiểm tra **Publishing status** đã là **In production** chưa (nếu vẫn là **Testing** thì bị giới hạn 100 email test và khách hàng thật KHÔNG đăng nhập Google được!).<br>• Vào *Credentials → Web Client*: kiểm tra danh sách **Authorized JavaScript origins** & **Authorized redirect URIs** để chuẩn bị thêm `https://<domain>` và `https://admin.<domain>`.<br>• Kiểm tra **Android Client** (để sau này dán thêm SHA-1 Release từ Google Play Console) và **iOS Client** (để cấu hình `Info.plist`). |
| 7 | **Tài khoản Gmail SMTP**<br>https://myaccount.google.com<br>*(và tùy chọn **Resend**: https://resend.com)* | `EMAIL_PROVIDER=smtp`<br>`SMTP_USER=austecgreentechnology@gmail.com` (`smtp.gmail.com:465`) | • Kiểm tra tài khoản Gmail còn hoạt động, đã bật **Xác minh 2 bước (2-Step Verification)** và **App Password** còn hiệu lực.<br>• **Lưu ý Production:** Gmail thường giới hạn ~500 thư/ngày và dễ bị đánh dấu spam. Khi lên tên miền chính thức, khuyên đăng ký **Resend** (`https://resend.com`, miễn phí 3.000 thư/tháng), xác thực DNS SPF/DKIM cho tên miền công ty, gửi từ `no-reply@<domain>` và đổi `EMAIL_PROVIDER=resend` + `RESEND_API_KEY`. |
| 8 | **Hệ sinh thái Zalo (3 trang bắt buộc kiểm tra đủ!)**<br>1) https://developers.zalo.me<br>2) https://oa.zalo.me<br>3) https://account.zalo.cloud | `ZALO_OTP_ENABLED=true`<br>`ZALO_ZNS_MODE=production`<br>Template OTP: `674276` | • **Zalo Developers (`developers.zalo.me`):** Kiểm tra App `ZALO_APP_ID` ở trạng thái hoạt động, đã liên kết đúng với OA `ZALO_OA_ID`.<br>• **Zalo OA Manager (`oa.zalo.me`):** Kiểm tra OA đã có **tích vàng (xác thực doanh nghiệp)** và **gói dịch vụ OA còn hạn** (hết hạn gói OA sẽ khóa quyền gửi ZNS!).<br>• **Zalo Cloud Account (`account.zalo.cloud`):**<br>  1. **Kiểm tra số dư tiền nạp ZCA** — hết tiền là gửi OTP Zalo báo lỗi ngay!<br>  2. Kiểm tra Template OTP **`674276`** đang ở trạng thái **`ENABLE`**.<br>  3. Lưu ý **Refresh Token OA** trong bảng DB `zalo_oa_tokens` có hạn 3 tháng nếu không sử dụng; hãy test gửi thử 1 mã OTP Zalo thật ngay sau khi check xong. |

### Nhóm 3 — Hạ tầng Server thực tế & Tên miền mới

| # | Dịch vụ & Link đăng nhập | Thông tin cần chuẩn bị | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 9 | **Nhà cung cấp Server thực tế đã mua** | IP tĩnh Public, cấu hình VPS/Dedicated Server | • Kiểm tra thông số khuyến nghị tối thiểu (**4 vCPU / 8 GB RAM / 100 GB NVMe**, Ubuntu 22.04/24.04 LTS), băng thông, ngày gia hạn.<br>• Kiểm tra quyền đăng nhập **SSH root** (khuyến nghị gắn SSH Key).<br>• Kiểm tra **Cloud Firewall / Security Group** trên trang quản trị nhà cung cấp (rất nhiều nhà cung cấp chặn mặc định port `1883`, `8883`, `8554`, `8189/udp` ở tầng ngoài Ubuntu!). |
| 10 | **Nhà đăng ký Tên miền (Domain Registrar)**<br>*(Mắt Bão / PA VN / Tenten / Cloudflare...)* | Tên miền chính thức `<domain>` (ví dụ `austec.vn`) | • Kiểm tra quyền sở hữu tên miền, ngày hết hạn (bật gia hạn tự động).<br>• Kiểm tra Nameserver: khuyến nghị chuyển Nameserver sang **Cloudflare DNS** (miễn phí) để quản lý toàn bộ bản ghi `A / CNAME / TXT (SPF/DKIM)` nhanh và ổn định. |

### Nhóm 4 — Kho ứng dụng (Store), OTA Mobile & Mã nguồn Git

| # | Dịch vụ & Link đăng nhập | Thông tin đang gắn trong dự án | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 11 | **Google Play Console**<br>https://play.google.com/console | Application ID: `vn.austec.smarthome.app` | • Kiểm tra đã đăng ký tài khoản Developer ($25 một lần) và hoàn tất xác minh danh tính chưa.<br>• Kiểm tra loại tài khoản: **Organization (Doanh nghiệp, dùng mã D-U-N-S)** được nộp Production ngay; tài khoản **Personal** bị bắt buộc **12 tester test kín liên tục 14 ngày**! |
| 12 | **Apple Developer & App Store Connect**<br>https://developer.apple.com<br>https://appstoreconnect.apple.com | Bundle ID: `vn.austec.smarthome.app` | • Kiểm tra gói **Apple Developer Program ($99/năm)** còn hạn, đã duyệt loại Organization (D-U-N-S).<br>• Vào *App Store Connect → Agreements, Tax, and Banking* đảm bảo đã ký thỏa thuận *Free Apps*.<br>• Chuẩn bị môi trường build iOS: máy Mac cài Xcode mới nhất (hoặc tài khoản build cloud **Codemagic** / **GitHub Actions macOS** nếu code trên Windows). |
| 13 | **GitHub / Git Hosting & Shorebird**<br>https://github.com<br>https://console.shorebird.dev | Shorebird `app_id`: `ac3a9f33-094f-4909-9df8-aa38b33e17cd` | • **GitHub/GitLab:** **KIỂM TRA NGAY repo dự án đang là Private hay ĐÃ TỪNG Public / chia sẻ bên ngoài?** *(Mục này quyết định bạn chỉ cần đổi Nhóm Key Bắt buộc hay phải đổi Toàn bộ Key ở Phần 0B!)*<br>• **Shorebird:** Kiểm tra tài khoản đăng nhập & hạn mức patch nếu dự kiến dùng vá lỗi Dart OTA sau khi App lên Store. |

---

## PHẦN 0B: HƯỚNG DẪN ĐỔI (ROTATE) KEY BẢO MẬT ĐÚNG THỨ TỰ KHÔNG LÀM GIÁN ĐOẠN HỆ THỐNG

> **Nguyên tắc vàng khi đổi key live:** Luôn **Tạo key mới → Cập nhật vào môi trường (`.env` / Render / VPS) → Restart & Test chạy thật OK → Sau cùng mới Thu hồi (Revoke/Delete) key cũ**. Tuyệt đối KHÔNG xóa key cũ trước khi cập nhật server!

### 1. Trạng thái xử lý lỗ hổng bảo mật trong mã nguồn (ĐÃ HOÀN THÀNH TRONG CODE ✅)
- ✅ Đã gỡ bỏ hoàn toàn khóa R2 fix cứng khỏi `backend/scripts/upload_apk_r2.cjs` & `backend/scripts/deploy_apk_v275.cjs` (chuyển sang đọc từ `backend/.env`) và xóa `data/austec_database.json` khỏi dự án, thêm vào `.gitignore`.
- ✅ Đã loại bỏ toàn bộ chuỗi fallback cố định cho `JWT_SECRET`, `STEPUP_JWT_SECRET`, OTP HMAC salt, và `DATABASE_URL` (Production sẽ từ chối khởi động nếu thiếu biến môi trường).
- ✅ Đã khóa chặt WebSocket `/ws/chat` bằng JWT, tách biệt `aud: 'admin'` vs `aud: 'customer'`, và áp dụng đúng chính sách xác thực đăng nhập:
  - **Admin Web (`/admin/login`):** **BẮT BUỘC 2FA OTP** (Gmail hoặc Zalo, cooldown riêng từng kênh) cho **tất cả tài khoản vào Cổng Quản Trị (`ADMIN` & `CSKH`)**, cả đăng nhập mật khẩu lẫn Google Sign-In.
  - **User Web (`/login`) & Mobile App (`LoginScreen`):** Đăng nhập thẳng **KHÔNG yêu cầu OTP 2FA** (tránh phiền khách hàng); chỉ yêu cầu OTP khi **đăng ký tài khoản mới** hoặc **đổi mật khẩu / quên mật khẩu / thao tác nhạy cảm**.
- ✅ Đã bổ sung xác thực token luồng camera tại `/api/media/auth` & `/api/devices/camera/media/auth` (bật bằng `MEDIAMTX_AUTH_REQUIRED=true`) và chữ ký webhook `MEDIAMTX_HOOK_SECRET`.
- ✅ Đã triển khai `GET /api/config/runtime`, sửa lỗi `docker-compose.yml` & `Dockerfile` (bỏ mật khẩu fix cứng, đồng bộ port `3005`, sửa `NEXT_PUBLIC_WS_URL`).

---

### 2. Nhóm Key BẮT BUỘC PHẢI ĐỔI NGAY (Áp dụng cho MỌI trường hợp, kể cả repo luôn Private)

#### Bước 1 — Đổi khóa Cloudflare R2 (`R2_ACCESS_KEY_ID` & `R2_SECRET_ACCESS_KEY`)
*Lý do:* Cặp key cũ từng được commit trực tiếp trong 2 script upload APK.
1. Đăng nhập **Cloudflare Dashboard** → **R2 Object Storage** → **Manage R2 API Tokens** → bấm **Create API token**.
2. Chọn quyền **Object Read & Write**, mục *Specify bucket(s)* chọn duy nhất bucket **`austec-media`** (nguyên tắc quyền tối thiểu).
3. Copy `Access Key ID` và `Secret Access Key` mới (chỉ hiện 1 lần!).
4. Cập nhật `R2_ACCESS_KEY_ID` và `R2_SECRET_ACCESS_KEY` vào:
   - `backend/.env` (máy local / server mới)
   - **Render Dashboard → Environment** (nếu backend Render vẫn đang chạy tạm).
5. Restart Backend, thử upload 1 ảnh đại diện hoặc ảnh sản phẩm để xác nhận ảnh lên R2 bình thường.
6. Quay lại Cloudflare → **Delete / Revoke** API Token cũ.

#### Bước 2 — Đổi khóa ký phiên đăng nhập (`JWT_SECRET` & `STEPUP_JWT_SECRET`)
*Lý do:* Giá trị cũ trong `backend/.env` trùng với chuỗi fallback cũ trong source code.
1. Chạy lệnh sau trong **PowerShell** (hoặc terminal trên server) để sinh 2 chuỗi ngẫu nhiên 96 ký tự hex hoàn toàn khác nhau:
   ```powershell
   node -e "console.log('JWT_SECRET=' + require('crypto').randomBytes(48).toString('hex'))"
   node -e "console.log('STEPUP_JWT_SECRET=' + require('crypto').randomBytes(48).toString('hex'))"
   ```
2. Cập nhật cả 2 biến này vào `backend/.env` và **Render Environment** (hoặc `.env` trên server mới).
3. **Lưu ý thời điểm đổi:** Ngay khi restart Backend sau khi đổi `JWT_SECRET`, **toàn bộ người dùng đang đăng nhập trên Admin Web, User Web và Mobile App sẽ tự đăng xuất và cần đăng nhập lại**. Hãy thực hiện vào khung giờ ít người dùng (ví dụ 23:00–02:00).

#### Bước 3 — Đổi mật khẩu Admin mặc định & `DEV_PROTOCOL_PIN`
1. Đổi mật khẩu tất cả tài khoản `ADMIN` đang dùng mật khẩu yếu/mẫu từ giai đoạn dev (đổi trực tiếp trong mục Bảo mật tài khoản trên Web Admin).
2. Đặt `DEV_PROTOCOL_PIN` trong `backend/.env` thành một mã PIN mạnh ngẫu nhiên khác (không để giá trị mặc định dễ đoán).

#### Bước 4 — Đặt mật khẩu hoàn toàn mới cho Database (`POSTGRES_PASSWORD` / `DATABASE_URL`)
- **Khi chuyển lên PostgreSQL nội bộ trên Server thực tế:** Sinh mật khẩu mạnh mới hoàn toàn cho `POSTGRES_PASSWORD` (32+ ký tự chữ + số, tránh ký tự `@`, `:`, `/`, `?`, `#` để không lỗi URL Postgres), không dùng lại mật khẩu Supabase cũ:
  ```powershell
  node -e "console.log('POSTGRES_PASSWORD=' + require('crypto').randomBytes(24).toString('hex'))"
  ```
- **Nếu vẫn dùng Supabase trong thời gian chuyển giao:** Vào *Supabase → Project Settings → Database → Reset database password* → cập nhật ngay `DATABASE_URL` (`:6543`) và `DIRECT_URL` (`:5432`) trên Render & `backend/.env`.

#### Bước 5 — Tạo các Secret nội bộ mới khi dựng Server thực tế
Sinh thêm 3 chuỗi ngẫu nhiên mới đặt vào `.env` trên server:
```powershell
node -e "console.log('MQTT_PASSWORD=' + require('crypto').randomBytes(24).toString('hex'))"
node -e "console.log('MEDIAMTX_HOOK_SECRET=' + require('crypto').randomBytes(32).toString('hex'))"
node -e "console.log('GF_SECURITY_ADMIN_PASSWORD=' + require('crypto').randomBytes(18).toString('hex'))"
```
Và bật `MEDIAMTX_AUTH_REQUIRED=true` trên Backend sau khi đã cấu hình xong MediaMTX trên server mới.

---

### 3. Nhóm Key CHỈ CẦN ĐỔI NẾU REPO ĐÃ TỪNG PUBLIC HOẶC TỪNG GỬI FILE `backend/.env` RA NGOÀI

Nếu kho Git của bạn **đã từng đặt Public** dù chỉ 1 phút, hoặc file `backend/.env` từng gửi qua Zalo/Email/cho bên thứ 3, hãy xoay tiếp 4 key dưới đây theo đúng thứ tự (tạo mới → cập nhật env → restart → xóa cũ):

| Biến môi trường | Nơi đổi Key | Lưu ý để không làm gãy dịch vụ |
| :--- | :--- | :--- |
| `SMTP_PASS` | Google Account (`myaccount.google.com/apppasswords`) | Tạo App Password mới → cập nhật `SMTP_PASS` → test gửi OTP Gmail OK → xóa App Password cũ. *(Hoặc chuyển hẳn sang Resend `RESEND_API_KEY`.)* |
| `GOOGLE_WEB_CLIENT_SECRET` | Google Cloud Console → *APIs & Services → Credentials* → mở Web OAuth Client | Bấm **Add Secret** (Google cho phép tồn tại song song 2 secret!) → cập nhật `GOOGLE_WEB_CLIENT_SECRET` → restart & test Google Login → bấm **Delete** secret cũ. *(Không đổi Client ID nên không cần build lại App/Web!)* |
| `ZALO_APP_SECRET` | Zalo Developers (`developers.zalo.me`) → *Cài đặt ứng dụng* | Tạo lại App Secret → cập nhật `ZALO_APP_SECRET` → restart & test gửi OTP Zalo. *(Mẹo sạch config: sau khi DB `zalo_oa_tokens` đã có token chạy ổn, có thể xóa 2 biến `ZALO_OA_INITIAL_ACCESS_TOKEN` và `ZALO_OA_INITIAL_REFRESH_TOKEN` khỏi `.env` vì chúng chỉ dùng nạp khởi tạo lần đầu.)* |
| **Lịch sử Git** | Local Git + GitHub/GitLab | Nếu repo từng public/chia sẻ, dùng `git filter-repo` xóa vĩnh viễn lịch sử 3 file `backend/scripts/upload_apk_r2.cjs`, `backend/scripts/deploy_apk_v275.cjs`, `data/austec_database.json` rồi `git push --force`. |

---

### 4. Bản đồ đồng bộ biến môi trường (Để không sót chỗ nào)

| Nơi lưu biến môi trường | Chứa những gì? | Lưu ý bảo mật |
| :--- | :--- | :--- |
| **Render Dashboard** *(chỉ trong lúc chưa tắt Render)* | Toàn bộ biến Backend (`JWT_SECRET`, `STEPUP_JWT_SECRET`, `R2_*`, `DATABASE_URL`, `ZALO_*`, `SMTP_*`...) | Phải cập nhật đồng bộ với `backend/.env` mỗi khi xoay key. Tắt hẳn service sau khi server mới chạy ổn định. |
| **Server mới: file `.env` ở thư mục gốc repo** | Biến cho `docker-compose.yml`: `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `JWT_SECRET`, `STEPUP_JWT_SECRET`, `GF_SECURITY_ADMIN_PASSWORD`, `PUBLIC_API_URL`, `PUBLIC_WS_URL` | `chmod 600 .env`, tuyệt đối không commit lên Git. |
| **Server mới: file `backend/.env`** | Toàn bộ biến runtime của Backend (R2, Google OAuth, SMTP/Resend, Zalo, MQTT, MediaMTX, `CORS_ORIGIN`, `PLAY_STORE_URL`, `APP_STORE_URL`...) | `chmod 600 backend/.env`, tuyệt đối không commit lên Git. |
| **Vercel** *(nếu vẫn tạm host Web trên Vercel)* | **CHỈ** 3 biến công khai: `NEXT_PUBLIC_API_URL`, `NEXT_PUBLIC_WS_URL`, `NEXT_PUBLIC_GOOGLE_CLIENT_ID` | **TUYỆT ĐỐI KHÔNG** đưa bất kỳ mật khẩu/secret nào vào biến bắt đầu bằng `NEXT_PUBLIC_` vì chúng bị nhúng vào JS trình duyệt! |

---

## PHẦN 1: KIẾN TRÚC HẠ TẦNG PRODUCTION — ĐƯA TẤT CẢ VỀ SERVER THỰC TẾ

### 1.1. Xác nhận: Có phải đưa TẤT CẢ (Backend, Web, MQTT, MediaMTX, Database, Redis) về Server riêng không?

**CÓ — 100% NÊN ĐƯA TẤT CẢ VỀ SERVER THỰC TẾ!** Lý do thực chiến:

| Thành phần | Hiện tại (Dev/Test) | Khi lên Server thực tế | Lý do bắt buộc chuyển |
| :--- | :--- | :--- | :--- |
| **Backend API + WS** | Render (`austec-backend.onrender.com`) | Container `iot-backend` tại `https://api.<domain>` | Không bị ngủ đông, độ trễ VN ~15ms thay vì 200–300ms, gửi được SMTP 465/587 không bị Render chặn. |
| **Web Admin + Khách** | Vercel | Container `web-admin` tại `https://<domain>` & `https://admin.<domain>` *(hoặc vẫn giữ Vercel nếu thích, nhưng self-host chung server giúp không tốn phí gói Pro)* | Tự chủ build, gọi API nội bộ siêu nhanh, cùng 1 tên miền thương hiệu. |
| **MQTT Broker** | Public `broker.emqx.io:1883` (không mật khẩu, không TLS) | Container **EMQX riêng** tại `mqtt.<domain>` (`1883` + `8883` TLS) | **Sống còn về bảo mật!** Tự bật `$SYS` realtime Online/Offline (bỏ ping định kỳ), bật Username/Password & ACL theo từng `hardwareId`. |
| **MediaMTX + FFmpeg** | CloudFly VPS rời `103.82.135.110` (HTTP trần) | Container **MediaMTX** tại `https://media.<domain>` | Chạy WebRTC/HLS qua **HTTPS 443** để trình duyệt & iOS không bị chặn Mixed Content / ATS; tách riêng VPS Video dễ dàng sau này khi > 15–20 camera xem đồng thời chỉ bằng đổi 1 bản ghi DNS! |
| **Database (PostgreSQL)** | Supabase EU Central 1 (`:6543`) | Container **PostgreSQL 16 (TimescaleDB)** nội bộ Docker (KHÔNG mở port `5432` ra ngoài) | Độ trễ truy vấn < 1ms thay vì ~180ms đi châu Âu; không giới hạn dung lượng/connection của gói Free; tự chủ backup. |
| **Hot Cache (Redis)** | **Thực tế hiện đang là JS `Map` trong RAM!** (`database/src/redis/hot-cache.ts`, chưa cài `ioredis`) | Giữ in-memory nếu chạy 1 instance Backend; nâng lên **Redis 7 thật** (`ioredis`) khi scale ≥ 2 instance Backend | `docker-compose.yml` đã có container Redis (bind localhost) sẵn sàng khi bạn muốn scale nhiều instance. |
| **Lưu trữ ảnh / Firmware** | Cloudflare R2 (`pub-xxx.r2.dev`) | **Giữ Cloudflare R2** nhưng gắn Custom Domain `https://cdn.<domain>` | R2 miễn phí băng thông tải ra (Zero Egress), cực tốt để lưu ảnh chat, sản phẩm và file `.bin` OTA sau này! |

---

### 1.2. Cấu hình Phần cứng Server & Quy hoạch Tên miền (DNS)

- **Cấu hình VPS / Dedicated Server đặt tại Việt Nam khuyến nghị:**
  - Giai đoạn đầu (< 200 thiết bị, ≤ 10 camera xem đồng thời): **4 vCPU / 8 GB RAM / 100 GB NVMe**, Ubuntu 22.04 hoặc 24.04 LTS, băng thông không giới hạn.
  - Giai đoạn mở rộng (> 15–20 camera xem song song): Giữ nguyên server chính chạy Backend + Web + PostgreSQL + EMQX; tách riêng 1 VPS có CPU mạnh chạy `media.<domain>` (MediaMTX + FFmpeg).
- **Khai báo DNS (khuyến nghị quản lý DNS trên Cloudflare):**

```text
Type   Name     Target / Value          Cloudflare Proxy Status
----   ------   ---------------------   ------------------------------------------------
A      @        <SERVER_PUBLIC_IP>      Proxied (Cam) hoặc DNS Only (Xám)
A      admin    <SERVER_PUBLIC_IP>      DNS Only (hoặc Proxied)
A      api      <SERVER_PUBLIC_IP>      DNS Only (khuyên dùng để WebSocket /ws/chat ổn định)
A      mqtt     <SERVER_PUBLIC_IP>      BẮT BUỘC DNS Only (Xám — Proxy không chạy TCP 1883/8883!)
A      media    <SERVER_PUBLIC_IP>      BẮT BUỘC DNS Only (Xám — Proxy chặn RTSP 8554 & UDP 8189!)
CNAME  cdn      <R2_CUSTOM_DOMAIN>      Proxied (Cam — gắn trực tiếp trong Cloudflare R2 Bucket)
```

- **Tường lửa UFW trên Ubuntu Server (và Security Group của nhà cung cấp VPS):**

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp        # SSH (khuyến nghị dùng SSH Key, tắt password login)
sudo ufw allow 80/tcp        # HTTP (Caddy/Nginx tự redirect sang HTTPS 443)
sudo ufw allow 443/tcp       # HTTPS/WSS (Web Admin, API, WebSocket, MediaMTX WebRTC/HLS)
sudo ufw allow 1883/tcp      # MQTT TCP (cho ESP32 hiện tại)
sudo ufw allow 8883/tcp      # MQTTS TLS (cho Firmware nâng cấp bảo mật)
sudo ufw allow 8554/tcp      # RTSP PUSH từ ESP32-CAM lên MediaMTX
sudo ufw allow 8189/tcp      # WebRTC ICE TCP
sudo ufw allow 8189/udp      # WebRTC ICE UDP (BẮT BUỘC cho mạng 4G/5G!)
sudo ufw enable

# TUYỆT ĐỐI KHÔNG MỞ RA INTERNET:
# 5432 (PostgreSQL), 6379 (Redis), 4000 (Backend), 3005 (Web Admin), 18083 (EMQX Dashboard — chỉ mở qua SSH tunnel!)
```

---

### 1.3. Chiến lược Chuyển Đổi MQTT về Server Nội Bộ (2 Giai đoạn — Không làm gãy Firmware đã chốt)

> **⚠️ Phát hiện quan trọng từ kiểm toán Firmware:**
> - **Cửa cuốn (`CuaCuon`), Ổ cắm (`OCAM`), Công tơ (`SmartMetter`), Camera (`CodeCamera`)**: đã nhận động `brokerIp` & `brokerPort` qua BLE/SoftAP, nhưng hiện gọi `mqttClient.connect(device_id)` **chưa truyền `username`/`password`** (mặc dù `save.h` đã chừa slot EEPROM cho `user_mqtt`/`pass_mqtt`).
> - **Pin lưu trữ (`BMSV01.ino:41-42`)**: đang **fix cứng** `MQTT_SERVER = "broker.emqx.io"` trong code mạch — chỉ cần xử lý khi sau này chính thức chốt & nạp firmware BMS.

Vì bạn **chốt không sửa firmware hiện tại**, hãy chạy theo **2 Giai đoạn an toàn**:

- **Giai đoạn 1 (Chuyển ngay về EMQX nội bộ — Tương thích 100% firmware đã chốt):**
  1. Dựng EMQX 5.x trên server riêng (`mqtt.<domain>:1883`), tắt truy cập `18083` từ Internet (trong `docker-compose.yml` đã bind `127.0.0.1:18083:18083` ✅ — truy cập qua `ssh -L 18083:127.0.0.1:18083 root@<SERVER_IP>`).
  2. Trên EMQX cấu hình **Backend** đăng nhập bằng `MQTT_USERNAME` / `MQTT_PASSWORD` (`is_superuser = true`).
  3. Với **ESP32 chưa có user/pass**: dùng **EMQX ClientID Prefix ACL / Allowlist** — chỉ cho phép kết nối khi `clientid` khớp đúng quy tắc đặt tên mạch Austec (`amtuong*`, `WIFIRF*`, `ocam*`, `SmartMetter*`, `WIFICAM*`, `CAM*`...) **VÀ** giới hạn mỗi thiết bị chỉ được `PUB/SUB` đúng topic chứa `${clientid}` của chính nó (`+/${clientid}/#`, `austec/${clientid}/#`, `devices/${clientid}/#`), **CẤM tuyệt đối** client thường subscribe `#`, `+/+/sub/#`, hay `austec/#`!
  4. Cấu hình trên Backend:
     ```env
     MQTT_BROKER_URL=mqtt://emqx-broker:1883
     MQTT_PUBLIC_HOST=mqtt.<domain>
     MQTT_PUBLIC_PORT=1883
     MQTT_USERNAME=austec_backend
     MQTT_PASSWORD=<mat-khau-manh>
     MQTT_USE_EMQX_SYS=true
     ```
     → Các thiết bị mới khi ghép nối BLE/Web sẽ tự đọc `GET /api/config/runtime` nhận `mqtt.<domain>:1883` và kích hoạt `$SYS` Online/Offline tức thì!
  5. *(Lưu ý Camera đang chạy với IP cũ `103.82.135.110`)*: Firmware `CodeCamera_ESP32CAM_RTSP.ino` có hỗ trợ lệnh MQTT `rtsp:<host>:<port>`. Khi đổi sang `media.<domain>`, gửi lệnh `rtsp:media.<domain>:8554` cho camera cũ (hoặc cấu hình sẵn `MEDIAMTX_HOST "media.<domain>"` cho lô nạp mới).
- **Giai đoạn 2 (Khóa bảo mật chuẩn công nghiệp khi ra lô Firmware mới / OTA):**
  - Bật `username`/`password` theo thiết bị + bật **MQTTS Port `8883` (TLS)** trên tất cả firmware, rồi tắt cổng plaintext `1883`.

---

### 1.4. Mẫu `Caddyfile` (Reverse Proxy HTTPS tự động 100%) & Biến môi trường Production mẫu

#### A. `Caddyfile` (tự động cấp & gia hạn SSL Let's Encrypt)
```caddyfile
# 1. Trang chủ Customer Web & các trang pháp lý bắt buộc cho Store (/privacy, /delete-account)
austec.vn, www.austec.vn {
    reverse_proxy 127.0.0.1:3005
}

# 2. Web Admin
admin.austec.vn {
    reverse_proxy 127.0.0.1:3005
}

# 3. Backend REST API + Native WebSocket (/ws/chat)
api.austec.vn {
    reverse_proxy 127.0.0.1:4000 {
        flush_interval -1
    }
}

# 4. MediaMTX HTTPS (WebRTC WHEP & HLS qua cổng 443 — giải quyết triệt để Mixed Content & iOS ATS!)
media.austec.vn {
    handle_path /hls/* {
        reverse_proxy 127.0.0.1:8888
    }
    handle {
        reverse_proxy 127.0.0.1:8889
    }
}
```
> *Ghi chú:* `docker-compose.yml` và `web-admin/Dockerfile` **đã được đồng bộ hoàn chỉnh** (port `3005`, bỏ mật khẩu fix cứng, bind nội bộ `127.0.0.1`, sửa `NEXT_PUBLIC_WS_URL`). Khi chạy MediaMTX (`bluenviron/mediamtx:latest-ffmpeg`) trên cùng server, cấu hình:
> - `MTX_WEBRTCADDITIONALHOSTS=media.<domain>`
> - `MTX_AUTHHTTPADDRESS=http://127.0.0.1:4000/api/devices/camera/media/auth`
> - `MEDIAMTX_HOOK_BASE_URL=http://127.0.0.1:4000/api/devices/camera/media/hook` (kèm header `x-mediamtx-secret: <MEDIAMTX_HOOK_SECRET>`)

#### B. Checklist biến môi trường Production cho `backend/.env` (trên Server thực tế)
```env
NODE_ENV=production
PORT=4000
CORS_ORIGIN=https://austec.vn,https://www.austec.vn,https://admin.austec.vn

# Database nội bộ Docker (KHÔNG mở port 5432 ra Internet)
DATABASE_URL=postgresql://austec_admin:<POSTGRES_PASSWORD>@postgres-db:5432/austec_iot_db
DATABASE_SSL=false

# Bảo mật JWT & Step-Up (2 chuỗi ngẫu nhiên 96 ký tự hex KHÁC NHAU!)
JWT_SECRET=<sinh-moi-bang-crypto-randomBytes-48>
STEPUP_JWT_SECRET=<sinh-moi-bang-crypto-randomBytes-48>
OTP_EXPIRES_MINUTES=5
STEPUP_TTL_MINUTES=10
DEV_PROTOCOL_PIN=<ma-pin-manh-moi>

# MQTT EMQX nội bộ
MQTT_BROKER_URL=mqtt://emqx-broker:1883
MQTT_PUBLIC_HOST=mqtt.austec.vn
MQTT_PUBLIC_PORT=1883
MQTT_TLS_PORT=8883
MQTT_USERNAME=austec_backend
MQTT_PASSWORD=<mat-khau-emqx-superuser>
MQTT_USE_EMQX_SYS=true

# MediaMTX Camera HTTPS + Bảo vệ luồng
MEDIAMTX_HOST=media.austec.vn
STREAM_SERVER_PORT_RTSP=8554
STREAM_SERVER_PORT_WEBRTC=443
STREAM_SERVER_PORT_HLS=443
MEDIAMTX_PUBLIC_WEBRTC_BASE_URL=https://media.austec.vn
MEDIAMTX_PUBLIC_HLS_BASE_URL=https://media.austec.vn/hls
MEDIAMTX_AUTH_REQUIRED=true
MEDIAMTX_HOOK_SECRET=<sinh-moi-bang-crypto-randomBytes-32>

# Cloudflare R2 (Cặp key MỚI sau khi rotate + Custom Domain CDN)
STORAGE_DRIVER=r2
R2_ACCOUNT_ID=<account-id>
R2_ACCESS_KEY_ID=<new-r2-access-key>
R2_SECRET_ACCESS_KEY=<new-r2-secret-key>
R2_BUCKET_NAME=austec-media
R2_PUBLIC_DOMAIN=https://cdn.austec.vn

# Google OAuth, Email OTP, Zalo ZNS OTP
GOOGLE_WEB_CLIENT_ID=<web-client-id>
GOOGLE_WEB_CLIENT_SECRET=<web-client-secret>
GOOGLE_ANDROID_CLIENT_ID=<android-client-id>
GOOGLE_IOS_CLIENT_ID=<ios-client-id>
EMAIL_PROVIDER=resend # hoặc smtp
EMAIL_FROM="Austec Smart Home <no-reply@austec.vn>"
RESEND_API_KEY=<resend-key-neu-dung-resend>
ZALO_OTP_ENABLED=true
ZALO_ZNS_MODE=production
ZALO_APP_ID=<zalo-app-id>
ZALO_APP_SECRET=<zalo-app-secret>
ZALO_OA_ID=<zalo-oa-id>
ZALO_ZNS_OTP_TEMPLATE_ID=674276

# Runtime Config cho Mobile App & Store
SUPPORT_HOTLINE=1900xxxx
SUPPORT_EMAIL=support@austec.vn
PRIVACY_POLICY_URL=https://austec.vn/privacy
DELETE_ACCOUNT_URL=https://austec.vn/delete-account
PLAY_STORE_URL=https://play.google.com/store/apps/details?id=vn.austec.smarthome.app
APP_STORE_URL=https://apps.apple.com/app/idXXXXXXXXXX
APP_MIN_VERSION=2.18.0
APP_LATEST_VERSION=2.18.0
```

---

### 1.5. Chuyển dữ liệu từ Supabase sang PostgreSQL nội bộ & Backup tự động

```bash
# 1. Xuất toàn bộ dữ liệu từ Supabase (dùng DIRECT_URL cổng 5432, KHÔNG dùng pooler 6543)
pg_dump "$SUPABASE_DIRECT_URL" --no-owner --no-privileges -Fc -f austec_supabase_backup.dump

# 2. Nạp vào container PostgreSQL nội bộ trên Server mới
docker cp austec_supabase_backup.dump austec-postgres-db:/tmp/backup.dump
docker exec -it austec-postgres-db pg_restore \
  --no-owner --no-privileges --clean --if-exists \
  -U austec_admin -d austec_iot_db /tmp/backup.dump

# 3. Kiểm tra bảng quan trọng: users, device_instances, device_permissions,
#    device_protocol_versions, smart_meter_daily_logs, blackbox_logs, zalo_oa_tokens
```
- **Cron Backup hằng ngày (03:00 sáng GMT+7):** `pg_dump | gzip` và đẩy tự động lên bucket R2 riêng (`austec-db-backups`) qua `rclone` / `aws s3 cp`, giữ lại 30 ngày gần nhất.

---

## PHẦN 2: KIỂM TOÁN CẤU HÌNH ĐỘNG (TRẠNG THÁI HIỆN TẠI TRONG MÃ NGUỒN)

### 2.1. Các hạng mục cấu hình động & bảo mật ĐÃ HOÀN TẤT trong code ✅

- ✅ **Endpoint trung tâm `GET /api/config/runtime`** (`backend/src/modules/settings/settings.controller.ts`): cấp động `mqtt`, `media` (HTTPS), `support`, `store` → Mobile App chỉ cần đóng gói duy nhất 1 biến `--dart-define=CLOUD_BACKEND_URL=https://api.<domain>`, sau này đổi VPS MQTT hay MediaMTX **không cần build lại App**!
- ✅ **Backend dynamic config**: Đã hỗ trợ `CORS_ORIGIN`, `DATABASE_SSL`, `MQTT_USERNAME`/`MQTT_PASSWORD`/`MQTT_PUBLIC_HOST`/`MQTT_PUBLIC_PORT`/`MQTT_USE_EMQX_SYS`, `MEDIAMTX_PUBLIC_WEBRTC_BASE_URL`/`MEDIAMTX_PUBLIC_HLS_BASE_URL`, `MEDIAMTX_AUTH_REQUIRED`, `MEDIAMTX_HOOK_SECRET`, `PLAY_STORE_URL`, `APP_STORE_URL`.
- ✅ **Web Admin & Customer Web**: Đã xóa toàn bộ mock data (`MOCK_PRODUCTS`, `MOCK_ORDERS`, `mockReviews`, fake live stats/chat), gỡ IP VPS chết `103.82.195.138`, đồng bộ `web-admin/Dockerfile` port `3005`, cập nhật `/pair` lấy broker động từ `/api/config/runtime`, giữ nguyên UI/tính năng thật.
- ✅ **Mobile App**: Đã xóa toàn bộ mock chat attachment (`attachment_sheet.dart`), chặn tải `.apk` trên iOS (`app_update_service.dart`), cập nhật `api_config.dart` và `ble_provisioning_service.dart` đọc cấu hình động từ `GET /api/config/runtime` & hỗ trợ HTTPS cho MediaMTX.
- ✅ **Firmware (`firmware/` & `firmware-original/`)**: **Giữ nguyên 100%, không chỉnh sửa**, tương thích hoàn toàn với Giai đoạn 1 EMQX Private.

### 2.2. Những điểm còn cần đổi khi build bản Production / Store ⏳

| Thành phần | Vị trí | Thao tác cần làm khi có tên miền thật |
| :--- | :--- | :--- |
| **Web Admin** | `docker-compose.yml` / Vercel | Set `PUBLIC_API_URL=https://api.<domain>` và `PUBLIC_WS_URL=wss://api.<domain>/ws/chat` (hoặc `NEXT_PUBLIC_*` trên Vercel). |
| **Mobile App** | Build command | Build bản phát hành với `--dart-define=CLOUD_BACKEND_URL=https://api.<domain>`. |
| **Bản đồ Web** | `web-admin/src/components/DeviceGeoMap.tsx` | Đổi tile Google không chính thức (`mt{s}.google.com`) sang OpenStreetMap / Carto hoặc Mapbox / Google Maps API Key chính thức trước khi chạy thương mại quy mô lớn. |
| **Camera cũ** | Thiết bị ESP32-CAM đang chạy | Gửi lệnh MQTT `rtsp:media.<domain>:8554` khi chuyển sang VPS MediaMTX mới. |

---

## PHẦN 3: KIỂM TOÁN ĐỘ SẴN SÀNG STORE — CÁC LỖI CHẮN DUYỆT PHẢI SỬA TRƯỚC KHI NỘP

Thông tin định danh App hiện tại đã chuẩn hóa tốt:
- **Android `applicationId`:** `vn.austec.smarthome.app` ✅
- **iOS `PRODUCT_BUNDLE_IDENTIFIER`:** `vn.austec.smarthome.app` ✅ (`Deployment Target 15.0`)
- **Xóa tài khoản trong App:** Đã có trong `user_profile_screen.dart` (`AuthService.deleteAccount`) ✅
- **Shorebird Code Push:** Đã có `shorebird.yaml` ✅ (hợp lệ cho vá lỗi Dart sau khi duyệt Store)
- **Chặn tải APK trên iOS & xóa link demo chat:** Đã xử lý trong code ✅

Các hạng mục native Android / iOS **còn phải hoàn tất trước khi bấm Submit Store**:

### 3.1. Google Play Store (Android) — 4 Điểm Bắt Buộc Xử Lý

| # | Mức độ | Phát hiện thực tế trong `mobile-app/android` | Cách xử lý bắt buộc |
| :---: | :---: | :--- | :--- |
| 1 | ❌ **CHẮC CHẮN TỪ CHỐI** | `AndroidManifest.xml` khai báo `REQUEST_INSTALL_PACKAGES` + `OtaUpdateFileProvider` + package `ota_update` tải `.apk` trực tiếp | **Gỡ bỏ hoàn toàn `ota_update`, `REQUEST_INSTALL_PACKAGES`, `OtaUpdateFileProvider`** khỏi bản nộp Google Play (hoặc tách build flavor `play` vs `sideload`). Cập nhật App trên Play dùng Play Store / `in_app_update` / Shorebird. |
| 2 | ❌ **CHẮC CHẮN TỪ CHỐI** | `android/app/build.gradle.kts` đang ký bản `release` bằng `debug`; chưa có `android/key.properties` | Tạo `austec-upload.jks` bằng `keytool`, cấu hình `signingConfigs.create("release")` đọc `key.properties` (gitignore + backup khóa ở ≥ 2 nơi!), build file **`.aab`** (`flutter build appbundle --release`). |
| 3 | ❌ **RỦI RO CAO** | `AndroidManifest.xml` khai báo rộng `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO` | Dùng Android Photo Picker mặc định của `image_picker` và **xóa `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`** khỏi Manifest. |
| 4 | ⚠️ **RỦI RO CAO** | `AndroidManifest.xml` bật `android:usesCleartextTraffic="true"` toàn cục + chưa thêm Play App Signing SHA-1 vào Google Cloud Console | Chuyển MediaMTX sang **HTTPS**, tắt `usesCleartextTraffic` toàn cục và thay bằng `res/xml/network_security_config.xml` chỉ cho phép cleartext với `192.168.4.1` (ESP32 SoftAP). Khi bật Play App Signing, **bắt buộc copy SHA-1 Release từ Play Console dán vào Google Cloud Console OAuth Android Client**, nếu không Đăng nhập Google sẽ lỗi khi tải từ CH Play! |

### 3.2. Apple App Store (iOS) — 7 Điểm Bắt Buộc Xử Lý

| # | Mức độ | Phát hiện thực tế trong `mobile-app/ios` & Dart | Cách xử lý bắt buộc |
| :---: | :---: | :--- | :--- |
| 1 | ❌ **CRASH NGAY LẬP TỨC** | `ios/Runner/Info.plist` **THIẾU `GIDClientID` và `CFBundleURLTypes`** (`com.googleusercontent.apps.<IOS_CLIENT_ID>`); `auth_service.dart` chưa truyền `clientId` cho iOS | Thêm `GIDClientID` & `CFBundleURLTypes` từ `GOOGLE_IOS_CLIENT_ID` vào `Info.plist` và truyền `clientId` khi `Platform.isIOS` (nếu không bấm nút Google trên iPhone là văng app ngay!). |
| 2 | ❌ **CHẮC CHẮN TỪ CHỐI (4.8)** | Có **Google Sign-In** nhưng **chưa có Sign in with Apple** | Tích hợp `sign_in_with_apple` + bật capability *Sign in with Apple* + endpoint xác thực Apple Token (và revoke token khi xóa tài khoản) trên Backend — bắt buộc theo App Store Guideline 4.8. |
| 3 | ❌ **CHẮC CHẮN TỪ CHỐI** | Chưa có **`ios/Runner/PrivacyInfo.xcprivacy`** (Apple bắt buộc từ 05/2024 cho `NSUserDefaults` / `shared_preferences`, File Timestamp, Disk Space) | Tạo file `PrivacyInfo.xcprivacy` khai báo đúng Required Reason APIs và gán vào target `Runner` trong Xcode. |
| 4 | ❌ **KHÔNG BUILD ĐƯỢC** | `project.pbxproj` để `CODE_SIGN_IDENTITY = "iPhone Developer"` cho cả Release, thiếu `DEVELOPMENT_TEAM` và thiếu **`Runner.entitlements`** | Gắn Apple Team ID thật + tạo `Runner.entitlements` (bật `com.apple.developer.applesignin`, `com.apple.developer.networking.wifi-info` cho `network_info_plus`, và `aps-environment` nếu bật Push). |
| 5 | ⚠️ **LỖI CHỨC NĂNG & ATS** | `Info.plist` mở `NSAllowsArbitraryLoads = true` toàn cục; khai báo thừa `NSLocationAlwaysAndWhenInUseUsageDescription`; thiếu **`NSPhotoLibraryAddUsageDescription`**; **`AppDelegate.swift` chưa có MethodChannel `'vn.austec.smarthome/gallery'`** | Bỏ `NSAllowsArbitraryLoads` (chỉ giữ `NSAllowsLocalNetworking = true` cho `192.168.4.1`), xóa `NSLocationAlwaysAndWhenInUseUsageDescription`, thêm `NSPhotoLibraryAddUsageDescription`, cài `PHPhotoLibrary` trong `AppDelegate.swift`. |
| 6 | ⚠️ **TỪ CHỐI (Guideline 2.1)** | Một số nút tĩnh trong `app_settings_screen.dart` ("Hướng dẫn sử dụng", "Tổng đài", công tắc Push chưa nối FCM/APNs) | Nối nút Tổng đài sang `tel:...`, Hướng dẫn sang trang web thật, và **ẩn công tắc Push Notification** (nếu v1 chưa cài Firebase). |
| 7 | ⚠️ **THÔNG BÁO ĐẨY (FCM/APNs)** | Dự án hiện **chưa cài `firebase_core` / `firebase_messaging`** (chỉ nhận thông báo khi đang mở app qua polling + WS) | Quyết định trước khi nộp: (A) Ra mắt v1 không có Push nền (ẩn công tắc Push để không bị Apple bắt lỗi nút chết), hoặc (B) Cài Firebase FCM + APNs Key + bảng `device_push_tokens` trên Backend để báo động Công tơ / Camera ngay cả khi tắt màn hình. |

---

## PHẦN 4: QUY TRÌNH PHÁT HÀNH CHI TIẾT LÊN GOOGLE PLAY & APP STORE

### 4.1. Google Play Store (Android)
1. **Tài khoản Google Play Console (`https://play.google.com/console`):**
   - Phí: **\$25** (1 lần duy nhất).
   - **Khuyên dùng tài khoản Tổ chức (Organization)** cho Công ty Austec (dùng mã số **D-U-N-S** — đăng ký miễn phí tại Dun & Bradstreet VN mất ~5–10 ngày): **KHÔNG bị bắt buộc 12 người test kín liên tục 14 ngày** như tài khoản cá nhân!
2. **Tạo Upload Keystore & Build AAB:**
   ```bash
   keytool -genkey -v -keystore austec-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias austec
   ```
   Tạo `mobile-app/android/key.properties` *(thêm vào `.gitignore`, sao lưu file `.jks` + mật khẩu ở ít nhất 2 nơi an toàn)*, sau đó build:
   ```bash
   cd mobile-app
   flutter build appbundle --release \
     --dart-define=CLOUD_BACKEND_URL=https://api.<domain>
   ```
   File nộp: `mobile-app/build/app/outputs/bundle/release/app-release.aab`.
3. **Khai báo trên Play Console:**
   - **Play App Signing:** Bật và copy **App signing key certificate SHA-1** dán thêm vào Google Cloud Console OAuth Android Client.
   - **Store Listing:** Icon `512×512 PNG`, Feature Graphic `1024×500 PNG`, tối thiểu 4 screenshot điện thoại đẹp.
   - **App Content & Data Safety:** Link `https://<domain>/privacy`, link `https://<domain>/delete-account`, khai báo quyền Vị trí (ghép nối Wi-Fi/BLE), Camera (quét QR), Thông tin cá nhân (Email/SĐT OTP), mã hóa HTTPS.
   - **App Access:** Cung cấp tài khoản Demo (`reviewer@austec.vn`) đã gắn sẵn thiết bị mẫu.
   - **Internal Testing → Production:** Cài thử trực tiếp từ link Internal Testing trên điện thoại thật (test Google Sign-In, BLE, MQTT, Camera WebRTC HTTPS, OTP Zalo/Email) rồi bấm Submit Production (duyệt ~1–3 ngày).

### 4.2. Apple App Store (iOS)
1. **Tài khoản Apple Developer Program (`https://developer.apple.com`):**
   - Phí: **\$99 / năm** (đăng ký loại **Organization** bằng cùng mã D-U-N-S công ty).
   - Cần **máy Mac cài Xcode mới nhất** (hoặc build cloud qua **Codemagic** / **GitHub Actions macOS runner**).
2. **Cấu hình Apple Developer Portal & App Store Connect:**
   - Tạo App ID `vn.austec.smarthome.app` bật capabilities: *Sign in with Apple*, *Access WiFi Information*, *(+ Push Notifications nếu tích hợp APNs)*.
   - Tạo bản ghi App trên App Store Connect khớp Bundle ID.
3. **Build IPA & Upload TestFlight:**
   ```bash
   cd mobile-app
   flutter build ipa --release \
     --dart-define=CLOUD_BACKEND_URL=https://api.<domain>
   ```
   Upload `build/ios/archive/Runner.xcarchive` qua Xcode Organizer hoặc *Transporter* lên **TestFlight**.
4. **Test thực tế trên iPhone qua TestFlight & Submit Review:**
   - Test kỹ: Sign in with Apple, Google Sign-In, BLE quét/ghép nối, Camera WebRTC qua `https://media.<domain>`, chụp ảnh lưu vào Photos, Zalo/Email OTP, Xóa tài khoản.
   - Chuẩn bị screenshot iPhone `6.9"` / `6.5"` (`1320×2868` / `1290×2796`).
   - Trong **App Review Information**: điền tài khoản Demo **VÀ đính kèm link video 1–2 phút** quay thực tế thao tác ghép nối BLE + điều khiển cửa cuốn/ổ cắm/camera thật (rất quan trọng với app IoT vì Reviewer Apple không có phần cứng thật!).
   - Bấm **Submit for Review** (thường duyệt trong 24–48 giờ).

---

## PHẦN 5: LỘ TRÌNH THỰC HIỆN THEO THỨ TỰ CHUẨN (5 GIAI ĐOẠN)

| Giai đoạn | Trạng thái | Hạng mục cụ thể | Điều kiện hoàn thành (Done) |
| :---: | :---: | :--- | :--- |
| **GĐ 0: Check tài khoản & Đổi Key** | ⏳ **Làm ngay** | 1. Đăng nhập kiểm tra đủ **13 tài khoản/gói dịch vụ** ở Phần 0A (đặc biệt số dư ZCA Zalo, hạn gói OA, Google OAuth Consent = Production, trạng thái Supabase/Render/Cloudflare/VPS).<br>2. Xoay (Rotate) **Cloudflare R2**, **`JWT_SECRET`**, **`STEPUP_JWT_SECRET`**, mật khẩu Admin & `DEV_PROTOCOL_PIN` (và 4 key phụ nếu repo từng public). | Toàn bộ tài khoản sống khỏe, không còn key lộ, test đăng nhập + OTP Email/Zalo + upload R2 hoạt động 100%. |
| **GĐ 1: Khóa bảo mật & Cấu hình động trong code** | ✅ **Đã xong** | Xóa script lộ key & `austec_database.json`, bỏ secret fallback, đồng bộ auth (chỉ 2FA ở Admin Web, User Web & Mobile đăng nhập không cần 2FA), thêm `GET /api/config/runtime`, hỗ trợ MQTT auth + MediaMTX HTTPS/auth, bỏ mock data, sửa Dockerfiles & `docker-compose.yml`. | Backend build + test bảo mật pass 100%, Web Admin build sạch, Flutter analyze 0 lỗi. |
| **GĐ 2: Dựng Server thực tế & Chuyển dữ liệu** | ⏳ **Tiếp theo** | 1. Trỏ DNS 5 subdomain (`@`, `admin`, `api`, `mqtt`, `media`) + `cdn` R2.<br>2. Mở đúng 8 port UFW + Cloud Firewall, cài Caddy + Docker Compose (`postgres-db`, `emqx`, `mediamtx`, `iot-backend`, `web-admin`).<br>3. Bật EMQX `$SYS` + ACL theo `clientId`, migrate DB từ Supabase sang Postgres nội bộ, bật cron backup hằng ngày. | Web, API, WSS `/ws/chat`, MQTT Private & Camera WebRTC HTTPS chạy 100% trên server riêng; dừng Render & EMQX public. |
| **GĐ 3: Dọn các lỗi chắn Store trên Mobile App** | ⏳ **Trước nộp Store** | 1. Android: tạo Keystore + `key.properties`, bỏ `ota_update`/`REQUEST_INSTALL_PACKAGES`/`READ_MEDIA_*`, dùng `network_security_config.xml`.<br>2. iOS: thêm `GIDClientID`/`CFBundleURLTypes`, tích hợp `sign_in_with_apple`, tạo `PrivacyInfo.xcprivacy` + `Runner.entitlements`, viết `AppDelegate.swift` gallery channel, bỏ `NSAllowsArbitraryLoads` & `LocationAlways`.<br>3. Dựng trang `/privacy` & `/delete-account`, quyết định FCM/APNs hoặc ẩn công tắc Push. | Build sạch `.aab` (Android) và `.ipa` (iOS), test đầy đủ trên máy thật không lỗi. |
| **GĐ 4: Ký số, Test nội bộ & Submit Store** | ⏳ **Phát hành** | 1. Xác nhận tài khoản Google Play & Apple Developer (khuyên dùng Organization + D-U-N-S).<br>2. Thêm Play App Signing SHA-1 vào Google Cloud Console.<br>3. Test thực tế qua Internal Testing & TestFlight + quay video phần cứng Demo → Submit Review. | App xuất hiện chính thức trên Google Play & Apple App Store. |
