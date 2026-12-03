# TÀI LIỆU CHỐT GIAO THỨC THIẾT BỊ & CẨM NANG MỞ RỘNG THIẾT BỊ MỚI (AUSTEC IoT PLATFORM)

> **Trạng thái:** CHỐT CHUẨN PRODUCTION (Freeze v2.17.4 — `commit 0453238`)
> **Mục đích tài liệu:**
> 1. Chốt cứng toàn bộ giao thức giao tiếp **Firmware ESP32 ↔ Backend Node.js ↔ Mobile App Flutter ↔ MediaMTX** cho tất cả nhóm thiết bị đã hoàn thiện — **KHÔNG sửa đổi phá vỡ ngược** các mục đã chốt dưới đây.
> 2. Làm **nguồn chân lý duy nhất (Single Source of Truth)** để sau này khi cần thêm thiết bị mới (chỉ cần cung cấp tiền tố mã mạch, bộ mã lệnh, gói telemetry & hành vi UI), kỹ sư hoặc AI chỉ cần đọc **duy nhất file này** để triển khai chính xác mà không cần quét lại toàn bộ codebase.

---

## PHẦN 1: QUY CHUẨN CHUNG TOÀN HỆ THỐNG (ÁP DỤNG MỌI THIẾT BỊ)

### 1.1. Quy trình ghép nối BLE Onboarding (Chuẩn thống nhất)

Tất cả thiết bị Austec dùng chung dịch vụ **Nordic UART BLE GATT**:

| Thông số | Giá trị cố định |
|---|---|
| Service UUID | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` |
| RX Characteristic (App → Mạch, Write) | `6E400002-B5A3-F393-E0A9-E50E24DCCA9E` |
| TX Characteristic (Mạch → App, Notify) | `6E400003-B5A3-F393-E0A9-E50E24DCCA9E` |
| SoftAP Dự phòng (nếu không có BLE) | `GET http://192.168.4.1/?SSID={ssid}&PASS={pass}&USER={userId}&IP={brokerIp}&PORT={brokerPort}` |

**Luồng bắt tay 4 bước chuẩn:**
1. **App → Mạch (BLE RX `6E400002`)**:
   ```text
   onboard/{ssid}/{pass}/{userId}/{brokerIp}/{brokerPort}
   ```
   *Ví dụ:* `onboard/Minzy coffee/12345678/USR-330967/mqtt.austec.vn/1883`
2. **Mạch → App (BLE TX `6E400003`)**:
   - Mạch lưu Wi-Fi + UserId + Broker vào NVS/EEPROM, sau đó **phản hồi chuỗi chứa đúng `{hwId}`** (ví dụ: `WIFICAM704BCA465690` hoặc `OK:WIFICAM704BCA465690`).
   - App nhận chuỗi chứa `{hwId}` → xác nhận truyền cấu hình BLE thành công.
3. **Mạch khởi động lại**:
   - Mạch chờ **2–3 giây** để gói BLE Notify truyền hết → gọi `ESP.restart()`.
4. **Mạch kết nối MQTT Broker**:
   - Kết nối tới `{brokerIp}:{brokerPort}` với **`ClientID = {hwId}`**, `KeepAlive = 15s`, LWT topic `{user}/{hwId}/pub/isonline` payload `0`.
   - Gửi gói xác nhận Online: publish `295` lên `{user}/{hwId}/pub/isonline` (riêng `SmartMetter` có thể đẩy thêm gói `cmd: 9` chứa 4 ngưỡng mặc định lên `{user}/{hwId}/pub/action`).
   - Khi thiết bị được ghép nối lại bởi chủ mới, Backend **tự thu hồi toàn bộ `device_permissions` cũ** của chủ cũ để chống rò rỉ quyền.

---

### 1.2. Quy ước Topic MQTT & Trạng thái Online/Offline

| Vai trò | Topic chuẩn | Payload chuẩn |
|---|---|---|
| Điều khiển xuống mạch (Downlink) | `{user}/{hwId}/sub/action` | Mã lệnh số (`1`, `2`, `13`, `14`...) hoặc JSON (`{"cmd":...}`) |
| Mạch phản hồi ACK / Sự kiện (Uplink) | `{user}/{hwId}/pub/action` | Phản hồi đúng mã lệnh hoặc JSON `{"cmd":...}` |
| Hỏi trạng thái sống (Downlink) | `{user}/{hwId}/sub/isonline` | `295` |
| Trả lời sống / LWT Offline (Uplink) | `{user}/{hwId}/pub/isonline` | `295` (Online) / `0` (LWT Offline) |
| Telemetry riêng (BMS / UPS / Cảm biến) | `austec/{hwId}/telemetry` | JSON định kỳ |
| Cảnh báo khẩn (Gas / Cháy) | `austec/{hwId}/alarm` | JSON sự cố |
| EMQX Broker sự kiện kết nối (Private EMQX) | `$SYS/brokers/+/clients/+/connected` & `disconnected` | Tự động đánh dấu Online/Offline realtime không cần ping định kỳ |

**Cơ chế kiểm tra Online/Offline (`onlineVerifyMode`):**
- `ONBOARD_AND_PING` (mặc định cho Cửa cuốn, Ổ cắm, Camera, Công tơ):
  - Khi chạy trên **EMQX riêng (Private Server)**: bật chế độ `$SYS` realtime + LWT (`0`) + hỏi chủ động `295` khi user mở app/kéo refresh (không spam ping định kỳ).
  - Khi chạy trên EMQX public: dùng hysteresis 2 nhịp trượt liên tiếp mới hạ Offline để chống nhảy trạng thái giả.
  - Khi gửi lệnh thường timeout lần 1: Backend tự động **retry thêm 1 lần** (`2.5s`) rồi hỏi sống `295` xác minh trước khi hạ Offline.
- `TELEMETRY_WINDOW`: Dựa trên `lastHeartbeat` trong cửa sổ `offlineTimeoutSec` (thường 25–60s).
- `STATUS_ONCE` / `BLE_ONLY_BYPASS`: Dành cho thiết bị đặc thù không ping MQTT.

---

### 1.3. Quy chuẩn Điều khiển Offline qua Bluetooth BLE (khi mất Wi-Fi)

- Áp dụng cho: **Cửa cuốn, Ổ cắm, Công tơ, BMS, UPS, Cảm biến** (**KHÔNG** áp dụng cho Camera).
- MTU BLE hỗ trợ tối đa **512 bytes**.
- **Lệnh đơn:**
  - App → Mạch (RX `6E400002`): `{user}/{hwId}/action/{code}`
  - Mạch → App (TX `6E400003`): `{user}/{hwId}/action/{code}/OK`
- **Lệnh có kèm JSON (ví dụ Công tơ cmd 4, 5, 7, 9):**
  - App → Mạch: `{user}/{hwId}/action/{code}/{json}`
  - Mạch → App: `{user}/{hwId}/action/{code}/OK/{json}` (JSON luôn chứa trường `"cmd"`).

---

## PHẦN 2: BẢNG CHỐT GIAO THỨC TỪNG NHÓM THIẾT BỊ (6 NHÓM CỐ ĐỊNH)

Hệ thống chia cố định đúng **6 `category`**:
`rollerDoor` | `lightSwitch` | `energyManage` | `camera` | `environment` | `othersControl`

### Nhóm 1: Cửa cuốn & Cửa tự động (`category: 'rollerDoor'`)

| Model | `modelCode` | Tiền tố nhận diện (`matchPrefixes`) | Tay cầm RF |
|---|---|---|---|
| Cửa cuốn trung tâm | `DOOR_HUB_WIFRFTT` | `cuacuon`, `WIFIRF-TT`, `WIFIRF_TT`, `WIFIRFTT`, `WIFRFTT`, `WIFRF_TT`, `WIFRF-TT`, `vvcucuon`, `AT-DOOR` | Có (`cmd 11/12`) |
| Cửa cuốn âm tường | `DOOR_INWALL_ECO` | `amtuong`, `WIFIRF-ECO`, `WIFIRF_ECO`, `WIFIRFECO`, `WIFRF_ECO`, `WIFRF-ECO`, `WIFRFECO`, `vvamtuong` | Không |
| Cửa kính lùa | `DOOR_GLSDOOR` | `Glsdoor` | Không |
| Cửa tay quay | `DOOR_ROLLDOOR` | `Rolldoor` | Không |

**Bảng lệnh (`STRICT_2WAY_ACK`):**
| Hành động (`canonicalAction`) | BE → Mạch (`sub/action`) | Mạch → BE (`pub/action`) | Ghi chú |
|---|---|---|---|
| `OPEN` | `1` | `1` / `1/OK` / `{"cmd":1}` | Kích rơ-le lên |
| `CLOSE` | `2` | `2` / `2/OK` / `{"cmd":2}` | Kích rơ-le xuống |
| `STOP` | `3` | `3` / `3/OK` / `{"cmd":3}` | Dừng khẩn cấp |
| `REVERSE_DIRECTION` | `6` | `6` / `6/OK` / `{"cmd":6}` | Đảo chiều động cơ Lên ↔ Xuống |
| `RF_SETUP` (chỉ trung tâm) | `{"cmd":11}` | `{"cmd":11,"rfId":"..."}` | Timeout `10s` |
| `RF_CLEAR` (chỉ trung tâm) | `{"cmd":12,"rfId":"<id>"}` hoặc `{"cmd":12,"rfId":12}` | `{"cmd":12,"rfId":...}` | `12` = xóa hết, `<id>` = xóa 1 tay |
| Sự kiện hành trình (Uplink) | — | `4` (Mở hết 100%) / `5` (Đóng kín 0%) | Cập nhật `open_state` & `position_percent` |

*Lưu ý đặc biệt:* Khóa an toàn (`TOGGLE_CHILD_LOCK`) trên Cửa cuốn xử lý ở tầng Server/App (chỉ Chủ sở hữu bật/tắt), không bắn lệnh MQTT xuống mạch.

---

### Nhóm 2: Ổ cắm & Công tắc thông minh (`category: 'lightSwitch'`)

- **`modelCode`**: `SMART_SOCKET_SW`
- **`matchPrefixes`**: `ocam`, `SmartSW`, `SW`, `socket`
- **Chế độ ACK**: `STRICT_2WAY_ACK`
- **Bảng lệnh:**
  - `TURN_ON`: gửi `13` ↔ ACK `13` (`is_relay_on = true`)
  - `TURN_OFF`: gửi `14` ↔ ACK `14` (`is_relay_on = false`)
  - `STOP`: gửi `3` ↔ ACK `3`
  - `RF_SETUP`: `{"cmd":11}` / `RF_CLEAR`: `{"cmd":12,"rfId":12}`
- **Cài đặt:** Ẩn 2 thuộc tính khóa (`is_locked`, `is_child_lock`).

---

### Nhóm 3: Quản lý năng lượng (`category: 'energyManage'`)

#### 3A. Công tơ điện tử chống giật (`SmartMetter`) — CHỐT CHÍNH THỨC `cmd 1–9`
- **`modelCode`**: `SMART_METER_PRO`
- **`matchPrefixes`**: `SmartMetter`, `SmartMeter`, `congto`
- **Onboard:** Mạch đẩy `{"cmd":9,"max_voltage":250,"min_voltage":180,"max_current":30,"max_power":5000}` → BE lưu thành 4 ngưỡng đang áp dụng **VÀ** 4 giá trị mặc định cố định (`default_*`).
- **Bảng lệnh đầy đủ:**

| `cmd` | `canonicalAction` | BE → Mạch | Mạch → BE | Xử lý đặc biệt |
|---|---|---|---|---|
| `1` | `TURN_ON` | `1` | `1` / `{"cmd":1}` | Đóng rơ-le (`is_meter_on = true`) |
| `2` | `TURN_OFF` | `2` | `2` / `{"cmd":2}` | Ngắt rơ-le (`is_meter_on = false`) |
| `3` | `RESET` | `3` | `3` / `{"cmd":3}` | **Bắt buộc Step-Up OTP**; khôi phục 4 ngưỡng về `default_*` |
| `4` | `DAILY_CLOSING` | `4` | `{"cmd":4,"daily_kwh":100}` | BE tự gọi 23h59 hằng ngày; lưu bảng `smart_meter_daily_logs` |
| `5` | *(Uplink sự cố)* | — | `{"cmd":5,"err_voltage":-1,"err_current":6.12,"err_power":-1,"leak_current":0}` | `-1` = không lỗi, `>=0` = giá trị lỗi; `leak_current`: `0/1`. BE tự chuyển OFF & bật banner đỏ |
| `6` | `ACK_FAULT` | `6` | `6` / `{"cmd":6}` | Xác nhận đã xem cảnh báo lỗi `cmd 5` |
| `7` | `START_TELEMETRY` | `7` | Liên tục `{"cmd":7,"now_voltage":...,"now_current":...,"now_power":...,"total_kwh":...}` | Có **Multi-Viewer RefCount**: người đầu vào mới gửi `7` |
| `8` | `STOP_TELEMETRY` | `8` | `8` / `{"cmd":8}` | Có **Multi-Viewer RefCount**: người cuối thoát mới gửi `8` |
| `9` | `CONFIG_METER_LIMITS` | `{"cmd":9,"max_voltage":...,"min_voltage":...,"max_current":...,"max_power":...}` | Trả nguyên JSON `cmd 9` | Cập nhật 4 ngưỡng bảo vệ |

- **UI/Settings:** Màn chi tiết ẩn thẻ tóm tắt ngưỡng (chỉnh trong Cài đặt); Cài đặt ẩn `is_locked` & `is_child_lock`; Lịch sử có 2 Tab (Biểu đồ tiêu thụ Ngày/Tháng/3 Năm từ `smart_meter_daily_logs` + Bảng sự cố).

#### 3B. Pin Lithium BMS 16S (`SMART_BMS_PRO`, prefix `BMS`)
- Downlink `{user}/{hwId}/sub/action`: `SET_LFP | SET_LIION | SET_LTO`, `CFG:COV=...,CUV=...,CHG=...,DSG=...`, `CLEAR_LOG`.
- Uplink telemetry 1s/lần tại `austec/{hwId}/telemetry`: `v_pack`, `i_pack`, `p_kw`, `soc`, `t_mos`, `t_ntc[]`, `cells[16]`, `cfg{}`.

#### 3C. Bộ lưu điện UPS (`SMART_UPS_PRO`, prefix `UPS`)
- Downlink: `13` (ON) / `14` (OFF). Uplink `austec/{hwId}/telemetry`: `battery_percent`, `battery_voltage`, `is_discharging`.

---

### Nhóm 4: Camera AI ESP32-CAM RTSP (`category: 'camera'`) — CHỐT CHÍNH THỨC

- **`modelCode`**: `AI_CAMERA_360`
- **`matchPrefixes`**: `WIFICAM`, `CAM`, `ESP32-CAM`, `CAMERA`, `OV2640`
- **`excludePrefixes`**: `ocam`, `socket`, `smartsw`
- **Chế độ ACK**: `WEBHOOK_STREAM` (không gửi `rtsp:...` thừa, không spam prefix rác)

#### 4A. Bảng lệnh MQTT (`{user}/{hwId}/sub/action` ↔ `pub/action`)
| `cmd` | `canonicalAction` | BE → Mạch | Mạch → BE | Cơ chế xử lý chốt |
|---|---|---|---|---|
| `13` | `STREAM_START` | `{"cmd":13,"flash_led":0}` hoặc `{"cmd":13,"flash_led":1}` | `{"cmd":13,"flash_led":0\|1}` / `13` | `flash_led` tính động từ cài đặt đèn Flash (mặc định tự bật `18:00–06:00` VN). Có **Multi-Viewer RefCount** (chỉ tái dùng luồng khi có *người xem khác* VÀ MediaMTX `on_publish` đã xác nhận đang phát) + Mobile **auto-retry 3 lần** (`4s → 10s → 18s`) với `forceDispatch: true`. |
| `14` | `STREAM_STOP` | `14` | `14` | Chỉ gửi khi người xem cuối cùng rời khỏi phiên; giữ Online, đặt `is_streaming=false`, `flash_led=0`. |
| `15` | `PLAYBACK_START` | `{"cmd":15,"date":"YYYY-MM-DD","anchor":"HH:mm","window_min":30}` | `{"cmd":15,"date":"...","files":[...]}` | Mạch tìm đoạn video thẻ SD quanh mốc `anchor ± 30p` và đẩy RTSP lên `/raw_playback/{hwId}`. |
| `16` | `PLAYBACK_STOP` | `16` | `16` | Mạch đóng file thẻ SD & TEARDOWN luồng `/raw_playback/{hwId}`. |
| `RESET_FACTORY` | `RESET_FACTORY` | `RESET_FACTORY` | `99` / `RESET_FACTORY` | Xóa NVS & reboot về BLE/AP. |

#### 4B. Luồng MediaMTX (`backend/mediamtx/mediamtx.yml`)
| Mục đích | Mạch ESP32 PUSH RTSP (MJPEG) | MediaMTX FFmpeg transcode (H.264 Low-Latency) | Mobile / Web xem (WebRTC / HLS) | Webhook về Backend |
|---|---|---|---|---|
| **Xem trực tiếp (`cmd 13`)** | `rtsp://<MEDIA_HOST>:8554/raw/{hwId}` | → `rtsp://127.0.0.1:8554/live/{hwId}` | `http(s)://<MEDIA_HOST>:8889/live/{hwId}` | `/api/devices/camera/media/hook/publish?path=live/{hwId}` |
| **Xem lại SD (`cmd 15`)** | `rtsp://<MEDIA_HOST>:8554/raw_playback/{hwId}` | → `rtsp://127.0.0.1:8554/playback/{hwId}` | `http(s)://<MEDIA_HOST>:8889/playback/{hwId}` | `/api/devices/camera/media/hook/publish?path=playback/{hwId}` |

- **Chụp màn hình:** Chụp trực tiếp frame từ `<video>` WebRTC (`canvas.toDataURL`) → lưu vào thư viện ảnh máy (`Pictures/Austec` qua `MainActivity.kt` `MediaStore`) + gọi `TAKE_SNAPSHOT` với `clientCaptured: true` để chỉ ghi lịch sử `blackbox_logs` (không bắn MQTT thừa xuống mạch).
- **Lịch sử 2 Tab:** Tab 0 xoay ngang toàn màn hình (thanh trượt 24h liên tục + 5 nút `-1' / -10s / Dừng-Phát / +10s / +1'` + bộ đệm phiên tạm 64MB tự xóa sạch khi thoát); Tab 1 dọc (lịch sử xem từng thành viên lọc theo thời gian chuẩn `UTC+7`).
- **Cài đặt Camera:** Chỉ hiển thị Đèn Flash + Phân quyền + Giới hạn truy cập; ẩn Lịch trình tự động, Khóa chốt an toàn, Khóa phím trẻ em.

---

### Nhóm 5 & 6: Cảm biến môi trường (`environment`) & Thiết bị khác (`othersControl`)
- **`environment`**: `Tempsensor` (`SENSOR_TEMP`), `Gassensor` (`SENSOR_GAS`), `O2sensor` (`SENSOR_O2`), `Flamsensor` (`SENSOR_FLAM`). Đẩy telemetry tại `austec/{hwId}/telemetry` hoặc cảnh báo tại `austec/{hwId}/alarm`.
- **`othersControl`**: `OTHER_CONTROL_DEVICE` (fallback khi không khớp prefix nào, lệnh `1`/`2`).

---

## PHẦN 3: CẨM NANG THÊM THIẾT BỊ MỚI (AI-READY PLAYBOOK)

> Khi muốn thêm một dòng thiết bị mới (ví dụ: *Khóa cửa thông minh `SMARTLOCK`*, *Rèm tự động `CURTAIN`*, *Cảm biến cửa `DOORSENSOR`*), chỉ cần thực hiện đúng **Checklist 2 tầng (Backend → Mobile)** sau đây. **Không sửa code của các nhóm đã chốt ở Phần 2.**

### Bước 1: Đăng ký trong Protocol Registry (Nguồn cấu hình động trung tâm)
1. **`backend/src/modules/protocols/protocol-registry.seed.ts`**:
   - Thêm 1 object `DeviceProtocolDefinition` mới vào mảng `INITIAL_V1_DEVICES` đúng nhóm `category` (`rollerDoor` | `lightSwitch` | `energyManage` | `camera` | `environment` | `othersControl`).
   - Khai báo đầy đủ: `id`, `category`, `name`, `modelCode`, `matchPrefixes`, `excludePrefixes`, `pairing` (kế thừa `UNIFIED_PAIRING_BLE` trừ khi khác chuẩn), `control.commands[]`, `control.offlineBle`, `uplinkEvents[]`.
   - *(Nếu dùng công cụ local `/protocol`)*: đồng bộ định nghĩa tương tự vào `web-admin/src/data/dev-protocol-registry.ts` (file local gitignored) và bấm xác nhận nâng phiên bản Registry trên DB (hoặc restart nếu seed mới).

### Bước 2: Xử lý Logic Điều Khiển & Dữ Liệu Uplink trên Backend
2. **`backend/src/services/command.service.ts`**:
   - Trong `executeCommand(...)`:
     - Nếu lệnh cần **đóng gói JSON động** từ `req.params` (như `cmd 9` công tơ hay `cmd 15` camera): bổ sung nhánh `else if (resolvedSpec?.device.modelCode === '<NEW_MODEL_CODE>')` để format `actionCode`.
     - Nếu lệnh cần **cập nhật `updatedProperties`** vào HotCache sau khi ACK thành công (ví dụ `is_curtain_open`, `target_percent`, `lock_state`): bổ sung vào phần cập nhật `updatedProperties` (khoảng dòng 540–605).
     - Nếu lệnh cần **Multi-Viewer RefCount** (ví dụ stream dữ liệu liên tục): bổ sung vào khối `streamKind`.
     - Nếu lệnh nhạy cảm cần **Step-Up OTP** (như Reset/Mở khóa khẩn cấp): kiểm tra thêm ở `device-operations.controller.ts` chỗ gọi `assertStepUpFromRequest(...)`.
3. **`backend/src/services/mqtt.gateway.ts`**:
   - Trong hàm nhận gói MQTT Uplink (`handleIncomingMessage` / xử lý `pub/action`, `telemetry`, `alarm`):
     - Nếu mạch có gói **Uplink tự phát** (cảnh báo, telemetry JSON, trạng thái hành trình mới): parse JSON payload, gộp vào `current_properties` trong HotCache + PostgreSQL `device_instances`, và gọi `this.onStateChangeCallback(hwId, nextState)` để đẩy WebSocket realtime lên App.
     - Nếu cần lưu lịch sử thống kê dài hạn (như biểu đồ điện năng): tạo bảng phụ tương tự `smart_meter_daily_logs` trong `postgres.service.ts` / `device-operations.controller.ts`.
   - Trong `publishAction(...)`: kiểm tra phân loại thiết bị bằng `regDev.modelCode` / `regDev.category` — giữ nguyên topic `{user}/{hwId}/sub/action` theo chuẩn mới, không thêm prefix rác.
4. **`backend/src/modules/devices/device-operations.controller.ts`**:
   - Trong `getMyDevices`: kiểm tra nhánh fallback phân loại `hwLower` (nếu Registry chưa khớp) để trả đúng `category`, `modelCode`, `modelName`.
   - Nếu thiết bị cần endpoint REST riêng (ví dụ thống kê biểu đồ, cài đặt đặc thù): thêm `@Get('/:hardwareId/<custom-endpoint>', authenticate)`.

### Bước 3: Tích Hợp Giao Diện & Điều Khiển trên Mobile App (Flutter)
5. **`mobile-app/lib/core/models/device_model.dart`**:
   - Thêm getter đọc `currentProperties` cho các thuộc tính mới của thiết bị (ví dụ `double get curtainPercent`, `bool get isDoorOpen`).
6. **`mobile-app/lib/core/services/device_provisioning_catalog.dart`**:
   - Đảm bảo prefix mới tự động nhận diện từ `/api/protocols/active` (đã đồng bộ động từ Bước 1) và khai báo fallback icon/tên mặc định nếu máy đang offline lúc quét BLE.
7. **`mobile-app/lib/core/services/iot_gateway_client.dart`**:
   - Trong `sendCommand(...)`: bổ sung định dạng BLE Offline (`trySendBleFallback`) nếu thiết bị mới có payload JSON khi điều khiển mất Wi-Fi.
   - Trong `fetchDevicesFromBackend(...)`: xác nhận ánh xạ `category` & `modelCode` khớp với Backend.
8. **Giao diện Chi tiết, Cài đặt & Lịch sử**:
   - **Màn chi tiết**:
     - Nếu thiết bị đơn giản: thêm nhánh trong `device_detail_screen.dart` (`_build<NewDevice>DetailedControls()`).
     - Nếu thiết bị phức tạp (nhiều biểu đồ/trực quan hóa riêng như SmartMetter hoặc RollerDoor): tạo file riêng `mobile-app/lib/features/devices/screens/<new_device>_detail_screen.dart` và điều hướng từ màn hình chính/danh sách thiết bị.
   - **Màn cài đặt (`device_settings_screen.dart`)**:
     - Thêm cờ `final is<NewDevice> = ...` trong `build()`.
     - Thêm card cài đặt riêng (nếu có), quyết định có ẩn `"LỊCH TRÌNH TỰ ĐỘNG"` hoặc 2 khóa `_filteredModelProperties()` hay không.
   - **Màn lịch sử (`device_history_screen.dart`)**:
     - Ánh xạ đúng tên hành động (`actionType` → nhãn tiếng Việt + màu + icon) để không bị rơi vào nhãn mặc định *"Mở cửa / Đóng cửa"*.

---

### Mẫu Prompt chuẩn để bạn gửi cho AI khi thêm thiết bị mới sau này

Bạn chỉ cần copy mẫu dưới đây, điền thông tin mạch mới và nhắc AI đọc file `docs/DEVICE_PROTOCOL_AND_EXTENSION_GUIDE.md`:

```text
Đọc file docs/DEVICE_PROTOCOL_AND_EXTENSION_GUIDE.md và thêm thiết bị mới vào hệ thống (không đụng sửa các thiết bị cũ đã chốt):
1. Tên thiết bị & Nhóm category: [VD: Rèm tự động / rollerDoor]
2. Tiền tố Hardware ID (matchPrefixes): [VD: CURTAIN, REM]
3. Ghép nối BLE & Online/Offline: [Theo chuẩn chung UNIFIED_PAIRING_BLE hay khác?]
4. Danh sách mã lệnh Downlink (BE -> Mạch) & ACK (Mạch -> BE):
   - [VD: Mở rèm: gửi 1 -> ACK 1]
   - [VD: Kéo đến %: gửi {"cmd":10,"percent":50} -> ACK {"cmd":10,"percent":50}]
5. Gói Uplink / Telemetry / Cảnh báo (nếu có): [Topic & mẫu JSON]
6. Điều khiển BLE Offline khi mất Wi-Fi: [Có / Không, định dạng chuỗi]
7. Yêu cầu giao diện Chi tiết, Cài đặt (có cần lịch trình/khóa không?) và Lịch sử trên Mobile App: [...]
```
