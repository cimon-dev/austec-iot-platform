"use client";

import React, { useState, useEffect } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { GoogleSignInButtonGroup } from "@/components/GoogleSignInButtonGroup";
import { useCustomerAuth } from "@/customer/context/CustomerAuthContext";
import { useLanguage } from "@/context/LanguageContext";
import { useTheme } from "@/context/ThemeContext";
import {
  User,
  Mail,
  Phone,
  Lock,
  MapPin,
  Eye,
  EyeOff,
  ArrowRight,
  ArrowLeft,
  Loader2,
  Sun,
  Moon,
  Languages,
  MessageSquare,
  KeyRound,
  CheckCircle2,
} from "lucide-react";
import { toast } from "sonner";

const PROVINCES = [
  "Hà Nội",
  "TP. Hồ Chí Minh",
  "Đà Nẵng",
  "Hải Phòng",
  "Cần Thơ",
  "Quảng Ninh",
  "Bắc Ninh",
  "Hưng Yên",
  "Thanh Hóa",
  "Nghệ An",
  "Đồng Nai",
  "Bình Dương",
  "Khánh Hòa",
  "Lâm Đồng",
  "Tỉnh/Thành khác",
];

export default function CustomerRegisterPage() {
  const router = useRouter();
  const { requestRegisterOtp, register, registerWithGoogle, authConfig } = useCustomerAuth();
  const { language, setLanguage } = useLanguage();
  const { theme, toggleTheme } = useTheme();

  const [step, setStep] = useState<"form" | "otp">("form");
  const [fullName, setFullName] = useState("");
  const [phoneNumber, setPhoneNumber] = useState("");
  const [email, setEmail] = useState("");
  const [province, setProvince] = useState("");
  const [address, setAddress] = useState("");
  const [password, setPassword] = useState("");
  const [confirmPassword, setConfirmPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);

  // Registration OTP state (independent cooldown per channel)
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
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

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

  const validateForm = (): string | null => {
    if (!fullName.trim() || fullName.trim().length < 2) {
      return "Vui lòng nhập họ và tên đầy đủ.";
    }
    if (!phoneNumber.trim() || phoneNumber.replace(/\D/g, "").length < 9) {
      return "Số điện thoại không hợp lệ.";
    }
    if (!email.trim() || !email.includes("@")) {
      return "Địa chỉ email không đúng định dạng.";
    }
    if (password.length < 8) {
      return "Mật khẩu phải có ít nhất 8 ký tự.";
    }
    if (password !== confirmPassword) {
      return "Mật khẩu nhập lại không khớp.";
    }
    return null;
  };

  const handleSendOtp = async (ch: "EMAIL" | "ZALO" = otpChannel, ignoreCooldown = false) => {
    if (!ignoreCooldown && cooldowns[ch] > 0) return false;
    setErrorMsg(null);
    setIsSendingOtp(true);
    try {
      const res = await requestRegisterOtp({
        email: email.trim(),
        phoneNumber: phoneNumber.trim(),
        channel: ch,
      });
      if (res.success) {
        setOtpChannel(ch);
        setOtpChallengeId(res.challengeId);
        setOtpSentMsg(res.message || `Đã gửi mã OTP tới ${res.maskedTarget || (ch === "EMAIL" ? email : phoneNumber)}`);
        setCooldowns((prev) => ({ ...prev, [ch]: res.cooldownSeconds || 45 }));
        toast.success(res.message || "Đã gửi mã OTP xác thực!");
        return true;
      }
      setErrorMsg(res.error || "Không thể gửi mã OTP.");
      return false;
    } finally {
      setIsSendingOtp(false);
    }
  };

  const handleFormNext = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    const err = validateForm();
    if (err) {
      setErrorMsg(err);
      return;
    }
    const ok = await handleSendOtp(otpChannel, true);
    if (ok) {
      setOtpCode("");
      setStep("otp");
    }
  };

  const handleConfirmRegister = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    if (otpCode.trim().length !== 6) {
      setErrorMsg("Vui lòng nhập đủ mã xác thực OTP gồm 6 chữ số.");
      return;
    }
    setIsLoading(true);
    try {
      const res = await register({
        fullName,
        email,
        phoneNumber,
        password,
        address,
        province,
        otpCode: otpCode.trim(),
        otpChallengeId,
        otpChannel,
      });
      if (res.success) {
        toast.success("Đăng ký tài khoản thành công!");
        router.push("/");
      } else {
        setErrorMsg(res.error || "Không thể hoàn tất đăng ký tài khoản.");
      }
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="h-screen w-full overflow-y-auto bg-[#F6F7F9] dark:bg-[#0D1015] text-[#11161F] dark:text-[#F3F5F8] flex flex-col justify-between p-6">
      <div className="flex items-center justify-between max-w-5xl w-full mx-auto">
        <Link href="/login" className="flex items-center gap-2.5">
          <img src="/logo-app.webp" alt="Austec" className="w-8 h-8 rounded-xl" />
          <span className="font-extrabold text-sm">AUSTEC GREEN TECHNOLOGY</span>
        </Link>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={() => setLanguage(language === "vi" ? "en" : "vi")}
            className="flex items-center gap-1 px-2.5 py-1.5 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] text-xs font-semibold cursor-pointer"
          >
            <Languages className="w-3.5 h-3.5 text-blue-500" />
            <span className="uppercase">{language}</span>
          </button>
          <button
            type="button"
            onClick={toggleTheme}
            className="p-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] cursor-pointer"
          >
            {theme === "dark" ? (
              <Sun className="w-4 h-4 text-amber-400" />
            ) : (
              <Moon className="w-4 h-4 text-slate-700" />
            )}
          </button>
        </div>
      </div>

      <div className="w-full max-w-lg mx-auto my-8 p-6 sm:p-8 rounded-2xl border border-[#E2E6EC] dark:border-[#252D3A] bg-white dark:bg-[#151A22] shadow-xl space-y-5">
        <div>
          <h1 className="text-xl font-extrabold">
            {step === "form"
              ? language === "vi"
                ? "Tạo tài khoản Gia chủ Austec"
                : "Create Austec Home Account"
              : "Xác thực OTP đăng ký tài khoản"}
          </h1>
          <p className="text-xs text-[#525D6F] dark:text-[#9BA4B2] mt-1">
            {step === "form"
              ? language === "vi"
                ? "Tài khoản dùng chung trên cả phiên bản Web và ứng dụng di động Austec Green Technology."
                : "One account for both Austec Web and Mobile App."
              : "Nhập mã OTP 6 chữ số đã gửi tới Gmail hoặc Zalo để kích hoạt tài khoản ngay."}
          </p>
        </div>

        {errorMsg && (
          <div className="p-3 rounded-xl bg-rose-500/10 border border-rose-500/20 text-xs text-rose-500 font-medium">
            {errorMsg}
          </div>
        )}

        {step === "form" ? (
          <>
            <form onSubmit={handleFormNext} autoComplete="off" className="space-y-3.5">
              <div>
                <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                  Họ và tên gia chủ *
                </label>
                <div className="relative">
                  <User className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                  <input
                    type="text"
                    name="customer_reg_name"
                    autoComplete="off"
                    value={fullName}
                    onChange={(e) => setFullName(e.target.value)}
                    placeholder="Nhập họ và tên"
                    className="w-full pl-10 pr-4 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                    required
                  />
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Số điện thoại *
                  </label>
                  <div className="relative">
                    <Phone className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                    <input
                      type="tel"
                      name="customer_reg_phone"
                      autoComplete="off"
                      value={phoneNumber}
                      onChange={(e) => setPhoneNumber(e.target.value)}
                      placeholder="Nhập số điện thoại"
                      className="w-full pl-10 pr-3 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                      required
                    />
                  </div>
                </div>
                <div>
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Email nhận mã OTP *
                  </label>
                  <div className="relative">
                    <Mail className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                    <input
                      type="email"
                      name="customer_reg_email"
                      autoComplete="off"
                      value={email}
                      onChange={(e) => setEmail(e.target.value)}
                      placeholder="Nhập địa chỉ email"
                      className="w-full pl-10 pr-3 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                      required
                    />
                  </div>
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-3 gap-3">
                <div>
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Tỉnh / Thành
                  </label>
                  <select
                    value={province}
                    onChange={(e) => setProvince(e.target.value)}
                    className="w-full px-3 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                  >
                    <option value="">Chọn tỉnh / thành phố</option>
                    {PROVINCES.map((p) => (
                      <option key={p} value={p}>
                        {p}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="sm:col-span-2">
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Địa chỉ lắp đặt
                  </label>
                  <div className="relative">
                    <MapPin className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                    <input
                      type="text"
                      name="customer_reg_address"
                      autoComplete="off"
                      value={address}
                      onChange={(e) => setAddress(e.target.value)}
                      placeholder="Nhập địa chỉ lắp đặt"
                      className="w-full pl-10 pr-3 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                    />
                  </div>
                </div>
              </div>

              <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
                <div>
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Mật khẩu (≥ 8 ký tự) *
                  </label>
                  <div className="relative">
                    <Lock className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                    <input
                      type={showPassword ? "text" : "password"}
                      name="customer_reg_password"
                      autoComplete="new-password"
                      value={password}
                      onChange={(e) => setPassword(e.target.value)}
                      placeholder="Tối thiểu 8 ký tự"
                      className="w-full pl-10 pr-9 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                      required
                    />
                    <button
                      type="button"
                      onClick={() => setShowPassword(!showPassword)}
                      className="absolute right-2.5 top-2.5 text-[#7B8596]"
                    >
                      {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                    </button>
                  </div>
                </div>
                <div>
                  <label className="block text-xs font-semibold mb-1 text-[#525D6F] dark:text-[#9BA4B2]">
                    Nhập lại mật khẩu *
                  </label>
                  <div className="relative">
                    <Lock className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                    <input
                      type={showPassword ? "text" : "password"}
                      name="customer_reg_confirm"
                      autoComplete="new-password"
                      value={confirmPassword}
                      onChange={(e) => setConfirmPassword(e.target.value)}
                      placeholder="Nhập lại mật khẩu"
                      className="w-full pl-10 pr-4 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                      required
                    />
                  </div>
                </div>
              </div>

              <div>
                <label className="block text-xs font-semibold mb-1.5 text-[#525D6F] dark:text-[#9BA4B2]">
                  Kênh nhận mã xác thực OTP *
                </label>
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => setOtpChannel("EMAIL")}
                    className={`flex items-center justify-center gap-1.5 py-2 rounded-xl border text-xs font-semibold cursor-pointer ${
                      otpChannel === "EMAIL"
                        ? "border-blue-600 bg-blue-600/10 text-blue-600 dark:text-blue-400"
                        : "border-[#E2E6EC] dark:border-[#252D3A]"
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
                        ? "cursor-not-allowed border-[#E2E6EC] dark:border-[#252D3A]"
                        : otpChannel === "ZALO"
                        ? "border-blue-600 bg-blue-600/10 text-blue-600 dark:text-blue-400 cursor-pointer"
                        : "border-[#E2E6EC] dark:border-[#252D3A] cursor-pointer"
                    }`}
                  >
                    <MessageSquare className="w-3.5 h-3.5" />
                    <span>{zaloAvailable ? "Zalo OTP" : "Zalo (chưa bật)"}</span>
                  </button>
                </div>
              </div>

              <button
                type="submit"
                disabled={isSendingOtp}
                className="w-full py-2.5 px-4 rounded-xl bg-blue-600 hover:bg-blue-500 disabled:opacity-50 text-white text-sm font-bold flex items-center justify-center gap-2 transition-all cursor-pointer"
              >
                {isSendingOtp ? (
                  <>
                    <Loader2 className="w-4 h-4 animate-spin" />
                    <span>Đang gửi mã OTP...</span>
                  </>
                ) : (
                  <>
                    <span>Gửi mã OTP & Tiếp tục</span>
                    <ArrowRight className="w-4 h-4" />
                  </>
                )}
              </button>
            </form>

            <div className="pt-2 flex flex-col items-center gap-2.5">
              <span className="text-[11px] text-[#7B8596]">Hoặc đăng ký nhanh bằng Google</span>
              {googleClientId ? (
                <GoogleSignInButtonGroup
                  onIdToken={async (cred) => {
                    if (!cred) return;
                    const res = await registerWithGoogle(cred, phoneNumber);
                    if (res.success) {
                      toast.success("Đăng ký bằng Google thành công!");
                      router.push("/");
                    } else {
                      setErrorMsg(res.error || "Lỗi đăng ký Google.");
                    }
                  }}
                  onAccessToken={async (at) => {
                    if (!at) return;
                    const res = await registerWithGoogle(undefined, phoneNumber, at);
                    if (res.success) {
                      toast.success("Đăng ký bằng Google thành công!");
                      router.push("/");
                    } else {
                      setErrorMsg(res.error || "Lỗi đăng ký Google.");
                    }
                  }}
                  onError={() => setErrorMsg("Lỗi kết nối Google.")}
                  theme={theme === "dark" ? "filled_black" : "outline"}
                  width="380"
                  text="signup_with"
                  switchLabel="Hoặc chọn tài khoản Google khác"
                  disabled={isLoading || isSendingOtp}
                />
              ) : (
                <button
                  type="button"
                  onClick={() =>
                    toast.info(
                      "Chưa cấu hình Google Client ID từ Backend hoặc biến môi trường."
                    )
                  }
                  className="w-full py-2.5 px-4 rounded-xl bg-[#F6F7F9] dark:bg-[#1C232E] border border-[#E2E6EC] dark:border-[#252D3A] text-xs font-semibold flex items-center justify-center gap-2.5 cursor-pointer"
                >
                  <span>Đăng ký bằng Google</span>
                </button>
              )}
            </div>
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
                    ? "border-blue-600 bg-blue-600/10 text-blue-600 dark:text-blue-400"
                    : "border-[#E2E6EC] dark:border-[#252D3A]"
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
                    ? "cursor-not-allowed border-[#E2E6EC] dark:border-[#252D3A]"
                    : otpChannel === "ZALO"
                    ? "border-blue-600 bg-blue-600/10 text-blue-600 dark:text-blue-400 cursor-pointer"
                    : "border-[#E2E6EC] dark:border-[#252D3A] cursor-pointer"
                }`}
              >
                <MessageSquare className="w-3.5 h-3.5" />
                <span>Zalo OTP</span>
              </button>
            </div>

            {otpSentMsg && (
              <div className="p-3 rounded-xl bg-emerald-500/10 border border-emerald-500/20 text-xs text-emerald-600 dark:text-emerald-400 flex items-center gap-2">
                <CheckCircle2 className="w-4 h-4 shrink-0" />
                <span>{otpSentMsg}</span>
              </div>
            )}

            <div>
              <label className="block text-xs font-semibold mb-1.5 text-[#525D6F] dark:text-[#9BA4B2]">
                Nhập mã OTP (6 chữ số)
              </label>
              <div className="flex gap-2">
                <div className="relative flex-1">
                  <KeyRound className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                  <input
                    type="text"
                    name="register_otp_code"
                    autoComplete="one-time-code"
                    inputMode="numeric"
                    maxLength={6}
                    autoFocus
                    value={otpCode}
                    onChange={(e) => setOtpCode(e.target.value.replace(/\D/g, ""))}
                    placeholder="Nhập 6 chữ số"
                    className="w-full pl-10 pr-3 py-2.5 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-[#F6F7F9] dark:bg-[#1C232E] text-sm font-mono tracking-widest focus:outline-none focus:border-blue-500"
                    required
                  />
                </div>
                <button
                  type="button"
                  disabled={isSendingOtp || cooldowns[otpChannel] > 0}
                  onClick={() => handleSendOtp(otpChannel)}
                  className="px-3.5 py-2 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] text-xs font-semibold disabled:opacity-50 cursor-pointer whitespace-nowrap"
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
                  setErrorMsg(null);
                }}
                className="px-3.5 py-2.5 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] text-xs font-semibold flex items-center gap-1.5 cursor-pointer"
              >
                <ArrowLeft className="w-3.5 h-3.5" />
                <span>Sửa thông tin</span>
              </button>
              <button
                type="submit"
                disabled={isLoading || otpCode.trim().length !== 6}
                className="flex-1 py-2.5 px-4 rounded-xl bg-blue-600 hover:bg-blue-500 disabled:opacity-50 text-white text-sm font-bold flex items-center justify-center gap-2 transition-all cursor-pointer"
              >
                {isLoading ? (
                  <Loader2 className="w-4 h-4 animate-spin" />
                ) : (
                  <>
                    <span>Xác nhận & Tạo tài khoản</span>
                    <CheckCircle2 className="w-4 h-4" />
                  </>
                )}
              </button>
            </div>
          </form>
        )}

        <div className="pt-3 border-t border-[#E2E6EC] dark:border-[#252D3A] text-center text-xs">
          <span className="text-[#525D6F] dark:text-[#9BA4B2]">Đã có tài khoản? </span>
          <Link href="/login" className="font-bold text-blue-600 dark:text-blue-400 hover:underline">
            Đăng nhập ngay
          </Link>
        </div>
      </div>

      <div className="text-center text-xs text-[#7B8596] font-mono">
        Austec Green Technology • 2026
      </div>
    </div>
  );
}
