# BÁO CÁO RÀ SOÁT TỔNG THỂ HỆ THỐNG AUSTEC IoT (12/2026)

> **Phạm vi:** Backend + CSDL, Web Admin, User Web (cùng app Next.js `web-admin`), Mobile App Flutter, Firmware ESP32.
> **Cách làm:** Chỉ đọc mã nguồn, chưa sửa file nào. Mọi phát hiện đều ghi kèm file và số dòng (đường dẫn tính từ `austec-iot-platform/`; BE = `backend/src`, WA = `web-admin/src`, MA = `mobile-app/lib`).
> **Ràng buộc:** Ưu tiên **KHÔNG sửa firmware đang chạy ngoài thực tế**. Bản này chỉ liệt kê việc cần làm và phần sẽ thay đổi. Chưa động vào code.

---

## 0. TÓM TẮT

| Hạng mục | Đánh giá | Ý chính |
| :--- | :---: | :--- |
| Xác thực / tài khoản | 🔴 Rất nghiêm trọng | Có thể **reset mật khẩu bất kỳ tài khoản nào (kể cả ADMIN)**. Có đường vượt 2FA của Admin. `JWT_SECRET` thật trùng với chuỗi fallback có sẵn trong code nên ai cũng tự ký được token ADMIN. **Chưa có luồng Admin duyệt khách hàng**: mọi đường đăng ký đều tự động duyệt. |
| Phân quyền API | 🔴 Rất nghiêm trọng | WebSocket `/ws/chat` không xác thực. Nhiều API điều khiển, camera, upload, MQTT publish không cần đăng nhập. Có "cửa hậu" `USR-330967`. Ai cũng ghép (chiếm) được thiết bị của người khác. |
| Bí mật / dữ liệu lộ | 🔴 | Khóa R2 và mật khẩu plaintext nằm trong Git. Mật khẩu Wi-Fi của khách bị gửi lên server không cần xác thực. |
| CSDL | 🟠 | Không có hệ thống migration. Cột không khớp nên **cảnh báo an toàn không lưu được**, online/offline hỏng trên DB mới, OTA luôn lỗi. Dữ liệu ghi 3 nơi (JSON, Postgres, RAM) đè lên nhau. |
| Backend chức năng | 🟠 | OTA chỉ là giả lập. Một số thiết bị lạ bị xử lý nhầm thành cửa cuốn. Chạy 2 instance trở lên sẽ hỏng (scheduler chạy trùng). |
| Web (Admin/User) | 🟠 | Bảo vệ route chỉ có ở phía client. Có dữ liệu mock (công tơ/BMS giả). Camera trên web hỏng khi chạy HTTPS. `/protocol` (công cụ dev) đang public. |
| Mobile | 🟠 | Token lưu dạng plaintext. Có mock. Cấu hình release chưa đạt chuẩn Store (đã liệt kê ở `PRODUCTION_DEPLOYMENT_AND_STORE_GUIDE.md`). |
| Firmware | 🟡 | **Đổi broker không cần nạp lại firmware** cho Cửa cuốn, Ổ cắm, Công tơ, Camera (chỉ cần ghép lại hoặc gửi lệnh từ xa). **BMS bắt buộc nạp lại** (fix cứng `broker.emqx.io`). Không firmware nào hỗ trợ user/pass hay TLS cho MQTT. |

---

## 1. XÁC THỰC & LUỒNG TÀI KHOẢN (phần anh đã test và thấy chưa ổn)

### 1.1. Hiện trạng
- **Một JWT HS256 sống 7 ngày**, dùng chung cho Mobile, User Web và Admin Web. Không có refresh token, không thu hồi được. `authenticate` (BE `services/auth.service.ts:162-186`) **chỉ kiểm tra chữ ký, không đọc DB**. Vì vậy tài khoản bị khóa, từ chối, xóa hay hạ quyền vẫn dùng được API cho tới khi token hết hạn.
- `portal` do client tự gửi: Admin Web gửi `'admin'`, còn Mobile và **User Web đều gửi `'mobile'`** (WA `customer/context/CustomerAuthContext.tsx:229,263,333,357`). Server không phân biệt được User Web với Mobile.
- Bảng `users` có 2 cột trạng thái chồng chéo: `approval_status` (mặc định **APPROVED**) và `admin_portal_status`, cộng thêm `is_active` (BE `services/postgres.service.ts:108-109`).

**Sơ đồ trạng thái hiện tại:**
```
KHÁCH HÀNG
  Đăng ký (mobile/user web)  -> APPROVED ngay, cấp token luôn        [users.service.ts:512-546]
  Google lần đầu             -> APPROVED ngay, cấp token luôn        [users.service.ts:391-418]
  Admin/CSKH tạo             -> APPROVED                              [users.service.ts:950-967]
  => KHÔNG có trạng thái "chờ duyệt" cho khách hàng ở bất kỳ đâu.

NHÂN VIÊN (đăng ký từ /admin/register) -> CSKH, PENDING, is_active=false -> Admin duyệt
  Khách đăng nhập portal=admin -> tự gửi yêu cầu cấp quyền CSKH

Đăng nhập
  portal=admin : ADMIN phải qua OTP 2FA
  portal khác  : ADMIN nhận token ADMIN **không cần 2FA**  <-- lỗ hổng
```

### 1.2. Các lỗ hổng và logic chưa chặt

| # | Mức | Vấn đề | Vị trí |
| :---: | :---: | :--- | :--- |
| A1 | 🔴 | **Reset mật khẩu bất kỳ tài khoản nào.** OTP tra theo `challengeId` nhưng không gắn với user. Kẻ tấn công xin OTP cho tài khoản của chính mình rồi gửi kèm `identifier=<nạn nhân>` là đổi được mật khẩu nạn nhân, kể cả ADMIN. | BE `services/verification.service.ts:205-209`, `users.service.ts:632-659` |
| A2 | 🔴 | **Vượt 2FA Admin:** đăng nhập ADMIN với `portal` khác `'admin'` thì nhận token ADMIN không cần OTP. `verifyAdminLogin2FA` cũng mắc lỗi challengeId như A1. | `users.service.ts:175-202`, `users.controller.ts:229-293` |
| A3 | 🔴 | **`JWT_SECRET` trong `backend/.env` trùng hệt chuỗi fallback** có sẵn trong code (và trong `docker-compose.yml:68`), nên ai có source là tự ký được token `role: ADMIN`. | `auth.service.ts:52` |
| A4 | 🔴 | `data/austec_database.json` **bị commit vào Git** với 3 tài khoản **mật khẩu plaintext** (`admin-001`, `USR-330967`, `USR-192473`). `seed.ts` cũng có mật khẩu plaintext. Login chấp nhận cả mật khẩu chưa băm. | `scripts/seed.ts:15`, `users.service.ts:78-89` |
| A5 | 🔴 | **Cửa hậu thiết bị:** đăng nhập bằng `USR-330967` (mật khẩu đã lộ ở A4) là điều khiển được **mọi thiết bị**. Thiết bị có `owner_id IS NULL` thì ai cũng điều khiển được. | `device-operations.controller.ts:910-920` |
| A6 | 🔴 | ID người dùng là `USR-` + 6 số cuối của `Date.now()` nên dễ trùng, mà insert lại dùng `ON CONFLICT (id) DO UPDATE`. Đăng ký trùng mili-giây **ghi đè tài khoản người khác**. | `users.service.ts:391,513,943`, `users.repository.ts:288-309` |
| A7 | 🟠 | **Khách hàng không cần Admin duyệt** (trái yêu cầu). Chưa có màn hình duyệt khách trên Admin, chưa có màn "đang chờ duyệt" trên User Web và Mobile. | `users.service.ts:391-546`, `postgres.service.ts:108` |
| A8 | 🟠 | **CSKH leo thang lên ADMIN:** CSKH sửa được email hoặc khóa được tài khoản ADMIN qua API `/admin/customers/:id` (không kiểm tra đối tượng có phải CUSTOMER không), sau đó dùng "quên mật khẩu" để chiếm tài khoản. | `users.controller.ts:623-664`, `users.service.ts:973-1007` |
| A9 | 🟠 | **Google login:** đường `verifyAccessToken` không kiểm tra audience (token của app khác cũng đăng nhập được). Tài khoản tự liên kết theo email dù email local chưa xác minh, nên có thể bị chiếm trước tài khoản. Google login cũng bỏ qua trạng thái REJECTED. | `google-auth.service.ts:71-97`, `users.service.ts:230-232,375,381-385` |
| A10 | 🟠 | Không có rate limit, helmet hay khóa tài khoản: login dò được mật khẩu, OTP spam được, PIN dev 8 số dò được. CORS mở `*`. | `app.ts:85-86` |
| A11 | 🟡 | Lộ thông tin tài khoản: API quên mật khẩu trả `userId`/`fullName` của bất kỳ ai, và thông báo lỗi khác nhau cho phép dò tài khoản tồn tại. | `users.service.ts:112-116,473-476,595-610` |
| A12 | 🟡 | Đổi email/SĐT: OTP step-up không gắn với giá trị mới. Mật khẩu chỉ cần 6 ký tự. Step-up token dùng lại được trong 10 phút. | `users.controller.ts:266-271`, `users.service.ts:700-705` |
| A13 | 🟡 | User Web **tự nhận token Admin làm phiên khách** (dùng chung phiên). Admin Web tin user lưu trong localStorage khi `/auth/me` lỗi mạng. `PermissionContext` mặc định role `"ADMIN"` khi chưa có user. | WA `CustomerAuthContext.tsx:161-166`, `AuthContext.tsx:180-182`, `PermissionContext.tsx:92` |
| A14 | 🟡 | Lưu token: Web dùng localStorage (bị XSS là mất). Mobile dùng SharedPreferences dạng plaintext. User Web và Mobile cho người dùng **tự đổi API URL**, nên token có thể bị gửi tới host lạ. | WA `apiConfig.ts:7-14`, MA `auth_service.dart:52-69` |

### 1.3. Luồng đích đề xuất (một hệ tài khoản dùng chung cho cả 3 nơi)
```
accountStatus: PENDING_VERIFICATION -> PENDING_APPROVAL -> ACTIVE <-> SUSPENDED
                                       PENDING_APPROVAL -> REJECTED
role: CUSTOMER | CSKH | ADMIN   (chỉ ADMIN được đổi role, có step-up OTP)
```
1. **Đăng ký từ bất kỳ đâu** (Mobile, User Web, Admin Web, mật khẩu hay Google) đều tạo cùng một bản ghi `users` → xác minh email/SĐT bằng OTP gắn đúng user → chuyển sang `PENDING_APPROVAL`. **Không cấp token.**
2. **Đăng nhập khi đang chờ duyệt:** trả `403 ACCOUNT_PENDING_APPROVAL`. Cả 3 client hiện cùng một màn "Tài khoản đang chờ Austec xác nhận".
3. **Admin duyệt** trong hàng chờ trên Admin Web (approve/reject/suspend). Hệ thống ghi `approved_by` và `approved_at`, rồi gửi thông báo cho khách qua Email hoặc Zalo.
4. **Khi ACTIVE:** ADMIN **luôn** phải qua 2FA, không phụ thuộc `portal`. Hệ thống cấp access token 15 phút kèm refresh token xoay vòng (băm trong DB). Web lưu bằng cookie httpOnly, Mobile lưu bằng `flutter_secure_storage`.
5. **Mỗi request:** kiểm tra chữ ký, `aud` (admin/customer), `account_status = ACTIVE` và `token_version`. Khóa tài khoản hoặc đổi role thì token cũ mất hiệu lực ngay.
6. **WebSocket:** gửi JWT lúc kết nối. Server tự lấy role và id từ token. Sự kiện thiết bị chỉ gửi cho người có quyền với thiết bị đó.
7. **Tài khoản cũ** đang hoạt động được migrate thành `ACTIVE` để không ảnh hưởng khách hiện tại.

---

## 2. PHÂN QUYỀN API, BẢO MẬT BACKEND & DỮ LIỆU LỘ

### 2.1. Lỗ hổng nghiêm trọng
| # | Vấn đề | Vị trí |
| :---: | :--- | :--- |
| S1 | **Chiếm thiết bị khi ghép nối:** `POST /api/devices/pair` không kiểm tra `qrHash`, không kiểm tra thiết bị đã có chủ, rồi xóa quyền của chủ cũ. Hardware ID dễ đoán (`amtuong…`, `CAM<MAC>`). | `device-operations.controller.ts:407-475` |
| S2 | `POST /api/pairing/simulate-onboard` **không cần đăng nhập** mà gán được thiết bị bất kỳ cho user bất kỳ. | `device-operations.controller.ts:2746-2800` |
| S3 | Khi Postgres mất kết nối thì **bỏ qua toàn bộ kiểm tra quyền** điều khiển. | `device-operations.controller.ts:884` |
| S4 | **WebSocket `/ws/chat` không xác thực:** gửi `role:"ADMIN"` là nhận toàn bộ ticket CSKH kèm thông tin cá nhân khách. Mạo danh được CSKH hoặc khách. `DEVICE_STATE_CHANGE` của **mọi thiết bị** gửi tới **mọi socket**. | `app.ts:204-209, 419, 439-486, 564, 636, 656, 758, 857` |
| S5 | Các API **không cần đăng nhập**: `POST /api/mqtt/publish` (gửi lệnh tới topic bất kỳ), camera `snapshot/stream/playback-stream`, `/api/upload/*` (50 MB, cho phép svg/html nên dính stored XSS), `/api/dashboard/stats`, `/api/notifications?userId=`, `POST /api/guides`, `/api/mqtt/history`, `/wifi/*`, hook MediaMTX. | `mqtt.controller.ts:25-34`, `device-operations.controller.ts:1534-1648`, `upload.controller.ts`, … |
| S6 | **Lỗi IDOR (không kiểm tra quyền sở hữu):** xem lịch sử, năng lượng và thành viên (lộ SĐT/email) của thiết bị người khác; **reboot** hoặc **gia hạn PERPETUAL** cho thiết bị bất kỳ; đọc/ghi chat, ticket CSKH của người khác; ghi đè ticket qua `ON CONFLICT DO UPDATE`. | `device-operations.controller.ts:1750,1839,2068,2678,2717`, `cskh.controller.ts:29,94,190-236`, `chat.controller.ts:113-215` |
| S7 | API `/api/admin/*` (devices, orders, notifications, settings, roles, firmware, OTA) **khách đã đăng nhập cũng đọc được**. | `devices.controller.ts:175`, `store.controller.ts:207`, … |
| S8 | **Gian lận đơn hàng:** giá, tổng tiền, trạng thái đơn lấy từ client. | `store.controller.ts:142`, `store.repository.ts:306+` |
| S9 | **Thực thi lệnh hệ điều hành từ API HTTP** (`netsh`, `powershell -ExecutionPolicy Bypass`) không cần đăng nhập. Có nguy cơ command injection và lộ mật khẩu Wi-Fi đã lưu trên máy chủ. | `mqtt.controller.ts:146-235`, `live-scanner.service.ts:54-66` |
| S10 | **MediaMTX auth luôn trả 200**, nên ai biết `hardwareId` là xem hoặc đẩy được luồng camera. Snapshot SVG chèn `hwId` không escape nên dính XSS. | `app.ts:281`, `device-operations.controller.ts:1552,1654` |
| S11 | **Mật khẩu Wi-Fi khách bị lộ:** `BleDebugLogger` trên Mobile gửi nguyên payload `onboard/{ssid}/{password}/…` lên `/api/protocols/ble-logs` (không cần xác thực), và xem được trên `/protocol` chỉ bằng PIN 8 số. | MA `ble_debug_logger.dart`, `ble_provisioning_service.dart:587-593` |
| S12 | **Bí mật trong Git:** khóa R2 (`backend/scripts/upload_apk_r2.cjs`, `deploy_apk_v275.cjs`), mật khẩu PG/JWT/Grafana trong `docker-compose.yml`, `data/austec_database.json`, `seed.ts`. | — |
| S13 | **MQTT public `broker.emqx.io`**, không mật khẩu, không TLS: ai cũng **mở cửa cuốn, bật tắt rơ-le, đổi ngưỡng bảo vệ BMS (nguy hiểm cháy nổ), reset camera, chuyển hướng video camera** về server lạ (`rtsp:attacker`). Dữ liệu uplink được gộp thẳng vào `current_properties` mà không lọc khóa. | `mqtt.gateway.ts:484-488, 1419-1436, 1640-1682` |

### 2.2. Vấn đề CSDL
| Vấn đề | Hậu quả | Vị trí |
| :--- | :--- | :--- |
| Không có migration: DDL chạy mỗi lần boot, và nhiều repo tự `CREATE/ALTER` trùng lặp (products, order_items, notifications, system_settings, user_ui_preferences…) | Schema phụ thuộc thứ tự chạy. Có `ALTER` khóa bảng mỗi lần khởi động | `postgres.service.ts:87-658`, các `*.repository.ts` |
| Bảng `notifications` dùng `target_user_id` nhưng 3 chỗ ghi lại dùng `user_id`/`body` và nuốt lỗi | **Cảnh báo công tơ, lịch trình, sự cố KHÔNG BAO GIỜ được lưu** | `automation-scheduler.service.ts:129`, `mqtt.gateway.ts:831,1310` |
| `device_instances` không có cột `updated_at` nhưng gateway lại ghi vào cột này | Trên DB mới, đánh dấu online/offline bị lỗi, thiết bị "online mãi" | `mqtt.gateway.ts:304,330,463` |
| `device_inventory` không có `customer_id` nhưng OTA lại JOIN theo cột này | Tạo chiến dịch OTA luôn lỗi | `devices.repository.ts:1073`, `postgres.service.ts:2442` |
| `hardware_id` có UNIQUE phân biệt hoa thường, nhưng khoảng 50 truy vấn dùng `LOWER()` mà không có index | Quét toàn bảng; có thể sinh bản ghi trùng do khác hoa/thường; log ngày công tơ bị đếm đôi | `device_instances`, `smart_meter_daily_logs` |
| Thiếu FK và UNIQUE (`device_permissions(hardware_id,user_id)`); timestamp lưu dạng TEXT/VARCHAR, lẫn nhiều định dạng múi giờ | Dữ liệu rác, so sánh thời gian sai | toàn schema |
| `current_properties` JSONB chứa cả telemetry 1 giây/lần, lịch trình, RF, cảnh báo | Bảng phình to, ghi đè lẫn nhau | `device_instances` |
| `blackbox_logs` không có retention/partition, lọc bằng `ILIKE` | Chậm dần theo thời gian | — |
| **Ghi dữ liệu 3 nơi:** file JSON, Postgres, RAM (HotCache là `Map`, không phải Redis). Hàm `syncAllToPostgres` upsert ngược toàn bộ snapshot RAM vào DB | **Dữ liệu cũ đè dữ liệu mới, user đã xóa sống lại, quyền đã thu hồi quay lại**, có lúc ghi đè mật khẩu admin bằng mật khẩu seed | `postgres.service.ts:1924-2040`, `persistence.service.ts:150` |
| Bảng thừa: `blackbox_audit_logs`, `device_rf_remotes` (không dùng), `system_configs`, và các bảng CSKH cũ trùng `chat_*`. `chat_messages.sender_id` có FK nhưng WS ghi `'customer'`/`'unknown'` | Ghi tin nhắn có lúc lỗi | — |
| Token Zalo OA và OTP chuyển quyền lưu dạng plaintext | — | `zalo_oa_tokens`, `device_ownership_transfers` |

### 2.3. Backend: chức năng và mức sẵn sàng production
- **OTA là giả:** chỉ ghi DB "DOWNLOADING 15%", không publish MQTT, không theo dõi tiến trình (`devices.repository.ts:1072-1104`).
- **Thiết bị lạ bị xử lý thành cửa cuốn** ở cả gateway (`mqtt.gateway.ts:1072-1445`) và controller (`device-operations.controller.ts:1413-1447`).
- **Hook MediaMTX:** cấu hình đang trỏ vào `/api/media/hook/*`, là bản cũ và sai (set `is_online=false`, không xử lý được `playback/`).
- **Không chạy được nhiều instance:** scheduler `setInterval` sẽ chạy trùng (lịch trình kích hoạt N lần), mỗi MQTT client xử lý trùng tin nhắn, đếm người xem chỉ nằm trong RAM.
- **Vận hành:** chưa có error handler chung (trả nguyên `e.message`), `uncaughtException` bị nuốt, `/api/health` không kiểm tra DB/MQTT, tắt server không đóng kết nối. **`backend/Dockerfile` không build được** (`@austec/database: file:../database` nằm ngoài build context). SSL tới DB đặt `rejectUnauthorized:false`.
- **Rò bộ nhớ:** blackbox lưu trong RAM không giới hạn, HotCache lưu mỗi trạng thái 3 khóa, Map ảnh camera tăng theo số ID mà bất kỳ ai trên broker public cũng tạo được.

---

## 3. WEB ADMIN & USER WEB

| # | Mức | Vấn đề | Vị trí |
| :---: | :---: | :--- | :--- |
| W1 | 🟠 | Chưa có `middleware.ts`: mọi route guard chạy ở client. Admin UI tin user cache khi mất mạng, và `PermissionContext` mặc định `ADMIN`, ma trận quyền lấy từ localStorage. | WA `components/AppShell.tsx`, `context/AuthContext.tsx:180-182`, `PermissionContext.tsx:54,64,92` |
| W2 | 🟠 | `/protocol` (Dev Studio) chạy công khai trong bản production. Kiểm tra "chỉ local" dựa vào header `Host` (giả mạo được), PIN 8 số không có rate limit. Route này còn đọc `../backend/.env`. | WA `app/api/dev-protocol-auth/route.ts:6-28` |
| W3 | 🟠 | **Dữ liệu giả trong bản thật:** công tơ/BMS mock tự chèn vào khi khách không có thiết bị năng lượng (hiện ở Home, Energy, Cameras). Lệnh gửi tới mock thì "thành công" ở local. Chuyển động cửa cuốn chỉ là mô phỏng bằng timer. Nút "Khôi phục mặc định" chỉ hiện toast. Tab Import có nút giả lập. | WA `customer/context/CustomerIoTContext.tsx:227-410, 752-759, 980-1075, 1229`; `DeviceImportTab.tsx:111-135` |
| W4 | 🟠 | **Camera trên web hỏng khi chạy HTTPS:** iframe dùng HTTP tới IP VPS cũ đã chết `103.82.195.138` nên bị chặn mixed-content. | WA `WebCameraPlayer.tsx:94`, `app/settings/page.tsx:43` |
| W5 | 🟡 | Khớp `hardwareId` kiểu `endsWith` khi nhận WS, nên cập nhật của người khác có thể đè lên thiết bị của mình. Quyền mặc định "fail-open" (thiếu trường thì coi là OWNER/`canControl=true`). | WA `CustomerIoTContext.tsx:604-616, 905-907, 1020-1036` |
| W6 | 🟡 | Trang Roles: lưu xong luôn báo thành công dù API lỗi. Badge "MQTT TLS 8883" là chữ tĩnh, không đúng thực tế. Bản đồ dùng tile Google không chính thức (vi phạm ToS). | WA `admin/users/roles/page.tsx:113-127`, `Sidebar.tsx:463`, `DeviceGeoMap.tsx:304` |
| W7 | 🟡 | `next.config.ts` trống (không có CSP/HSTS). `web-admin/Dockerfile` lệch cổng 3030/3005 và có cú pháp `COPY … || true` không hợp lệ. QR `austec://pair?...` do Admin in ra nhưng Mobile **không xử lý** deep link này. | — |
| W8 | 🟡 | So với Mobile, Web thiếu: học/xóa RF, đảo chiều cửa, lịch đèn Flash, xem lại thẻ SD camera, đổi tên thiết bị. Tên lệnh Web và Mobile khác nhau (Web phải map qua `beAction`). | — |

---

## 4. MOBILE APP

| # | Mức | Vấn đề | Vị trí |
| :---: | :---: | :--- | :--- |
| M1 | 🟠 | Token lưu plaintext trong SharedPreferences (dù đã có sẵn `flutter_secure_storage`). Người dùng tự đổi được server host. | MA `core/services/auth_service.dart:52-69,805-806`, `core/constants/api_config.dart` |
| M2 | 🟠 | Mobile kết nối WS **không gửi JOIN và không gửi token**. Nhận sự kiện của tất cả thiết bị. | MA `core/services/iot_gateway_client.dart:173` |
| M3 | 🟠 | Mock: công tơ/BMS giả tự chèn vào danh sách. Giá trị cảm biến/UPS cố định (`31.5 °C`, `65 %`, `AQI 42`, `92%`). File đính kèm và danh sách sản phẩm trong chat là giả. Có fallback user `USR-330967` và UUID zero trong BLE. | `iot_gateway_client.dart:651-860`, `category_device_list_sheet.dart:1514-1530`, `attachment_sheet.dart:78-94`, `file_and_device_sheet.dart:32-88`, `ble_device_control_service.dart:148,392,722` |
| M4 | 🟠 | WebView camera bật `JavaScriptMode.unrestricted` + 2 JS channel, tải trang HTTP, không giới hạn điều hướng. MITM là điều khiển được bridge. | `camera_webrtc_player.dart:535-560,839` |
| M5 | 🟠 | **Không khớp payload BLE** với firmware gốc của **Công tơ, BMS, Camera**: app gửi `onboard/…`, trong khi firmware cần CSV/JSON (công tơ), `PAIR:ssid,pass` (BMS), `ssid,pass,mqtt` (camera). Ghép lại bằng BLE có thể thất bại (SoftAP thì vẫn khớp). **Cần kiểm tra lại trên mạch thật trước khi migrate.** | `device_provisioning_catalog.dart:307-308,332-333,458-459`, `protocol-registry.seed.ts:3-13` |
| M6 | 🟡 | Quyền mặc định fail-open. App tự cập nhật APK không kiểm checksum, qua HTTP. Ký release bằng debug key. Cleartext/ATS mở toàn cục (chi tiết ở tài liệu Store). | `iot_gateway_client.dart:1481-1489`, `app_update_service.dart:88,202-205` |

---

## 5. FIRMWARE: NHỮNG GÌ ĐANG FIX CỨNG & ẢNH HƯỞNG KHI ĐỔI SERVER

### 5.1. Bản nào thực sự đang chạy ngoài thực tế
- **Cửa cuốn ECO:** source trong repo (sửa 10/2025) **không phải** bản đang chạy. File `.bin` lưu trữ (09/2025) dùng **ID cố định `cuacuon009`**, tức mỗi mạch được build với ID riêng. Logic mạng giống nhau nên kết luận bên dưới vẫn đúng.
- **Ổ cắm OCAM:** source fix cứng `device_id = "ocam01"`, nên **mọi ổ cắm build từ source này trùng ClientID/topic và sẽ đá nhau khỏi broker**. File `.bin` trong thư mục OCAM thực ra là bản copy nhầm của cửa cuốn.
- **Cửa cuốn trung tâm WIFIRF_TT:** **không có source hay bin trong workspace.** Chỉ có trong tài liệu, cần hỏi lại nhà cung cấp.
- **Camera:** `firmware/CodeCamera_ESP32CAM_RTSP` là bản hiện hành. Các bản cũ (`ESPCAM.ino`, `CAM1.txt`, `build_cam`) hành vi khác hẳn.

### 5.2. Bảng giá trị fix cứng & khả năng đổi lúc chạy
| Thiết bị | Broker MQTT | MediaMTX | Đổi được lúc chạy? | Giới hạn |
| :--- | :--- | :--- | :--- | :--- |
| Cửa cuốn ECO / WIFIRF_TT | Không fix cứng, nhận qua BLE/SoftAP, lưu EEPROM | — | **Không** đổi từ xa được. Phải giữ nút BOOT 10s để xóa EEPROM rồi ghép lại | Host **≤ 32 ký tự** (dài hơn sẽ tràn sang ô PORT). SoftAP mở không mật khẩu. |
| Ổ cắm OCAM | Như trên | — | Như trên | USER ≤ 32 byte, không kiểm biên |
| Công tơ SmartMetter | Không fix cứng, lưu NVS | — | Không. Nhấn nút RSF rồi ghép lại (giữ cấu hình cũ nếu ghép lỗi) | SoftAP `12345678` |
| **BMS** | 🔴 **Fix cứng `broker.emqx.io:1883`** (`BMSV01.ino:41-42`) | — | **Không thể**, **bắt buộc nạp lại firmware** | BLE luôn bật kể cả khi online, ai ở gần cũng ghi được `CFG:`/`SET_*` |
| **Camera** | Mặc định `broker.emqx.io`, nhận host qua BLE/SoftAP. **Port luôn 1883** | 🔴 **Fix cứng `103.82.135.110:8554`**, **NHƯNG đổi được từ xa** bằng lệnh MQTT `rtsp:<host>:<port>` (lưu NVS) | Có: Backend gửi `rtsp:` để đổi MediaMTX; gửi `RESET_FACTORY` rồi khách ghép lại để đổi broker | **Backend hiện chưa từng gửi lệnh `rtsp:`** (comment trong firmware nói có nhưng thực tế không). Nút reset vật lý bị vô hiệu. |

**Trả lời trực tiếp câu hỏi của anh:**
- **Camera fix cứng VPS, sau này đổi có lỗi không?** Có, **nếu không làm gì thì lỗi**. Nhưng **không cần nạp lại firmware**: chỉ cần thêm chức năng Backend gửi `rtsp:media.<domain>:8554` cho từng camera **trước khi** tắt VPS cũ. Sau đó MediaMTX chuyển đi đâu cũng chỉ là đổi DNS.
- **Thiết bị đang dùng MQTT public, sau này đổi có dễ không?** Không dễ với thiết bị đã lắp: tất cả đã lưu `broker.emqx.io`, một domain anh **không sở hữu** nên **không thể chuyển hướng bằng DNS**. Hướng xử lý ở mục 5.3.
- **Firmware có cần thay đổi không?** Với bản đang chạy: **không bắt buộc**, trừ **BMS** (muốn bỏ broker public thì phải nạp lại). Muốn có MQTT **user/pass hoặc TLS** thì **mọi thiết bị đều phải nạp firmware mới**, vì hiện không mạch nào hỗ trợ. Với lô sản xuất tiếp theo thì **nên sửa** (mục 5.4).
- **Đổi IP sang domain có ổn không?** Ổn. Mọi firmware đều phân giải DNS. Chỉ cần đặt domain broker **≤ 32 ký tự** (ví dụ `mqtt.austec.vn`).

### 5.3. Chiến lược di chuyển ít phải nạp lại firmware nhất
1. **Dựng EMQX riêng** với 2 listener:
   - `1883` ẩn danh cho thiết bị cũ, khóa bằng **allowlist ClientID** (`amtuong*`, `cuacuon*`, `WIFIRF*`, `ocam*`, `smartmetter*`, `BMS*`, `CAM*`) và **ACL theo topic của chính thiết bị đó**, cấm subscribe `#`.
   - `8883` TLS có xác thực cho firmware mới.
2. **Bridge EMQX** giữa `broker.emqx.io` và broker riêng cho các namespace topic cũ. Thiết bị cũ vẫn chạy trên broker public, còn Backend chỉ nói chuyện với broker riêng. **Đây là con đường duy nhất giữ được BMS mà không nạp lại**, đồng thời cho thời gian ghép lại dần các thiết bị khác.
   - *Lưu ý:* trong thời gian bridge, rủi ro "ai cũng điều khiển được" trên broker public **vẫn còn** với các thiết bị chưa ghép lại.
3. **Đặt `MQTT_PUBLIC_HOST=mqtt.<domain>` ngay** khi broker riêng chạy, để mọi lượt ghép mới hoặc ghép lại tự lưu domain của anh (không cần ra bản App mới). Từ đó về sau, đổi server chỉ là đổi DNS.
4. **Camera:**
   - Trỏ `media.<domain>` về VPS hiện tại.
   - Thêm job Backend gửi `rtsp:media.<domain>:8554`.
   - Giữ VPS `103.82.135.110` chạy cho tới khi mọi camera đã nhận lệnh.
5. **Cửa cuốn, Ổ cắm, Công tơ:** ghép lại dần (khách tự làm theo hướng dẫn, hoặc kỹ thuật viên tới tận nơi). Dùng thời gian bridge để thống kê danh sách `hwId → khách → địa chỉ`.

### 5.4. Đề xuất cho lô firmware TIẾP THEO (không đụng bản đang chạy)
- ID duy nhất từ MAC cho mọi sản phẩm (bỏ `ocam01` / `cuacuon009`).
- Lưu broker gồm host, port, user, pass và cờ TLS. Mặc định dùng domain của Austec.
- MQTT TLS `8883` và credential riêng từng thiết bị. Lệnh cấu hình từ xa có ký số và tự rollback. OTA HTTPS có ký số.
- BLE: PIN hoặc QR chứng minh sở hữu, chỉ nhận `onboard` trong cửa sổ thời gian sau khi bấm nút, tắt BLE khi đã online (sửa BMS).
- Camera: nhận `host:port` cho MQTT, có nút reset vật lý, RTSP push có credential.
- Bỏ mật khẩu SoftAP `12345678` và AP mở. Kiểm tra biên độ dài khi ghi EEPROM/NVS. Payload BLE dạng JSON.
- Sửa các bug: OCAM cờ `connected` bị đảo (`WifiStatus.h:28,35`), `RF_clear` (`CuaCuon.h:93-95`), con trỏ `mqtt_server` treo (dangling) trong firmware Công tơ.
- Một bảng giao thức duy nhất dùng chung cho Firmware, Mobile catalog và Registry seed.

---

## 6. KẾ HOẠCH THỰC HIỆN & DANH SÁCH NHỮNG GÌ SẼ THAY ĐỔI

> Nguyên tắc: **không sửa firmware**, không đổi mã lệnh hay topic đã chốt trong `DEVICE_PROTOCOL_AND_EXTENSION_GUIDE.md`. Chia giai đoạn để hệ thống luôn chạy được sau mỗi giai đoạn.

### GĐ 0 — Khóa khẩn cấp (làm ngay, ít ảnh hưởng chức năng)
| Việc | File / nơi thay đổi | Ảnh hưởng người dùng |
| :--- | :--- | :--- |
| Rotate `JWT_SECRET`, `STEPUP_JWT_SECRET`, khóa R2, mật khẩu DB/Grafana. Bỏ mọi fallback secret, thiếu thì crash sớm | `backend/.env` (anh tự làm), `auth.service.ts`, `verification.service.ts`, `postgres.client.ts`, `postgres.service.ts`, `persistence.service.ts`, `docker-compose.yml`, 2 script R2 | **Mọi người sẽ phải đăng nhập lại 1 lần** |
| Gỡ `data/austec_database.json` khỏi Git, xử lý `seed.ts`, bỏ đăng nhập bằng mật khẩu plaintext | `.gitignore`, `seed.ts`, `users.service.ts`, `persistence.service.ts` | Tài khoản cũ còn mật khẩu plaintext phải đặt lại mật khẩu |
| Sửa lỗi OTP `challengeId` (gắn user + whitelist purpose) | `verification.service.ts`, `users.service.ts` | Không |
| ADMIN luôn phải 2FA, không phụ thuộc `portal` | `users.service.ts` | Admin đăng nhập từ app/web khách cũng phải nhập OTP |
| Xóa cửa hậu `USR-330967` / `owner_id IS NULL` / "PG lỗi thì cho qua" | `device-operations.controller.ts` | Thiết bị chưa có chủ sẽ không điều khiển được (đúng mục đích) |
| Thêm `authenticate` + kiểm quyền cho: `/mqtt/publish`, `simulate-onboard` (xóa hoặc chỉ ADMIN và dev), camera snapshot/stream, upload, notifications, dashboard, guides, `/admin/*` (chỉ ADMIN/CSKH) | các controller tương ứng | Không với người dùng hợp lệ |
| Tắt `BleDebugLogger` ở bản release và che mật khẩu Wi-Fi; `/api/protocols/ble-logs` phải xác thực | MA `ble_debug_logger.dart`, `protocol-registry.controller.ts` | Không |
| Ẩn `/protocol` khỏi production (cờ env, trả 404) | WA `AppShell.tsx`, `app/api/dev-protocol-auth/route.ts` | Chỉ dev dùng được ở local |

### GĐ 1 — Hệ tài khoản thống nhất + Admin duyệt (yêu cầu chính của anh)
| Việc | File / nơi thay đổi |
| :--- | :--- |
| CSDL: thêm `account_status` (hoặc chuẩn hóa `approval_status`, mặc định `PENDING`), `token_version`, `approved_by`, `approved_at`, bảng `refresh_tokens`. **Migrate user hiện có sang ACTIVE** | `postgres.service.ts` (hoặc file migration mới) |
| `authenticate` đọc trạng thái user (cache 30–60s) và kiểm `token_version`. Access token 15 phút + refresh token, thêm `/auth/refresh`, `/auth/logout` | `auth.service.ts`, `users.controller.ts` |
| Đăng ký mọi kênh (mật khẩu/Google, Mobile/Web) chuyển sang `PENDING_APPROVAL`, không cấp token. Login khi chờ duyệt trả `403 ACCOUNT_PENDING_APPROVAL`. ID đổi sang UUID, `ON CONFLICT DO NOTHING` | `users.service.ts`, `users.repository.ts` |
| API duyệt: `GET /admin/users/pending`, `POST /admin/users/:id/approve|reject|suspend` + thông báo Email/Zalo | `users.controller.ts`, `users.service.ts` |
| Chặn CSKH sửa hay khóa ADMIN/CSKH. Chỉ ADMIN đổi role (có step-up) | `users.controller.ts`, `users.service.ts` |
| Google: bỏ `verifyAccessToken` không kiểm audience; không tự liên kết vào tài khoản local chưa xác minh email | `google-auth.service.ts`, `users.service.ts` |
| Rate limit login/OTP/PIN, helmet, CORS allowlist, giới hạn body, áp zod DTO (đã viết sẵn nhưng chưa dùng) | `app.ts`, `validate.middleware.ts`, `dto/user.dto.ts` |
| Thông báo lỗi chung chung để chống dò tài khoản; mật khẩu tối thiểu 8 ký tự; step-up dùng một lần, gắn với giá trị mới | `users.service.ts`, `users.controller.ts` |
| **Admin Web:** màn **Hàng chờ duyệt khách hàng** (duyệt/từ chối/khóa); bỏ mặc định `ADMIN`; fail-closed; `middleware.ts` | WA `app/admin/users/*`, `admin/customers/...`, `context/AuthContext.tsx`, `PermissionContext.tsx`, `middleware.ts` (mới) |
| **User Web:** gửi `portal:'web'`; màn "Đang chờ duyệt"; không nhận token admin; refresh token; bỏ hoặc ẩn đổi API URL | WA `customer/context/CustomerAuthContext.tsx`, `app/login`, `app/register`, `customer-api-client.ts`, `app/settings/page.tsx` |
| **Mobile:** màn "Đang chờ duyệt"; refresh token; lưu token bằng `flutter_secure_storage`; sinh trắc học lưu refresh token | MA `auth_service.dart`, `api_client.dart`, `features/auth/*`, `biometric_auth_service.dart` |
| **WebSocket:** gửi JWT khi kết nối, server tự lấy role/id, chỉ gửi sự kiện thiết bị cho người có quyền; client khớp `hardwareId` chính xác | BE `app.ts`; WA `CustomerIoTContext.tsx`, `chat/page.tsx`, `admin/cskh`; MA `iot_gateway_client.dart` |

### GĐ 2 — Phân quyền tài nguyên & nghiệp vụ Backend
- `assertDeviceAccess()` dùng chung cho history, energy, members, reboot, renew, camera. Kiểm quyền sở hữu ticket, chat, CSKH.
- **Ghép nối có chứng minh sở hữu:** bắt buộc `qrHash` khớp `device_inventory`. Từ chối nếu thiết bị đã có chủ, trừ khi có OTP chuyển quyền. *(Không cần sửa firmware: QR in trên tem, hash lưu DB khi import kho. Cần anh xác nhận thiết bị cũ đã có QR/hash chưa.)*
- Đơn hàng: tính giá ở server, dùng transaction.
- Bỏ các API `netsh`/PowerShell trên server (việc quét Wi-Fi để Mobile làm).
- MediaMTX: auth thật (token ngắn hạn theo user + thiết bị), hook có shared secret, gom về 1 handler `/api/devices/camera/media/hook/*`. Escape `hwId` trong SVG.
- Lọc khóa uplink MQTT (whitelist) trước khi gộp vào `current_properties`. Thiết bị lạ không rơi vào nhánh cửa cuốn.

### GĐ 3 — CSDL & độ ổn định
- Đưa vào công cụ migration, bỏ DDL lúc boot, gom DDL trùng lặp.
- Sửa cột lệch: `notifications` (dùng chung repository), thêm `device_instances.updated_at`, sửa truy vấn OTA `customer_id`.
- **Bỏ ghi JSON + `syncAllToPostgres` + `usersStore` trong RAM**: Postgres là nguồn dữ liệu duy nhất.
- Chuẩn hóa `hardware_id` về chữ thường (hoặc CITEXT) + index. FK, `UNIQUE(hardware_id,user_id)`. Timestamp chuyển sang `TIMESTAMPTZ`.
- Một blackbox duy nhất, có giới hạn bộ nhớ và retention. Telemetry tách sang bảng time-series.
- Error handler chung, health/readiness kiểm DB và MQTT, graceful shutdown, sửa Dockerfile backend và web. Leader lock cho scheduler (chuẩn bị cho nhiều instance).

### GĐ 4 — Dọn Frontend/Mobile & cấu hình động
- Gỡ mock (công tơ/BMS giả, cảm biến tĩnh, file đính kèm giả, mô phỏng cửa) hoặc gom sau cờ `DEMO_MODE`.
- Quyền mặc định fail-closed ở cả 2 client.
- `GET /api/config/runtime` (MQTT, MediaMTX HTTPS, link Store/hỗ trợ). Bỏ fix cứng `onrender.com`, `broker.emqx.io`, các IP VPS cũ. Camera Web/Mobile dùng HTTPS.
- **Thêm job Backend gửi `rtsp:<media-domain>:8554` cho camera** (để chuẩn bị đổi VPS mà không nạp lại firmware).
- Xử lý deep link `austec://pair`, đồng bộ bảng lệnh/category giữa Web, Mobile và Registry.
- Kiểm tra và sửa payload BLE của Công tơ/BMS/Camera cho khớp firmware gốc (M5).

### GĐ 5 — Hạ tầng server riêng & phát hành Store
Theo đúng `docs/PRODUCTION_DEPLOYMENT_AND_STORE_GUIDE.md` (EMQX riêng + bridge, MediaMTX HTTPS, Postgres nội bộ, Caddy, migrate Supabase), kết hợp chiến lược firmware ở mục 5.3 và dọn 12 lỗi chặn duyệt Store.

---

## 7. NHỮNG ĐIỂM CẦN ANH QUYẾT ĐỊNH TRƯỚC KHI LÀM

1. **Phạm vi duyệt tài khoản:** Admin duyệt **mọi tài khoản khách hàng** (đăng ký từ cả Mobile và Web, chờ duyệt xong mới dùng được ở bất kỳ đâu), hay **chỉ khi khách đăng nhập Web lần đầu** (Mobile vẫn dùng ngay)? *(Khuyến nghị: duyệt ở cấp tài khoản cho thống nhất.)*
2. **Ai được duyệt:** chỉ ADMIN, hay cả CSKH?
3. **Tài khoản khách hiện có:** migrate tất cả thành ACTIVE (không làm phiền khách cũ)? Khuyến nghị: **Có.**
4. **Xác minh email/SĐT bằng OTP khi đăng ký** trước khi vào hàng chờ duyệt: có bắt buộc không?
5. **Ghép nối bằng QR:** các thiết bị đã bán có QR/`qrHash` trong `device_inventory` chưa? Nếu chưa, cần cơ chế chuyển tiếp (ví dụ tạm cho phép ghép nếu thiết bị chưa có chủ **và** phải ghép qua BLE tại chỗ).
6. **Mock/demo:** xóa hẳn hay giữ sau cờ `DEMO_MODE` để đi trình diễn?
7. **WIFIRF_TT:** anh có source hoặc firmware của mạch trung tâm không? Hiện không có trong workspace.
8. **BMS ngoài thực tế:** đã lắp cho khách bao nhiêu bộ? Quyết định giữ bridge lâu dài hay lên kế hoạch nạp lại firmware.

