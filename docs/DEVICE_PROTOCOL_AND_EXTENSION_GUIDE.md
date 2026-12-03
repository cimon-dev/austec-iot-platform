# TÀI LIỆU CHỐT GIAO THỨC THIẾT BỊ & CẨM NANG MỞ RỘNG THIẾT BỊ MỚI (AUSTEC IoT PLATFORM)

> **Trạng thái:** CHỐT CHUẨN PRODUCTION — **FREEZE** (Mobile `v2.17.4+50` · Repo baseline `commit 858fc3e`)
> **Phạm vi & Quy ước bất biến:**
> 1. Toàn bộ giao thức **Firmware ESP32 ↔ MQTT Broker ↔ Backend Node.js ↔ WebSocket `/ws/chat` ↔ Web Admin / Customer Web ↔ Mobile App Flutter ↔ MediaMTX** của 14 thiết bị hiện tại đã **CHỐT CỨNG**. Khi thêm thiết bị mới về sau, **KHÔNG sửa đổi làm vỡ tương thích ngược** bất kỳ mã lệnh, topic, hay luồng xử lý nào đã chốt trong tài liệu này.
> 2. Đây là **Single Source of Truth (Nguồn chân lý duy nhất)** đã được kiểm chứng trực tiếp từng dòng mã nguồn. Sau này khi cần thêm thiết bị mới, bạn chỉ cần cung cấp thông tin thiết bị (tiền tố mã mạch, mã lệnh, gói telemetry, yêu cầu UI) và chỉ định đọc **duy nhất file này** — kỹ sư hoặc AI có thể triển khai đầy đủ 4 tầng (**Protocol Registry → Backend/DB → Web Admin/Customer Web → Mobile Flutter**) mà **không cần quét lại toàn bộ codebase**.

---

## MỤC LỤC NHANH

1. [Kiến trúc giao tiếp & Quy chuẩn chung toàn hệ thống](#phần-1-kiến-trúc-giao-tiếp--quy-chuẩn-chung-toàn-hệ-thống)
2. [Bảng chốt giao thức chi tiết 6 nhóm / 14 thiết bị hiện tại](#phần-2-bảng-chốt-giao-thức-chi-tiết-6-nhóm--14-thiết-bị)
3. [Luồng Ghép nối, Hủy ghép nối, Chuyển quyền, Tự động hóa & OTA](#phần-3-luồng-ghép-nối-chuyển-quyền-tự-động-hóa--ota)
4. [Cẩm nang thêm thiết bị mới (4 tầng — Đầy đủ từng file, hàm & số dòng)](#phần-4-cẩm-nang-thêm-thiết-bị-mới-ai-ready-playbook)
5. [Các "Bẫy Code" bắt buộc phải biết khi mở rộng](#phần-5-các-bẫy-code-bắt-buộc-phải-biết-khi-mở-rộng)
6. [Template JSON & Mẫu Prompt chuẩn gửi cho AI](#phần-6-template-json--mẫu-prompt-chuẩn-gửi-cho-ai)

---

## PHẦN 1: KIẾN TRÚC GIAO TIẾP & QUY CHUẨN CHUNG TOÀN HỆ THỐNG

### 1.1. Sơ đồ luồng dữ liệu End-to-End

```text
[Mobile App Flutter / Customer Web / Admin Web]
   │  (1) REST API: POST /api/devices/control (JWT + X-StepUp-Token nếu cần)
   │  (2) Realtime Push: Native WebSocket ws(s)://<API_HOST>/ws/chat (KHÔNG dùng Socket.IO!)
   │  (3) Offline Fallback: BLE Nordic UART (6E400001/02/03) trực tiếp tới ESP32
   ▼
[Backend Node.js/Express — Port 4000]
   ├── ProtocolRegistryService  ← RAM + PostgreSQL `device_protocol_versions` (đồng bộ động qua GET /api/protocols/catalog)
   ├── CommandService           ← dispatchCommand() + Strict 2-Way ACK + Auto-Retry + Multi-Viewer RefCount (TTL 5p)
   ├── MqttGateway              ← QoS 0, Retain=false, Self-Echo Guard (4s), $SYS Online/Offline + Heartbeat 295
   ├── HotCacheClient           ← In-memory Map (TTL 90s) tại `database/src/redis/hot-cache.ts`
   └── PostgreSQL               ← `device_instances.current_properties` (JSONB), `device_permissions`, `blackbox_logs`, `smart_meter_daily_logs`
   │
   ▼ MQTT Broker (TCP 1883 / MQTTS 8883)          ▲ Video Stream (riêng Camera)
[ESP32 Firmware] ─────────────────────────────────┴──► [MediaMTX Server]
  • Cửa cuốn / Ổ cắm / Công tơ / BMS / UPS / Cảm biến   • RTSP PUSH :8554/raw/{hwId} → FFmpeg H.264 → /live/{hwId}
  • ESP32-CAM RTSP                                       • WebRTC :8889 (hoặc HTTPS 443) / HLS :8888 / ICE :8189 UDP+TCP
                                                         • Hooks → POST /api/devices/camera/media/hook/publish|unpublish
```

---

### 1.2. Quy chuẩn Ghép nối BLE Onboarding & SoftAP Dự phòng

#### A. Chuẩn thống nhất Austec v1.0 (Nordic UART Service — NUS, dùng cho mọi thiết bị mới)
Áp dụng cho tất cả 14 profile chuẩn hóa trong `protocol-registry.seed.ts` (`UNIFIED_PAIRING_BLE`) và `dev-protocol-registry.ts`:

| Thông số | Giá trị cố định |
| :--- | :--- |
| **BLE Service UUID** | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` |
| **BLE RX Characteristic (App → MCU, Write)** | `6E400002-B5A3-F393-E0A9-E50E24DCCA9E` |
| **BLE TX Characteristic (MCU → App, Notify)** | `6E400003-B5A3-F393-E0A9-E50E24DCCA9E` |
| **Android MTU Negotiation** | `requestMtu(512)` (timeout `1200ms`) để truyền trọn gói JSON |
| **Payload BLE Onboard (App → RX)** | `onboard/{ssid}/{pass}/{userId}/{brokerIp}/{brokerPort}` |
| **Phản hồi BLE (MCU → TX)** | Trả chuỗi chứa `{hwId}` (hoặc `WIFI_OK`, `PAIRED_OK`, `OK`, `SUCCESS`) → chờ 2–3s → `ESP.restart()`. App báo lỗi nếu nhận `WIFI_FAIL` / `FAIL`; GATT disconnect ngay sau khi ghi được coi là thành công (mạch reboot). |
| **SoftAP Dự phòng (`192.168.4.1`)** | `GET http://192.168.4.1/?SSID={ssid}&PASS={pass}&USER={userId}&IP={brokerIp}&PORT={brokerPort}` |
| **Validate Wi-Fi trên App** | Chặn SSID chứa `5G` / `5GHZ`; chặn ký tự `,` và `/` trong SSID/Password; mật khẩu WPA2 dài `8..63` ký tự; gọi `POST /api/wifi/verify`. |

#### B. Bảng tương thích Firmware Gốc (Legacy — giữ nguyên để không gãy mạch cũ)
Được duy trì trong `BleProvisioningService`, `BleDeviceControlService` và `web-admin/src/app/pair/page.tsx`:

| Dòng Firmware Gốc | Service UUID | RX (Write) | TX (Notify) | Payload BLE Onboard | SoftAP (`192.168.4.1`, pass `12345678`) | Lưu ý đặc thù |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Camera gốc** (`CodeCamera_ESP32CAM_RTSP.ino`) | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | `BEA5C122-3D83-11ED-A261-0242AC120002` *(chung)* | `BEA5C122-...` | `{ssid},{pass},{brokerIp}` → trả `"SUCCESS"` | `POST /save` (`ssid`, `pass`, `mqtt`) | Nếu OS chỉ trả MAC BLE: `hwId = CAM + (BT_MAC - 2)`. Không có BLE Offline. |
| **Công tơ gốc** (`smartmetter_copy.ino`) | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | `BEB5483E-36E1-4688-B7F5-EA07361B26A8` *(chung)* | `BEB5483E-...` | `{ssid},{pass},{server},{port}` hoặc JSON → trả `PAIRING_RESULT` | `GET/POST /config?ssid=...&pass=...&server=...&port=...` | Firmware cũ dùng `austec/{hwId}/{telemetry,alarm,daily_report,command}`. |
| **BMS gốc** (`BMSV01.ino`) | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | `8258380B-1039-4733-9B81-22F431886882` | `BEB5483E-36E1-4688-B7F5-EA07361B26A8` | `PAIR:{ssid},{pass}` (timeout write `14s`) | Không có SoftAP (giữ IO19 5s vào BLE) | `hwId = BMS + (BT_MAC - 2)`. **Cảnh báo:** Fix cứng `broker.emqx.io:1883` trong code mạch! |
| **Ổ cắm gốc** (`CodeOCAM.ino`) | `4FAAC861-11A3-45D6-964D-C57406320509` hoặc NUS | `6E400002-...` (fallback `BEA5A000`) | `6E400003-...` | `onboard/{ssid}/{pass}/{user}/{ip}/{port}` | `GET /?SSID=...` (AP mở) | **`OCAM/save.h` chỉ lưu `user` tối đa 32 bytes** → BE tự phát kèm topic `{user_32chars}`! |

---

### 1.3. Quy chuẩn Điều khiển Offline qua BLE (khi mất Wi-Fi)

Áp dụng cho tất cả thiết bị **trừ Camera** và **Cảm biến chỉ đọc** (`BleDeviceControlService.sendDynamicOfflineCommand`, MTU `512`):

- **Lệnh đơn:**
  - App → RX (`6E400002`): `{user}/{hwId}/action/{code}`
  - MCU → TX (`6E400003`): `{user}/{hwId}/action/{code}/OK`
- **Lệnh kèm JSON (VD: Công tơ `cmd 4, 5, 7, 9`, RF `cmd 12`):**
  - App → RX: `{user}/{hwId}/action/{code}/{json}`
  - MCU → TX: `{user}/{hwId}/action/{code}/OK/{json}` *(JSON luôn có khóa `"cmd"`)*
- **Cơ chế dự phòng & phân tích phản hồi trên Mobile:**
  - **EEPROM Legacy User Fallback:** Nếu sau `60ms` chưa có phản hồi TX và `userId != "USR-330967"`, Mobile tự gửi thêm khung `USR-330967/{hwId}/action/{code}`.
  - **ACK Matching (`_matchesTwoWayBleTxOk`):** Chấp nhận `{sent}/ok`, `{sent}/ok/{json}`, chứa `/action/{code}/ok/`, `/{code}/ok/`, `/ok/{`, kết thúc bằng `/ok` hoặc `ok` (không phân biệt hoa thường).
  - **Timeout BLE ACK:** `8500ms` cho lệnh học/xóa RF (`11`, `12`); `2200ms` cho mọi lệnh khác.
  - **Auto BLE Fallback từ Cloud (`IoTGatewayClient.sendCommand`):** Khi thiết bị đang Offline (`!device.isOnline`), App ưu tiên gửi BLE trước. Nếu đang Online nhưng Cloud lỗi/timeout (trừ HTTP `403`, lệnh `RF_SETUP`, hoặc BE báo `deviceStillOnline: true`), App tự rơi xuống BLE Offline.
  - **Debug Telemetry:** Mobile tự đẩy mọi khung BLE RX/TX về `POST /api/protocols/ble-logs` (bộ đệm RAM 400 dòng) để kỹ sư xem trực tiếp trên `/protocol` tab Realtime BLE.

---

### 1.4. Kiến trúc Topic MQTT, Online/Offline & Cơ chế ACK

#### A. Bộ Topic MQTT chuẩn toàn hệ thống

| Vai trò | Topic chuẩn | QoS / Retain | Payload & Ghi chú |
| :--- | :--- | :---: | :--- |
| **Downlink điều khiển** | `{user}/{hwId}/sub/action` | `QoS 0`, `retain=false` | Mã số (`1`, `2`, `13`, `14`...) hoặc JSON (`{"cmd":...}`). BE tự sinh cả `{user}` lẫn `{user_32chars}` cho tương thích EEPROM 32 bytes. |
| **Uplink ACK / Sự kiện** | `{user}/{hwId}/pub/action` | `QoS 0` | Trả đúng mã lệnh (`1`, `1/OK`, `{"cmd":1}`) hoặc sự kiện chủ động (`4`, `5`, `cmd 5` lỗi công tơ, `cmd 7` telemetry). |
| **Uplink Onboard** | `{user}/{hwId}/onboard` | `QoS 0` | `"1"` hoặc JSON cấu hình gốc (`SmartMetter cmd 9`). BE lưu `ownerId`, `learnedControlTopic`, đánh dấu Online. |
| **Downlink hỏi sống** | `{user}/{hwId}/sub/isonline` | `QoS 0` | `"295"` (firmware cũ Cửa cuốn/Ổ cắm nhận bất kỳ chuỗi nào và trả `"1"`). |
| **Uplink sống / LWT** | `{user}/{hwId}/pub/isonline` | `QoS 0` | `"295"` / `"1"` = **ONLINE**; `"0"` / `"offline"` / `"false"` (LWT) = **OFFLINE ngay lập tức**. |
| **Telemetry riêng** | `austec/{hwId}/telemetry` | `QoS 0` | JSON chu kỳ 1s (BMS, Công tơ gốc, UPS, Cảm biến). |
| **Cảnh báo khẩn** | `austec/{hwId}/alarm` | `QoS 0` | JSON sự cố (Gas, Cháy, Công tơ gốc `retain=true`). |
| **Báo cáo chốt ngày cũ** | `austec/{hwId}/daily_report` | `QoS 0` | Công tơ gốc (`smartmetter_copy.ino`, `retain=true`). |
| **Downlink OTA** | `{user}/{hwId}/sub/ota` | `QoS 0` | JSON OTA (`publishOta()`). |
| **Uplink tiến trình OTA** | `{user}/{hwId}/pub/ota_progress` | `QoS 0` | Số nguyên `0..100` → đẩy WS `otaProgress`. |
| **Đồng bộ cấu hình** | `austec/{hwId}/config` | `QoS 0` | BE phát `JSON.stringify(properties)` mỗi khi gọi `PATCH /api/devices/:hwId/properties`. |
| **Reboot khẩn** | `austec/{hwId}/command`, `devices/{hwId}/cmd` | `QoS 0` | `"REBOOT"` (`POST /api/devices/:hwId/reboot`). |
| **EMQX Private `$SYS`** | `$SYS/brokers/+/clients/+/connected`<br>`$SYS/brokers/+/clients/+/disconnected` | Hệ thống EMQX | `clientId` phải trùng `{hwId}` (bỏ qua `austec_backend*`, `austec_admin*`). Tự động Online/Offline realtime. |

**Danh sách Topic Backend Subscribe tự động (`ProtocolRegistryService.getSubscribeTopics`):**
1. Static base: `USR-330967/#`, `amtuong/#`, `austec/#`, `+/+/pub/#`, `+/+/onboard`, `+/+/sub/action`, `devices/+/camera/#`, `devices/+/status`, `esp32/+/status`, `esp32/+/photo`, `$SYS/brokers/+/clients/+/connected`, `$SYS/brokers/+/clients/+/disconnected`.
2. Dynamic: Tự biên dịch từ mọi thiết bị đang bật trong Registry (`pairing.mqttOnboardTopic`, `pairing.heartbeatReplyTopic`, `control.uplinkTopic`, `uplinkEvents[].topic`) bằng cách đổi `{user}`/`{user_32chars}`/`{hwId}` → `+` (chặn wildcard nguy hiểm `#`, `+/+`, `+/+#`, `+/+/+`). Tự hot-reload ngay khi lưu Registry mới qua `mqttGateway.syncDynamicSubscriptions()`.
3. **Self-Echo Guard & Downlink Filter (`mqtt.gateway.ts:543-549, 608-618`):** Mọi gói BE tự publish được ghi vào `recentOwnPublishes` (TTL `4000ms`), và mọi topic khớp `isDownlinkTopic()` (chứa `/sub/`, kết thúc bằng `/command`, `/cmd`, `/set`, hoặc khớp `control.downlinkTopic` / `heartbeatSendTopic`) sẽ bị **bỏ qua ngay trước khi parse** để tránh vòng lặp.

#### B. 4 Chế độ kiểm tra Online/Offline (`onlineVerifyMode`) & 4 Chế độ ACK (`ackMode`)

- **`onlineVerifyMode`:**
  1. `ONBOARD_AND_PING`:
     - Trên **Private EMQX** (`MQTT_USE_EMQX_SYS=true` hoặc URL không chứa `broker.emqx.io`): dựa vào `$SYS connected/disconnected` + LWT `0` + hỏi chủ động `295` khi mở App (`GET /api/devices/my?forceProbe=1`). **Bỏ qua** quét ping định kỳ 60s để nhẹ mạng.
     - Trên **Public EMQX**: quét ping mỗi 60s, dùng **hysteresis 2 nhịp trượt liên tiếp** (`consecutiveHeartbeatMisses < 2`) mới hạ Offline để chống nhảy trạng thái giả.
  2. `TELEMETRY_WINDOW`: Online khi `now - lastHeartbeat <= offlineTimeoutSec * 1000` (mặc định `25s` với BMS/Meter, `60s` với Cảm biến).
  3. `STATUS_ONCE`: Không ping định kỳ; giữ trạng thái theo `pub/status` / `$SYS`.
  4. `BLE_ONLY_BYPASS`: `GET /api/devices/hardware-online-check` luôn trả `isOnline = true` (dùng cho thiết bị chỉ chạy BLE).
- **`ackMode`:**
  1. `STRICT_2WAY_ACK`: Chờ đúng ACK trả về trên uplink (`waitForActionAck` hỗ trợ stripping `/OK`, `_ok` và đọc trường `ack`/`code`/`action`/`cmd`/`cdm`/`status` trong JSON). Lệnh thường (trừ `RF_SETUP` và Công tơ `7/8`): lần 1 timeout `min(2500ms, ackTimeoutMs)` → nếu trượt **tự động retry lần 2 (`2500ms`)** → nếu vẫn trượt mới chạy `isHardwareOnline(hwId, actorId, true)` (probe `1.8s` + retry `1.5s`); nếu mạch vẫn trả lời `295` thì **giữ nguyên ONLINE** và trả HTTP `504 { deviceStillOnline: true }`.
  2. `TELEMETRY_GUARD`: Kiểm tra `lastHeartbeat <= offlineTimeoutSec`, sau đó gửi lệnh mà không chặn chờ ACK chuỗi riêng.
  3. `WEBHOOK_STREAM`: Phát lệnh MQTT và trả về ngay; trạng thái phát video do MediaMTX Webhook xác nhận.
  4. `FIRE_AND_FORGET`: Phát và trả về ngay, không chờ ACK.

#### C. Giao thức Realtime WebSocket (`/ws/chat` — Native `ws`, KHÔNG phải Socket.IO)
- URL: `ws(s)://<API_HOST>/ws/chat` (mount tại `backend/src/app.ts:105`).
- Client mở kết nối gửi handshake: `{ "type": "JOIN", "role": "CUSTOMER", "customerId": "<uid>", "customerName": "<name>" }`.
- 6 sự kiện Backend broadcast xuống Client:
  - `DEVICE_STATE_CHANGE`: `{ type, hardwareId, state: { isOnline?, ...props } }` — cập nhật tức thì mọi trạng thái/telemetry/cảnh báo/OTA.
  - `DEVICE_PROPERTIES_UPDATE`: `{ type, hardwareId, properties, timestamp }` — khi sửa cài đặt qua `PATCH /api/devices/:hwId/properties`.
  - `DEVICE_UPDATED`: `{ type, hardwareId, name, customName }` — khi đổi tên thiết bị.
  - `DEVICE_DELETED`: `{ type, hardwareId, userId }` — khi hủy ghép nối.
  - `MEMBER_ADDED`: `{ type, hardwareId, memberId, memberName }` — khi chia sẻ quyền.
  - `MEMBER_REVOKED`: `{ type, hardwareId, memberId?, newOwnerId?, timestamp? }` — thu hồi quyền / thiết bị bị ghép lại bởi chủ mới.

---

## PHẦN 2: BẢNG CHỐT GIAO THỨC CHI TIẾT (6 NHÓM / 14 THIẾT BỊ)

Hệ thống chốt cứng đúng **6 `UserDeviceCategoryKey`** trên Backend & Protocol Registry:
`rollerDoor` | `lightSwitch` | `energyManage` | `camera` | `environment` | `othersControl`
*(Ghi chú: Client Mobile/Customer Web còn có thêm enum phụ `dataAnalytics` cho tab đồ thị/BMS nhưng trên Backend Registry quy về 6 nhóm cố định trên).*

**Thuật toán khớp thiết bị (`ProtocolRegistryService.matchDevice` & `simulateDeviceMatch`):**
So khớp không phân biệt hoa/thường trên `hardwareId.trim().toLowerCase()`. Bỏ qua thiết bị `disabled` hoặc chứa bất kỳ chuỗi nào trong `excludePrefixes`. Tính điểm: `startsWith(p)` = `p.length * 10 + 5`, `includes(p)` = `p.length * 10`, chọn điểm cao nhất; không khớp cái nào → rơi về `others-fallback` (`OTHER_CONTROL_DEVICE`).

### Bảng tổng quan 14 thiết bị đã đăng ký (`INITIAL_V1_DEVICES`)

| # | Registry `id` | `category` | `modelCode` | `matchPrefixes` | `excludePrefixes` | `ackMode` | BLE Offline |
| :---: | :--- | :--- | :--- | :--- | :--- | :--- | :---: |
| 1 | `door-hub-wifirf-tt` | `rollerDoor` | `DOOR_HUB_WIFRFTT` | `cuacuon`, `WIFIRF-TT`, `WIFIRF_TT`, `WIFIRFTT`, `WIFRFTT`, `WIFRF_TT`, `WIFRF-TT`, `vvcucuon`, `AT-DOOR` | `[]` | `STRICT_2WAY_ACK` | Có |
| 2 | `door-inwall-eco` | `rollerDoor` | `DOOR_INWALL_ECO` | `amtuong`, `WIFIRF-ECO`, `WIFIRF_ECO`, `WIFIRFECO`, `WIFRF_ECO`, `WIFRF-ECO`, `WIFRFECO`, `vvamtuong` | `[]` | `STRICT_2WAY_ACK` | Có |
| 3 | `door-glass-slide` | `rollerDoor` | `DOOR_GLSDOOR` | `Glsdoor` | `[]` | `STRICT_2WAY_ACK` | Có |
| 4 | `door-roll-manual` | `rollerDoor` | `DOOR_ROLLDOOR` | `Rolldoor` | `[]` | `STRICT_2WAY_ACK` | Có |
| 5 | `socket-ocam-smartsw` | `lightSwitch` | `SMART_SOCKET_SW` | `ocam`, `SmartSW`, `SW`, `socket` | `[]` | `STRICT_2WAY_ACK` | Có |
| 6 | `energy-smartmetter` | `energyManage` | `SMART_METER_PRO` | `SmartMetter`, `SmartMeter`, `congto` | `[]` | `STRICT_2WAY_ACK` | Có (MTU 512) |
| 7 | `energy-bms` | `energyManage` | `SMART_BMS_PRO` | `BMS` | `[]` | `STRICT_2WAY_ACK` *(Web seed: `TELEMETRY_GUARD`)* | Có |
| 8 | `energy-ups` | `energyManage` | `SMART_UPS_PRO` | `UPS` | `[]` | `STRICT_2WAY_ACK` | Có |
| 9 | `camera-esp32-rtsp` | `camera` | `AI_CAMERA_360` | `WIFICAM`, `CAM`, `ESP32-CAM`, `CAMERA`, `OV2640` | `ocam`, `socket`, `smartsw` | `WEBHOOK_STREAM` | **Không** |
| 10 | `env-temp-sensor` | `environment` | `SENSOR_TEMP` | `Tempsensor` | `[]` | Telemetry only | Không |
| 11 | `env-gas-sensor` | `environment` | `SENSOR_GAS` | `Gassensor` | `[]` | Alarm only | Không |
| 12 | `env-o2-sensor` | `environment` | `SENSOR_O2` | `O2sensor` | `[]` | Telemetry only | Không |
| 13 | `env-flam-sensor` | `environment` | `SENSOR_FLAM` | `Flamsensor` | `[]` | Alarm only | Không |
| 14 | `others-fallback` | `othersControl` | `OTHER_CONTROL_DEVICE` | `[]` *(fallback)* | `[]` | `STRICT_2WAY_ACK` | Có |

---

### Nhóm 1: Cửa cuốn & Cửa tự động (`rollerDoor`)
- **Downlink:** `{user}/{hwId}/sub/action` *(kèm alias tương thích cũ `USR-330967/{hwId}/sub/action`, `amtuong/{hwId_lower}/sub/action`, `{hwId}/sub/action`)*
- **Uplink:** `{user}/{hwId}/pub/action`, `{user}/{hwId}/pub/status` (WIFIRF_TT), `{user}/{hwId}/pub/isonline`, `{user}/{hwId}/onboard`

| REST `command` (Aliases) | BE → Mạch | ACK kỳ vọng | Timeout | Cập nhật HotCache / DB `current_properties` | Ghi chú |
| :--- | :---: | :--- | :---: | :--- | :--- |
| `OPEN` (`OPEN_DOOR`, `UP`, `1`) | `1` | `1`, `1/OK`, `{"cmd":1}` | `3500ms` | `open_state='OPENING'`, `door_state='OPENING'`, `position_percent?` | Uplink ghi `SENSOR_ACTION_1` vào `blackbox_logs` |
| `CLOSE` (`CLOSE_DOOR`, `DOWN`, `2`) | `2` | `2`, `2/OK`, `{"cmd":2}` | `3500ms` | `open_state='CLOSING'`, `door_state='CLOSING'`, `position_percent?` | Uplink ghi `SENSOR_ACTION_2` |
| `STOP` (`STOP_DOOR`, `DUNG`, `3`) | `3` | `3`, `3/OK`, `{"cmd":3}` | `3500ms` | HotCache `open_state='PAUSED'`, DB `door_state='STOPPED'` | Dừng khẩn cấp |
| `REVERSE_DIRECTION` (`REVERSE_DOOR`, `6`) | `6` | `6`, `6/OK`, `{"cmd":6}` | `3500ms` | Đảo bit DB `is_reverse_direction` | Chỉ `DOOR_HUB_WIFRFTT` & `DOOR_INWALL_ECO` |
| `RF_SETUP` (`RF_PAIR_NEW`) | `{"cmd":11}` *(fw gốc: `11`)* | `11`, `11/OK`, `{"cmd":11,"rfId":"..."}` | `10000ms` *(không retry)* | Thêm `{ rfId, name, createdAt }` vào `rf_remotes[]`, cập nhật `rf_remote_count` | Chỉ `DOOR_HUB_WIFRFTT` (App mở `RfLearningDialog` đếm ngược 10s) |
| `RF_CLEAR` (`RF_CLEAR_ALL`, `RF_DELETE_ONE`) | `{"cmd":12,"rfId":"<id>"}` hoặc `{"cmd":12,"rfId":12}` | `12`, `12/OK`, `{"cmd":12}` | `10000ms` | `rfId==12`: xóa trắng `rf_remotes=[]`; khác: xóa 1 tay cầm | Chỉ `DOOR_HUB_WIFRFTT` |
| `TOGGLE_CHILD_LOCK` | *(Không gửi MQTT)* | Server-only (`12ms`) | — | Đảo DB `is_child_lock` (chỉ `OWNER`) | Khi `true`, chặn mọi lệnh trừ stream/telemetry (`HTTP 403`) |
| **Uplink hành trình** `4` / `5` | *(Mạch → BE)* | — | — | `4`: `open_state/door_state='OPEN'`, `position_percent=100`<br>`5`: `open_state/door_state='CLOSED'`, `position_percent=0` | Cảm biến hành trình CB_UP / CB_DOWN |

---

### Nhóm 2: Ổ cắm & Công tắc thông minh (`lightSwitch` — `SMART_SOCKET_SW`)
- **Downlink:** `{user}/{hwId}/sub/action` + `{user_32chars}/{hwId}/sub/action` *(tương thích EEPROM 32 byte `OCAM/save.h`)* + alias cũ `{hwId}/sub/action`, `{hwId}/set`.
- **Uplink:** `{user}/{hwId}/pub/action` + tương thích cũ `{hwId}/status`, `{hwId}/response`.

| REST `command` (Aliases) | BE → Mạch | ACK kỳ vọng | Timeout | Trạng thái DB/Cache | Ghi chú |
| :--- | :---: | :--- | :---: | :--- | :--- |
| `TURN_ON` (`ON`, `13`) | `13` | `13`, `13/OK`, `{"cmd":13}` | `3500ms` | `is_relay_on=true`, `relay_state='ON'` | Legacy `{hwId}/response` chấp nhận cả `3` |
| `TURN_OFF` (`OFF`, `14`) | `14` | `14`, `14/OK`, `{"cmd":14}` | `3500ms` | `is_relay_on=false`, `relay_state='OFF'` | Ngắt rơ-le |
| `TOGGLE_RELAY` | `14` nếu đang ON, ngược lại `13` | `13` hoặc `14` | `3500ms` | Đảo `is_relay_on` / `relay_state` | Tính động từ `current_properties` |
| `STOP` (`3`) | `3` | `3`, `3/OK`, `{"cmd":3}` | `3500ms` | `lastAction='3'` | Kích xung GPIO 4 `500ms` |
| `RF_SETUP` / `RF_CLEAR` | `{"cmd":11}` / `{"cmd":12,"rfId":12}` *(fw gốc: `11`/`12`)* | `11` / `12` | `10000ms` | `last_heartbeat` | Hiện Mobile UI chỉ bật `hasRfRemote` cho cửa cuốn trung tâm |

- **UI Cài đặt:** Ẩn 2 thuộc tính khóa `is_locked` & `is_child_lock` trong `_filteredModelProperties()`.

---

### Nhóm 3: Quản lý năng lượng (`energyManage`)

#### 3A. Công tơ điện tử chống giật (`SMART_METER_PRO`) — CHỐT `cmd 1..9`
- **Downlink:** `{user}/{hwId}/sub/action` *(kèm alias cũ `austec/{hwId}/command`)*.
- **Onboard JSON (`{user}/{hwId}/onboard`):** Mạch gửi `{"cmd":9,"max_voltage":250,"min_voltage":180,"max_current":30,"max_power":5000}` → BE lưu 4 ngưỡng hoạt động **VÀ** 4 ngưỡng mặc định cố định (`default_max_voltage`, `default_min_voltage`, `default_max_current`, `default_max_power`).

| `cmd` | REST `command` (Aliases) | BE → Mạch | Uplink / ACK từ mạch | Timeout | Xử lý đặc biệt trên BE & Mobile |
| :---: | :--- | :--- | :--- | :---: | :--- |
| `1` | `TURN_ON` (`ON`, `METER_POWER_ON`) | `1` | `1`, `1/OK`, `{"cmd":1}` | `3500ms` | `is_meter_on=true`, `relay_status='ON'` |
| `2` | `TURN_OFF` (`OFF`, `METER_POWER_OFF`) | `2` | `2`, `2/OK`, `{"cmd":2}` | `3500ms` | `is_meter_on=false`, `relay_status='OFF'` |
| `3` | `RESET` (`METER_RESET`, `CLEAR_ALERT`) | `3` | `3`, `3/OK`, `{"cmd":3}` | `3500ms` | **Bắt buộc Step-Up OTP (`RESET_SMART_METER`)**. Khôi phục 4 ngưỡng về `default_*`, xóa toàn bộ cờ lỗi `err_*=-1`, `leak_current=0`, `alarm=null`. |
| `4` | `DAILY_CLOSING` | `4` | `{"cmd":4,"daily_kwh":100,"total_kwh":...}` | `5000ms` | BE tự chạy cron **23:59 GMT+7** hằng ngày (`startMeterDailyClosingScheduler`), lưu bảng `smart_meter_daily_logs` (`source='CMD_4_CLOSING'`; nếu offline dùng fallback `AUTO_FALLBACK_OFFLINE`). |
| `5` | *(Uplink sự cố chủ động)* | — | `{"cmd":5,"err_voltage":-1,"err_current":6.12,"err_power":-1,"leak_current":0}` | — | `-1`=không lỗi, `>=0`=giá trị lỗi, `leak_current`: `0\|1`. Ép `is_meter_on=false`, `relay_status='OFF'`, ghi `blackbox_logs` (`METER_FAULT_CMD_5`), đẩy WS bật banner đỏ. |
| `6` | `ACK_FAULT` (`CONFIRM_ERROR`, `ACK_ERROR`) | `6` | `6`, `6/OK`, `{"cmd":6}` | `3500ms` | Xác nhận đã đọc lỗi `cmd 5`; xóa `alarm`, `active_fault`, `err_*=-1`, `leak_current=0`. |
| `7` | `START_TELEMETRY` (`METER_STREAM_START`) | `7` | Liên tục `{"cmd":7,"now_voltage":...,"now_current":...,"now_power":...,"total_kwh":...}` | `3500ms` *(1st `1800ms`, không retry)* | **Multi-Viewer RefCount**: chỉ bắn `7` khi người đầu mở màn hình. Tính `daily_kwh = max(0, total_kwh - sum(prevDays))`. Lưu DB throttle mỗi `10s`, HotCache + WS tức thì. |
| `8` | `STOP_TELEMETRY` (`METER_STREAM_STOP`) | `8` | `8`, `8/OK`, `{"cmd":8}` | `3500ms` *(không retry)* | **Multi-Viewer RefCount**: chỉ bắn `8` khi người cuối rời đi (hoặc quá TTL `5 phút`). |
| `9` | `CONFIG_METER_LIMITS` (`CONFIG_POWER_LIMIT`, `SET_METER_CONFIG`) | `{"cmd":9,"max_voltage":250,"min_voltage":180,"max_current":30,"max_power":5000}` | Trả nguyên JSON `cmd 9` | `3500ms` | Cập nhật 4 ngưỡng bảo vệ (nếu `default_*` chưa có thì gán luôn). |

- **REST bổ sung:** `GET /api/devices/:hardwareId/energy-stats` → trả `todayKwh`, `thisYearKwh`, `threeYearKwh`, `daily[7]`, `monthly[12]`, `yearly[3]`.
- **Tương thích Công tơ gốc (`smartmetter_copy.ino`):** BE vẫn song song nghe `austec/{hwId}/telemetry`, `alarm`, `daily_report` (lệnh cũ `13`/`14`/`0`/`20`/`{"power_limit":W}`).

#### 3B. Pin lưu trữ Lithium BMS 16S (`SMART_BMS_PRO`, prefix `BMS`)
- **Downlink:** `{user}/{hwId}/sub/action` + alias `austec/{hwId}/command` (orig/lower/upper), `${hwId}/command`.
  - Đổi hóa chất: `SET_LFP`, `SET_LIION`, `SET_LTO`
  - Cấu hình ngưỡng bảo vệ: `CFG:COV=3.65,CUV=2.50,CHG=150,DSG=150`
  - Xóa nhật ký lỗi: `CLEAR_LOG`
- **Uplink (`austec/{hwId}/telemetry`, 1s/lần):**
  `{"id":"BMS...","status":"Dang xa","v_pack":52.81,"i_pack":-45.3,"p_kw":2.39,"soc":92,"t_mos":34.5,"t_ntc":[28.5,29.0,28.2],"cells":[3.308,...16],"cfg":{"cov":3.65,"cuv":2.5,"chg":150,"dsg":150}}`
  - BE ánh xạ sang `batteryVoltage`/`packVoltage`, `packCurrent`, `currentPowerKw`, `batteryPercent`/`socPercent`, `bmsStatus`, `isDischarging` (`i_pack < -0.3`), `isCharging` (`i_pack > 0.3`), `mosTemp`, `ntcTemps`, `cellVoltages`, `cfg`.

#### 3C. Bộ lưu điện UPS (`SMART_UPS_PRO`, prefix `UPS`)
- **Downlink:** `{user}/{hwId}/sub/action` → `13` (`TURN_ON`) / `14` (`TURN_OFF`).
- **Uplink dự kiến:** `austec/{hwId}/telemetry` (`{"battery_percent":98,"battery_voltage":26.2,"is_discharging":false}`). *(Xem Bẫy #2 & #5 ở Phần 5 trước khi triển khai UPS thật!)*

---

### Nhóm 4: Camera AI ESP32-CAM RTSP (`camera` — `AI_CAMERA_360`)
- **`matchPrefixes`:** `WIFICAM`, `CAM`, `ESP32-CAM`, `CAMERA`, `OV2640` | **`excludePrefixes`:** `ocam`, `socket`, `smartsw`.
- **Downlink:** `{user}/{hwId}/sub/action` *(CHỈ dùng prefix của chủ/thành viên hợp lệ — không spam prefix demo; chỉ fallback `devices/{hwId}/camera/cmd` khi không tìm được user prefix)*.
- **Uplink:** `{user}/{hwId}/pub/action`, `{user}/{hwId}/pub/isonline`, legacy `devices/{hwId}/status`, `esp32/{hwId}/status`, `devices/{hwId}/camera/photo`, `esp32/{hwId}/photo`.

| `cmd` | REST `command` (Aliases) | BE → Mạch | ACK / Cơ chế | Timeout | Hành vi chốt |
| :---: | :--- | :--- | :--- | :---: | :--- |
| `13` | `STREAM_START` (`START_STREAM`, `13`) | `{"cmd":13,"flash_led":0\|1}` | `WEBHOOK_STREAM` | `5000ms` | `flash_led` tính động từ cài đặt đèn (mặc định `1` lúc `18:00–06:00` GMT+7). **Multi-Viewer RefCount**: chỉ tái dùng luồng khi có người xem khác **VÀ** MediaMTX đã bắn `on_publish` **VÀ** không có `forceDispatch`/`forceUpdateFlash`. Mobile auto-retry 3 lần (`4s → 6s → 8s`). |
| `14` | `STREAM_STOP` (`STOP_STREAM`, `14`) | `14` | `WEBHOOK_STREAM` | `5000ms` | Chỉ gửi khi người xem cuối rời phiên (hoặc quá TTL `5p`). Giữ Online, đặt `is_streaming=false`, `flash_led=0`. |
| `15` | `PLAYBACK_START` (`CAMERA_PLAYBACK_START`, `SD_PLAYBACK`, `15`) | `{"cmd":15,"date":"YYYY-MM-DD","anchor":"HH:mm","window_min":30}` | **`STRICT_2WAY_ACK`** | `6000ms` | Trả JSON chứa `files[]`, `date`, `anchor`; mạch đẩy RTSP vào `/raw_playback/{hwId}`. |
| `16` | `PLAYBACK_STOP` (`CAMERA_PLAYBACK_STOP`, `SD_PLAYBACK_STOP`, `16`) | `16` | `WEBHOOK_STREAM` | `5000ms` | Đóng file SD & dừng luồng `/raw_playback/{hwId}`, đặt `is_playback=false`. |
| — | `TAKE_SNAPSHOT` | `clientCaptured=true`: **KHÔNG gửi MQTT** | Audit only | — | Mobile chụp trực tiếp frame `<video>` WebRTC bằng Canvas → lưu `Pictures/Austec` + ghi `blackbox_logs`. |
| — | `RESET_FACTORY` | `RESET_FACTORY` | `RESET_FACTORY` / `99` | `3000ms` | Tự gửi trên `devices/{hwId}/camera/cmd` khi chủ sở hữu bấm Hủy ghép nối Camera. |

- **Đường ống MediaMTX (`backend/mediamtx/mediamtx.yml`):**
  - Live: `rtsp://<HOST>:8554/raw/{hwId}` → FFmpeg `libx264 ultrafast zerolatency 15fps` → `rtsp://127.0.0.1:8554/live/{hwId}` → WebRTC `<HOST>:8889/live/{hwId}` / HLS `:8888/live/{hwId}/index.m3u8`.
  - Playback: `rtsp://<HOST>:8554/raw_playback/{hwId}` → FFmpeg → `/playback/{hwId}` → WebRTC `<HOST>:8889/playback/{hwId}`.
  - REST lấy link: `GET /api/devices/:hardwareId/camera/stream` và `/camera/playback-stream`.
  - **Webhook chuẩn dùng cho MediaMTX:** `POST /api/devices/camera/media/hook/publish` & `/unpublish` *(KHÔNG dùng alias root `/api/media/hook/unpublish` trong `app.ts:313` vì alias đó đang set nhầm `is_online=false`!)*.

---

### Nhóm 5 & 6: Cảm biến môi trường (`environment`) & Thiết bị khác (`othersControl`)
- **`environment`** (`offlineTimeoutSec: 60`, không có lệnh điều khiển):
  - `Tempsensor` (`SENSOR_TEMP`): `austec/{hwId}/telemetry` → `{"temperature":29.3,"humidity":64.0}`
  - `O2sensor` (`SENSOR_O2`): `austec/{hwId}/telemetry` → `{"o2_percent":20.9}`
  - `Gassensor` (`SENSOR_GAS`): `austec/{hwId}/alarm` → `{"gas_ppm":420,"alert":true}`
  - `Flamsensor` (`SENSOR_FLAM`): `austec/{hwId}/alarm` → `{"fire_detected":true}`
  - *(Xem Bẫy #2 ở Phần 5 khi đưa mạch cảm biến thật vào chạy!)*
- **`othersControl`** (`OTHER_CONTROL_DEVICE`): Fallback mặc định khi không khớp prefix nào (`TURN_ON` → `1`, `TURN_OFF` → `2`).

---

## PHẦN 3: LUỒNG GHÉP NỐI, CHUYỂN QUYỀN, TỰ ĐỘNG HÓA & OTA

### 3.1. Các API Ghép nối, Xác thực & Chuyển quyền sở hữu
| Endpoint | Quyền / Bảo mật | Chức năng chính |
| :--- | :--- | :--- |
| `GET /api/protocols/catalog` | Public | Nguồn đồng bộ động `{ version, categories, devices }` cho Mobile App (`DeviceProvisioningCatalog.syncFromBackend`, cache 60s) và Web `/pair`. |
| `GET /api/dev/protocols/versions`<br>`POST /api/dev/protocols/versions` | Header `x-dev-pin` (`DEV_PROTOCOL_PIN`) | Xem & xuất bản phiên bản Protocol Registry mới vào bảng PostgreSQL `device_protocol_versions` → tự hot-reload RAM & EMQX subscriptions. |
| `GET /api/wifi/current` & `POST /api/wifi/verify` | Auth | Lấy `brokerIp`/`brokerPort` (từ `MQTT_PUBLIC_HOST` → `MQTT_BROKER_HOST` → `MQTT_BROKER_URL`) và kiểm tra mật khẩu Wi-Fi WPA2. |
| `GET /api/devices/hardware-online-check` | Auth | Kiểm tra mạch đã lên MQTT chưa (hỗ trợ bypass nếu `BLE_ONLY_BYPASS`). |
| `POST /api/devices/pair` | Auth | Gắn thiết bị vào tài khoản, kích hoạt bảo hành 2 năm, **XÓA SẠCH mọi `device_permissions` của chủ cũ** (`user_id <> $2`) và bắn WS `MEMBER_REVOKED` để chống rò rỉ quyền. |
| `DELETE /api/devices/:hardwareId` | Auth (+ **Step-Up OTP `UNPAIR_DEVICE`** với Owner) | Member: chỉ tự rời thiết bị. Owner/Admin: xóa hết quyền, reset `device_instances` & `device_inventory = 'IN_WAREHOUSE'`, gửi `RESET_FACTORY` nếu là Camera, bắn WS `DEVICE_DELETED`. |
| `POST /api/devices/:hardwareId/transfer/create`<br>`POST /api/devices/:hardwareId/transfer/cancel`<br>`POST /api/devices/transfer/claim` | Owner + **Step-Up OTP `TRANSFER_DEVICE`** / Auth (`otpCode`) | Tạo mã chuyển quyền 6 chữ số (TTL 15 phút) trong `device_ownership_transfers`; Claim chạy transaction đổi chủ nguyên tử. |

### 3.2. Tự động hóa & Bộ lập lịch trên Backend (Tất cả chạy Server-side theo GMT+7)
1. **Lịch trình thiết bị (`backend/src/services/automation-scheduler.service.ts`):** Quét mỗi `60s`, đọc `device_instances.current_properties->'schedules'` (`{ time: "HH:mm", action, enabled, days: boolean[7] }`), chống trùng bằng `lastExecutedMinute`, gọi `commandService.dispatchCommand(...)` với `actorRole: 'SYSTEM'`.
   - **QUY ƯỚC NGÀY TRONG TUẦN (LƯU Ý KHÁC BIỆT):**
     - `AutomationSchedulerService` (`schedules[].days`): **`0 = CN, 1 = T2, 2 = T3, 3 = T4, 4 = T5, 5 = T6, 6 = T7`**.
     - `Camera Flash Schedule` (`flash_schedules[].days`) & `Member Access Schedule` (`device_permissions.access_days`): **`0 = T2, 1 = T3, 2 = T4, 3 = T5, 4 = T6, 5 = T7, 6 = CN`**.
2. **Chốt số Công tơ hằng ngày (`mqtt.gateway.ts:225-268`):** Quét mỗi `30s`, đúng `23:59 GMT+7` gửi `cmd 4` cho toàn bộ công tơ, lưu `smart_meter_daily_logs`.
3. **Dọn dẹp người xem Stream (`command.service.ts:74-109`):** Quét mỗi `30s`, viewer không hoạt động quá `5 phút` bị xóa khỏi `activeStreamViewers`; khi về `0` tự bắn `8` (Công tơ) hoặc `14` (Camera).

### 3.3. Hiện trạng thực tế của Firmware OTA (Cần biết để không hiểu nhầm)
- **Đã có sẵn:** API quản lý release & chiến dịch (`GET/POST/DELETE /api/admin/firmware`, `GET /api/admin/ota/campaigns`, `POST /api/admin/ota/deploy`, `POST /api/admin/ota/retry/:id` có `requireStepUp('OTA_ADMIN')`), hàm `mqttGateway.publishOta(userId, hwId, json)` (topic `{user}/{hwId}/sub/ota`) và listener `{user}/{hwId}/pub/ota_progress` → WS `{ otaProgress }`.
- **Chưa nối hoàn chỉnh (Giai đoạn sau):** `DevicesRepository.createOtaCampaign()` hiện mới tạo bản ghi DB, **chưa gọi `mqttGateway.publishOta()`**; listener `pub/ota_progress` chưa update lại bảng `ota_device_records`; và các bản firmware hiện tại chưa tích hợp `HTTPUpdate.h` (lưu ý riêng ESP32-CAM AI-Thinker 4MB đang dùng phân vùng `Huge APP 3MB No OTA`, cần nâng lên ESP32-S3 8MB/16MB nếu muốn OTA).

---

## PHẦN 4: CẨM NANG THÊM THIẾT BỊ MỚI (AI-READY PLAYBOOK)

> Khi thêm thiết bị mới, thực hiện tuần tự đúng **4 Tầng** dưới đây. **KHÔNG chạm vào logic của 14 thiết bị cũ.**

### TẦNG 1: Protocol Registry (Nguồn cấu hình động trung tâm)

1. **`backend/src/modules/protocols/protocol-registry.seed.ts`** — `INITIAL_V1_DEVICES` (`L41-500`)
   - Thêm 1 object `DeviceProtocolDefinition` mới vào đúng 1 trong 6 `category` (`rollerDoor` | `lightSwitch` | `energyManage` | `camera` | `environment` | `othersControl`).
   - Khai báo đầy đủ: `id`, `modelCode`, `name`, `matchPrefixes` *(tránh trùng tiền tố với thiết bị đang bật!)*, `excludePrefixes`, `pairing` *(spread `UNIFIED_PAIRING_BLE` nếu theo chuẩn NUS)*, `control` (`downlinkTopic`, `uplinkTopic`, `ackMode`, `commands[]`, `offlineBle`), `uplinkEvents[]`.
   - **⚠️ QUAN TRỌNG VỀ POSTGRESQL:** Nếu bảng `device_protocol_versions` trên DB đã có bản ghi, `ProtocolRegistryService.init()` sẽ **nạp từ Postgres thay vì đọc lại file seed**! Sau khi sửa seed, **BẮT BUỘC** xuất bản phiên bản mới qua `POST /api/dev/protocols/versions` (header `x-dev-pin`) hoặc qua giao diện local `/protocol` để DB + RAM + EMQX subscriptions + Mobile App (`/api/protocols/catalog`) cùng nhận ngay thiết bị mới!
2. **`backend/src/modules/protocols/protocol-registry.service.ts`**
   - `CANONICAL_ALIASES` (`L327-347`): thêm alias nếu có tên lệnh chuẩn hóa mới.
   - `getDeviceClassification()` (`L607-666`): thêm nhánh `if (d.modelCode === '<NEW_MODEL_CODE>')` trả nhãn `deviceType` tiếng Việt và `defaultCustomName`.
   - `resolveCommandSpec()` (`L671-956`): **CHỈ cần thêm nhánh** `if (d.modelCode === '<NEW_MODEL_CODE>')` nếu lệnh cần dựng payload JSON động từ `params`/`currentProperties` (như Công tơ `cmd 9`, Camera `cmd 13/15`) hoặc ghi đè `ackMode` riêng cho 1 lệnh. Lệnh mã tĩnh đơn giản tự chạy từ seed!
3. **`web-admin/src/data/dev-protocol-registry.ts`** *(file local gitignored phục vụ `/protocol`)*
   - Đồng bộ cùng object vào `INITIAL_V1_DEVICES` (`L198-714`) để Dev Protocol Lab hiển thị & kiểm thử prefix chuẩn.

---

### TẦNG 2: Backend & Database (`backend/` & `database/`)

4. **`backend/src/services/command.service.ts`**
   - `dispatchCommand()` (`L135-702`) — *(lưu ý: tên hàm thật là `dispatchCommand`, KHÔNG phải `executeCommand`)*:
     - Fallback offline hardware prefixes (`L145-163`): bổ sung prefix dự phòng nếu cần.
     - Multi-Viewer RefCount (`L37, 357-471`): chỉ sửa `StreamKind` nếu thiết bị có luồng telemetry/video liên tục nhiều người xem.
     - Retry guard (`L501-546`): loại trừ các lệnh chạy lâu (kiểu học RF) khỏi cơ chế auto-retry `2.5s`.
     - **Post-ACK HotCache mutation (`L577-646`)**: thêm `else if (resolvedSpec?.device.modelCode === '<NEW_MODEL_CODE>')` để cập nhật ngay các trường trạng thái mới vào `updatedProperties`.
     - **JSON ACK parsing (`L667-684` & `CommandResponse` `L16-35`)**: nếu mạch trả dữ liệu cấu trúc trong gói ACK (giống `learnedRfId` hay `playbackData`), bóc tách vào `CommandResponse`.
5. **`backend/src/services/mqtt.gateway.ts`**
   - `handleIncomingMessage()` (`L541-1695`):
     - **Nếu dùng `austec/{hwId}/telemetry` hoặc `austec/{hwId}/alarm` (`L686-852`):** **BẮT BUỘC** thêm nhánh kiểm tra `regDev?.device.modelCode` / `category` ngay đầu Nhánh B.2 (xem Bẫy #2 ở Phần 5!).
     - **Nếu dùng `{user}/{hwId}/pub/action` (`L1074-1612`):** thêm nhánh `else if (regAct?.device.modelCode === '<NEW_MODEL_CODE>')` để parse mã lệnh/JSON uplink, lưu HotCache + PostgreSQL `device_instances.current_properties`, ghi `blackbox_logs` nếu là sự cố, gọi `this.onStateChangeCallback(hwId, nextState)` và `this.resolvePendingAck(...)`.
     - **Nếu dùng `{user}/{hwId}/onboard` kèm JSON cấu hình gốc (`L936-1020`):** thêm nhánh parse cấu hình mặc định (như Công tơ `cmd 9`).
     - **Nếu dùng topic uplink hoàn toàn mới (không thuộc A–D):** Nhánh E (`L1625-1694`, `findCustomUplinkMatch`) **tự động** gộp toàn bộ khóa JSON vào `current_properties` và phát WS `DEVICE_STATE_CHANGE`!
   - `publishAction()` (`L1712-1878`): kiểm tra nhánh `isStandardLegacyTemplate` (`L1761-1767, 1823-1855`) để chắc chắn thiết bị mới gửi đúng topic chuẩn `{user}/{hwId}/sub/action` và không bị bắn kèm topic legacy thừa.
6. **`backend/src/modules/devices/device-operations.controller.ts`**
   - `getMyDevices()` (`L263-275, 369-383`): bổ sung fallback phân loại nếu cần.
   - `controlDevice()` (`L869-1528`):
     - Step-Up OTP (`L1079-1093`): thêm `assertStepUpFromRequest(req, res, '<PURPOSE>')` nếu có lệnh nhạy cảm (và khai báo `<PURPOSE>` vào union `StepUpPurpose` tại **`backend/src/services/auth.service.ts:6-18`**).
     - Child-lock bypass `isStreamOnly` (`L1096-1103`): thêm các lệnh chỉ đọc/stream được phép chạy kể cả khi đang bật Khóa an toàn.
     - **⚠️ BẮT BUỘC — Post-ACK DB Persistence (`L1167-1448`) & WS Broadcast (`L1498-1518`):** THÊM nhánh `else if (resolvedModelCode === '<NEW_MODEL_CODE>')`! Nếu bỏ sót, code sẽ rơi vào nhánh `else` cuối (`L1413-1447`) và ghi đè nhầm `door_state` của Cửa cuốn!
   - `unpairDevice()` (`L749-758`): chỉ thêm lệnh MQTT factory reset nếu firmware hỗ trợ an toàn (như Camera).
   - Custom REST APIs: thêm `@Get('/:hardwareId/<custom-path>', authenticate)` nếu thiết bị cần biểu đồ/thống kê riêng (tương tự `getSmartMeterEnergyStats` `L1750-1833`).
7. **Các file Backend/DB bổ sung (khi có nhu cầu):**
   - **`backend/src/services/postgres.service.ts`**: thêm bảng lịch sử chuỗi thời gian trong `initTables()` (`L87-658`, giống `smart_meter_daily_logs` `L298-308`) + hàm truy vấn tương ứng.
   - **`backend/src/modules/blackbox/blackbox.repository.ts`** (`L148-156` & `L191-235`): cập nhật bộ lọc SQL & mapper category (hiện chỉ hardcode `SOCKET`, `CAMERA`, `ROLLER_DOOR` — thiết bị mới nếu không bổ sung sẽ hiện nhầm là `ROLLER_DOOR` ở màn Hộp đen Admin).
   - **`database/src/schemas/types.ts`** & **`schema-engine.ts`**: **Thường KHÔNG cần sửa** vì `currentProperties` là `Record<string, any>` động; chỉ sửa nếu thêm kiểu dữ liệu `PropertyDataType` (`L51`) hoặc `UIWidgetType` (`L52`) mới.

---

### TẦNG 3: Web Admin & Customer Web (`web-admin/`)

8. **`web-admin/src/customer/context/CustomerIoTContext.tsx`** — **⚠️ BẮT BUỘC** (file này KHÔNG tự gọi `/api/protocols/catalog`!):
   - `parseDeviceFromJson()` (`L423-720`): thêm nhận diện `hardwareId` prefix / `modelCode` và bóc tách các trường telemetry mới từ `currentProperties`.
   - WebSocket `DEVICE_STATE_CHANGE` handler (`L848-895`): ánh xạ các khóa trạng thái mới từ `msg.state`.
   - `sendCommand()` (`L1093-1395`): thêm chuẩn hóa tên lệnh / tham số / optimistic UI nếu cần.
9. **`web-admin/src/customer/types/device.ts`**:
   - `DeviceItem` (`L40-121`): thêm trường kiểu dữ liệu (hoặc đọc qua `currentProperties`).
   - `getDeviceStateSummary()` (`L204-250`): thêm chuỗi tóm tắt trạng thái tiếng Việt.
10. **UI Khách hàng trên Web:**
    - **`web-admin/src/customer/components/CompactDeviceCard.tsx`** (`L131-644`): thêm nhánh kiểm tra `is<NewDevice>` và nút điều khiển / chỉ số nhanh trên thẻ.
    - **`web-admin/src/customer/components/DeviceDetailWorkbench.tsx`** (`L69-1850`): thêm khối bảng điều khiển chi tiết, biểu đồ & form cài đặt cho thiết bị mới.
    - **`web-admin/src/customer/components/CustomerShell.tsx`** (`L616-689`): *(tùy chọn)* thêm icon & nút thao tác nhanh trên thanh tìm kiếm Ctrl+K.
    - **`web-admin/src/app/pair/page.tsx`** (`L106-177`): chỉ sửa `resolveOriginalFirmwareBleSpec` & `optionalServices` nếu thiết bị dùng BLE UUID khác chuẩn NUS.
11. **UI Quản trị viên (`/admin/devices`):**
    - **`web-admin/src/app/admin/devices/components/tabs/DeviceListTab.tsx`**: cập nhật `getDeviceTypeInfo` (`L117-160`), dropdown lọc (`L514-521`), và bảng điều khiển thử (`L1141-1207`) nếu muốn test trực tiếp từ Admin.
    - **`web-admin/src/app/admin/devices/firmware/page.tsx`**: thêm metadata vào `COMMERCIAL_MODELS` (`L148-448`) để quản lý phiên bản firmware/OTA.
    - Trên giao diện Admin `/admin/devices`, tạo danh mục tương ứng (`Nhóm sản phẩm → Loại thiết bị → Thuộc tính → Model thương mại`).

---

### TẦNG 4: Mobile App Flutter (`mobile-app/`)

12. **`mobile-app/lib/core/constants/device_provisioning_catalog.dart`** *(lưu ý đường dẫn là `core/constants/`, KHÔNG phải `core/services/`!)*
    - Thêm `DeviceProvisioningProfile` tĩnh dự phòng (`L175-482`) và đăng ký vào `allProfiles` (`L485-499`) để quét BLE hoạt động ngay cả khi điện thoại mất mạng chưa kịp đồng bộ `/api/protocols/catalog`.
    - Cập nhật `_canonicalAliases` (`L781-794`) & `resolveHttpTimeoutMs` (`L812-827`) nếu có tên lệnh mới hoặc lệnh cần chờ ACK lâu.
13. **`mobile-app/lib/core/models/device_model.dart`** (`L58-501`)
    - Thêm getter đọc `currentProperties` cho thuộc tính mới; cập nhật `stateSummary` và `toMap()`.
14. **`mobile-app/lib/core/services/iot_gateway_client.dart`**
    - `_parseDeviceFromJson()` (`L1276-1598`): bổ sung nhận diện fallback & bóc tách thuộc tính mới.
    - `_applyRealtimeStateUpdate()` (`L235-460`): xử lý gói WS `DEVICE_STATE_CHANGE` (tạo helper parser riêng nếu có nhiều `cmd` JSON như `applySmartMeterJsonPayload` `L1612-1745`).
    - `sendCommand()` (`L1825-2723`): bổ sung `supportsBleControl`, ánh xạ `beAction`, tham số `enrichedParams`, optimistic state, và nhánh BLE fallback (`L1970-2060`).
15. **`mobile-app/lib/core/services/ble_device_control_service.dart`** & **`ble_provisioning_service.dart`**
    - Nếu dùng chuẩn NUS `6E400001/02/03`: `sendDynamicOfflineCommand()` (`L119-379`) **tự chạy hoàn toàn**! Chỉ sửa khi thiết bị dùng BLE UUID khác chuẩn, cần chuẩn hóa `BT_MAC - 2`, hoặc cần stream BLE telemetry liên tục (như `startMeterBleTelemetry` `L381`).
16. **⚠️ CẬP NHẬT ĐỦ CẢ 4 ĐIỂM ĐIỀU HƯỚNG MÀN HÌNH + CÀI ĐẶT + LỊCH SỬ:**
    - **`mobile-app/lib/features/devices/screens/category_device_list_sheet.dart`**:
      - `_navigateToDetail()` (`L259-293`): điều hướng sang màn chi tiết mới *(đặt điều kiện kiểm tra TRƯỚC nhánh catch-all của `energyManage`!)*.
      - Card dispatcher (`L547-578`) & `_buildDeviceCard` (`L1188-1199`): thêm thẻ xem nhanh hoặc nút điều khiển mini.
    - **`mobile-app/lib/features/provisioning/screens/provisioning_screen.dart`**:
      - `onControlDevice` (`L1010-1036`): điều hướng nút *"Điều khiển thiết bị"* ngay sau khi ghép nối xong.
    - **`mobile-app/lib/features/devices/screens/device_management_center_screen.dart`**:
      - `_navigateToDetail` & filter chips (`L484-489`): đồng bộ điều hướng để không bị nhảy nhầm vào `DeviceDetailScreen` chung.
    - **`mobile-app/lib/features/devices/screens/device_detail_screen.dart`**:
      - `_buildCategorySpecificControls()` (`L284-296`): nếu dùng chung màn chi tiết (không tạo file riêng), thêm widget điều khiển tại đây. Nếu phức tạp, tạo màn riêng `mobile-app/lib/features/devices/screens/<new_device>_detail_screen.dart`.
    - **`mobile-app/lib/features/devices/screens/device_settings_screen.dart`**:
      - Thêm cờ `is<NewDevice>` (`L1325-1354`), card cài đặt riêng (`L1473-1680`), `_saveSettings()` (`L421-492`), và kiểm tra `_filteredModelProperties()` (`L2035-2059`) xem có cần ẩn `is_locked`/`is_child_lock` hay Lịch trình tự động không.
    - **`mobile-app/lib/features/devices/screens/device_history_screen.dart`**:
      - Nhánh kiểm tra subtype (`L111-113, 157-169, 192-199`) và bảng ánh xạ nhãn lịch sử (`L70-82`) để không hiển thị nhầm nhãn *"Mở cửa / Đóng cửa"*.

---

## PHẦN 5: CÁC "BẪY CODE" BẮT BUỘC PHẢI BIẾT KHI MỞ RỘNG

Những điểm này được phát hiện trực tiếp khi kiểm toán mã nguồn hiện tại — AI/kỹ sư đọc trước để tránh lỗi ngầm mất hàng giờ gỡ rối:

1. **Bẫy `device-operations.controller.ts:1413-1447` & `1499-1517` (Nhánh `else` Cửa cuốn):** Mọi thiết bị điều khiển xong nếu không có nhánh `else if (resolvedModelCode === ...)` sẽ rơi vào nhánh `else` cuối, tự ghi `door_state` vào DB và phát WS `{ door_state, open_state }` sai lệch.
2. **Bẫy `mqtt.gateway.ts:686-852` (Nhánh B.2 chặn `austec/{hwId}/telemetry`):** Nhánh B.2 bắt **toàn bộ** gói `austec/+/telemetry` trước Nhánh E (`findCustomUplinkMatch`) và ép mọi thiết bị không phải BMS thành cấu trúc Công tơ (`voltage`, `current`, `power`...) rồi `return;`. Do đó bất kỳ thiết bị mới nào (hoặc Cảm biến/UPS) dùng topic `austec/{hwId}/telemetry` **PHẢI thêm nhánh xử lý riêng trong B.2** (hoặc dùng topic uplink riêng để đi vào Nhánh E).
3. **Bẫy `isDownlinkTopic()` (`mqtt.gateway.ts:608-618`):** Mọi gói có `/sub/` bị drop trước khi parse, nên nhánh `isSubActionOnboard` ở dòng `930-936` không bao giờ chạy. Thiết bị bắt buộc phải báo onboard trên `{user}/{hwId}/onboard` hoặc `{user}/{hwId}/pub/isonline`.
4. **Bẫy PostgreSQL Seed Precedence:** Khi bảng `device_protocol_versions` đã có bản ghi, chỉ sửa `protocol-registry.seed.ts` rồi restart server sẽ **KHÔNG có tác dụng** — phải publish bản mới qua `POST /api/dev/protocols/versions`.
5. **Bẫy `energyManage` Catch-All trên Mobile:** Trong `category_device_list_sheet.dart:270-285`, `provisioning_screen.dart:1023-1030`, `device_settings_screen.dart:1344-1349`, mọi thiết bị thuộc `energyManage` (trừ BMS) đang bị định tuyến thẳng vào `SmartMetterDetailScreen` (khiến UPS thật hiện bị nhảy vào màn Công tơ). Khi thêm thiết bị mới thuộc `energyManage`, **BẮT BUỘC** đặt nhánh check `modelCode`/`hardwareId` **trước** nhánh `SmartMetter`!
6. **Bẫy lệch chỉ số thứ trong tuần (Day Index):**
   - `AutomationSchedulerService` (`schedules[].days`): `0 = CN .. 6 = T7`.
   - `Camera Flash` & `Member Access Schedule`: `0 = T2 .. 6 = CN`.
7. **Bẫy lệch tên cột bảng `notifications`:** Schema bảng dùng `(id SERIAL, target_user_id, message)` nhưng 3 chỗ gọi `INSERT` nội bộ (`mqtt.gateway.ts:831, 1310` và `automation-scheduler.service.ts:129`) đang ghi cột `user_id`/`body` (bị nuốt lỗi trong `catch`). Khi thêm cảnh báo mới cho thiết bị mới, hãy insert đúng schema `(title, message, target_role, target_user_id, type, category)` của `NotificationsRepository`!
8. **Bẫy 2 Webhook Unpublish của MediaMTX:** Luôn trỏ MediaMTX vào `/api/devices/camera/media/hook/publish` & `/unpublish` (`device-operations.controller.ts:1669-1744`), KHÔNG trỏ vào `/api/media/hook/unpublish` (`app.ts:313-339`, chỗ này đang set sai `is_online = false`).

---

## PHẦN 6: TEMPLATE JSON & MẪU PROMPT CHUẨN GỬI CHO AI

### 6.1. Skeleton `DeviceProtocolDefinition` (dán vào `protocol-registry.seed.ts`)
```ts
{
  id: 'door-curtain-pro',                    // unique kebab-case
  category: 'rollerDoor',                    // 1 trong 6 category cố định
  name: 'Rèm tự động Austec',
  modelCode: 'CURTAIN_AUTO_PRO',             // UPPER_SNAKE_CASE duy nhất
  description: 'Rèm tự động hỗ trợ kéo theo phần trăm 0–100%',
  matchPrefixes: ['CURTAIN', 'REM'],         // kiểm tra KHÔNG trùng thiết bị khác
  excludePrefixes: [],
  enabled: true,
  pairing: {
    ...UNIFIED_PAIRING_BLE,                  // NUS 6E400001/02/03 + onboard/{ssid}/{pass}/{userId}/{brokerIp}/{brokerPort}
    onlineVerifyMode: 'ONBOARD_AND_PING',    // hoặc TELEMETRY_WINDOW / STATUS_ONCE / BLE_ONLY_BYPASS
    offlineTimeoutSec: 30,
  },
  control: {
    downlinkTopic: '{user}/{hwId}/sub/action',
    uplinkTopic: '{user}/{hwId}/pub/action',
    ackMode: 'STRICT_2WAY_ACK',              // hoặc TELEMETRY_GUARD / WEBHOOK_STREAM / FIRE_AND_FORGET
    commands: [
      {
        canonicalAction: 'OPEN',
        label: 'Mở rèm',
        sendCode: '1',
        expectedAck: '1, 1/OK, {"cmd":1}',
        timeoutMs: 3500,
      },
      {
        canonicalAction: 'SET_PERCENT',
        label: 'Kéo theo %',
        sendCode: '{"cmd":10,"percent":50}',
        expectedAck: '10, {"cmd":10}',
        timeoutMs: 3500,
      },
    ],
    offlineBle: {
      supported: true,
      serviceUuid: '6E400001-B5A3-F393-E0A9-E50E24DCCA9E',
      writeCharUuid: '6E400002-B5A3-F393-E0A9-E50E24DCCA9E',
      notifyCharUuid: '6E400003-B5A3-F393-E0A9-E50E24DCCA9E',
      payloadTemplate: '{user}/{hwId}/action/{code}',
      expectedReplyTemplate: '{user}/{hwId}/action/{code}/OK',
    },
  },
  uplinkEvents: [
    {
      name: 'Trạng thái vị trí rèm',
      topic: '{user}/{hwId}/pub/action',
      samplePayload: '{"cmd":10,"percent":50}',
      description: 'Cập nhật phần trăm đóng mở hiện tại',
    },
  ],
}
```

### 6.2. Mẫu Prompt chuẩn gửi cho AI mỗi khi cần thêm thiết bị mới

```text
Hãy đọc duy nhất file `docs/DEVICE_PROTOCOL_AND_EXTENSION_GUIDE.md` và triển khai thêm thiết bị mới đầy đủ 4 tầng (Protocol Registry → Backend/DB → Web Admin/Customer Web → Mobile Flutter). TUYỆT ĐỐI KHÔNG chỉnh sửa làm ảnh hưởng các thiết bị cũ đã chốt.

Thông số thiết bị mới:
1. Tên thiết bị, modelCode & nhóm category (1 trong 6 nhóm cố định):
   [VD: Rèm tự động / CURTAIN_AUTO_PRO / rollerDoor]
2. Tiền tố Hardware ID (`matchPrefixes` & `excludePrefixes` nếu có):
   [VD: matchPrefixes: ["CURTAIN", "REM"], excludePrefixes: []]
3. Chuẩn ghép nối BLE / SoftAP & Online/Offline:
   [Theo chuẩn UNIFIED_PAIRING_BLE (NUS 6E400001/02/03, onboard/..., ping 295) hay khác?]
4. Bảng lệnh Downlink (BE -> Mạch) & ACK (Mạch -> BE):
   - Topic gửi / nhận: [Mặc định {user}/{hwId}/sub/action <-> pub/action]
   - Lệnh 1: [Tên hành động] -> gửi `...` -> ACK `...` (timeout ...ms, có cần Step-Up OTP không?)
   - Lệnh 2: [Tên hành động] -> gửi `...` -> ACK `...`
5. Gói Uplink chủ động / Telemetry / Cảnh báo (nếu có):
   - Topic: [...]
   - Mẫu JSON thực tế từ mạch: [...]
   - Có cần lưu bảng lịch sử thống kê riêng hay chỉ lưu `current_properties` + `blackbox_logs`?
6. Điều khiển BLE Offline khi mất Wi-Fi:
   [Có / Không; định dạng khung gửi RX & phản hồi TX]
7. Yêu cầu giao diện (Mobile App & Customer Web):
   - Thẻ nhanh & Màn chi tiết (dùng chung `device_detail_screen.dart` hay tách màn riêng?): [...]
   - Màn Cài đặt (có dùng Lịch trình tự động, Khóa an toàn, hay tham số đặc thù nào không?): [...]
   - Màn Lịch sử (nhãn hiển thị từng hành động / có tab biểu đồ riêng không?): [...]
```
