"use client";

import React, { useState, useEffect } from "react";
import Link from "next/link";
import { toast } from "sonner";
import { GoogleSignInButtonGroup } from "@/components/GoogleSignInButtonGroup";
import { useAuth } from "@/context/AuthContext";
import { useLanguage } from "@/context/LanguageContext";
import { useTheme } from "@/context/ThemeContext";
import {
  UserPlus,
  Mail,
  Smartphone,
  Lock,
  Eye,
  EyeOff,
  CheckCircle2,
  AlertCircle,
  ArrowRight,
  ArrowLeft,
  Sun,
  Moon,
  Languages,
  Clock,
  Building2,
  MessageSquare,
  KeyRound,
  Loader2,
} from "lucide-react";

export default function RegisterPage() {
  const { requestRegisterOtp, register, registerWithGoogle, authConfig } = useAuth();
  const { language, setLanguage } = useLanguage();
  const { theme, toggleTheme } = useTheme();

  const [step, setStep] = useState<"form" | "otp">("form");
  const [fullName, setFullName] = useState("");
  const [email, setEmail] = useState("");
  const [phoneNumber, setPhoneNumber] = useState("");
  const [department, setDepartment] = useState("");
  const [password, setPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [agreeTerms, setAgreeTerms] = useState(true);

  const [otpChannel, setOtpChannel] = useState<"EMAIL" | "ZALO">("EMAIL");
  const [otpChallengeId, setOtpChallengeId] = useState<string | undefined>(undefined);
  const [otpCode, setOtpCode] = useState("");
  const [otpSentMsg, setOtpSentMsg] = useState<string | null>(null);
  const [cooldowns, setCooldowns] = useState<{ EMAIL: number; ZALO: number }>({
    EMAIL: 0,
    ZALO: 0,
  });
  const [isSendingOtp, setIsSendingOtp] = useState(false);

  const [isLoading, setIsLoading] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [pendingSuccessMsg, setPendingSuccessMsg] = useState<string | null>(null);

  const googleClientId =
    authConfig.googleWebClientId || process.env.NEXT_PUBLIC_GOOGLE_CLIENT_ID || "";
  const zaloAvailable = Boolean(authConfig.zaloOtpEnabled);

  useEffect(() => {
    if (cooldowns.EMAIL <= 0 && cooldowns.ZALO <= 0) return;
    const t = setInterval(() => {
      setCooldowns((prev) => ({
        EMAIL: Math.max(0, prev.EMAIL - 1),
        ZALO: Math.max(0, prev.ZALO - 1),
      }));
    }, 1000);
    return () => clearInterval(t);
  }, [cooldowns.EMAIL > 0, cooldowns.ZALO > 0]);

  const getPasswordStrength = () => {
    if (!password) return 0;
    let score = 0;
    if (password.length >= 8) score += 1;
    if (password.length >= 8 && /[A-Z]/.test(password)) score += 1;
    if (/[0-9]/.test(password)) score += 1;
    if (/[^A-Za-z0-9]/.test(password)) score += 1;
    return score;
  };

  const strength = getPasswordStrength();

  const handleSendOtp = async (ch: "EMAIL" | "ZALO" = otpChannel, ignoreCooldown = false) => {
    if (!ignoreCooldown && cooldowns[ch] > 0) return { ok: false, upgrade: false };
    setErrorMessage(null);
    setIsSendingOtp(true);
    try {
      const res = await requestRegisterOtp({
        email: email.trim(),
        phoneNumber: phoneNumber.trim(),
        channel: ch,
      });
      if (res.success) {
        if (res.existingCustomerUpgrade) {
          return { ok: true, upgrade: true };
        }
        setOtpChannel(ch);
        setOtpChallengeId(res.challengeId);
        setOtpSentMsg(
          res.message ||
            `Đã gửi mã OTP tới ${res.maskedTarget || (ch === "EMAIL" ? email : phoneNumber)}`
        );
        setCooldowns((prev) => ({ ...prev, [ch]: res.cooldownSeconds || 45 }));
        toast.success(res.message || "Đã gửi mã OTP xác thực!");
        return { ok: true, upgrade: false };
      }
      setErrorMessage(res.error || "Không thể gửi mã OTP.");
      return { ok: false, upgrade: false };
    } finally {
      setIsSendingOtp(false);
    }
  };

  const handleFormNext = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMessage(null);

    if (password.length < 8) {
      setErrorMessage("Mật khẩu phải có ít nhất 8 ký tự.");
      return;
    }
    if (password !== confirmPassword) {
      setErrorMessage("Mật khẩu xác nhận không khớp!");
      return;
    }
    if (!agreeTerms) {
      setErrorMessage("Vui lòng đồng ý với Điều khoản dịch vụ và Chính sách bảo mật.");
      return;
    }

    const otpResult = await handleSendOtp(otpChannel, true);
    if (!otpResult.ok) return;

    // Tài khoản khách hàng đã có sẵn -> gửi luôn yêu cầu nâng cấp quyền CSKH (backend kiểm tra mật khẩu hiện tại)
    if (otpResult.upgrade) {
      setIsLoading(true);
      try {
        const res = await register({
          fullName,
          email,
          phoneNumber,
          password,
          department,
        });
        if (res.success) {
          setPendingSuccessMsg(
            res.message ||
              "Đã gửi yêu cầu bổ sung quyền Cổng Quản Trị (CSKH) cho tài khoản hiện tại. Vui lòng chờ Quản trị viên phê duyệt."
          );
        } else {
          setErrorMessage(res.error || "Không thể gửi yêu cầu cấp quyền CSKH.");
        }
      } finally {
        setIsLoading(false);
      }
      return;
    }

    setOtpCode("");
    setStep("otp");
  };

  const handleConfirmRegister = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMessage(null);

    if (otpCode.trim().length !== 6) {
      setErrorMessage("Vui lòng nhập đủ mã OTP 6 chữ số.");
      return;
    }

    setIsLoading(true);
    try {
      const res = await register({
        fullName,
        email,
        phoneNumber,
        password,
        department,
        otpCode: otpCode.trim(),
        otpChallengeId,
        otpChannel,
      });

      if (res.success) {
        setPendingSuccessMsg(
          res.message ||
            "Đã gửi yêu cầu đăng ký tài khoản CSKH! Vui lòng chờ Quản trị viên phê duyệt trước khi đăng nhập."
        );
      } else {
        setErrorMessage(res.error || "Đăng ký thất bại.");
      }
    } catch (err: any) {
      setErrorMessage(err.message || "Lỗi kết nối máy chủ xác thực.");
    } finally {
      setIsLoading(false);
    }
  };

  const handleGoogleRegister = async (credential?: string, accessToken?: string) => {
    if (!credential && !accessToken) {
      setErrorMessage("Không nhận được mã xác thực từ Google.");
      return;
    }
    setErrorMessage(null);
    setIsLoading(true);
    try {
      const res = await registerWithGoogle(credential, {
        phoneNumber: phoneNumber.trim() || undefined,
        department: department.trim() || undefined,
        accessToken,
      });
      if (res.success) {
        setPendingSuccessMsg(
          res.message ||
            "Đăng ký tài khoản CSKH bằng Google thành công! Tài khoản đang chờ Quản trị viên phê duyệt."
        );
      } else {
        setErrorMessage(res.error || "Đăng ký bằng Google thất bại.");
      }
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="min-h-screen w-full flex items-center justify-center p-6 md:p-12 bg-slate-50 dark:bg-slate-950 text-slate-900 dark:text-slate-100 transition-colors">
      <div className="absolute top-6 right-6 z-50 flex items-center gap-3">
        <button
          onClick={() => setLanguage(language === "vi" ? "en" : "vi")}
          className="flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-white/80 dark:bg-slate-900/80 border border-slate-200 dark:border-slate-800 text-xs font-semibold backdrop-blur-md shadow-sm hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors cursor-pointer"
        >
          <Languages className="w-3.5 h-3.5 text-cyan-500" />
          <span className="uppercase">{language}</span>
        </button>

        <button
          onClick={toggleTheme}
          className="p-2 rounded-xl bg-white/80 dark:bg-slate-900/80 border border-slate-200 dark:border-slate-800 text-slate-600 dark:text-slate-300 backdrop-blur-md shadow-sm hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors cursor-pointer"
        >
          {theme === "dark" ? (
            <Sun className="w-4 h-4 text-amber-400" />
          ) : (
            <Moon className="w-4 h-4 text-indigo-500" />
          )}
        </button>
      </div>

      <div className="w-full max-w-lg space-y-6 bg-white dark:bg-slate-900/90 p-8 rounded-3xl border border-slate-200/80 dark:border-slate-800 shadow-xl backdrop-blur-md">
        {pendingSuccessMsg ? (
          <div className="text-center space-y-4 py-4">
            <div className="inline-flex items-center justify-center w-14 h-14 rounded-2xl bg-amber-500/10 text-amber-500 border border-amber-500/25">
              <Clock className="w-7 h-7" />
            </div>
            <h1 className="text-xl font-extrabold text-slate-900 dark:text-white">
              Yêu Cầu Đăng Ký Đang Chờ Phê Duyệt
            </h1>
            <p className="text-xs text-slate-600 dark:text-slate-300 leading-relaxed">
              {pendingSuccessMsg}
            </p>
            <div className="p-3 rounded-xl bg-slate-50 dark:bg-slate-800/60 border border-slate-200 dark:border-slate-700 text-[11px] text-slate-500 dark:text-slate-400 text-left space-y-1">
              <div className="flex items-center gap-1.5 text-emerald-600 dark:text-emerald-400 font-semibold">
                <CheckCircle2 className="w-3.5 h-3.5" />
                <span>Vai trò đăng ký: Nhân viên CSKH</span>
              </div>
              <p>
                Chỉ <strong>Quản trị viên (ADMIN)</strong> mới có quyền phê duyệt trong mục{" "}
                <em>Quản lý Cán bộ quản trị</em>. Nếu bạn là khách hàng đã có tài khoản, quyền sử
                dụng thiết bị trên App &amp; Web khách hàng vẫn hoạt động bình thường trong lúc chờ duyệt.
              </p>
            </div>
            <Link
              href="/admin/login"
              className="inline-flex items-center justify-center gap-2 w-full py-3 rounded-xl bg-slate-900 hover:bg-slate-800 dark:bg-cyan-600 dark:hover:bg-cyan-500 text-white text-xs font-bold transition"
            >
              <span>Quay về trang Đăng nhập</span>
              <ArrowRight className="w-4 h-4" />
            </Link>
          </div>
        ) : (
          <>
            <div className="text-center space-y-2">
              <div className="inline-flex items-center justify-center w-12 h-12 rounded-2xl bg-cyan-500/10 text-cyan-600 dark:text-cyan-400 border border-cyan-500/20 mb-2">
                <UserPlus className="w-6 h-6" />
              </div>
              <h1 className="text-2xl font-extrabold tracking-tight text-slate-900 dark:text-white">
                {step === "form"
                  ? "Đăng Ký Tài Khoản Nhân Viên CSKH"
                  : "Xác Thực OTP Đăng Ký CSKH"}
              </h1>
              <p className="text-xs text-slate-500 dark:text-slate-400 leading-relaxed">
                {step === "form" ? (
                  <>
                    Tài khoản CSKH đăng ký mới cần xác thực OTP và chờ{" "}
                    <strong>Quản trị viên (ADMIN) phê duyệt</strong> trước khi kích hoạt.
                    <br />
                    <span className="text-[11px] text-slate-400">
                      (Khách hàng đã có tài khoản đăng ký tại đây sẽ gửi yêu cầu bổ sung quyền CSKH)
                    </span>
                  </>
                ) : (
                  "Nhập mã xác thực 6 chữ số đã gửi qua Gmail hoặc Zalo để gửi hồ sơ đăng ký CSKH."
                )}
              </p>
            </div>

            {errorMessage && (
              <div className="p-3.5 rounded-xl bg-rose-50 dark:bg-rose-950/40 border border-rose-200 dark:border-rose-900/60 flex items-start gap-2.5 text-xs text-rose-600 dark:text-rose-400">
                <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
                <span>{errorMessage}</span>
              </div>
            )}

            {step === "form" ? (
              <>
                <div className="space-y-3">
                  {googleClientId ? (
                    <GoogleSignInButtonGroup
                      onIdToken={(cred) => handleGoogleRegister(cred, undefined)}
                      onAccessToken={(at) => handleGoogleRegister(undefined, at)}
                      onError={() =>
                        setErrorMessage("Đăng ký bằng Google thất bại hoặc đã bị hủy.")
                      }
                      theme={theme === "dark" ? "filled_black" : "outline"}
                      width="420"
                      text="signup_with"
                      switchLabel="Hoặc chọn tài khoản Google khác"
                      disabled={isLoading || isSendingOtp}
                    />
                  ) : (
                    <button
                      type="button"
                      onClick={() =>
                        toast.info(
                          "Điền GOOGLE_WEB_CLIENT_ID trong backend/.env để kích hoạt đăng ký CSKH bằng Google."
                        )
                      }
                      className="w-full py-2.5 px-4 rounded-xl bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 text-xs font-semibold text-slate-700 dark:text-slate-200 flex items-center justify-center gap-2.5 cursor-pointer"
                    >
                      <span>Đăng ký CSKH bằng Google</span>
                    </button>
                  )}

                  <div className="relative flex items-center justify-center">
                    <div className="border-t border-slate-200 dark:border-slate-800 w-full"></div>
                    <span className="bg-white dark:bg-slate-900 px-3 text-[10px] text-slate-400 uppercase font-semibold shrink-0">
                      Hoặc đăng ký bằng Email công vụ
                    </span>
                    <div className="border-t border-slate-200 dark:border-slate-800 w-full"></div>
                  </div>
                </div>

                <form onSubmit={handleFormNext} autoComplete="off" className="space-y-4">
                  <div className="space-y-1.5">
                    <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                      Họ và tên đầy đủ *
                    </label>
                    <input
                      type="text"
                      name="cskh_reg_fullname"
                      autoComplete="off"
                      required
                      placeholder="Nhập họ và tên"
                      value={fullName}
                      onChange={(e) => setFullName(e.target.value)}
                      className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl px-4 py-2.5 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                    />
                  </div>

                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                    <div className="space-y-1.5">
                      <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Địa chỉ Email *
                      </label>
                      <div className="relative">
                        <Mail className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                        <input
                          type="email"
                          name="cskh_reg_email"
                          autoComplete="off"
                          required
                          placeholder="Nhập địa chỉ email công vụ"
                          value={email}
                          onChange={(e) => setEmail(e.target.value)}
                          className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-3 py-2 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                        />
                      </div>
                    </div>

                    <div className="space-y-1.5">
                      <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Số điện thoại *
                      </label>
                      <div className="relative">
                        <Smartphone className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                        <input
                          type="tel"
                          name="cskh_reg_phone"
                          autoComplete="off"
                          required
                          placeholder="Nhập số điện thoại"
                          value={phoneNumber}
                          onChange={(e) => setPhoneNumber(e.target.value)}
                          className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-3 py-2 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                        />
                      </div>
                    </div>
                  </div>

                  <div className="space-y-1.5">
                    <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                      Phòng ban / Bộ phận công tác
                    </label>
                    <div className="relative">
                      <Building2 className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                      <input
                        type="text"
                        name="cskh_reg_department"
                        autoComplete="off"
                        value={department}
                        onChange={(e) => setDepartment(e.target.value)}
                        placeholder="Nhập phòng ban hoặc bộ phận công tác"
                        className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-3 py-2 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                      />
                    </div>
                  </div>

                  <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
                    <div className="space-y-1.5">
                      <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Mật khẩu (≥ 8 ký tự) *
                      </label>
                      <div className="relative">
                        <Lock className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                        <input
                          type={showPassword ? "text" : "password"}
                          name="cskh_reg_password"
                          autoComplete="new-password"
                          required
                          placeholder="Tối thiểu 8 ký tự"
                          value={password}
                          onChange={(e) => setPassword(e.target.value)}
                          className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-9 py-2 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                        />
                        <button
                          type="button"
                          onClick={() => setShowPassword(!showPassword)}
                          className="absolute right-3 top-2.5 text-slate-400 hover:text-slate-600 dark:hover:text-slate-200 cursor-pointer"
                        >
                          {showPassword ? (
                            <EyeOff className="w-3.5 h-3.5" />
                          ) : (
                            <Eye className="w-3.5 h-3.5" />
                          )}
                        </button>
                      </div>
                    </div>

                    <div className="space-y-1.5">
                      <label className="text-xs font-semibold text-slate-700 dark:text-slate-300">
                        Xác nhận mật khẩu *
                      </label>
                      <div className="relative">
                        <Lock className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                        <input
                          type={showPassword ? "text" : "password"}
                          name="cskh_reg_confirm"
                          autoComplete="new-password"
                          required
                          placeholder="Nhập lại mật khẩu"
                          value={confirmPassword}
                          onChange={(e) => setConfirmPassword(e.target.value)}
                          className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-3 py-2 text-xs text-slate-900 dark:text-white placeholder-slate-400 focus:outline-none focus:ring-2 focus:ring-cyan-500/40 focus:border-cyan-500 transition-all shadow-sm"
                        />
                      </div>
                    </div>
                  </div>

                  {password && (
                    <div className="space-y-1">
                      <div className="flex items-center justify-between text-[11px]">
                        <span className="text-slate-500">Độ mạnh mật khẩu:</span>
                        <span
                          className={`font-bold ${
                            strength <= 1
                              ? "text-rose-500"
                              : strength <= 2
                              ? "text-amber-500"
                              : "text-emerald-500"
                          }`}
                        >
                          {strength <= 1 ? "Yếu" : strength <= 2 ? "Trung bình" : "An toàn"}
                        </span>
                      </div>
                      <div className="grid grid-cols-4 gap-1.5 h-1">
                        {[1, 2, 3, 4].map((stepIdx) => (
                          <div
                            key={stepIdx}
                            className={`h-full rounded-full transition-all ${
                              strength >= stepIdx
                                ? strength <= 1
                                  ? "bg-rose-500"
                                  : strength <= 2
                                  ? "bg-amber-500"
                                  : "bg-emerald-500"
                                : "bg-slate-200 dark:bg-slate-800"
                            }`}
                          />
                        ))}
                      </div>
                    </div>
                  )}

                  <div className="space-y-1.5">
                    <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block">
                      Kênh nhận mã OTP xác thực *
                    </label>
                    <div className="grid grid-cols-2 gap-2">
                      <button
                        type="button"
                        onClick={() => setOtpChannel("EMAIL")}
                        className={`flex items-center justify-center gap-1.5 py-2 rounded-xl border text-xs font-semibold cursor-pointer ${
                          otpChannel === "EMAIL"
                            ? "border-cyan-500 bg-cyan-500/10 text-cyan-600 dark:text-cyan-400"
                            : "border-slate-200 dark:border-slate-800"
                        }`}
                      >
                        <Mail className="w-3.5 h-3.5" />
                        <span>Gmail OTP</span>
                      </button>
                      <button
                        type="button"
                        disabled={!zaloAvailable}
                        onClick={() => zaloAvailable && setOtpChannel("ZALO")}
                        className={`flex items-center justify-center gap-1.5 py-2 rounded-xl border text-xs font-semibold disabled:opacity-45 ${
                          !zaloAvailable
                            ? "cursor-not-allowed border-slate-200 dark:border-slate-800"
                            : otpChannel === "ZALO"
                            ? "border-blue-500 bg-blue-500/10 text-blue-600 dark:text-blue-400 cursor-pointer"
                            : "border-slate-200 dark:border-slate-800 cursor-pointer"
                        }`}
                      >
                        <MessageSquare className="w-3.5 h-3.5" />
                        <span>{zaloAvailable ? "Zalo OTP" : "Zalo (chưa bật)"}</span>
                      </button>
                    </div>
                  </div>

                  <div className="flex items-center gap-2 pt-1 text-xs text-slate-600 dark:text-slate-400">
                    <input
                      type="checkbox"
                      id="terms"
                      checked={agreeTerms}
                      onChange={(e) => setAgreeTerms(e.target.checked)}
                      className="rounded border-slate-300 dark:border-slate-700 text-cyan-600 focus:ring-cyan-500"
                    />
                    <label htmlFor="terms" className="cursor-pointer">
                      Tôi đồng ý với quy định bảo mật dữ liệu nội bộ của Austec
                    </label>
                  </div>

                  <button
                    type="submit"
                    disabled={isSendingOtp || isLoading}
                    className="w-full py-3 rounded-xl bg-slate-900 hover:bg-slate-800 dark:bg-cyan-600 dark:hover:bg-cyan-500 text-white text-xs font-bold transition-all shadow-md hover:shadow-cyan-500/20 flex items-center justify-center gap-2 disabled:opacity-50 cursor-pointer"
                  >
                    {isSendingOtp || isLoading ? (
                      <>
                        <Loader2 className="w-4 h-4 animate-spin" />
                        <span>Đang xử lý...</span>
                      </>
                    ) : (
                      <>
                        <span>Gửi mã OTP & Tiếp tục</span>
                        <ArrowRight className="w-4 h-4" />
                      </>
                    )}
                  </button>
                </form>
              </>
            ) : (
              <form onSubmit={handleConfirmRegister} autoComplete="off" className="space-y-4">
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      setOtpChannel("EMAIL");
                      if (cooldowns.EMAIL === 0 && !isSendingOtp) handleSendOtp("EMAIL");
                    }}
                    className={`flex items-center justify-center gap-1.5 py-2 rounded-xl border text-xs font-semibold cursor-pointer ${
                      otpChannel === "EMAIL"
                        ? "border-cyan-500 bg-cyan-500/10 text-cyan-600 dark:text-cyan-400"
                        : "border-slate-200 dark:border-slate-800"
                    }`}
                  >
                    <Mail className="w-3.5 h-3.5" />
                    <span>Gmail OTP</span>
                  </button>
                  <button
                    type="button"
                    disabled={!zaloAvailable}
                    onClick={() => {
                      if (!zaloAvailable) return;
                      setOtpChannel("ZALO");
                      if (cooldowns.ZALO === 0 && !isSendingOtp) handleSendOtp("ZALO");
                    }}
                    className={`flex items-center justify-center gap-1.5 py-2 rounded-xl border text-xs font-semibold disabled:opacity-45 ${
                      !zaloAvailable
                        ? "cursor-not-allowed border-slate-200 dark:border-slate-800"
                        : otpChannel === "ZALO"
                        ? "border-blue-500 bg-blue-500/10 text-blue-600 dark:text-blue-400 cursor-pointer"
                        : "border-slate-200 dark:border-slate-800 cursor-pointer"
                    }`}
                  >
                    <MessageSquare className="w-3.5 h-3.5" />
                    <span>Zalo OTP</span>
                  </button>
                </div>

                {otpSentMsg && (
                  <div className="p-3 rounded-xl bg-emerald-50 dark:bg-emerald-950/30 border border-emerald-200 dark:border-emerald-800/40 text-xs text-emerald-700 dark:text-emerald-300 flex items-center gap-2">
                    <CheckCircle2 className="w-4 h-4 shrink-0" />
                    <span>{otpSentMsg}</span>
                  </div>
                )}

                <div className="space-y-1.5">
                  <label className="text-xs font-semibold text-slate-700 dark:text-slate-300 block">
                    Mã xác thực OTP (6 chữ số)
                  </label>
                  <div className="flex gap-2">
                    <div className="relative flex-1">
                      <KeyRound className="w-4 h-4 absolute left-3 top-2.5 text-slate-400" />
                      <input
                        type="text"
                        name="admin_reg_otp"
                        autoComplete="one-time-code"
                        inputMode="numeric"
                        maxLength={6}
                        autoFocus
                        value={otpCode}
                        onChange={(e) => setOtpCode(e.target.value.replace(/\D/g, ""))}
                        placeholder="Nhập 6 chữ số"
                        className="w-full bg-slate-50 dark:bg-slate-950 border border-slate-200 dark:border-slate-800 rounded-xl pl-9 pr-3 py-2 text-sm font-mono tracking-widest"
                        required
                      />
                    </div>
                    <button
                      type="button"
                      disabled={isSendingOtp || cooldowns[otpChannel] > 0}
                      onClick={() => handleSendOtp(otpChannel)}
                      className="px-3.5 py-2 rounded-xl border border-slate-200 dark:border-slate-800 text-xs font-semibold disabled:opacity-50 cursor-pointer whitespace-nowrap"
                    >
                      {isSendingOtp
                        ? "Đang gửi..."
                        : cooldowns[otpChannel] > 0
                        ? `${cooldowns[otpChannel]}s`
                        : "Gửi lại"}
                    </button>
                  </div>
                </div>

                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      setStep("form");
                      setErrorMessage(null);
                    }}
                    className="px-3.5 py-2.5 rounded-xl border border-slate-200 dark:border-slate-800 text-xs font-semibold flex items-center gap-1.5 cursor-pointer"
                  >
                    <ArrowLeft className="w-3.5 h-3.5" />
                    <span>Sửa thông tin</span>
                  </button>
                  <button
                    type="submit"
                    disabled={isLoading || otpCode.trim().length !== 6}
                    className="flex-1 py-2.5 rounded-xl bg-slate-900 hover:bg-slate-800 dark:bg-cyan-600 dark:hover:bg-cyan-500 text-white text-xs font-bold flex items-center justify-center gap-2 disabled:opacity-50 cursor-pointer"
                  >
                    {isLoading ? (
                      <Loader2 className="w-4 h-4 animate-spin" />
                    ) : (
                      <>
                        <span>Xác nhận & Gửi yêu cầu CSKH</span>
                        <ArrowRight className="w-4 h-4" />
                      </>
                    )}
                  </button>
                </div>
              </form>
            )}

            <div className="pt-4 border-t border-slate-200 dark:border-slate-800 text-center text-xs text-slate-500 dark:text-slate-400">
              <span>Đã có tài khoản được phê duyệt? </span>
              <Link
                href="/admin/login"
                className="font-semibold text-cyan-600 dark:text-cyan-400 hover:underline"
              >
                Đăng nhập ngay
              </Link>
            </div>
          </>
        )}
      </div>
    </div>
  );
}
