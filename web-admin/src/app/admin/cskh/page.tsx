"use client";

import React, { useState, useEffect, useMemo, useRef, Suspense, useCallback } from "react";
import { toast } from "sonner";
import { useSearchParams } from "next/navigation";
import { X, Forward, Check } from "lucide-react";
import { usePermissions } from "@/context/PermissionContext";
import { AccessDenied } from "@/components/AccessDenied";
import { Ticket, TicketMessage, SupportRequestTicket } from "./types";
import { cskhService } from "./cskh-service";
import { storeService } from "../store/store-service";
import {
  CskhHeader,
  TicketListPanel,
  ChatConversationArea,
  CustomerDevicePanel,
  SupportTicketsTab,
} from "./components";
import { getWsChatUrl } from "@/context/apiConfig";
import { ChatAttachment, ChatStickerItem } from "@/components/chat/chat-types";
import { ChatUserAvatar } from "@/components/chat/ChatAvatar";

function CSKHContent() {
  const { canView } = usePermissions();
  const searchParams = useSearchParams();
  const tabParam = searchParams.get("tab");
  const [activeTab, setActiveTab] = useState<"chat" | "tickets">(tabParam === "tickets" ? "tickets" : "chat");

  const currentStaff = useMemo(() => {
    if (typeof window === "undefined") return { id: "admin-001", fullName: "Kỹ thuật viên Austec" };
    try {
      const raw = localStorage.getItem("austec_auth_user");
      if (raw) {
        const u = JSON.parse(raw);
        return { id: String(u.id || "admin-001"), fullName: u.fullName || "Kỹ thuật viên Austec" };
      }
    } catch {}
    return { id: "admin-001", fullName: "Kỹ thuật viên Austec" };
  }, []);

  const switchTab = (tab: "chat" | "tickets") => {
    setActiveTab(tab);
    if (typeof window !== "undefined") {
      window.history.replaceState(null, "", `/admin/cskh?tab=${tab}`);
    }
  };

  useEffect(() => {
    if (tabParam === "tickets") setActiveTab("tickets");
    else if (tabParam === "chat") setActiveTab("chat");
  }, [tabParam]);

  // Chat State
  const [tickets, setTickets] = useState<Ticket[]>([]);
  const [selectedTicketId, setSelectedTicketId] = useState<string>("");
  const [ticketSearch, setTicketSearch] = useState("");
  const [replyText, setReplyText] = useState("");
  const [isRebooting, setIsRebooting] = useState(false);
  const [wsStatus, setWsStatus] = useState<"connecting" | "connected" | "disconnected">("connecting");
  const [selectedProductInfo, setSelectedProductInfo] = useState<any>(null);
  const [storeProducts, setStoreProducts] = useState<any[]>([]);

  // Forward modal for CSKH
  const [forwardingMsg, setForwardingMsg] = useState<TicketMessage | null>(null);
  const [forwardTargets, setForwardTargets] = useState<string[]>([]);
  const [forwarding, setForwarding] = useState(false);

  const wsRef = useRef<WebSocket | null>(null);

  const normalizeIncomingMessage = useCallback((msg: any): TicketMessage => {
    const isCskhSender =
      msg.senderRole === "CSKH" || msg.senderRole === "ADMIN" || msg.sender === "CSKH";
    const rawAttachments = Array.isArray(msg.attachments) ? msg.attachments : [];
    const attUrls =
      msg.attachmentUrls ||
      msg.images ||
      rawAttachments.map((a: any) => (typeof a === "string" ? a : a?.url || "")).filter(Boolean);
    const createdAt = msg.createdAt || new Date().toISOString();
    const d = new Date(createdAt);
    const timeStr =
      msg.time ||
      (!Number.isNaN(d.getTime())
        ? `${String(d.getHours()).padStart(2, "0")}:${String(d.getMinutes()).padStart(2, "0")}`
        : "Vừa xong");

    return {
      id: msg.id,
      clientTempId: msg.clientTempId,
      conversationId: msg.conversationId || msg.ticketId,
      senderId: msg.senderId,
      senderName: msg.senderName,
      senderAvatar: msg.senderAvatar,
      sender: isCskhSender ? "CSKH" : "user",
      senderRole: msg.senderRole || (isCskhSender ? "CSKH" : "CUSTOMER"),
      messageType: msg.messageType || "TEXT",
      text: msg.isRecalled ? "" : (msg.text ?? msg.content ?? msg.message ?? ""),
      message: msg.isRecalled ? "" : (msg.message ?? msg.content ?? msg.text ?? ""),
      content: msg.isRecalled ? "" : (msg.content ?? msg.text ?? msg.message ?? ""),
      time: timeStr,
      createdAt,
      attachmentUrls: msg.isRecalled ? [] : attUrls,
      images: msg.isRecalled ? [] : attUrls,
      attachments: msg.isRecalled ? [] : rawAttachments,
      metadata: msg.metadata || {},
      replyToId: msg.replyToId ?? null,
      replySnapshot: msg.replySnapshot ?? null,
      reactions: msg.isRecalled ? {} : (msg.reactions || {}),
      isPinned: Boolean(!msg.isRecalled && msg.isPinned),
      pinnedBy: msg.pinnedBy ?? null,
      pinnedByName: msg.pinnedByName ?? null,
      isRecalled: Boolean(msg.isRecalled),
      forwardedFrom: msg.forwardedFrom ?? null,
      selectedDevice: msg.selectedDevice || msg.metadata?.selectedDevice,
    };
  }, []);

  const mergeTicketMessages = useCallback((existing: TicketMessage[], incoming: TicketMessage): TicketMessage[] => {
    const idx = existing.findIndex((x) => {
      if (incoming.id && x.id && String(incoming.id) === String(x.id)) return true;
      if (incoming.clientTempId && x.clientTempId && incoming.clientTempId === x.clientTempId) return true;
      return false;
    });
    if (idx >= 0) {
      const next = [...existing];
      next[idx] = { ...next[idx], ...incoming };
      return next;
    }
    return [...existing, incoming];
  }, []);

  const deduplicateTicketMessages = useCallback((msgs: any[]): TicketMessage[] => {
    if (!Array.isArray(msgs)) return [];
    let acc: TicketMessage[] = [];
    for (const raw of msgs) {
      acc = mergeTicketMessages(acc, normalizeIncomingMessage(raw));
    }
    return acc;
  }, [mergeTicketMessages, normalizeIncomingMessage]);

  const fetchLiveTickets = useCallback(() => {
    cskhService.getTickets().then((raw) => {
      if (raw && Array.isArray(raw)) {
        const cleaned = raw.map((t: any) => ({
          ...t,
          messages: deduplicateTicketMessages(t.messages),
        }));
        setTickets(cleaned);
        setSelectedTicketId((prev) => {
          if (!prev && cleaned.length > 0) return cleaned[0].id;
          if (prev && !cleaned.some((t: any) => t.id === prev) && cleaned.length > 0) return cleaned[0].id;
          return prev;
        });
      }
    });
  }, [deduplicateTicketMessages]);

  // WebSocket lifecycle
  useEffect(() => {
    fetchLiveTickets();

    let ws: WebSocket | null = null;
    let reconnectTimer: ReturnType<typeof setTimeout> | null = null;
    let closed = false;

    const connectWebSocket = () => {
      if (closed) return;
      try {
        const adminToken =
          typeof window !== "undefined" ? localStorage.getItem("austec_auth_token") || "" : "";
        if (!adminToken) {
          setWsStatus("disconnected");
          return;
        }
        const wsUrl = getWsChatUrl(adminToken);
        ws = new WebSocket(wsUrl);
        wsRef.current = ws;

        ws.onopen = () => {
          setWsStatus("connected");
          ws?.send(
            JSON.stringify({
              type: "JOIN",
              token: adminToken,
              role: "CSKH",
            })
          );
        };

        ws.onmessage = (event) => {
          try {
            const data = JSON.parse(event.data);
            if (data.type === "TICKETS_UPDATED" && Array.isArray(data.tickets)) {
              const cleaned = data.tickets.map((t: any) => ({
                ...t,
                messages: deduplicateTicketMessages(t.messages),
              }));
              setTickets(cleaned);
              setSelectedTicketId((prev) => {
                if (!prev && cleaned.length > 0) return cleaned[0].id;
                if (prev && !cleaned.some((t: any) => t.id === prev) && cleaned.length > 0) return cleaned[0].id;
                return prev;
              });
            } else if (data.type === "NEW_TICKET" && data.ticket) {
              const cleanedTicket = {
                ...data.ticket,
                messages: deduplicateTicketMessages(data.ticket.messages),
              };
              setTickets((prev) => [cleanedTicket, ...prev.filter((t) => t.id !== data.ticket.id)]);
              setSelectedTicketId(data.ticket.id);
              toast.info(`Khách hàng ${data.ticket.customerName} vừa gửi yêu cầu mới`);
            } else if (
              (data.type === "NEW_MESSAGE" ||
                data.type === "MESSAGE_ACK" ||
                data.type === "NEW_CONVERSATION_MESSAGE" ||
                data.type === "MESSAGE_UPDATED") &&
              (data.message || data.ticket)
            ) {
              const targetTicketId = data.ticketId || data.conversationId;
              if (!targetTicketId) return;
              const normalizedMsg = data.message ? normalizeIncomingMessage(data.message) : null;
              const isCskhSender =
                normalizedMsg &&
                (normalizedMsg.senderRole === "CSKH" ||
                  normalizedMsg.senderRole === "ADMIN" ||
                  normalizedMsg.sender === "CSKH");

              setTickets((prev) => {
                const existingIndex = prev.findIndex((t) => t.id === targetTicketId);
                if (existingIndex === -1) {
                  const newT: Ticket = data.ticket
                    ? {
                        ...data.ticket,
                        messages: deduplicateTicketMessages(
                          data.ticket.messages || (normalizedMsg ? [normalizedMsg] : [])
                        ),
                      }
                    : {
                        id: targetTicketId,
                        customerId: data.customerId || "customer",
                        customerName: data.message?.senderName || "Khách Hàng Austec",
                        customerPhone: "---",
                        customerEmail: "",
                        customerAvatar: data.message?.senderAvatar || null,
                        hardwareId: normalizedMsg?.selectedDevice?.hardwareId || "",
                        deviceName: normalizedMsg?.selectedDevice?.deviceName || "Thiết bị Austec",
                        subject: "HỖ TRỢ KỸ THUẬT & CSKH AUSTEC",
                        status: "PROCESSING",
                        priority: "NORMAL",
                        createdAt: new Date().toISOString(),
                        messages: normalizedMsg ? [normalizedMsg] : [],
                        selectedDevice: normalizedMsg?.selectedDevice,
                      };

                  setSelectedTicketId((curr) => curr || targetTicketId);
                  if (!isCskhSender && data.type !== "MESSAGE_UPDATED") {
                    toast.info(
                      `Tin nhắn mới từ ${newT.customerName}: ${normalizedMsg?.text || "[Đính kèm]"}`
                    );
                  }
                  return [newT, ...prev];
                }

                const currentT = prev[existingIndex];
                const alreadyExists = normalizedMsg
                  ? currentT.messages.some(
                      (x) =>
                        (normalizedMsg.id && x.id && String(normalizedMsg.id) === String(x.id)) ||
                        (normalizedMsg.clientTempId && x.clientTempId && normalizedMsg.clientTempId === x.clientTempId)
                    )
                  : true;
                const updatedMsgs = normalizedMsg
                  ? mergeTicketMessages(currentT.messages, normalizedMsg)
                  : currentT.messages;

                const updatedTicket: Ticket = {
                  ...currentT,
                  status: "PROCESSING",
                  messages: updatedMsgs,
                  selectedDevice: normalizedMsg?.selectedDevice || currentT.selectedDevice,
                };

                if (!isCskhSender && !alreadyExists && data.type !== "MESSAGE_UPDATED") {
                  toast.info(
                    `Tin nhắn mới từ ${currentT.customerName}: ${normalizedMsg?.text || "[Đính kèm]"}`
                  );
                }

                const next = [...prev];
                next[existingIndex] = updatedTicket;
                return next;
              });
            }
          } catch {}
        };

        ws.onclose = () => {
          setWsStatus("disconnected");
          if (!closed) reconnectTimer = setTimeout(connectWebSocket, 3000);
        };

        ws.onerror = () => setWsStatus("disconnected");
      } catch {
        setWsStatus("disconnected");
      }
    };

    connectWebSocket();
    return () => {
      closed = true;
      if (reconnectTimer) clearTimeout(reconnectTimer);
      if (ws) ws.close();
    };
  }, [fetchLiveTickets, deduplicateTicketMessages, mergeTicketMessages, normalizeIncomingMessage]);

  const currentTicket = useMemo(() => {
    return tickets.find((t) => t.id === selectedTicketId) || (tickets.length > 0 ? tickets[0] : null);
  }, [tickets, selectedTicketId]);

  useEffect(() => {
    setSelectedProductInfo(currentTicket?.selectedDevice || null);
  }, [currentTicket]);

  const filteredTickets = useMemo(() => {
    const q = ticketSearch.toLowerCase();
    return tickets.filter(
      (t) =>
        !q ||
        t.id?.toLowerCase().includes(q) ||
        t.customerName?.toLowerCase().includes(q) ||
        t.customerPhone?.includes(q) ||
        t.subject?.toLowerCase().includes(q)
    );
  }, [tickets, ticketSearch]);

  const handleSendReply = async ({
    text,
    attachments,
    replyToId,
    replySnapshot,
  }: {
    text: string;
    attachments: ChatAttachment[];
    replyToId?: number | null;
    replySnapshot?: any;
  }) => {
    if ((!text.trim() && attachments.length === 0) || !currentTicket) return;
    const now = new Date();
    const timeStr = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
    const tempId = `temp_${Date.now()}_${Math.random().toString(36).substring(2, 6)}`;
    const messageType =
      attachments.length > 0
        ? attachments[0].mediaType === "video"
          ? "VIDEO"
          : attachments[0].mediaType === "file"
            ? "FILE"
            : "IMAGE"
        : "TEXT";

    const newMsg: TicketMessage = {
      id: tempId,
      clientTempId: tempId,
      senderId: currentStaff.id,
      senderName: currentStaff.fullName,
      sender: "CSKH",
      senderRole: "CSKH",
      messageType,
      text: text.trim(),
      message: text.trim(),
      content: text.trim(),
      attachments,
      attachmentUrls: attachments.map((a) => a.url),
      replyToId: replyToId ?? null,
      replySnapshot: replySnapshot ?? null,
      reactions: {},
      time: timeStr,
      createdAt: now.toISOString(),
    };

    if (wsRef.current && wsRef.current.readyState === WebSocket.OPEN) {
      if (currentTicket.id.startsWith("cskh-")) {
        wsRef.current.send(
          JSON.stringify({
            type: "SEND_CONVERSATION_MESSAGE",
            conversationId: currentTicket.id,
            senderId: currentStaff.id,
            senderRole: "CSKH",
            senderName: currentStaff.fullName,
            content: text.trim(),
            text: text.trim(),
            messageType,
            attachments,
            replyToId,
            clientTempId: tempId,
          })
        );
      } else {
        wsRef.current.send(
          JSON.stringify({
            type: "SEND_MESSAGE",
            ticketId: currentTicket.id,
            sender: "CSKH",
            text: text.trim(),
            attachmentUrls: attachments.map((a) => a.url),
            clientTempId: tempId,
          })
        );
      }
    }

    setTickets((prev) =>
      prev.map((t) =>
        t.id === currentTicket.id ? { ...t, messages: mergeTicketMessages(t.messages, newMsg) } : t
      )
    );
    setReplyText("");

    if (!wsRef.current || wsRef.current.readyState !== WebSocket.OPEN) {
      // REST fallback đảm bảo lưu thực tế vào DB ngay cả khi socket đang tự kết nối lại
      const res = await cskhService.sendConversationMessage(currentTicket.id, {
        content: text.trim(),
        messageType,
        attachments,
        replyToId,
        clientTempId: tempId,
      });
      if (res.success && res.message) applyUpdatedMessageToCurrentTicket(res.message);
    }
  };

  const handleSendSticker = async (sticker: ChatStickerItem, replyToId?: number | null) => {
    if (!currentTicket) return;
    const now = new Date();
    const timeStr = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
    const tempId = `temp_stk_${Date.now()}`;
    const metadata = {
      stickerId: sticker.id,
      stickerPack: sticker.packId,
      stickerLabel: sticker.label,
    };

    const newMsg: TicketMessage = {
      id: tempId,
      clientTempId: tempId,
      senderId: currentStaff.id,
      senderName: currentStaff.fullName,
      sender: "CSKH",
      senderRole: "CSKH",
      messageType: "STICKER",
      text: "[Sticker]",
      content: "[Sticker]",
      message: "[Sticker]",
      metadata,
      replyToId: replyToId ?? null,
      reactions: {},
      time: timeStr,
      createdAt: now.toISOString(),
    };

    setTickets((prev) =>
      prev.map((t) =>
        t.id === currentTicket.id ? { ...t, messages: mergeTicketMessages(t.messages, newMsg) } : t
      )
    );

    if (wsRef.current && wsRef.current.readyState === WebSocket.OPEN) {
      wsRef.current.send(
        JSON.stringify({
          type: "SEND_CONVERSATION_MESSAGE",
          conversationId: currentTicket.id,
          senderId: currentStaff.id,
          senderRole: "CSKH",
          senderName: currentStaff.fullName,
          content: "[Sticker]",
          messageType: "STICKER",
          metadata,
          replyToId,
          clientTempId: tempId,
        })
      );
    } else {
      const res = await cskhService.sendConversationMessage(currentTicket.id, {
        content: "[Sticker]",
        messageType: "STICKER",
        metadata,
        replyToId,
        clientTempId: tempId,
      });
      if (res.success && res.message) applyUpdatedMessageToCurrentTicket(res.message);
    }
  };

  const applyUpdatedMessageToCurrentTicket = (rawMsg: any) => {
    if (!currentTicket || !rawMsg) return;
    const norm = normalizeIncomingMessage(rawMsg);
    setTickets((prev) =>
      prev.map((t) =>
        t.id === currentTicket.id ? { ...t, messages: mergeTicketMessages(t.messages, norm) } : t
      )
    );
  };

  const handleReactMessage = async (msg: TicketMessage, emoji: string) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const res = await cskhService.toggleReaction(id, emoji);
    if (res.success && res.message) applyUpdatedMessageToCurrentTicket(res.message);
  };

  const handleTogglePinMessage = async (msg: TicketMessage) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const nextPinned = !msg.isPinned;
    const res = await cskhService.setMessagePinned(id, nextPinned);
    if (res.success && res.message) {
      applyUpdatedMessageToCurrentTicket(res.message);
      toast.success(nextPinned ? "Đã ghim tin nhắn" : "Đã bỏ ghim tin nhắn");
    }
  };

  const handleRecallMessage = async (msg: TicketMessage) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const res = await cskhService.recallMessage(id);
    if (res.success && res.message) {
      applyUpdatedMessageToCurrentTicket(res.message);
      toast.success("Đã thu hồi tin nhắn");
    } else {
      toast.error(res.error || "Không thể thu hồi tin nhắn");
    }
  };

  const handleSubmitForward = async () => {
    if (!forwardingMsg || forwardTargets.length === 0) return;
    const id = Number(forwardingMsg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    setForwarding(true);
    try {
      const res = await cskhService.forwardMessage(id, forwardTargets);
      if (res.success) {
        toast.success("Đã chuyển tiếp tin nhắn");
        setForwardingMsg(null);
        setForwardTargets([]);
      } else {
        toast.error(res.error || "Không thể chuyển tiếp");
      }
    } finally {
      setForwarding(false);
    }
  };

  const handleSoftReboot = async () => {
    if (!currentTicket) return;
    const hwId = currentTicket.hardwareId || "AT-DOOR-01";
    setIsRebooting(true);
    toast.info(`Đang khởi động lại thiết bị ${hwId}...`);
    try {
      await cskhService.rebootDevice(hwId);
      toast.success(`Thiết bị ${hwId} đã khởi động lại thành công!`);
    } catch {
      toast.info("Đã gửi lệnh khởi động lại thiết bị.");
    } finally {
      setIsRebooting(false);
    }
  };

  // Support Requests State
  const [supportRequests, setSupportRequests] = useState<SupportRequestTicket[]>([]);
  const [selectedRequestId, setSelectedRequestId] = useState<string>("REQ-1001");
  const [requestFilterType, setRequestFilterType] = useState<string>("ALL");
  const [requestFilterStatus, setRequestFilterStatus] = useState<string>("ALL");
  const [requestSearchQuery, setRequestSearchQuery] = useState<string>("");
  const [adminReplyInput, setAdminReplyInput] = useState("");

  useEffect(() => {
    cskhService.getSupportRequests().then((res) => {
      if (res && res.length > 0) setSupportRequests(res);
    });
    storeService
      .getProducts()
      .then((prods) => {
        if (prods && prods.length > 0) setStoreProducts(prods);
      })
      .catch(() => {});
  }, []);

  const filteredSupportRequests = useMemo(() => {
    const q = requestSearchQuery.toLowerCase().trim();
    return supportRequests.filter((r) => {
      const matchSearch =
        !q ||
        r.id?.toLowerCase().includes(q) ||
        r.customerName?.toLowerCase().includes(q) ||
        r.customerPhone?.includes(q) ||
        r.description?.toLowerCase().includes(q);
      const matchType = requestFilterType === "ALL" || r.requestType === requestFilterType;
      const matchStatus = requestFilterStatus === "ALL" || r.status === requestFilterStatus;
      return matchSearch && matchType && matchStatus;
    });
  }, [supportRequests, requestSearchQuery, requestFilterType, requestFilterStatus]);

  const handleUpdateRequestStatus = async (requestId: string, newStatus: string) => {
    setSupportRequests((prev) =>
      prev.map((r) => (r.id === requestId ? { ...r, status: newStatus } : r))
    );
    cskhService.respondToRequest(requestId, "", newStatus).catch(() => {});
    toast.success(`Đã cập nhật trạng thái phiếu ${requestId}`);
  };

  const handleSendAdminResponse = (e: React.FormEvent) => {
    e.preventDefault();
    if (!adminReplyInput.trim() || !selectedRequestId) return;
    const nowStr = new Date().toLocaleString("vi-VN");
    setSupportRequests((prev) =>
      prev.map((r) =>
        r.id === selectedRequestId
          ? { ...r, adminResponse: adminReplyInput.trim(), respondedAt: nowStr, status: "RESOLVED" }
          : r
      )
    );
    cskhService.respondToRequest(selectedRequestId, adminReplyInput.trim(), "RESOLVED").catch(() => {});
    setAdminReplyInput("");
    toast.success("Đã gửi phản hồi giải quyết phiếu!");
  };

  if (!canView("mod_cskh")) {
    return <AccessDenied moduleId="mod_cskh" moduleName="Vận Hành & CSKH Hub" />;
  }

  return (
    <div className="flex flex-col h-[calc(100vh-65px)] overflow-hidden bg-slate-100 dark:bg-slate-950 p-2.5 space-y-2.5">
      <CskhHeader
        activeTab={activeTab}
        onTabChange={switchTab}
        activeChatCount={tickets.length}
        ticketCount={supportRequests.length}
        wsStatus={wsStatus}
      />

      {activeTab === "chat" ? (
        <div className="flex-1 min-h-0 flex flex-col md:flex-row gap-2.5 overflow-hidden">
          <TicketListPanel
            tickets={filteredTickets}
            selectedTicketId={selectedTicketId}
            onSelectTicket={(t) => {
              setSelectedTicketId(t.id);
              setSelectedProductInfo(t.selectedDevice || null);
            }}
            searchQuery={ticketSearch}
            onSearchChange={setTicketSearch}
          />

          <ChatConversationArea
            currentTicket={currentTicket}
            currentStaffId={currentStaff.id}
            onSelectProductInfo={setSelectedProductInfo}
            replyText={replyText}
            onReplyTextChange={setReplyText}
            onSendReply={handleSendReply}
            onSendSticker={handleSendSticker}
            onUploadFile={(file) => cskhService.uploadChatAttachment(file)}
            onReactMessage={handleReactMessage}
            onTogglePinMessage={handleTogglePinMessage}
            onRecallMessage={handleRecallMessage}
            onForwardMessage={(msg) => {
              setForwardingMsg(msg);
              setForwardTargets([]);
            }}
          />

          <CustomerDevicePanel
            selectedProductInfo={selectedProductInfo}
            currentTicket={currentTicket}
            onSoftReboot={handleSoftReboot}
            isRebooting={isRebooting}
            storeProducts={storeProducts}
            onSelectStoreProduct={(prod) => {
              setSelectedProductInfo({
                id: prod.id,
                isOwned: false,
                deviceName: prod.name,
                modelName: prod.name,
                categoryTag: prod.categoryTag || prod.category,
                price: prod.price,
                imageUrl: prod.imageUrl,
                specs: prod.specs,
              });
            }}
            onSendQuickCatalog={() => {
              if (selectedProductInfo && currentTicket) {
                const now = new Date();
                const timeStr = `${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}`;
                const tempId = `temp_${Date.now()}_${Math.random().toString(36).substring(2, 6)}`;
                const msgText = `Dạ chào Quý khách! CSKH Austec xin gửi tư vấn thông tin sản phẩm: ${
                  selectedProductInfo.deviceName || selectedProductInfo.modelName
                }`;

                const newMsg: TicketMessage = {
                  id: tempId,
                  clientTempId: tempId,
                  senderId: currentStaff.id,
                  senderName: currentStaff.fullName,
                  sender: "CSKH",
                  senderRole: "CSKH",
                  text: msgText,
                  message: msgText,
                  content: msgText,
                  time: timeStr,
                  createdAt: now.toISOString(),
                  selectedDevice: selectedProductInfo,
                  metadata: { selectedDevice: selectedProductInfo },
                };

                if (wsRef.current && wsRef.current.readyState === WebSocket.OPEN) {
                  wsRef.current.send(
                    JSON.stringify({
                      type: "SEND_CONVERSATION_MESSAGE",
                      conversationId: currentTicket.id,
                      senderId: currentStaff.id,
                      senderRole: "CSKH",
                      senderName: currentStaff.fullName,
                      content: msgText,
                      messageType: "DEVICE_SNAPSHOT",
                      metadata: { selectedDevice: selectedProductInfo },
                      clientTempId: tempId,
                    })
                  );
                }

                setTickets((prev) =>
                  prev.map((t) =>
                    t.id === currentTicket.id
                      ? { ...t, messages: mergeTicketMessages(t.messages, newMsg) }
                      : t
                  )
                );
                toast.success(`Đã gửi thẻ sản phẩm "${selectedProductInfo.deviceName || selectedProductInfo.modelName}"`);
              }
            }}
          />
        </div>
      ) : (
        <SupportTicketsTab
          supportRequests={filteredSupportRequests}
          selectedRequestId={selectedRequestId}
          onSelectRequestId={setSelectedRequestId}
          requestFilterType={requestFilterType}
          onRequestFilterTypeChange={setRequestFilterType}
          requestFilterStatus={requestFilterStatus}
          onRequestFilterStatusChange={setRequestFilterStatus}
          requestSearchQuery={requestSearchQuery}
          onRequestSearchQueryChange={setRequestSearchQuery}
          onUpdateRequestStatus={handleUpdateRequestStatus}
          adminReplyInput={adminReplyInput}
          onAdminReplyInputChange={setAdminReplyInput}
          onSendAdminResponse={handleSendAdminResponse}
          onOpenCreateModal={() => toast.info("Phiếu yêu cầu mới được gửi trực tiếp từ ứng dụng của khách hàng.")}
        />
      )}

      {/* Forward Message Modal */}
      {forwardingMsg && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setForwardingMsg(null)}
        >
          <div
            className="w-full max-w-md rounded-2xl border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 p-4 space-y-3 shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold flex items-center gap-1.5">
                <Forward className="w-4 h-4 text-[#0068FF]" />
                Chuyển tiếp tin nhắn
              </h3>
              <button type="button" onClick={() => setForwardingMsg(null)} className="p-1 cursor-pointer">
                <X className="w-4 h-4" />
              </button>
            </div>
            <div className="max-h-64 overflow-y-auto space-y-1.5">
              {tickets
                .filter((t) => t.id.startsWith("cskh-"))
                .map((t) => {
                  const selected = forwardTargets.includes(t.id);
                  return (
                    <button
                      key={t.id}
                      type="button"
                      onClick={() =>
                        setForwardTargets((prev) =>
                          selected ? prev.filter((id) => id !== t.id) : [...prev, t.id]
                        )
                      }
                      className={`w-full p-2 rounded-xl border text-left flex items-center justify-between gap-2 cursor-pointer ${
                        selected
                          ? "border-[#0068FF] bg-[#0068FF]/10"
                          : "border-slate-200 dark:border-slate-700"
                      }`}
                    >
                      <div className="flex items-center gap-2.5 min-w-0">
                        <ChatUserAvatar name={t.customerName} avatarUrl={t.customerAvatar} size={34} />
                        <div className="min-w-0">
                          <div className="text-xs font-semibold truncate">{t.customerName}</div>
                          <div className="text-[10.5px] text-slate-400">{t.customerPhone}</div>
                        </div>
                      </div>
                      <div
                        className={`w-5 h-5 rounded-full flex items-center justify-center border ${
                          selected ? "bg-[#0068FF] border-[#0068FF] text-white" : "border-slate-300"
                        }`}
                      >
                        {selected && <Check className="w-3 h-3" />}
                      </div>
                    </button>
                  );
                })}
            </div>
            <button
              type="button"
              disabled={forwardTargets.length === 0 || forwarding}
              onClick={handleSubmitForward}
              className="w-full py-2 rounded-xl bg-[#0068FF] hover:bg-[#0055D4] disabled:opacity-40 text-white text-xs font-bold cursor-pointer"
            >
              {forwarding ? "Đang chuyển tiếp..." : `Chuyển tiếp (${forwardTargets.length})`}
            </button>
          </div>
        </div>
      )}
    </div>
  );
}

export default function CSKHPage() {
  return (
    <Suspense fallback={<div className="p-4 text-xs text-slate-500">Đang tải trung tâm CSKH...</div>}>
      <CSKHContent />
    </Suspense>
  );
}
