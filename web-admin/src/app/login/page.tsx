"use client";

import React, { useState, useEffect } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { GoogleSignInButtonGroup } from "@/components/GoogleSignInButtonGroup";
import { useCustomerAuth } from "@/customer/context/CustomerAuthContext";
import { useLanguage } from "@/context/LanguageContext";
import { useTheme } from "@/context/ThemeContext";
import {
  Home,
  Lock,
  User,
  Eye,
  EyeOff,
  ArrowRight,
  Sun,
  Moon,
  Languages,
  Loader2,
  DoorOpen,
  Video,
  Zap,
} from "lucide-react";
import { toast } from "sonner";

export default function CustomerLoginPage() {
  const router = useRouter();
  const { login, loginWithGoogle, authConfig, isAuthenticated } = useCustomerAuth();
  const { language, setLanguage } = useLanguage();
  const { theme, toggleTheme } = useTheme();

  const [identifier, setIdentifier] = useState("");
  const [password, setPassword] = useState("");
  const [showPassword, setShowPassword] = useState(false);
  const [isLoading, setIsLoading] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const googleClientId =
    authConfig.googleWebClientId || process.env.NEXT_PUBLIC_GOOGLE_CLIENT_ID || "";

  useEffect(() => {
    if (isAuthenticated) {
      router.replace("/");
    }
  }, [isAuthenticated, router]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setErrorMsg(null);
    setIsLoading(true);
    try {
      const res = await login(identifier, password);
      if (res.success) {
        toast.success(
          language === "vi"
            ? "Đăng nhập thành công! Chào mừng về nhà."
            : "Signed in successfully! Welcome home."
        );
        router.push("/");
      } else {
        setErrorMsg(res.error || "Đăng nhập thất bại.");
      }
    } finally {
      setIsLoading(false);
    }
  };

  const handleGoogleLogin = async (credential?: string, accessToken?: string) => {
    if (!credential && !accessToken) return;
    setErrorMsg(null);
    setIsLoading(true);
    try {
      const res = await loginWithGoogle(credential, accessToken);
      if (res.success) {
        toast.success(
          res.isNewUser
            ? language === "vi"
              ? "Đã tự động tạo tài khoản và đăng nhập bằng Google thành công!"
              : "Account created and signed in with Google!"
            : language === "vi"
            ? "Đăng nhập bằng Google thành công!"
            : "Signed in with Google successfully!"
        );
        router.push("/");
      } else {
        setErrorMsg(res.error || "Đăng nhập Google thất bại.");
      }
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="h-screen w-full overflow-y-auto bg-[#F6F7F9] dark:bg-[#0D1015] text-[#11161F] dark:text-[#F3F5F8] flex flex-col lg:flex-row">
      {/* Left Showcase Panel (Desktop) */}
      <div className="hidden lg:flex lg:w-7/12 relative overflow-hidden bg-[#151A22] text-white p-12 flex-col justify-between border-r border-[#252D3A]">
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 rounded-2xl bg-blue-600 flex items-center justify-center p-2 shadow-lg">
            <img src="/logo-app.webp" alt="Austec" className="w-full h-full object-contain rounded" />
          </div>
          <div>
            <h1 className="text-base font-extrabold tracking-tight">AUSTEC GREEN TECHNOLOGY</h1>
            <p className="text-xs text-[#9BA4B2] font-mono">Web Desktop Cockpit • Cloud & Realtime IoT</p>
          </div>
        </div>

        <div className="max-w-xl space-y-6 my-auto">
          <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-blue-600/15 border border-blue-500/30 text-blue-400 text-xs font-semibold">
            <Home className="w-3.5 h-3.5" />
            <span>
              {language === "vi"
                ? "Hệ sinh thái Nhà thông minh Austec Green Technology"
                : "Austec Green Technology Ecosystem on Web"}
            </span>
          </div>

          <h2 className="text-3xl xl:text-4xl font-extrabold tracking-tight leading-tight">
            {language === "vi"
              ? "Điều khiển toàn bộ ngôi nhà của bạn trực quan chỉ với 1 cú nhấp chuột."
              : "Control your entire smart home intuitively with one-click precision."}
          </h2>

          <p className="text-sm text-[#9BA4B2] leading-relaxed">
            {language === "vi"
              ? "Đồng bộ tức thời với ứng dụng di động Austec Green Technology: vận hành cửa cuốn, giám sát dàn Camera WebRTC 4K, theo dõi công tơ chống giật & hệ thống Pin BMS 16S, phân quyền thành viên gia đình và chat trực tiếp với kỹ thuật viên CSKH."
              : "Real-time synchronization with the Austec Green Technology mobile app: operate roller doors, monitor 4K WebRTC camera walls, inspect SmartMetter & 16S BMS battery cells, manage family permissions, and chat live with support."}
          </p>

          <div className="grid grid-cols-3 gap-3 pt-2">
            <div className="p-4 rounded-2xl bg-[#1C232E] border border-[#252D3A] space-y-1.5">
              <DoorOpen className="w-5 h-5 text-blue-400" />
              <div className="text-xs font-bold">Cửa cuốn & Ổ cắm</div>
              <p className="text-[11px] text-[#9BA4B2]">Điều khiển 1-Click, khóa trẻ em & lịch sử hộp đen</p>
            </div>
            <div className="p-4 rounded-2xl bg-[#1C232E] border border-[#252D3A] space-y-1.5">
              <Video className="w-5 h-5 text-cyan-400" />
              <div className="text-xs font-bold">Camera Wall 4K</div>
              <p className="text-[11px] text-[#9BA4B2]">Xem đồng thời 4–9 camera trực tiếp trên màn hình lớn</p>
            </div>
            <div className="p-4 rounded-2xl bg-[#1C232E] border border-[#252D3A] space-y-1.5">
              <Zap className="w-5 h-5 text-amber-400" />
              <div className="text-xs font-bold">Công tơ & BMS 16S</div>
              <p className="text-[11px] text-[#9BA4B2]">Giám sát điện năng kW, điện áp từng cell & cảnh báo</p>
            </div>
          </div>
        </div>

        <div className="flex items-center justify-between text-xs text-[#6B7484] font-mono">
          <span>© 2026 AUSTEC GROUP • All rights reserved</span>
        </div>
      </div>

      {/* Right Login Card */}
      <div className="flex-1 flex flex-col justify-between p-6 sm:p-10">
        <div className="flex items-center justify-between">
          <div className="flex items-center gap-2.5 lg:hidden">
            <img src="/logo-app.webp" alt="Austec" className="w-8 h-8 rounded-xl" />
            <span className="font-extrabold text-sm">AUSTEC GREEN TECHNOLOGY</span>
          </div>
          <div className="flex items-center gap-2 ml-auto">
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

        <div className="w-full max-w-md mx-auto my-auto space-y-6">
          <div>
            <h2 className="text-2xl font-extrabold tracking-tight">
              {language === "vi" ? "Đăng nhập Nhà của tôi" : "Sign in to My Home"}
            </h2>
            <p className="text-xs text-[#525D6F] dark:text-[#9BA4B2] mt-1">
              {language === "vi"
                ? "Sử dụng tài khoản ứng dụng Austec Green Technology để tiếp tục."
                : "Use your Austec Green Technology account to continue."}
            </p>
          </div>

          {errorMsg && (
            <div className="p-3.5 rounded-xl bg-rose-500/10 border border-rose-500/20 text-xs text-rose-600 dark:text-rose-400 font-medium">
              {errorMsg}
            </div>
          )}

          <form onSubmit={handleSubmit} autoComplete="off" className="space-y-4">
            <div>
              <label className="block text-xs font-semibold mb-1.5 text-[#525D6F] dark:text-[#9BA4B2]">
                {language === "vi" ? "Số điện thoại hoặc Email" : "Phone Number or Email"}
              </label>
              <div className="relative">
                <User className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                <input
                  type="text"
                  name="customer_login_account"
                  autoComplete="off"
                  value={identifier}
                  onChange={(e) => setIdentifier(e.target.value)}
                  placeholder={
                    language === "vi"
                      ? "Nhập số điện thoại hoặc email"
                      : "Enter phone number or email"
                  }
                  className="w-full pl-10 pr-4 py-2.5 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-white dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                  required
                />
              </div>
            </div>

            <div>
              <div className="flex items-center justify-between mb-1.5">
                <label className="text-xs font-semibold text-[#525D6F] dark:text-[#9BA4B2]">
                  {language === "vi" ? "Mật khẩu" : "Password"}
                </label>
                <Link
                  href="/forgot-password"
                  className="text-xs font-semibold text-blue-600 dark:text-blue-400 hover:underline"
                >
                  {language === "vi" ? "Quên mật khẩu?" : "Forgot password?"}
                </Link>
              </div>
              <div className="relative">
                <Lock className="w-4 h-4 absolute left-3.5 top-3 text-[#7B8596]" />
                <input
                  type={showPassword ? "text" : "password"}
                  name="customer_login_secret"
                  autoComplete="new-password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder={language === "vi" ? "Nhập mật khẩu" : "Enter password"}
                  className="w-full pl-10 pr-10 py-2.5 rounded-xl border border-[#E2E6EC] dark:border-[#252D3A] bg-white dark:bg-[#1C232E] text-sm focus:outline-none focus:border-blue-500"
                  required
                />
                <button
                  type="button"
                  onClick={() => setShowPassword(!showPassword)}
                  className="absolute right-3 top-2.5 text-[#7B8596] hover:text-[#11161F] dark:hover:text-white cursor-pointer"
                >
                  {showPassword ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
                </button>
              </div>
            </div>

            <button
              type="submit"
              disabled={isLoading}
              className="w-full py-2.5 px-4 rounded-xl bg-blue-600 hover:bg-blue-500 disabled:opacity-50 text-white text-sm font-bold flex items-center justify-center gap-2 transition-all shadow-sm cursor-pointer"
            >
              {isLoading ? (
                <Loader2 className="w-4 h-4 animate-spin" />
              ) : (
                <>
                  <span>{language === "vi" ? "Vào Bảng Điều Khiển Nhà" : "Sign In"}</span>
                  <ArrowRight className="w-4 h-4" />
                </>
              )}
            </button>
          </form>

          <div className="space-y-3">
            <div className="relative flex py-1 items-center">
              <div className="flex-grow border-t border-[#E2E6EC] dark:border-[#252D3A]" />
              <span className="flex-shrink mx-3 text-[11px] text-[#7B8596]">
                {language === "vi" ? "Hoặc tiếp tục với" : "Or continue with"}
              </span>
              <div className="flex-grow border-t border-[#E2E6EC] dark:border-[#252D3A]" />
            </div>
            {googleClientId ? (
              <GoogleSignInButtonGroup
                onIdToken={(cred) => handleGoogleLogin(cred, undefined)}
                onAccessToken={(at) => handleGoogleLogin(undefined, at)}
                onError={() => setErrorMsg("Không thể xác thực với Google.")}
                theme={theme === "dark" ? "filled_black" : "outline"}
                width="380"
                text="signin_with"
                switchLabel={
                  language === "vi"
                    ? "Hoặc chọn tài khoản Google khác"
                    : "Or sign in with another Google account"
                }
                disabled={isLoading}
              />
            ) : (
              <button
                type="button"
                onClick={() =>
                  toast.info(
                    "Chưa cấu hình Google Client ID từ Backend hoặc biến môi trường. Vui lòng kiểm tra cấu hình máy chủ."
                  )
                }
                className="w-full py-2.5 px-4 rounded-xl bg-white dark:bg-[#1C232E] border border-[#E2E6EC] dark:border-[#252D3A] hover:bg-slate-50 dark:hover:bg-slate-800/80 text-xs font-semibold text-[#11161F] dark:text-[#F3F5F8] flex items-center justify-center gap-2.5 transition cursor-pointer"
              >
                <svg className="w-4 h-4" viewBox="0 0 24 24">
                  <path
                    fill="#4285F4"
                    d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92c-.26 1.37-1.04 2.53-2.21 3.31v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.09z"
                  />
                  <path
                    fill="#34A853"
                    d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z"
                  />
                  <path
                    fill="#FBBC05"
                    d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z"
                  />
                  <path
                    fill="#EA4335"
                    d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z"
                  />
                </svg>
                <span>
                  {language === "vi" ? "Đăng nhập bằng Google" : "Sign in with Google"}
                </span>
              </button>
            )}
          </div>

          <div className="pt-2 border-t border-[#E2E6EC] dark:border-[#252D3A] flex flex-col sm:flex-row items-center justify-between gap-2 text-xs">
            <span className="text-[#525D6F] dark:text-[#9BA4B2]">
              {language === "vi" ? "Chưa có tài khoản gia chủ?" : "Don't have an account?"}
            </span>
            <Link href="/register" className="font-bold text-blue-600 dark:text-blue-400 hover:underline">
              {language === "vi" ? "Đăng ký tài khoản mới →" : "Create an account →"}
            </Link>
          </div>
        </div>

        <div className="text-center lg:hidden pt-4 text-[11px] text-[#7B8596] font-mono">
          © 2026 AUSTEC GROUP
        </div>
      </div>
    </div>
  );
}

