const DEFAULT_CLOUD_API_URL = "https://austec-backend.onrender.com";

export function isCustomApiOverrideAllowed(): boolean {
  return (
    process.env.NODE_ENV !== "production" ||
    process.env.NEXT_PUBLIC_ALLOW_CUSTOM_API === "true"
  );
}

export function getApiBaseUrl(): string {
  // 1. Chỉ cho phép override URL API trong môi trường Dev/Local (tránh lộ Bearer token sang host lạ ở Production)
  if (typeof window !== "undefined" && isCustomApiOverrideAllowed()) {
    const customUrl = localStorage.getItem("austec_custom_api_url");
    if (customUrl && customUrl.trim()) {
      let url = customUrl.trim().replace(/\/+$/, "");
      if (url.endsWith("/api")) {
        url = url.slice(0, -4);
      }
      return url;
    }
  }

  // 2. Ưu tiên biến môi trường khai báo trong .env.local hoặc hosting (Vercel / VPS)
  if (process.env.NEXT_PUBLIC_API_URL) {
    let url = process.env.NEXT_PUBLIC_API_URL.trim().replace(/\/+$/, "");
    if (url.endsWith("/api")) {
      url = url.slice(0, -4);
    }
    return url;
  }

  // 3. Fallback Cloud API mặc định
  return DEFAULT_CLOUD_API_URL;
}

export function setCustomApiUrl(url: string | null) {
  if (typeof window !== "undefined" && isCustomApiOverrideAllowed()) {
    if (url && url.trim()) {
      localStorage.setItem("austec_custom_api_url", url.trim());
    } else {
      localStorage.removeItem("austec_custom_api_url");
    }
  }
}

export function getWsChatUrl(token?: string): string {
  let baseWs = "";

  // 1. Ưu tiên biến môi trường WebSocket nếu có khai báo
  if (process.env.NEXT_PUBLIC_WS_URL) {
    baseWs = process.env.NEXT_PUBLIC_WS_URL.trim().replace(/\/+$/, "");
  } else {
    // 2. Tự động suy ra WebSocket từ API Base URL (HTTPS => WSS, HTTP => WS)
    const apiBase = getApiBaseUrl();
    if (apiBase.startsWith("http://")) {
      baseWs = apiBase.replace("http://", "ws://") + "/ws/chat";
    } else if (apiBase.startsWith("https://")) {
      baseWs = apiBase.replace("https://", "wss://") + "/ws/chat";
    } else {
      baseWs = "ws://localhost:4000/ws/chat";
    }
  }

  const cleanToken = (token || "").trim();
  if (!cleanToken) return baseWs;
  const sep = baseWs.includes("?") ? "&" : "?";
  return `${baseWs}${sep}token=${encodeURIComponent(cleanToken)}`;
}
