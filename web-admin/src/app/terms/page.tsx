import React from "react";
import Link from "next/link";
import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Điều khoản Sử dụng | Austec Green Technology",
  description: "Điều khoản sử dụng dịch vụ và ứng dụng nhà thông minh Austec Green Technology.",
};

export default function TermsOfServicePage() {
  return (
    <div className="h-screen w-screen overflow-y-auto bg-slate-50 text-slate-900">
      <div className="max-w-3xl mx-auto px-5 py-10">
        <header className="border-b border-slate-200 pb-6 mb-8">
          <p className="text-xs font-semibold uppercase tracking-wider text-blue-600">
            Austec Green Technology
          </p>
          <h1 className="text-3xl font-bold mt-2 text-slate-950">
            Điều khoản Sử dụng (Terms of Service)
          </h1>
          <p className="text-sm text-slate-500 mt-2">
            Hiệu lực từ: 04/12/2026 • Austec Green Technology IoT Platform
          </p>
        </header>

        <article className="space-y-6 text-[15px] leading-7 text-slate-700">
          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">1. Chấp nhận điều khoản</h2>
            <p>
              Khi tạo tài khoản hoặc sử dụng ứng dụng Austec Green Technology, bạn đồng ý tuân thủ các điều khoản dưới đây cùng{" "}
              <Link href="/privacy" className="text-blue-600 underline font-medium">Chính sách Bảo mật</Link>.
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">2. Trách nhiệm bảo mật tài khoản &amp; thiết bị</h2>
            <ul className="list-disc pl-6 space-y-1.5">
              <li>Người dùng chịu trách nhiệm bảo vệ mật khẩu, mã OTP và danh sách thành viên được chia sẻ quyền điều khiển thiết bị (cửa cuốn, công tơ điện, ổ cắm, camera).</li>
              <li>Trước khi vận hành cửa cuốn từ xa, người dùng cần đảm bảo khu vực vận hành không có vật cản hoặc người ở vùng nguy hiểm.</li>
              <li>Không sử dụng nền tảng cho mục đích truy cập trái phép hoặc can thiệp vào hệ thống thiết bị của người khác.</li>
            </ul>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">3. Đặt hàng &amp; Bảo hành</h2>
            <p>
              Đơn hàng đặt trên ứng dụng là yêu cầu đặt mua/tư vấn lắp đặt thiết bị vật lý chính hãng Austec. Nhân viên CSKH sẽ liên hệ xác nhận thông tin giao hàng, chi phí lắp đặt và chính sách bảo hành trước khi tiến hành giao nhận.
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">4. Tiêu chuẩn nội dung do người dùng tạo (UGC)</h2>
            <ul className="list-disc pl-6 space-y-1.5">
              <li>
                Austec Green Technology áp dụng chính sách <strong>không dung thứ (zero tolerance)</strong> đối với nội dung phản cảm, ngôn từ thô tục, quấy rối, lừa đảo, đe dọa bạo lực hoặc vi phạm pháp luật trong tin nhắn nhóm, tin nhắn cá nhân và đánh giá sản phẩm.
              </li>
              <li>
                Người dùng có thể sử dụng ngay công cụ <strong>Báo cáo vi phạm (Report)</strong> và <strong>Chặn người dùng (Block)</strong> trực tiếp trong ứng dụng và phiên bản web.
              </li>
              <li>
                Đội ngũ kiểm duyệt của Austec cam kết xem xét mọi báo cáo trong vòng <strong>24 giờ</strong>, gỡ bỏ nội dung vi phạm và khóa vĩnh viễn tài khoản vi phạm nghiêm trọng.
              </li>
            </ul>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">5. Chấm dứt sử dụng</h2>
            <p>
              Bạn có thể ngừng sử dụng và xóa vĩnh viễn tài khoản bất kỳ lúc nào trực tiếp trong ứng dụng hoặc tại trang{" "}
              <Link href="/delete-account" className="text-blue-600 underline font-medium">Xóa tài khoản</Link>.
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">6. Hỗ trợ khách hàng</h2>
            <p>
              Hotline: <a href="tel:0944333000" className="text-blue-600 font-medium">0944 333 000</a> • Email:{" "}
              <a href="mailto:austecgreentechnology@gmail.com" className="text-blue-600 font-medium">
                austecgreentechnology@gmail.com
              </a>
            </p>
          </section>
        </article>

        <footer className="mt-10 pt-6 border-t border-slate-200 flex flex-wrap gap-4 text-sm text-slate-500">
          <Link href="/privacy" className="text-blue-600 hover:underline">Chính sách bảo mật</Link>
          <Link href="/delete-account" className="text-blue-600 hover:underline">Xóa tài khoản</Link>
          <Link href="/login" className="text-blue-600 hover:underline">Đăng nhập</Link>
        </footer>
      </div>
    </div>
  );
}

