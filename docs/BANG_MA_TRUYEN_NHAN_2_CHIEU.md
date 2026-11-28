# Bảng Tổng Hợp Truyền Nhận & Ghép Nối Theo Firmware Gốc (Mobile / Web ↔ BE ↔ MQTT ↔ ESP32)

> Phạm vi tài liệu: Mô tả chính xác 100% cơ chế ghép nối (BLE / SoftAP) và giao tiếp MQTT giữa Backend/Mobile/Web với **toàn bộ firmware gốc** trong thư mục `firmware-original/` (không sử dụng mã `295`, không chỉnh sửa firmware gốc).

---

## 1. Bảng Ghép Nối BLE / SoftAP Theo Từng Thiết Bị (Firmware Gốc)

| Thiết bị | Định danh (`hardwareId`) | BLE Service UUID | BLE RX / TX UUID | Payload nạp qua BLE | SoftAP dự phòng (`192.168.4.1`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Cửa cuốn ECO (`CuaCuon`)** | `amtuong<6HEX>`, `WIFIRF_ECO*`, `cuacuon*` | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | RX: `6E400002-...`<br>TX: `6E400003-...` | `onboard/{ssid}/{pass}/{userId}/{brokerIp}/{port}` | `GET /?SSID=...&PASS=...&USER=...&IP=...&PORT=...` |
| **Cửa cuốn Trung tâm (`WIFIRF_TT`)** | `WIFIRF_TT*`, `WIFIRF-TT*`, `WIFRFTT*` | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | RX: `6E400002-...`<br>TX: `6E400003-...` | `onboard/{ssid}/{pass}/{userId}/{brokerIp}/{port}` | `GET /?SSID=...&PASS=...&USER=...&IP=...&PORT=...` |
| **Ổ cắm thông minh (`OCAM`)** | `ocam*`, `SMARTSW*`, `SW*` *(firmware mẫu: `ocam01`)* | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | RX: `6E400002-...`<br>TX: `6E400003-...` | `onboard/{ssid}/{pass}/{userId}/{brokerIp}/{port}`<br>*(EEPROM `OCAM/save.h` lưu `user` tối đa 32 ký tự → BE tự gửi kèm prefix 32 ký tự)* | `GET /?SSID=...&PASS=...&USER=...&IP=...&PORT=...` |
| **Camera AI (`ESP32-CAM`)** | `CAM<12HEX>` | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | Chung RX/TX: `BEA5C122-3D83-11ED-A261-0242AC120002` | `{ssid},{pass},{brokerIp}` | `POST /save` (`ssid`, `pass`, `mqtt`) |
| **Công tơ chống giật (`SmartMetter`)** | `smartmetter<12HEX>` | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | Chung RX/TX: `BEB5483E-36E1-4688-B7F5-EA07361B26A8` | `{ssid},{pass},{brokerIp},{port}` *(hỗ trợ cả JSON)* | `GET/POST /config?ssid=...&pass=...&server=...&port=...` |
| **Pin lưu trữ Lithium (`BMS`)** | `BMS<12HEX>` | `4FAFC201-1FB5-459E-8FCC-C5C9C331914B` | RX: `8258380B-1039-4733-9B81-22f431886882`<br>TX: `BEB5483E-36E1-4688-B7F5-EA07361B26A8` | `PAIR:{ssid},{pass}` *(firmware cố định `broker.emqx.io:1883`)* | Không có SoftAP (chỉ BLE) |

---

## 2. Bảng Truyền Nhận MQTT & Kiểm Tra Online/Offline (Firmware Gốc)

| Thiết bị | Chức năng | Mã BE gửi xuống | Topic gửi xuống (Downlink) | Phản hồi từ Firmware gốc (Uplink) | Topic phản hồi | Cơ chế BE xác định Online/Offline |
| :--- | :--- | :---: | :--- | :---: | :--- | :--- |
| **Cửa cuốn ECO (`CodeCuaCuonBLE`)** | Mở / Đóng / Dừng | `1` / `2` / `3` | `{user}/{hwId}/sub/action` | `1` / `2` / `3` *(và `4`/`5` cảm biến hành trình)* | `{user}/{hwId}/pub/action` | Nhận `{user}/{hwId}/onboard = "1"` lúc mới nối; ping `sub/isonline = "1"` → trả `"1"` trên `pub/isonline` (30s/lần) |
| **Cửa cuốn ECO** | Học RF / Xóa RF | `11` / `12` | `{user}/{hwId}/sub/action` | `11` / `12` *(timeout BE 10s)* | `{user}/{hwId}/pub/action` | Như trên |
| **Cửa cuốn Trung tâm (`WIFIRF_TT`)** | Mở / Đóng / Dừng | `1` / `2` / `3` | `{user}/{hwId}/sub/action` | `1`/`2`/`3` hoặc JSON `{"cmd":1}` | `{user}/{hwId}/pub/action` & `pub/status` | Không có `sub/isonline` & `/onboard`: giữ trạng thái theo `pub/action`, `pub/status`, `$SYS disconnected` |
| **Ổ cắm (`OCAM`)** | Bật / Tắt / Dừng / Học RF / Xóa RF | `13` / `14` / `3` / `11` / `12` | `{user}/{hwId}/sub/action` *(kèm prefix 32 ký tự cho EEPROM gốc)* | `13` / `14` / `3` / `11` / `12` | `{user}/{hwId}/pub/action` | Nhận `{user}/{hwId}/onboard = "1"` lúc mới nối; ping `sub/isonline = "1"` → trả `"1"` trên `pub/isonline` |
| **Công tơ (`SmartMetter`)** | Bật / Ngắt rơ-le / Reset lỗi / Chốt ngày / Giới hạn W | `13` / `14` / `0` / `20` / `{"power_limit":W}` | `austec/{hwId}/command` | Telemetry JSON mỗi 1s; báo động; chốt ngày | `austec/{hwId}/telemetry`, `alarm`, `daily_report` | Dựa trên gói `telemetry` 1s/lần: quá **25 giây** không có telemetry → `OFFLINE` |
| **Pin lưu trữ (`BMS`)** | Đổi hóa chất / Tham số / Xóa log | `SET_LFP`, `SET_LIION`, `SET_LTO`, `CFG:...`, `CLEAR_LOG` | `austec/{hwId}/command` | Telemetry JSON mỗi 1s | `austec/{hwId}/telemetry` | Dựa trên gói `telemetry` 1s/lần: quá **25 giây** không có telemetry → `OFFLINE` |
| **Camera AI (`ESP32-CAM`)** | Bật / Dừng stream / Đổi MediaMTX / Factory Reset | `13` / `14` / `rtsp:{host}:{port}` / `RESET_FACTORY` | `devices/{hwId}/camera/cmd` | `"ONLINE"` khi boot/reconnect; JPEG snapshot; RTSP PUSH lên MediaMTX | `devices/{hwId}/status`, `devices/{hwId}/camera/photo` | Dựa trên gói `status = "ONLINE"`, frame ảnh, MediaMTX hook và `$SYS disconnected` |
