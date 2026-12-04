# HƯỚNG DẪN KIỂM TRA TÀI KHOẢN, ĐỔI KEY BẢO MẬT, CHUYỂN HẠ TẦNG SERVER THỰC TẾ & DEPLOY APP STORE / GOOGLE PLAY (AUSTEC IoT)

> **Mục tiêu tài liệu:** Lộ trình thực chiến đầy đủ 100% — đối chiếu trực tiếp với cấu hình & mã nguồn hiện tại của `austec-iot-platform` — gồm 7 phần theo đúng thứ tự thực hiện:
> 1. **Kiểm tra trước 13 tài khoản & gói dịch vụ đang chạy** (biết chính xác cần đăng nhập vào đâu để check hạn gói, số dư, trạng thái).
> 2. **Quy trình đổi (Rotate) từng loại Key bảo mật** theo đúng thứ tự không làm gián đoạn hệ thống.
> 3. **Đưa toàn bộ hạ tầng về Server thực tế** (Backend, Web, PostgreSQL, EMQX Private + Bridge thiết bị cũ, MediaMTX HTTPS, Caddy SSL, xử lý 5 lỗi config chặn deploy).
> 4. **Cắt chuyển dữ liệu không lỗi, vận hành Day-2 Ops, bảo mật VPS & kế hoạch Rollback**.
> 5. **Bảng đối chiếu cấu hình động & các lỗi/nút giả còn phải sửa trước Go-Live**.
> 6. **Các lỗi chắn duyệt bắt buộc sửa trước khi nộp Google Play & Apple App Store**.
> 7. **Quy trình ký số, Shorebird/Flutter build, test nội bộ & phát hành chính thức lên 2 kho ứng dụng**.

---

## PHẦN 0A: DANH SÁCH 13 TÀI KHOẢN & GÓI DỊCH VỤ CẦN ĐĂNG NHẬP KIỂM TRA TRƯỚC

**Hãy đăng nhập và rà soát hết danh sách dưới đây TRƯỚC khi bắt đầu đổi key hay cắt chuyển server**, để chắc chắn mọi tài khoản/gói trả phí đều còn hoạt động, đúng quyền sở hữu và không có dịch vụ nào sắp hết hạn hay hết tiền nạp.

### Nhóm 1 — Hạ tầng đang chạy thực tế hiện tại (Ưu tiên kiểm tra đầu tiên)

| # | Dịch vụ & Link đăng nhập | Thông tin đang gắn trong dự án | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 1 | **Cloudflare**<br>https://dash.cloudflare.com | R2 Storage bucket `austec-media` (`pub-fd6df13a6cc4417c8cf0051aebc9758d.r2.dev`) | • Kiểm tra bucket `austec-media` còn hoạt động & thẻ thanh toán hợp lệ (R2 Free 10GB/tháng, Zero Egress).<br>• Kiểm tra danh sách **R2 API Tokens** để chuẩn bị thu hồi cặp key cũ và tạo cặp key mới (xem Phần 0B).<br>• Kiểm tra mục **Websites / DNS** để gắn Custom Domain `cdn.<domain>` và khai báo **CORS Policy** cho `https://<domain>` & `https://admin.<domain>`.<br>• **Lưu ý:** Chưa tắt URL công khai `.r2.dev` cho tới khi đã chạy SQL đổi link ảnh cũ trong DB sang `cdn.<domain>` (xem Mục 1.5). |
| 2 | **Supabase**<br>https://supabase.com/dashboard | Project PostgreSQL `nugqxcbxhxxfinmptwvi` (EU Central 1, pooler `:6543`) | • Kiểm tra trạng thái project đang **Active** (lưu ý: gói Free tự **Pause** sau 7 ngày không có traffic!).<br>• Kiểm tra dung lượng DB hiện tại (gói Free tối đa 500MB).<br>• Vào *Project Settings → Database* kiểm tra lại mật khẩu & lấy sẵn chuỗi **Direct Connection (`:5432`)** để xuất `pg_dump` khi chuyển sang VPS. |
| 3 | **Render**<br>https://dashboard.render.com | Backend `austec-backend.onrender.com` | • Kiểm tra gói đang dùng (**Free** bị ngủ đông sau 15 phút hay **Starter** trả phí) và trạng thái thẻ thanh toán.<br>• Mở mục **Environment** xem đủ các biến đang chạy live (`JWT_SECRET`, `STEPUP_JWT_SECRET`, `R2_*`, `MEDIAMTX_HOST`, `ZALO_*`, `SMTP_*`...) — vì khi đổi key trước lúc tắt Render, bạn phải cập nhật đồng bộ tại đây! |
| 4 | **Vercel**<br>https://vercel.com/dashboard | Frontend `web-admin` (gồm cả Admin Web `/admin` và Customer Web `/`) | • Kiểm tra gói (Hobby/Pro), trạng thái deploy mới nhất, custom domain (nếu có).<br>• Mở *Settings → Environment Variables* kiểm tra 3 biến `NEXT_PUBLIC_API_URL`, `NEXT_PUBLIC_WS_URL`, `NEXT_PUBLIC_GOOGLE_CLIENT_ID`. |
| 5 | **VPS MediaMTX cũ (CloudFly)**<br>Portal nhà cung cấp VPS `103.82.135.110` | Đang chạy MediaMTX (`MEDIAMTX_HOST=103.82.135.110`) | • Kiểm tra ngày hết hạn gói thuê, còn SSH được không, dịch vụ MediaMTX đang chạy ổn không.<br>• **Lưu ý:** Giữ VPS cũ chạy song song 7–14 ngày sau khi dựng server mới để chuyển dần các camera đang lắp ở nhà khách trước khi hủy gói cũ. |

### Nhóm 2 — Dịch vụ Đăng nhập Google & Gửi mã OTP (Gmail / Zalo ZNS)

| # | Dịch vụ & Link đăng nhập | Thông tin đang gắn trong dự án | Cần kiểm tra gì ngay khi đăng nhập? |
| :-: | :--- | :--- | :--- |
| 6 | **Google Cloud Console**<br>https://console.cloud.google.com | OAuth 2.0 cho cả 3 nền tảng (`GOOGLE_WEB_CLIENT_ID`, `GOOGLE_ANDROID_CLIENT_ID`, `GOOGLE_IOS_CLIENT_ID`) | • Vào *APIs & Services → OAuth consent screen*: kiểm tra **Publishing status** đã là **In production** chưa (nếu vẫn là **Testing** thì bị giới hạn 100 email test và khách hàng thật KHÔNG đăng nhập Google được!).<br>• Vào *Credentials → Web Client*: kiểm tra danh sách **Authorized JavaScript origins** & **Authorized redirect URIs** để chuẩn bị thêm `https://<domain>` và `https://admin.<domain>`.<br>• Kiểm tra **Android Client** (để sau này dán thêm SHA-1 Release từ Google Play Console) và **iOS Client** (để cấu hình `Info.plist`). |
| 7 | **Tài khoản Gmail SMTP**<br>https://myaccount.google.com<br>*(và tùy chọn **Resend**: https://resend.com)* | `EMAIL_PROVIDER=smtp`<br>`SMTP_USER=austecgreentechnology@gmail.com` (`smtp.gmail.com:465`) | • Kiểm tra tài khoản Gmail còn hoạt động, đã bật **Xác minh 2 bước (2-Step Verification)** và **App Password** còn hiệu lực.<br>• **Lưu ý Production:** Gmail thường giới hạn ~500 thư/ngày và dễ bị đánh dấu spam. Khi lên tên miền chính thức, khuyên đăng ký **Resend** (`https://resend.com`, miễn phí 3.000 thư/tháng), xác thực DNS SPF/DKIM cho tên miền công ty, gửi từ `no-reply@<domain>` và đổi `EMAIL_PROVIDER=resend` + `RESEND_API_KEY`. |
| 8 | **Hệ sinh thái Zalo (3 trang bắt buộc kiểm tra đủ!)**<br>1) https://developers.zalo.me<br>2) https://oa.zalo.me<br>3) https://account.zalo.cloud | `ZALO_OTP_ENABLED=true`<br>`ZALO_ZNS_MODE=production`<br>Template OTP: `674276` | • **Zalo Developers (`developers.zalo.me`):** Kiểm tra App `ZALO_APP_ID` ở trạng thái hoạt động, đã liên kết đúng với OA `ZALO_OA_ID`.<br>• **Zalo OA Manager (`oa.zalo.me`):** Kiểm tra OA đã có **tích vàng (xác thực doanh nghiệp)** và **gói dịch vụ OA còn hạn** (hết hạn gói OA sẽ khóa quyền gửi ZNS!).<br>• **Zalo Cloud Account (`account.zalo.cloud`):**<br>  1. **Kiểm tra số dư tiền nạp ZCA** — hết tiền là gửi OTP Zalo báo lỗi ngay! Nên bật thông báo cạn số dư.<br>  2. Kiểm tra Template OTP **`674276`** đang ở trạng thái **`ENABLE`**.<br>  3. **CỰC KỲ LƯU Ý:** **Refresh Token OA** trong bảng DB `zalo_oa_tokens` là loại **dùng 1 lần (single-use rotation)** và hết hạn sau 3 tháng nếu không dùng. **Tuyệt đối không** để Render (Supabase) và Server mới (Postgres nội bộ) cùng gửi OTP Zalo song song lúc chuyển đổi — sẽ làm cháy Refresh Token ngay lập tức! |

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
| **Server mới: file `.env` ở thư mục gốc repo** | Biến cho `docker-compose.yml`: `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `JWT_SECRET`, `STEPUP_JWT_SECRET`, `GF_SECURITY_ADMIN_PASSWORD`, `PUBLIC_API_URL`, `PUBLIC_WS_URL` | `chmod 600 .env`, tuyệt đối không commit lên Git. *(Lưu ý: cần map thêm `STEPUP_JWT_SECRET` vào `iot-backend.environment` trong `docker-compose.yml` hoặc khai báo trùng trong `backend/.env`.)* |
| **Server mới: file `backend/.env`** | Toàn bộ biến runtime của Backend (`JWT_SECRET`, `STEPUP_JWT_SECRET`, `STRICT_HEALTH_CHECK=true`, R2, Google OAuth, SMTP/Resend, Zalo, MQTT, MediaMTX, `CORS_ORIGIN`, `PLAY_STORE_URL`, `APP_STORE_URL`...) | `chmod 600 backend/.env`, tuyệt đối không commit lên Git. *(Chỉ đặt `SEED_ADMIN_EMAIL`/`SEED_ADMIN_PASSWORD` nếu khởi tạo DB trắng; nếu restore từ Supabase thì không cần.)* |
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
  - **Giới hạn độ dài tên miền MQTT:** `mqtt.<domain>` **BẮT BUỘC ≤ 32 ký tự** (do giới hạn bộ nhớ EEPROM 32 byte của firmware Cửa cuốn / Ổ cắm — dài hơn sẽ tràn sang ô PORT!).
  - **Chuẩn bị cắt chuyển nhanh (Rollback):** Trước giờ chuyển server 24–48 giờ, hạ **TTL** các bản ghi DNS xuống **60–300 giây** để nếu cần quay ngược về Render/VPS cũ chỉ mất 1–5 phút.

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
  - **⚠️ CẢNH BÁO QUAN TRỌNG VỀ DOCKER & UFW:** Docker tự ghi rule `iptables` **vượt qua UFW**! Bất kỳ cổng nào khai báo dạng `"8889:8889"` trong `docker-compose.yml` đều sẽ bị lộ thẳng ra Internet dù UFW đã chặn. **Mọi cổng nội bộ (`5432`, `6379`, `4000`, `3005`, `18083`, `9090`, `3001`, và MediaMTX `8888`, `8889` khi chạy sau Caddy) BẮT BUỘC phải bind rõ `127.0.0.1:<port>:<port>`!**

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp        # SSH (khuyến nghị dùng SSH Key, tắt password login)
sudo ufw allow 80/tcp        # HTTP (Caddy/Nginx tự redirect sang HTTPS 443)
sudo ufw allow 443/tcp       # HTTPS/WSS (Web Admin, API, WebSocket, MediaMTX WebRTC/HLS)
sudo ufw allow 1883/tcp      # MQTT TCP (cho ESP32 hiện tại)
sudo ufw allow 8883/tcp      # MQTTS TLS (cho Firmware nâng cấp bảo mật — chỉ mở sau khi gắn SSL cert thật)
sudo ufw allow 8554/tcp      # RTSP PUSH từ ESP32-CAM lên MediaMTX
sudo ufw allow 8189/tcp      # WebRTC ICE TCP
sudo ufw allow 8189/udp      # WebRTC ICE UDP (BẮT BUỘC cho mạng 4G/5G!)
sudo ufw enable

# TUYỆT ĐỐI KHÔNG MỞ RA INTERNET (và bắt buộc bind 127.0.0.1 trong docker-compose.yml):
# 5432 (PostgreSQL), 6379 (Redis), 4000 (Backend), 3005 (Web Admin), 8888/8889 (MediaMTX HTTP),
# 18083 (EMQX Dashboard — chỉ mở qua SSH tunnel!), 9090 (Prometheus), 3001 (Grafana)
```

---

### 1.3. Chiến lược Chuyển Đổi MQTT về Server Nội Bộ (2 Giai đoạn — Không làm gãy Firmware đã chốt)

> **⚠️ Phát hiện quan trọng từ kiểm toán Firmware:**
> - **Cửa cuốn (`CuaCuon`), Ổ cắm (`OCAM`), Công tơ (`SmartMetter`), Camera (`CodeCamera`)**: đã nhận động `brokerIp` & `brokerPort` qua BLE/SoftAP, nhưng hiện gọi `mqttClient.connect(device_id)` **chưa truyền `username`/`password`** (mặc dù `save.h` đã chừa slot EEPROM cho `user_mqtt`/`pass_mqtt`).
> - **Pin lưu trữ (`BMSV01.ino:41-42`)**: đang **fix cứng** `MQTT_SERVER = "broker.emqx.io"` trong code mạch — chỉ cần xử lý khi sau này chính thức chốt & nạp firmware BMS.

Vì bạn **chốt không sửa firmware hiện tại**, hãy chạy theo **2 Giai đoạn an toàn**:

- **Giai đoạn 1 (Chuyển ngay về EMQX nội bộ — Tương thích 100% firmware đã chốt & KHÔNG làm rớt thiết bị đã lắp):**
  1. Dựng EMQX 5.x trên server riêng (`mqtt.<domain>:1883`), tắt truy cập `18083` từ Internet (`127.0.0.1:18083:18083`, truy cập qua `ssh -L 18083:127.0.0.1:18083 root@<SERVER_IP>`). **Đổi ngay mật khẩu mặc định `admin/public` của EMQX Dashboard** ngay lần đăng nhập đầu tiên!
  2. Trên EMQX cấu hình **Backend** đăng nhập bằng `MQTT_USERNAME` / `MQTT_PASSWORD` (`is_superuser = true`).
  3. **Khóa chặt thiết bị ẩn danh trên cổng `1883` TRƯỚC khi mở tường lửa:** dùng **EMQX ClientID Prefix ACL / Allowlist** — chỉ cho phép kết nối khi `clientid` khớp quy tắc đặt tên mạch Austec (`amtuong*`, `cuacuon*`, `WIFIRF*`, `ocam*`, `SmartMetter*`, `smartmetter*`, `BMS*`, `WIFICAM*`, `CAM*`...) **VÀ** giới hạn mỗi thiết bị chỉ được `PUB/SUB` đúng topic chứa `${clientid}` của chính nó (`+/${clientid}/#`, `austec/${clientid}/#`, `devices/${clientid}/#`), **CẤM tuyệt đối** client thường subscribe `#`, `+/+/sub/#`, hay `austec/#`!
  4. **BẮT BUỘC DỰNG EMQX BRIDGE CHO THIẾT BỊ ĐÃ LẮP NGOÀI NHÀ KHÁCH:**
     - Toàn bộ thiết bị đã lắp trước đây đang lưu `broker.emqx.io` trong EEPROM/NVS (và **BMS** fix cứng `broker.emqx.io`). Nếu chỉ đổi Backend sang EMQX riêng mà không dựng Bridge, **toàn bộ thiết bị đã lắp sẽ mất kết nối ngay lập tức!**
     - Cấu hình **EMQX MQTT Bridge (Data Integration → MQTT Broker)** trên EMQX riêng kết nối 2 chiều với `broker.emqx.io:1883` cho các topic thiết bị cũ (`+/+/pub/#`, `+/+/sub/#`, `devices/+/camera/#`, `austec/#`...) trong giai đoạn chuyển tiếp.
     - Giữ Bridge chạy cho tới khi ghép lại hết Cửa cuốn / Ổ cắm / Công tơ / Camera sang `mqtt.<domain>` (và nạp lại firmware mới cho BMS) rồi mới tắt Bridge. *(Lưu ý: thiết bị nào chưa rời `broker.emqx.io` vẫn còn rủi ro bảo mật của broker công cộng.)*
  5. **Kiểm tra ghép lại BLE trên mạch thật (Lưu ý M5):** Trước khi hướng dẫn khách hàng ghép lại thiết bị sang `mqtt.<domain>`, bắt buộc test lại thực tế quy trình BLE trên mạch **Công tơ, BMS, Camera** vì `mobile-app/lib/core/constants/device_provisioning_catalog.dart` hiện đang gửi chuỗi `onboard/...` (có thể lệch định dạng payload BLE của một số firmware gốc; SoftAP vẫn khớp).
  6. Cấu hình trên Backend:
     ```env
     MQTT_BROKER_URL=mqtt://emqx-broker:1883
     MQTT_PUBLIC_HOST=mqtt.<domain>
     MQTT_PUBLIC_PORT=1883
     MQTT_USERNAME=austec_backend
     MQTT_PASSWORD=<mat-khau-manh>
     MQTT_USE_EMQX_SYS=true
     ```
     → Các thiết bị mới (hoặc ghép lại) sẽ tự đọc `GET /api/config/runtime` nhận `mqtt.<domain>:1883` và kích hoạt `$SYS` Online/Offline tức thì!
  7. **Chuyển Camera cũ khỏi VPS CloudFly (`103.82.135.110`) không cần nạp lại firmware:**
     - Gọi API Admin đã có sẵn trong Backend: `POST /api/devices/:hardwareId/camera/sync-rtsp` (body `{"host": "media.<domain>", "port": 8554}`) để bắn lệnh MQTT `rtsp:media.<domain>:8554` xuống từng camera cũ đang online.
     - Giữ VPS cũ `103.82.135.110` chạy song song **7–14 ngày** cho tới khi xác nhận toàn bộ camera đã chuyển luồng RTSP sang `media.<domain>` rồi mới hủy VPS cũ.
- **Giai đoạn 2 (Khóa bảo mật chuẩn công nghiệp khi ra lô Firmware mới / OTA):**
  - Mount chứng chỉ SSL thật (Let's Encrypt) cho listener `8883` của EMQX (không dùng cert self-signed mặc định của container EMQX).
  - Bật `username`/`password` theo thiết bị + bật **MQTTS Port `8883` (TLS)** trên tất cả firmware, rồi tắt cổng plaintext `1883` và tắt Bridge tới `broker.emqx.io`.

---

### 1.4. Mẫu `Caddyfile` (Reverse Proxy HTTPS tự động 100%) & Biến môi trường Production mẫu

#### A. `Caddyfile` (tự động cấp & gia hạn SSL Let's Encrypt)
```caddyfile
# 1. Trang chủ Customer Web & các trang pháp lý bắt buộc cho Store (/privacy, /delete-account)
austec.vn, www.austec.vn {
    reverse_proxy 127.0.0.1:3005
}

# 2. Web Admin (tự chuyển hướng / -> /admin để không hiện trang khách hàng khi gõ admin.austec.vn)
admin.austec.vn {
    @root path /
    redir @root /admin 302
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

> **⚠️ 5 LỖI CẤU HÌNH HIỆN CÓ TRONG CODE/DOCKER PHẢI SỬA TRƯỚC KHI CHẠY `docker compose up`:**
> 1. **Lỗ hổng bypass xác thực Camera sau Caddy (RẤT NGHIÊM TRỌNG):** Trong `device-operations.controller.ts` & `app.ts`, hàm `/media/auth` đang cho phép mọi request có `ip === 127.0.0.1` đi qua không cần token (mục đích cho FFmpeg nội bộ). Khi MediaMTX chạy sau Caddy mà `backend/mediamtx/mediamtx.yml` **chưa khai báo `webrtcTrustedProxies: ['127.0.0.1']` & `hlsTrustedProxies: ['127.0.0.1']`**, mọi người dùng từ Internet đều có `ip = 127.0.0.1` → **`MEDIAMTX_AUTH_REQUIRED=true` bị vô hiệu hóa hoàn toàn!** *Cách sửa bắt buộc:* chỉ miễn auth loopback khi `protocol === 'rtsp'` VÀ thêm `webrtcTrustedProxies` / `hlsTrustedProxies` vào `mediamtx.yml`.
> 2. **MediaMTX Hook lỗi 401 khi bật `MEDIAMTX_HOOK_SECRET`:** Các lệnh `runOnOnline` / `runOnOffline` trong `backend/mediamtx/mediamtx.yml` hiện gọi `wget` **không gửi `x-mediamtx-secret` hay `?secret=`**. Bắt buộc sửa `mediamtx.yml` truyền thêm `--header="x-mediamtx-secret: ${MEDIAMTX_HOOK_SECRET}"` (hoặc `?path=${MTX_PATH}&secret=${MEDIAMTX_HOOK_SECRET}`) và truyền biến `MEDIAMTX_HOOK_SECRET` vào container MediaMTX!
> 3. **Hợp nhất `mediamtx` & `caddy` vào hạ tầng Docker + đúng địa chỉ mạng nội bộ:** File `docker-compose.yml` ở gốc repo hiện **chưa có service `mediamtx` và `caddy`**. Lưu ý:
>    - Nếu `mediamtx` chạy bằng `network_mode: host` trên VPS Linux (khuyến nghị để WebRTC UDP đạt hiệu năng cao nhất): bind `MTX_WEBRTCADDRESS=127.0.0.1:8889`, `MTX_HLSADDRESS=127.0.0.1:8888`, dùng `MTX_AUTHHTTPADDRESS=http://127.0.0.1:4000/api/devices/camera/media/auth` và `MEDIAMTX_HOOK_BASE_URL=http://127.0.0.1:4000/api/devices/camera/media/hook`.
>    - Nếu `mediamtx` chạy trên bridge network `austec-mesh` cùng `docker-compose.yml`: **KHÔNG dùng `127.0.0.1:4000`** (vì sẽ gọi nhầm vào chính container MediaMTX!) mà phải đổi thành `http://iot-backend:4000/...`, đồng thời publish cổng HTTP chỉ trên localhost (`127.0.0.1:8888:8888`, `127.0.0.1:8889:8889`).
> 4. **Healthcheck PostgreSQL & biến `STEPUP_JWT_SECRET` trong `docker-compose.yml`:** Hiện `postgres-db` chưa có `healthcheck` (`pg_isready`) + `depends_on: condition: service_healthy`, còn `postgres.client.ts` chỉ `connect()` 1 lần lúc boot (không tự retry) → dễ lỗi boot nếu `iot-backend` lên nhanh hơn DB 2–3 giây. Ngoài ra cần bổ sung `STEPUP_JWT_SECRET` vào `iot-backend.environment` (hoặc đảm bảo đã khai báo trong `backend/.env`).
> 5. **Prometheus scrape target đang báo DOWN:** `monitoring/prometheus.yml` đang cấu hình scrape `iot-backend:4000/metrics` (Backend chưa có endpoint `/metrics`) và `redis-hot-cache:6379` (Redis không nói HTTP Prometheus, cần `oliver006/redis_exporter`). Cần bổ sung endpoint/exporter tương ứng hoặc tạm bỏ 2 job đó khỏi `prometheus.yml` để Grafana không báo lỗi giả.

#### B. Checklist biến môi trường Production cho `backend/.env` (trên Server thực tế)
```env
NODE_ENV=production
PORT=4000
STRICT_HEALTH_CHECK=true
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
# LƯU Ý QUAN TRỌNG: Giữ STREAM_SERVER_PORT_WEBRTC=8889 và STREAM_SERVER_PORT_HLS=8888 (cổng nội bộ MediaMTX
# để tránh đụng cổng 443 của Caddy!); URL HTTPS công khai cổng 443 lấy từ 2 biến MEDIAMTX_PUBLIC_*_BASE_URL bên dưới!
MEDIAMTX_HOST=media.austec.vn
STREAM_SERVER_PORT_RTSP=8554
STREAM_SERVER_PORT_WEBRTC=8889
STREAM_SERVER_PORT_HLS=8888
STREAM_SERVER_PORT_ICE=8189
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

### 1.5. Chuyển dữ liệu từ Supabase sang PostgreSQL nội bộ, đồng bộ URL R2 & Backup tự động

> **⚠️ QUY TẮC VÀNG CHỐNG CHÁY ZALO OA TOKEN LÚC CUTOVER:**
> Do Refresh Token Zalo OA (`zalo_oa_tokens`) chỉ dùng được 1 lần, hãy thực hiện chuyển DB theo đúng cửa sổ bảo trì 15 phút (ví dụ 23:30–23:45):
> 1. **Tạm dừng / Suspend Render Backend** (đóng băng ghi dữ liệu & đảm bảo không bên nào xoay Zalo Token).
> 2. Chạy `pg_dump` từ Supabase → `pg_restore` vào PostgreSQL trên Server mới.
> 3. Bật Backend trên Server mới + trỏ DNS `api.<domain>` về Server mới (TTL đã hạ xuống 60–300s trước đó).
> 4. Test ngay 1 lượt gửi OTP Zalo & Email thật trên Server mới để xác nhận bảng `zalo_oa_tokens` xoay vòng mượt.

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

- **Đồng bộ URL ảnh cũ từ `.r2.dev` sang `https://cdn.<domain>` (TRƯỚC khi tắt public `.r2.dev`):**
  - Chạy SQL kiểm tra & `REPLACE(...)` domain cũ `https://pub-fd6df13a6cc4417c8cf0051aebc9758d.r2.dev` sang `https://cdn.<domain>` trên các cột lưu URL ảnh (`users.avatar_url`, `products.image_url`, `products.gallery_urls`, `chat_messages`, `installation_guides`, `device_groups`...) rồi mới tắt quyền public `.r2.dev` trên Cloudflare R2.
- **Cron Backup hằng ngày (03:00 sáng GMT+7) + Diễn tập Khôi phục (Restore Drill):**
  - `pg_dump | gzip` và đẩy tự động lên bucket R2 riêng (`austec-db-backups`) qua `rclone` / `aws s3 cp`, giữ lại 30 ngày gần nhất.
  - **Bắt buộc test `pg_restore` ít nhất 1 lần ngay sau khi cài cron** (và định kỳ mỗi tháng) vào 1 DB test — bản backup chưa từng restore thử coi như chưa có backup!
  - Thêm cron dọn / nén dữ liệu `blackbox_logs` quá hạn (tham chiếu `docs/BLACKBOX_DATA_RETENTION_AND_COLD_STORAGE.md`) để DB không phình vô hạn.

---

### 1.6. Bảo mật HĐH VPS, Vận hành Day-2 Ops & Kế hoạch Rollback

1. **Khóa bảo mật HĐH Ubuntu Server trước khi mở dịch vụ:**
   - Tắt đăng nhập SSH bằng mật khẩu (`PasswordAuthentication no`, chỉ dùng SSH Key), đổi hoặc giới hạn quyền `root`.
   - Cài **`fail2ban`** chống brute-force SSH và bật cập nhật vá lỗi bảo mật tự động (**`unattended-upgrades`**).
   - Kiểm tra đồng bộ giờ hệ thống (`timedatectl status`, NTP active) để JWT/OTP/Zalo token và lịch 23:59 chốt công tơ không bị lệch giờ.
2. **Bắt buộc bật Docker Log Rotation (tránh đầy 100% ổ cứng làm chết PostgreSQL):**
   - Tạo `/etc/docker/daemon.json` và chạy `sudo systemctl restart docker`:
     ```json
     {
       "log-driver": "json-file",
       "log-opts": {
         "max-size": "10m",
         "max-file": "3"
       }
     }
     ```
     *(Không có bước này, log FFmpeg + EMQX + Backend sẽ ngốn hết ổ NVMe chỉ sau vài tuần chạy thật!)*
3. **Giám sát & Cảnh báo chủ động (Alerting):**
   - Đặt `STRICT_HEALTH_CHECK=true` trên Backend (`GET /api/health` sẽ trả HTTP `503` ngay nếu mất kết nối DB).
   - Gắn dịch vụ giám sát bên ngoài miễn phí (**UptimeRobot** / **BetterStack**) ping `https://api.<domain>/api/health` và `https://<domain>` mỗi 1–5 phút, bắn cảnh báo qua Telegram/Email/Zalo khi sự cố.
   - Đặt lịch cảnh báo cho: dung lượng ổ đĩa > 80%, số dư ZCA Zalo thấp, ngày hết hạn tên miền / VPS / Apple Developer (\$99/năm).
4. **Kế hoạch Rollback (Quay ngược trong 5 phút nếu sự cố giờ G):**
   - Giữ nguyên **Render Backend**, **Supabase**, **Vercel** và **VPS CloudFly MediaMTX** ở trạng thái sẵn sàng trong **7–14 ngày đầu** sau khi chuyển server.
   - Do DNS TTL đã hạ xuống 60–300s, nếu server mới gặp sự cố nghiêm trọng: trỏ DNS `api` / `@` / `media` về lại hạ tầng cũ và bật lại Render. *(Nếu đã có giao dịch OTP Zalo mới trên server mới, cần copy lại dòng mới nhất của bảng `zalo_oa_tokens` về Supabase trước khi bật lại Render!)*
5. **Chốt các quyết định nghiệp vụ còn mở trước Go-Live** *(xem mục 7 trong `docs/SYSTEM_AUDIT_REPORT_2026-12.md`)*:
   - Khách hàng đăng ký mới có tự `APPROVED` ngay hay cần Admin duyệt qua hàng chờ?
   - Chế độ **OTA Firmware** trên Web Admin (`devices.repository.ts`) hiện chỉ ghi DB, chưa publish lệnh OTA thật xuống mạch → quyết định ẩn/gắn nhãn *"Sắp ra mắt"* hay hoàn thiện trước khi bàn giao vận hành.
   - Chốt phương án **Push Notification nền (FCM/APNs)** cho bản v1 (ẩn công tắc Push hay tích hợp Firebase trước khi nộp Store).

---

## PHẦN 2: KIỂM TOÁN CẤU HÌNH ĐỘNG (TRẠNG THÁI HIỆN TẠI TRONG MÃ NGUỒN)

### 2.1. Các hạng mục cấu hình động & bảo mật ĐÃ HOÀN TẤT trong code ✅

- ✅ **Endpoint trung tâm `GET /api/config/runtime`** (`backend/src/modules/settings/settings.controller.ts`): cấp động `mqtt`, `media` (HTTPS), `support`, `store` → Mobile App chỉ cần đóng gói duy nhất 1 biến `--dart-define=CLOUD_BACKEND_URL=https://api.<domain>`, sau này đổi VPS MQTT hay MediaMTX **không cần build lại App**!
- ✅ **Backend dynamic config**: Đã hỗ trợ `CORS_ORIGIN`, `DATABASE_SSL`, `MQTT_USERNAME`/`MQTT_PASSWORD`/`MQTT_PUBLIC_HOST`/`MQTT_PUBLIC_PORT`/`MQTT_USE_EMQX_SYS`, `MEDIAMTX_PUBLIC_WEBRTC_BASE_URL`/`MEDIAMTX_PUBLIC_HLS_BASE_URL`, `MEDIAMTX_AUTH_REQUIRED`, `MEDIAMTX_HOOK_SECRET`, `PLAY_STORE_URL`, `APP_STORE_URL`.
- ✅ **Web Admin & Customer Web**: Đã xóa toàn bộ mock data (`MOCK_PRODUCTS`, `MOCK_ORDERS`, `mockReviews`, fake live stats/chat), gỡ IP VPS chết `103.82.195.138`, đồng bộ `web-admin/Dockerfile` port `3005`, cập nhật `/pair` lấy broker động từ `/api/config/runtime`, giữ nguyên UI/tính năng thật.
- ✅ **Mobile App**: Đã xóa toàn bộ mock chat attachment (`attachment_sheet.dart`), chặn tải `.apk` trên iOS (`app_update_service.dart`), cập nhật `api_config.dart` và `ble_provisioning_service.dart` đọc cấu hình động từ `GET /api/config/runtime` & hỗ trợ HTTPS cho MediaMTX.
- ✅ **Firmware (`firmware/` & `firmware-original/`)**: **Giữ nguyên 100%, không chỉnh sửa**, tương thích hoàn toàn với Giai đoạn 1 EMQX Private.

### 2.2. Những điểm còn cần sửa / cấu hình trước khi lên Production & Store ⏳

| Thành phần | Vị trí | Thao tác bắt buộc trước khi Go-Live / Submit Store |
| :--- | :--- | :--- |
| **Backend & MediaMTX** | `device-operations.controller.ts`, `app.ts`, `backend/mediamtx/mediamtx.yml` | 1. Sửa lỗi bypass `isLoopback` khi chạy sau Caddy (chỉ miễn auth cho `protocol === 'rtsp'` + thêm `webrtcTrustedProxies`/`hlsTrustedProxies`).<br>2. Bổ sung header/query `MEDIAMTX_HOOK_SECRET` vào lệnh `wget` trong `mediamtx.yml`. |
| **Docker & Monitoring** | `docker-compose.yml`, `monitoring/prometheus.yml` | 1. Thêm `healthcheck` cho `postgres-db` + map `STEPUP_JWT_SECRET` vào `iot-backend` + bổ sung service `mediamtx`/`caddy`.<br>2. Bổ sung `/metrics` & `redis-exporter` hoặc tạm gỡ 2 target chưa chạy khỏi `prometheus.yml`. |
| **Web Admin / Customer** | `docker-compose.yml`, `web-admin/src/app/`, `DeviceGeoMap.tsx` | 1. Set `PUBLIC_API_URL=https://api.<domain>` & `PUBLIC_WS_URL=wss://api.<domain>/ws/chat` (hoặc `NEXT_PUBLIC_*` trên Vercel).<br>2. Dựng 2 trang pháp lý công khai **`/privacy`** và **`/delete-account`** (bắt buộc cho cả Google Play & App Store).<br>3. Đổi hướng `admin.<domain>/` → `/admin` (qua Caddy hoặc `middleware.ts`).<br>4. Đổi tile Google không chính thức (`mt{s}.google.com`) sang OpenStreetMap / Carto hoặc Mapbox / Google Maps API Key chính thức.<br>5. Ẩn hoặc hoàn thiện tính năng **OTA Firmware** (`devices.repository.ts` hiện chỉ ghi DB, chưa bắn lệnh OTA thật). |
| **Mobile App** | `app_settings_screen.dart`, `camera_webrtc_player.dart`, `device_provisioning_catalog.dart`, build command | 1. **Nút giả nguy hiểm:** Nút **"KHÓA KHẨN CẤP TOÀN BỘ CỬA"** (`app_settings_screen.dart:119-154`) hiện chỉ hiện SnackBar giả không gửi lệnh nào → **bắt buộc nối lệnh khóa thật hoặc ẩn đi** trước khi phát hành!<br>2. Thêm `WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true)` cho iOS WKWebView trong `camera_webrtc_player.dart` để không lỗi phát video trên iPhone.<br>3. Test thực tế BLE payload (M5) trên mạch Công tơ/BMS/Camera; bổ sung xử lý deep link `austec://pair` nếu dùng tem QR in từ Web Admin.<br>4. Build phát hành với `--dart-define=CLOUD_BACKEND_URL=https://api.<domain>` (dùng `shorebird release` nếu muốn vá lỗi Dart OTA sau này). |
| **Camera cũ** | Thiết bị ESP32-CAM đang chạy | Gọi `POST /api/devices/:hardwareId/camera/sync-rtsp` gửi lệnh MQTT `rtsp:media.<domain>:8554` trước khi tắt VPS CloudFly cũ. |

---

## PHẦN 3: KIỂM TOÁN ĐỘ SẴN SÀNG STORE — CÁC LỖI CHẮN DUYỆT PHẢI SỬA TRƯỚC KHI NỘP

Thông tin định danh App hiện tại đã chuẩn hóa tốt:
- **Android `applicationId`:** `vn.austec.smarthome.app` ✅
- **iOS `PRODUCT_BUNDLE_IDENTIFIER`:** `vn.austec.smarthome.app` ✅ (`Deployment Target 15.0`)
- **Xóa tài khoản trong App:** Đã có trong `user_profile_screen.dart` (`AuthService.deleteAccount`) ✅
- **Shorebird Code Push:** Đã có `shorebird.yaml` ✅ (hợp lệ cho vá lỗi Dart sau khi duyệt Store)
- **Chặn tải APK trên iOS & xóa link demo chat:** Đã xử lý trong code ✅

Các hạng mục native Android / iOS **còn phải hoàn tất trước khi bấm Submit Store**:

### 3.1. Google Play Store (Android) — 7 Điểm Bắt Buộc Xử Lý

| # | Mức độ | Phát hiện thực tế trong `mobile-app/android` & Web | Cách xử lý bắt buộc |
| :---: | :---: | :--- | :--- |
| 1 | ❌ **CHẮC CHẮN TỪ CHỐI** | `AndroidManifest.xml` khai báo `REQUEST_INSTALL_PACKAGES` + `OtaUpdateFileProvider` + package `ota_update` tải `.apk` trực tiếp | **Gỡ bỏ hoàn toàn `ota_update`, `REQUEST_INSTALL_PACKAGES`, `OtaUpdateFileProvider`** khỏi bản nộp Google Play (hoặc tách build flavor `play` vs `sideload`). Cập nhật App trên Play dùng Play Store / `in_app_update` / Shorebird. |
| 2 | ❌ **CHẮC CHẮN TỪ CHỐI** | `android/app/build.gradle.kts` đang ký bản `release` bằng `debug`; chưa có `android/key.properties` | Tạo `austec-upload.jks` bằng `keytool`, cấu hình `signingConfigs.create("release")` đọc `key.properties` (gitignore + backup khóa ở ≥ 2 nơi!), build file **`.aab`**. |
| 3 | ❌ **CHẮC CHẮN TỪ CHỐI** | Chưa có 2 trang web công khai **`/privacy`** và **`/delete-account`** | Dựng trang `/privacy` và `/delete-account` live trên `https://<domain>` **trước khi submit**. Lưu ý quy định Google Play: trang `/delete-account` phải cho phép khách gửi yêu cầu xóa tài khoản/dữ liệu ngay trên web **mà không cần cài lại app**. |
| 4 | ❌ **RỦI RO CAO** | `AndroidManifest.xml` khai báo rộng `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO` | Dùng Android Photo Picker mặc định của `image_picker` và **xóa `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`** khỏi Manifest. |
| 5 | ⚠️ **RỦI RO CAO** | `AndroidManifest.xml` bật `android:usesCleartextTraffic="true"` toàn cục + chưa thêm Play App Signing SHA-1 vào Google Cloud Console | Chuyển MediaMTX sang **HTTPS**, tắt `usesCleartextTraffic` toàn cục và thay bằng `res/xml/network_security_config.xml` chỉ cho phép cleartext với `192.168.4.1` (ESP32 SoftAP). Khi bật Play App Signing, **bắt buộc copy SHA-1 Release từ Play Console dán vào Google Cloud Console OAuth Android Client**, nếu không Đăng nhập Google sẽ lỗi khi tải từ CH Play! |
| 6 | ⚠️ **LỖI CHỨC NĂNG & SDK** | `<queries>` trong `AndroidManifest.xml` chỉ khai báo `PROCESS_TEXT` (thiếu `https`, `tel`, `mailto`); cần kiểm tra `targetSdk` & **16 KB page size** | Thêm `<queries>` cho `https`, `tel`, `mailto` để `canLaunchUrl` hoạt động trên Android 11+. Xác nhận `targetSdk` đạt mức bắt buộc hiện hành của Google Play (API 35+) và kiểm tra tương thích **16 KB memory page size** cho các thư viện native (`.so` của `mobile_scanner`/MLKit/WebView). |
| 7 | 🟡 **TRẢI NGHIỆM & UX** | `android:label="Austec Green Technology"` (23 ký tự, bị cắt thành `"Austec Green..."` trên màn hình chính); chưa có `<intent-filter>` cho QR `austec://pair` | Rút gọn tên hiển thị App (ví dụ `Austec Smart` / `Austec IoT`); thêm deep link `austec://pair` nếu triển khai quét tem QR bằng camera hệ thống. |

### 3.2. Apple App Store (iOS) — 10 Điểm Bắt Buộc Xử Lý

| # | Mức độ | Phát hiện thực tế trong `mobile-app/ios` & Dart | Cách xử lý bắt buộc |
| :---: | :---: | :--- | :--- |
| 1 | ❌ **CRASH NGAY LẬP TỨC** | `ios/Runner/Info.plist` **THIẾU `GIDClientID` và `CFBundleURLTypes`** (`com.googleusercontent.apps.<IOS_CLIENT_ID>`); `auth_service.dart` chưa truyền `clientId` cho iOS | Thêm `GIDClientID` & `CFBundleURLTypes` từ `GOOGLE_IOS_CLIENT_ID` vào `Info.plist` và truyền `clientId` khi `Platform.isIOS` (nếu không bấm nút Google trên iPhone là văng app ngay!). |
| 2 | ❌ **CHẮC CHẮN TỪ CHỐI (4.8)** | Có **Google Sign-In** nhưng **chưa có Sign in with Apple** | Tích hợp `sign_in_with_apple` + bật capability *Sign in with Apple* + endpoint xác thực Apple Token (và revoke token khi xóa tài khoản) trên Backend — bắt buộc theo App Store Guideline 4.8. |
| 3 | ❌ **CHẮC CHẮN TỪ CHỐI** | Chưa có **`ios/Runner/PrivacyInfo.xcprivacy`** (Apple bắt buộc từ 05/2024 cho `NSUserDefaults` / `shared_preferences`, File Timestamp, Disk Space) | Tạo file `PrivacyInfo.xcprivacy` khai báo đúng Required Reason APIs và gán vào target `Runner` trong Xcode. |
| 4 | ❌ **KHÔNG BUILD ĐƯỢC** | `project.pbxproj` để `CODE_SIGN_IDENTITY = "iPhone Developer"` cho cả Release, thiếu `DEVELOPMENT_TEAM` và thiếu **`Runner.entitlements`** | Gắn Apple Team ID thật + tạo `Runner.entitlements` (bật `com.apple.developer.applesignin`, `com.apple.developer.networking.wifi-info` cho `network_info_plus`, và `aps-environment` nếu bật Push). |
| 5 | ❌ **RẤT DỄ TỪ CHỐI (iPad)** | `project.pbxproj` đang đặt `TARGETED_DEVICE_FAMILY = "1,2"` (bật cả iPhone lẫn iPad) | Nếu chưa tối ưu UI & chụp screenshot riêng cho iPad, **đổi `TARGETED_DEVICE_FAMILY` về `"1"` (chỉ iPhone)** và gỡ `UISupportedInterfaceOrientations~ipad` trong `Info.plist` để tránh bị Apple review & reject vì lỗi layout trên iPad. |
| 6 | ❌ **LỖI CAMERA TRÊN IPHONE** | `camera_webrtc_player.dart` khởi tạo `WebViewController()` mặc định, **chưa bật `allowsInlineMediaPlayback: true`** cho iOS WKWebView | Khi `Platform.isIOS`, khởi tạo qua `WebKitWebViewControllerCreationParams(allowsInlineMediaPlayback: true, mediaTypesRequiringUserAction: {})` để video WebRTC tự phát mượt trong khung nhỏ mà không bị bung fullscreen native. |
| 7 | ⚠️ **LỖI CHỨC NĂNG & ATS** | `Info.plist` mở `NSAllowsArbitraryLoads = true` toàn cục; khai báo thừa `NSLocationAlwaysAndWhenInUseUsageDescription`; thiếu **`NSPhotoLibraryAddUsageDescription`**; **`AppDelegate.swift` chưa có MethodChannel `'vn.austec.smarthome/gallery'`** | Bỏ `NSAllowsArbitraryLoads` (chỉ giữ `NSAllowsLocalNetworking = true` cho `192.168.4.1`), xóa `NSLocationAlwaysAndWhenInUseUsageDescription`, thêm `NSPhotoLibraryAddUsageDescription`, cài `PHPhotoLibrary` trong `AppDelegate.swift`. |
| 8 | ⚠️ **TỪ CHỐI (Guideline 2.1)** | Trong `app_settings_screen.dart`: nút **"KHÓA KHẨN CẤP TOÀN BỘ CỬA"** hiện chỉ bật SnackBar giả không gửi lệnh; các nút "Hướng dẫn sử dụng", "Tổng đài", công tắc Push chưa nối thật | **Nối lệnh khóa thật hoặc gỡ nút Khóa khẩn cấp giả**; nối nút Tổng đài sang `tel:...`, Hướng dẫn sang trang web thật, và **ẩn công tắc Push Notification** (nếu v1 chưa cài Firebase). |
| 9 | ⚠️ **THÔNG BÁO ĐẨY (FCM/APNs)** | Dự án hiện **chưa cài `firebase_core` / `firebase_messaging`** (chỉ nhận thông báo khi đang mở app qua polling + WS) | Quyết định trước khi nộp: (A) Ra mắt v1 không có Push nền (ẩn công tắc Push để không bị Apple bắt lỗi nút chết), hoặc (B) Cài Firebase FCM + APNs Key + bảng `device_push_tokens` trên Backend để báo động Công tơ / Camera ngay cả khi tắt màn hình. |
| 10 | 🟡 **KẸT TESTFLIGHT & LINK** | `Info.plist` thiếu `ITSAppUsesNonExemptEncryption = false`, thiếu `LSApplicationQueriesSchemes` (`tel`, `mailto`, `https`); `CFBundleDisplayName` dài 23 ký tự | Thêm `ITSAppUsesNonExemptEncryption = <false/>` (khỏi bị hỏi Export Compliance mỗi lần đẩy TestFlight), thêm `LSApplicationQueriesSchemes`, rút gọn `CFBundleDisplayName` (ví dụ `Austec Smart`), và kiểm tra build bằng phiên bản Xcode/iOS SDK tối thiểu Apple đang yêu cầu. |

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
   # Nếu dự định dùng Shorebird OTA vá lỗi Dart sau khi lên Store (BẮT BUỘC dùng lệnh này!):
   shorebird release android -- --dart-define=CLOUD_BACKEND_URL=https://api.<domain>

   # Hoặc nếu KHÔNG dùng Shorebird:
   flutter build appbundle --release \
     --dart-define=CLOUD_BACKEND_URL=https://api.<domain>
   ```
   *(Lưu ý: bản build bằng `flutter build` thường sẽ **KHÔNG thể** đẩy patch Shorebird về sau!)*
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
   # Nếu dự định dùng Shorebird OTA vá lỗi Dart sau khi lên Store (BẮT BUỘC dùng lệnh này!):
   shorebird release ios -- --dart-define=CLOUD_BACKEND_URL=https://api.<domain>

   # Hoặc nếu KHÔNG dùng Shorebird:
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

## PHẦN 5: LỘ TRÌNH THỰC HIỆN THEO THỨ TỰ CHUẨN (6 GIAI ĐOẠN)

| Giai đoạn | Trạng thái | Hạng mục cụ thể | Điều kiện hoàn thành (Done) |
| :---: | :---: | :--- | :--- |
| **GĐ 0: Check tài khoản & Đổi Key** | ⏳ **Làm ngay** | 1. Đăng nhập kiểm tra đủ **13 tài khoản/gói dịch vụ** ở Phần 0A (số dư ZCA Zalo, hạn gói OA, Google OAuth Consent = Production, R2 CORS, trạng thái Supabase/Render/Cloudflare/VPS).<br>2. Xoay (Rotate) **Cloudflare R2**, **`JWT_SECRET`**, **`STEPUP_JWT_SECRET`**, mật khẩu Admin & `DEV_PROTOCOL_PIN` (và 4 key phụ nếu repo từng public).<br>3. Chốt các quyết định nghiệp vụ còn mở (duyệt khách hàng mới, OTA Admin UI, Push FCM/APNs v1). | Toàn bộ tài khoản sống khỏe, không còn key lộ, test đăng nhập + OTP Email/Zalo + upload R2 hoạt động 100%. |
| **GĐ 1A: Khóa bảo mật lõi & Cấu hình động** | ✅ **Đã xong** | Xóa script lộ key & `austec_database.json`, bỏ secret fallback, đồng bộ auth (chỉ 2FA ở Admin Web, User Web & Mobile đăng nhập không cần 2FA), thêm `GET /api/config/runtime`, hỗ trợ MQTT auth + MediaMTX HTTPS/auth, bỏ mock data chính, sửa Dockerfiles & `docker-compose.yml` cơ bản. | Backend build + 62 test bảo mật pass 100%, Web Admin build sạch, Flutter analyze 0 lỗi. |
| **GĐ 1B: Sửa 5 lỗi chặn deploy & trang pháp lý** | ⏳ **Làm trước khi dựng VPS** | 1. Sửa bypass `isLoopback` MediaMTX (`device-operations.controller.ts` & `app.ts`) + thêm `webrtcTrustedProxies`/`hlsTrustedProxies` và `MEDIAMTX_HOOK_SECRET` vào `backend/mediamtx/mediamtx.yml`.<br>2. Hoàn thiện `docker-compose.yml` (thêm `postgres-db` healthcheck, map `STEPUP_JWT_SECRET`, bổ sung `mediamtx`/`caddy`, sửa `prometheus.yml`).<br>3. Dựng trang `/privacy` & `/delete-account`, đổi hướng `admin.<domain>/` → `/admin`, ẩn/sửa nút OTA giả & thay tile bản đồ Google không chính thức. | Test nội bộ chứng minh: camera không có token bị chặn `401` qua Caddy, hook publish/unpublish trả `200`, `docker compose up` lên sạch không lỗi DB race. |
| **GĐ 2: Dựng Server thực tế, Cutover & Day-2 Ops** | ⏳ **Tiếp theo** | 1. Hạ DNS TTL (60–300s), trỏ 5 subdomain (`@`, `admin`, `api`, `mqtt` ≤ 32 ký tự, `media`) + `cdn` R2.<br>2. Khóa OS (SSH Key, `fail2ban`, `unattended-upgrades`, **Docker log rotation**), mở đúng 8 port UFW + Cloud Firewall (bind `127.0.0.1` mọi port nội bộ).<br>3. Dựng EMQX (đổi mật khẩu `admin/public`, ACL theo `clientId`, **EMQX Bridge** giữ thiết bị cũ online), bắn `sync-rtsp` chuyển camera cũ sang `media.<domain>`.<br>4. Bảo trì 15 phút: tắt Render → `pg_dump`/`pg_restore` Supabase → migrate URL `.r2.dev` sang `cdn.<domain>` → bật server mới → test OTP Zalo/Email.<br>5. Bật `STRICT_HEALTH_CHECK=true`, UptimeRobot, cron backup R2 + **chạy thử Restore Drill** + retention `blackbox_logs`. | Web, API, WSS `/ws/chat`, MQTT Private + Bridge & Camera WebRTC HTTPS chạy 100%; thiết bị cũ vẫn online; đã có phương án Rollback 5 phút. |
| **GĐ 3: Dọn các lỗi chắn Store trên Mobile App** | ⏳ **Trước nộp Store** | 1. Android: tạo Keystore + `key.properties`, bỏ `ota_update`/`REQUEST_INSTALL_PACKAGES`/`READ_MEDIA_*`, dùng `network_security_config.xml`, thêm `<queries>` (`https`/`tel`/`mailto`), kiểm tra `targetSdk` (API 35+) & **16 KB page size**.<br>2. iOS: thêm `GIDClientID`/`CFBundleURLTypes`, tích hợp `sign_in_with_apple`, tạo `PrivacyInfo.xcprivacy` + `Runner.entitlements`, viết `AppDelegate.swift` gallery channel, bật `allowsInlineMediaPlayback` WKWebView, hạ `TARGETED_DEVICE_FAMILY="1"` (chỉ iPhone), thêm `ITSAppUsesNonExemptEncryption=false` & `LSApplicationQueriesSchemes`, bỏ `NSAllowsArbitraryLoads` & `LocationAlways`.<br>3. Chung: nối lệnh thật hoặc gỡ nút **Khóa khẩn cấp giả** (`app_settings_screen.dart`), rút gọn tên hiển thị App, xử lý nút tĩnh & công tắc Push, test BLE payload (M5) trên mạch thật. | Build sạch `.aab` (Android) và `.ipa` (iOS) bằng `shorebird release` (hoặc `flutter build`), test đầy đủ trên máy Android & iPhone thật không lỗi. |
| **GĐ 4: Ký số, Test nội bộ & Submit Store** | ⏳ **Phát hành** | 1. Xác nhận tài khoản Google Play & Apple Developer (khuyên dùng Organization + D-U-N-S).<br>2. Thêm Play App Signing SHA-1 vào Google Cloud Console.<br>3. Test thực tế qua Internal Testing & TestFlight (Google/Apple Sign-In, BLE, Camera WebRTC HTTPS, chụp lưu ảnh, OTP, Xóa tài khoản) + quay video phần cứng Demo → Submit Review. | App xuất hiện chính thức trên Google Play & Apple App Store. |
