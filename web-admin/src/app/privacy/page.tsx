import React from "react";
import Link from "next/link";
import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Chính sách Bảo mật | Austec Green Technology",
  description: "Chính sách bảo mật thông tin người dùng cho ứng dụng di động và nền tảng IoT Austec Green Technology.",
};

export default function PrivacyPolicyPage() {
  return (
    <div className="h-screen w-screen overflow-y-auto bg-slate-50 text-slate-900">
      <div className="max-w-3xl mx-auto px-5 py-10">
        <header className="border-b border-slate-200 pb-6 mb-8">
          <p className="text-xs font-semibold uppercase tracking-wider text-blue-600">
            Austec Green Technology
          </p>
          <h1 className="text-3xl font-bold mt-2 text-slate-950">
            Chính sách Bảo mật (Privacy Policy)
          </h1>
          <p className="text-sm text-slate-500 mt-2">
            Hiệu lực từ: 04/12/2026 • Áp dụng cho ứng dụng di động Austec Green Technology (iOS &amp; Android) và cổng web khách hàng.
          </p>
        </header>

        <article className="space-y-6 text-[15px] leading-7 text-slate-700">
          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">1. Dữ liệu chúng tôi thu thập</h2>
            <ul className="list-disc pl-6 space-y-1.5">
              <li><strong>Thông tin tài khoản:</strong> Họ tên, địa chỉ Email, số điện thoại, địa chỉ giao hàng/lắp đặt và ảnh đại diện (tùy chọn) do người dùng cung cấp khi đăng ký, đăng nhập bằng Google hoặc đăng nhập bằng Apple.</li>
              <li><strong>Dữ liệu thiết bị IoT:</strong> Mã phần cứng (Hardware ID), tên thiết bị, trạng thái vận hành (cửa cuốn, công tơ điện, ổ cắm, camera), nhật ký điều khiển và phân quyền thành viên gia đình.</li>
              <li><strong>Hỗ trợ &amp; Đơn hàng:</strong> Nội dung trao đổi CSKH, tệp đính kèm do người dùng chủ động gửi lên và thông tin đơn đặt hàng thiết bị.</li>
            </ul>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">2. Quyền truy cập trên thiết bị di động</h2>
            <ul className="list-disc pl-6 space-y-1.5">
              <li><strong>Bluetooth &amp; Vị trí khi đang dùng ứng dụng:</strong> Chỉ dùng để quét thiết bị Austec ở gần và đọc tên mạng Wi-Fi (SSID) trong quá trình ghép nối phần cứng. Ứng dụng không theo dõi vị trí người dùng chạy nền.</li>
              <li><strong>Camera &amp; Thư viện ảnh:</strong> Chỉ dùng khi người dùng chủ động quét mã QR Wi-Fi/thiết bị, đổi ảnh đại diện, gửi ảnh cho CSKH hoặc lưu ảnh chụp từ Camera an ninh vào thư viện máy.</li>
              <li><strong>Sinh trắc học (Face ID / Vân tay):</strong> Tùy chọn để mở khóa nhanh ứng dụng; dữ liệu sinh trắc học được xử lý hoàn toàn cục bộ trên thiết bị bởi hệ điều hành, không bao giờ gửi về máy chủ.</li>
            </ul>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">3. Mục đích sử dụng &amp; Chia sẻ dữ liệu</h2>
            <p>
              Dữ liệu chỉ được dùng để cung cấp dịch vụ điều khiển nhà thông minh, bảo mật xác thực OTP (Gmail/Zalo ZNS), hỗ trợ kỹ thuật, bảo hành thiết bị và xử lý đơn hàng. Chúng tôi <strong>không bán</strong> và không chia sẻ dữ liệu cá nhân cho bên thứ ba vì mục đích quảng cáo.
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">4. Lưu trữ, Bảo mật &amp; Xóa tài khoản</h2>
            <p>
              Mọi kết nối giữa ứng dụng và máy chủ được mã hóa HTTPS/TLS. Mật khẩu được băm một chiều (bcrypt). Người dùng có quyền xóa vĩnh viễn tài khoản và dữ liệu cá nhân bất kỳ lúc nào trong ứng dụng (<em>Cài đặt → Hồ sơ cá nhân → Xóa tài khoản vĩnh viễn</em>) hoặc tại trang{" "}
              <Link href="/delete-account" className="text-blue-600 underline font-medium">
                Yêu cầu Xóa Tài khoản
              </Link>.
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">5. Liên hệ</h2>
            <p>
              <strong>Austec Green Technology</strong><br />
              Hotline CSKH: <a href="tel:0944333000" className="text-blue-600 font-medium">0944 333 000</a><br />
              Email: <a href="mailto:austecgreentechnology@gmail.com" className="text-blue-600 font-medium">austecgreentechnology@gmail.com</a>
            </p>
          </section>
        </article>

        <footer className="mt-10 pt-6 border-t border-slate-200 flex flex-wrap gap-4 text-sm text-slate-500">
          <Link href="/terms" className="text-blue-600 hover:underline">Điều khoản sử dụng</Link>
          <Link href="/delete-account" className="text-blue-600 hover:underline">Xóa tài khoản</Link>
          <Link href="/login" className="text-blue-600 hover:underline">Đăng nhập Cổng khách hàng</Link>
        </footer>
      </div>
    </div>
  );
}

