import React from "react";
import Link from "next/link";
import type { Metadata } from "next";

export const metadata: Metadata = {
  title: "Yêu cầu Xóa Tài khoản | Austec Green Technology",
  description: "Hướng dẫn xóa tài khoản và dữ liệu cá nhân vĩnh viễn khỏi hệ thống Austec Green Technology.",
};

export default function DeleteAccountPage() {
  return (
    <div className="h-screen w-screen overflow-y-auto bg-slate-50 text-slate-900">
      <div className="max-w-3xl mx-auto px-5 py-10">
        <header className="border-b border-slate-200 pb-6 mb-8">
          <p className="text-xs font-semibold uppercase tracking-wider text-rose-600">
            Austec Green Technology • Quản lý Dữ liệu Cá nhân
          </p>
          <h1 className="text-3xl font-bold mt-2 text-slate-950">
            Xóa Tài khoản &amp; Dữ liệu Vĩnh viễn
          </h1>
          <p className="text-sm text-slate-500 mt-2">
            Áp dụng cho người dùng ứng dụng Austec Green Technology trên Android (Google Play) và iOS (App Store).
          </p>
        </header>

        <div className="space-y-6 text-[15px] leading-7 text-slate-700">
          <section className="rounded-xl border border-slate-200 bg-white p-5 shadow-sm">
            <h2 className="text-lg font-bold text-slate-900 mb-2">
              Cách 1: Tự xóa trực tiếp ngay trong ứng dụng (Nhanh nhất — Xử lý tức thì)
            </h2>
            <ol className="list-decimal pl-6 space-y-1.5">
              <li>Mở ứng dụng <strong>Austec Green Technology</strong> và đăng nhập vào tài khoản của bạn.</li>
              <li>Vào tab <strong>Cài đặt</strong> → bấm vào <strong>Hồ sơ người dùng (Thông tin cá nhân)</strong>.</li>
              <li>Cuộn xuống cuối màn hình và chọn <strong>Xóa tài khoản vĩnh viễn</strong>.</li>
              <li>Xác thực OTP qua Email hoặc Zalo để hoàn tất. Tài khoản và toàn bộ dữ liệu cá nhân sẽ bị xóa vĩnh viễn ngay lập tức.</li>
            </ol>
            <p className="text-xs text-slate-500 mt-3">
              Lưu ý an toàn: Nếu bạn đang là Chủ sở hữu của thiết bị phần cứng, vui lòng chuyển giao quyền sở hữu hoặc gỡ ghép nối thiết bị trước khi xóa tài khoản để tránh khóa thiết bị ngoài ý muốn.
            </p>
          </section>

          <section className="rounded-xl border border-slate-200 bg-white p-5 shadow-sm">
            <h2 className="text-lg font-bold text-slate-900 mb-2">
              Cách 2: Xóa qua trình duyệt Web hoặc gửi yêu cầu hỗ trợ
            </h2>
            <p className="mb-3">
              Nếu bạn đã gỡ ứng dụng và không muốn cài lại, bạn có thể đăng nhập vào cổng web để xóa trực tiếp trong trang Hồ sơ, hoặc gửi yêu cầu xóa tài khoản tới bộ phận CSKH của chúng tôi:
            </p>
            <div className="flex flex-wrap gap-3 mb-4">
              <Link
                href="/profile"
                className="inline-flex items-center px-4 py-2 rounded-lg bg-rose-600 hover:bg-rose-700 text-white text-sm font-semibold"
              >
                Mở trang Hồ sơ để xóa ngay
              </Link>
              <a
                href="mailto:austecgreentechnology@gmail.com?subject=Yeu%20cau%20xoa%20tai%20khoan%20Austec&body=Email%20hoac%20SDT%20tai%20khoan%20can%20xoa%3A%20"
                className="inline-flex items-center px-4 py-2 rounded-lg border border-slate-300 bg-white hover:bg-slate-100 text-slate-800 text-sm font-semibold"
              >
                Gửi Email yêu cầu xóa
              </a>
            </div>
            <p className="text-sm text-slate-600">
              Hotline xác minh trực tiếp:{" "}
              <a href="tel:0984806086" className="text-blue-600 font-semibold">0984 806 086</a>{" "}
              • Email:{" "}
              <a href="mailto:austecgreentechnology@gmail.com" className="text-blue-600 font-semibold">
                austecgreentechnology@gmail.com
              </a>{" "}
              (Thời gian xử lý tối đa 48 giờ làm việc sau khi xác minh chủ tài khoản).
            </p>
          </section>

          <section>
            <h2 className="text-lg font-bold text-slate-900 mb-2">Dữ liệu nào bị xóa &amp; dữ liệu nào được giữ lại?</h2>
            <ul className="list-disc pl-6 space-y-1.5">
              <li><strong>Xóa vĩnh viễn ngay lập tức:</strong> Hồ sơ người dùng (họ tên, email, số điện thoại, ảnh đại diện, liên kết Google/Apple), phiên đăng nhập, mã OTP, phân quyền thiết bị gia đình và tin nhắn chat đã gửi.</li>
              <li><strong>Dữ liệu lưu giữ theo quy định pháp luật:</strong> Chứng từ đơn hàng và lịch sử bảo hành thiết bị vật lý (nếu có) có thể được lưu tối đa theo thời hạn bảo hành/kế toán quy định, tách biệt hoàn toàn khỏi tài khoản đã xóa.</li>
            </ul>
          </section>
        </div>

        <footer className="mt-10 pt-6 border-t border-slate-200 flex flex-wrap gap-4 text-sm text-slate-500">
          <Link href="/privacy" className="text-blue-600 hover:underline">Chính sách bảo mật</Link>
          <Link href="/terms" className="text-blue-600 hover:underline">Điều khoản sử dụng</Link>
          <Link href="/login" className="text-blue-600 hover:underline">Đăng nhập</Link>
        </footer>
      </div>
    </div>
  );
}

