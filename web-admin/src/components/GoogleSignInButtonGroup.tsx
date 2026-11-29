"use client";

import React, { useEffect, useState } from "react";
import { GoogleLogin, useGoogleLogin } from "@react-oauth/google";
import { UserPlus } from "lucide-react";

interface GoogleSignInButtonGroupProps {
  onIdToken: (credential?: string) => void | Promise<void>;
  onAccessToken: (accessToken?: string) => void | Promise<void>;
  onError?: () => void;
  theme?: "outline" | "filled_black" | "filled_blue";
  width?: string;
  text?: "signin_with" | "signup_with" | "continue_with" | "signin";
  switchLabel?: string;
  disabled?: boolean;
}

/**
 * Nút đăng nhập Google ổn định sau khi đăng xuất SPA:
 * - Tắt auto_select & FedCM cache lỗi khi re-mount sau logout
 * - Vẫn hiển thị gợi ý tài khoản Google cũ để bấm 1 chạm
 * - Luôn có nút "Chọn tài khoản Google khác" (prompt=select_account) để đổi Gmail dễ dàng
 */
export function GoogleSignInButtonGroup({
  onIdToken,
  onAccessToken,
  onError,
  theme = "outline",
  width = "380",
  text = "signin_with",
  switchLabel = "Hoặc chọn tài khoản Google khác",
  disabled = false,
}: GoogleSignInButtonGroupProps) {
  const [mountKey, setMountKey] = useState(0);

  useEffect(() => {
    try {
      const g = (window as any)?.google?.accounts?.id;
      if (g && typeof g.cancel === "function") g.cancel();
      if (g && typeof g.disableAutoSelect === "function") g.disableAutoSelect();
    } catch {
      // ignore
    }
    setMountKey((k) => k + 1);
  }, []);

  const openAccountChooser = useGoogleLogin({
    onSuccess: (tokenResponse) => {
      if (tokenResponse?.access_token) {
        onAccessToken(tokenResponse.access_token);
      } else {
        onError?.();
      }
    },
    onError: () => {
      onError?.();
    },
    prompt: "select_account",
    scope: "openid email profile",
  });

  return (
    <div className="flex flex-col items-center gap-2 w-full">
      <div className={`flex justify-center w-full ${disabled ? "pointer-events-none opacity-60" : ""}`}>
        <GoogleLogin
          key={`gsi-${mountKey}-${theme}-${text}`}
          onSuccess={(res) => onIdToken(res.credential)}
          onError={() => onError?.()}
          theme={theme}
          shape="rectangular"
          size="large"
          width={width}
          text={text}
          useOneTap={false}
          auto_select={false}
          use_fedcm_for_prompt={false}
        />
      </div>
      <button
        type="button"
        disabled={disabled}
        onClick={() => openAccountChooser()}
        className="inline-flex items-center gap-1.5 text-xs font-medium text-blue-600 dark:text-blue-400 hover:underline disabled:opacity-50 cursor-pointer py-0.5"
      >
        <UserPlus className="w-3.5 h-3.5" />
        <span>{switchLabel}</span>
      </button>
    </div>
  );
}

