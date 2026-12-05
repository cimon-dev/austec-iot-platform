import React from "react";
import Link from "next/link";
import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Hỗ trợ khách hàng | Austec Green Technology",
  description: "Trung tâm hỗ trợ kỹ thuật, bảo hành và giải đáp thắc mắc 24/7 cho ứng dụng nhà thông minh Austec Green Technology.",
};

export default function PublicSupportPage() {
  return (
    <div className="h-screen w-screen overflow-y-auto bg-slate-50 text-slate-900">
      <div className="max-w-3xl mx-auto px-5 py-10">
        <header className="border-b border-slate-200 pb-6 mb-8">
          <p className="text-xs font-semibold uppercase tracking-wider text-blue-600">
            Austec Green Technology
          </p>
          <h1 className="text-3xl font-bold mt-2 text-slate-950">
            Trung tâm Hỗ trợ Kỹ thuật &amp; CSKH
          </h1>
          <p className="text-sm text-slate-500 mt-2">
            Technical Support &amp; Customer Care • 24/7 for Austec Smart Home &amp; IoT Devices
          </p>
        </header>

        <div className="grid sm:grid-cols-2 gap-4 mb-8">
          <div className="p-5 rounded-xl bg-white border border-slate-200 shadow-xs">
            <p className="text-xs font-bold uppercase tracking-wider text-slate-500">Tổng đài kỹ thuật 24/7</p>
            <a href="tel:0944333000" className="block text-2xl font-extrabold text-blue-600 mt-1 hover:underline">
              0944 333 000
            </a>
            <p className="text-xs text-slate-500 mt-1">
              Hỗ trợ lắp đặt, ghép nối Bluetooth/Wi-Fi, bảo hành và gia hạn thiết bị phần cứng.
            </p>
          </div>

          <div className="p-5 rounded-xl bg-white border border-slate-200 shadow-xs">
            <p className="text-xs font-bold uppercase tracking-wider text-slate-500">Email hỗ trợ chính thức</p>
            <a
              href="mailto:austecgreentechnology@gmail.com"
              className="block text-base font-bold text-blue-600 mt-2 break-all hover:underline"
            >
              austecgreentechnology@gmail.com
            </a>
            <p className="text-xs text-slate-500 mt-1.5">
              Phản hồi yêu cầu kỹ thuật, kiểm duyệt nội dung và hỗ trợ tài khoản trong vòng 24 giờ.
            </p>
          </div>
        </div>

        <article className="space-y-6 text-[15px] leading-7 text-slate-700">
          <section className="p-5 rounded-xl bg-white border border-slate-200">
            <h2 className="text-lg font-bold text-slate-900 mb-2">Câu hỏi thường gặp (FAQ)</h2>
            <ul className="list-disc pl-5 space-y-2 text-sm">
              <li>
                <strong>Làm sao ghép nối thiết bị mới (Cửa cuốn, Công tơ điện, Camera AI)?</strong> Bật Bluetooth và Wi-Fi 2.4GHz trên điện thoại, vào mục <em>Thêm thiết bị</em> trong ứng dụng Austec Green Technology và làm theo hướng dẫn trên màn hình.
              </li>
              <li>
                <strong>Báo cáo nội dung vi phạm hoặc chặn người dùng trong Chat:</strong> Nhấn giữ tin nhắn để chọn <em>Báo cáo</em>, hoặc vào <em>Cài đặt phòng chat</em> để chọn <em>Chặn người dùng</em>. Mọi báo cáo được đội ngũ Austec xử lý trong vòng 24 giờ.
              </li>
              <li>
                <strong>Xóa tài khoản &amp; dữ liệu cá nhân:</strong> Thực hiện ngay trong ứng dụng tại <em>Cài đặt → Xóa tài khoản vĩnh viễn</em> hoặc xem hướng dẫn tại trang{" "}
                <Link href="/delete-account" className="text-blue-600 underline font-medium">
                  Xóa tài khoản
                </Link>.
              </li>
            </ul>
          </section>
        </article>

        <footer className="mt-10 pt-6 border-t border-slate-200 flex flex-wrap gap-4 text-sm text-slate-500">
          <Link href="/privacy" className="text-blue-600 hover:underline">Chính sách bảo mật (Privacy Policy)</Link>
          <Link href="/terms" className="text-blue-600 hover:underline">Điều khoản sử dụng (Terms of Service)</Link>
          <Link href="/delete-account" className="text-blue-600 hover:underline">Xóa tài khoản (Delete Account)</Link>
          <Link href="/login" className="text-blue-600 hover:underline">Đăng nhập Web</Link>
        </footer>
      </div>
    </div>
  );
}

