"use client";

import React, { useState, useEffect, useRef, useCallback, useMemo, Suspense } from "react";
import { useSearchParams } from "next/navigation";
import { useCustomerAuth } from "@/customer/context/CustomerAuthContext";
import { useCustomerIoT } from "@/customer/context/CustomerIoTContext";
import { customerApi } from "@/customer/services/customer-api-client";
import { getWsChatUrl } from "@/context/apiConfig";
import { DeviceItem } from "@/customer/types/device";
import {
  MessageSquare,
  Plus,
  Cpu,
  FileText,
  X,
  Loader2,
  UserPlus,
  Trash2,
  Shield,
  Image as ImageIcon,
  Settings,
  Pin,
  Search,
  Pencil,
  Camera,
  Tag,
  FolderOpen,
  Forward,
  Check,
  Users,
  Download,
  Flag,
  Ban,
  ShieldOff,
} from "lucide-react";
import { toast } from "sonner";
import {
  ChatAttachment,
  ChatConversation,
  ChatMessage,
  ChatStickerItem,
  extractMessageAttachments,
  formatDateDividerLabel,
  formatMessageTime,
  getDateKey,
  resolveChatMediaUrl,
} from "@/components/chat/chat-types";
import { ChatConversationAvatar, ChatUserAvatar } from "@/components/chat/ChatAvatar";
import { ChatMessageItem } from "@/components/chat/ChatMessageItem";
import { ChatComposer } from "@/components/chat/ChatComposer";
import { ChatMediaLightbox, LightboxImageItem } from "@/components/chat/ChatMediaLightbox";
import { ReportContentModal, ReportModalTarget } from "@/components/chat/ReportContentModal";

function CustomerChatContent() {
  const searchParams = useSearchParams();
  const consultProduct = searchParams.get("consult") || "";
  const queryDeviceHw = searchParams.get("device") || "";
  const queryDeviceName = searchParams.get("deviceName") || "";
  const { user, token } = useCustomerAuth();
  const { allDevicesWithEnergySamples: devices } = useCustomerIoT();

  const cskhRoomId = user?.id ? `cskh-conv-${user.id}` : "CSKH_LIVE";

  const [leftTab, setLeftTab] = useState<"chats" | "tickets">("chats");
  const [selectedRoomId, setSelectedRoomId] = useState<string>("");
  const [roomSearch, setRoomSearch] = useState("");
  const [conversations, setConversations] = useState<ChatConversation[]>([]);
  const [activeConvDetail, setActiveConvDetail] = useState<ChatConversation | null>(null);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [inputText, setInputText] = useState<string>("");
  const [pendingDevice, setPendingDevice] = useState<DeviceItem | null>(null);
  const [replyingTo, setReplyingTo] = useState<ChatMessage | null>(null);
  const [highlightedMsgId, setHighlightedMsgId] = useState<number | null>(null);
  const [showSettingsCol, setShowSettingsCol] = useState<boolean>(true);
  const [showPinnedDrawer, setShowPinnedDrawer] = useState<boolean>(false);
  const [roomMsgSearch, setRoomMsgSearch] = useState<string>("");
  const [showRoomMsgSearch, setShowRoomMsgSearch] = useState<boolean>(false);
  const [rightSection, setRightSection] = useState<"info" | "media" | "devices">("info");

  // Rename group / Nickname alias states
  const [editingGroupName, setEditingGroupName] = useState(false);
  const [groupNameInput, setGroupNameInput] = useState("");
  const [editingAlias, setEditingAlias] = useState(false);
  const [aliasInput, setAliasInput] = useState("");
  const [uploadingGroupAvatar, setUploadingGroupAvatar] = useState(false);

  // Forward modal
  const [forwardingMsg, setForwardingMsg] = useState<ChatMessage | null>(null);
  const [forwardTargets, setForwardTargets] = useState<string[]>([]);
  const [forwarding, setForwarding] = useState(false);

  // Support Requests (Tickets)
  const [supportRequests, setSupportRequests] = useState<any[]>([]);
  const [showNewTicketModal, setShowNewTicketModal] = useState(false);
  const [ticketHwId, setTicketHwId] = useState("");
  const [ticketType, setTicketType] = useState("WARRANTY");
  const [ticketDesc, setTicketDesc] = useState("");
  const [ticketImages, setTicketImages] = useState<string[]>([]);
  const [uploadingTicketImg, setUploadingTicketImg] = useState(false);

  // New Direct / Group Chat Modals
  const [showNewChatModal, setShowNewChatModal] = useState(false);
  const [chatModalMode, setChatModalMode] = useState<"direct" | "group">("direct");
  const [userSearchQuery, setUserSearchQuery] = useState("");
  const [searchedUsers, setSearchedUsers] = useState<any[]>([]);
  const [groupTitle, setGroupTitle] = useState("");
  const [newGroupAvatarUrl, setNewGroupAvatarUrl] = useState<string | null>(null);
  const [selectedUserIds, setSelectedUserIds] = useState<string[]>([]);

  // Group Member Management
  const [showAddGroupMember, setShowAddGroupMember] = useState(false);
  const [groupMemberQuery, setGroupMemberQuery] = useState("");
  const [groupMemberResults, setGroupMemberResults] = useState<any[]>([]);

  // Device Picker & Lightbox
  const [showDevicePicker, setShowDevicePicker] = useState(false);
  const [lightboxState, setLightboxState] = useState<{ open: boolean; index: number }>({
    open: false,
    index: 0,
  });

  // Moderation: Report & Blocked Users (Apple 1.2 UGC Safety)
  const [reportTarget, setReportTarget] = useState<ReportModalTarget | null>(null);
  const [showBlockedModal, setShowBlockedModal] = useState(false);
  const [blockedUsers, setBlockedUsers] = useState<
    Array<{ userId: string; fullName: string; avatarUrl?: string | null; blockedAt?: string }>
  >([]);
  const [loadingBlocks, setLoadingBlocks] = useState(false);
  const [blockActionBusy, setBlockActionBusy] = useState(false);

  const messagesEndRef = useRef<HTMLDivElement>(null);
  const wsRef = useRef<WebSocket | null>(null);
  const selectedRoomRef = useRef<string>(selectedRoomId);
  selectedRoomRef.current = selectedRoomId;

  useEffect(() => {
    if (user?.id && !selectedRoomId) {
      setSelectedRoomId(`cskh-conv-${user.id}`);
    }
  }, [user?.id, selectedRoomId]);

  useEffect(() => {
    if (consultProduct && user?.id) {
      setSelectedRoomId(`cskh-conv-${user.id}`);
      setInputText(
        `Xin chào CSKH Austec, tôi cần tư vấn và báo giá chi tiết về sản phẩm: ${consultProduct}.`
      );
    }
  }, [consultProduct, user?.id]);

  useEffect(() => {
    if (queryDeviceHw && user?.id) {
      setSelectedRoomId(`cskh-conv-${user.id}`);
      const found = devices.find(
        (d) => d.hardwareId.toLowerCase() === queryDeviceHw.toLowerCase()
      );
      if (found) setPendingDevice(found);
      setInputText(
        `Xin chào kỹ thuật viên Austec, tôi cần hỗ trợ thiết bị ${
          queryDeviceName || found?.name || queryDeviceHw
        } (${queryDeviceHw}).`
      );
    }
  }, [queryDeviceHw, queryDeviceName, devices, user?.id]);

  const loadConversations = useCallback(async () => {
    const res = await customerApi.get("/api/chat/conversations");
    const list = res.conversations || res.data?.conversations || [];
    if (Array.isArray(list)) {
      setConversations(list);
    }
  }, []);

  const loadSupportRequests = useCallback(async () => {
    const res = await customerApi.get("/api/cskh/requests", { scope: "my" });
    const list = res.requests || res.data?.requests || [];
    if (Array.isArray(list)) {
      setSupportRequests(list);
    }
  }, []);

  const loadConversationDetail = useCallback(async (roomId: string) => {
    if (!roomId || roomId === "CSKH_LIVE") {
      setActiveConvDetail(null);
      return;
    }
    const res = await customerApi.get(`/api/chat/conversations/${encodeURIComponent(roomId)}`);
    if (res.success && res.conversation) {
      setActiveConvDetail(res.conversation);
    }
  }, []);

  const loadActiveRoomMessages = useCallback(
    async (roomId: string) => {
      if (!user || !roomId) return;
      const res = await customerApi.get(
        `/api/chat/conversations/${encodeURIComponent(roomId)}/messages`,
        { limit: 100 }
      );
      const list = res.messages || res.data?.messages || [];
      if (Array.isArray(list)) {
        setMessages(list);
      }
    },
    [user]
  );

  useEffect(() => {
    if (!user) return;
    loadConversations();
    loadSupportRequests();
  }, [user, loadConversations, loadSupportRequests]);

  useEffect(() => {
    if (!selectedRoomId || !user) return;
    setReplyingTo(null);
    setEditingGroupName(false);
    setEditingAlias(false);
    setShowPinnedDrawer(false);
    loadActiveRoomMessages(selectedRoomId);
    loadConversationDetail(selectedRoomId);

    const ws = wsRef.current;
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(
        JSON.stringify({
          type: "JOIN_CONVERSATION",
          conversationId: selectedRoomId,
          userId: user.id,
        })
      );
    }
  }, [selectedRoomId, user, loadActiveRoomMessages, loadConversationDetail]);

  useEffect(() => {
    messagesEndRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [messages.length, selectedRoomId]);

  const upsertMessage = useCallback((incoming: ChatMessage) => {
    setMessages((prev) => {
      const idx = prev.findIndex(
        (m) =>
          (m.id !== undefined && incoming.id !== undefined && String(m.id) === String(incoming.id)) ||
          (m.clientTempId && incoming.clientTempId && m.clientTempId === incoming.clientTempId)
      );
      if (idx >= 0) {
        const next = [...prev];
        next[idx] = incoming;
        return next;
      }
      return [...prev, incoming];
    });
  }, []);

  // Persistent Realtime WebSocket
  useEffect(() => {
    if (!user || !token || typeof window === "undefined") return;
    let active = true;

    try {
      const ws = new WebSocket(getWsChatUrl(token));
      wsRef.current = ws;

      ws.onopen = () => {
        if (!active) return;
        ws.send(
          JSON.stringify({
            type: "JOIN",
            token,
            role: "CUSTOMER",
            customerId: user.id,
            customerName: user.fullName,
          })
        );
        if (selectedRoomRef.current) {
          ws.send(
            JSON.stringify({
              type: "JOIN_CONVERSATION",
              conversationId: selectedRoomRef.current,
              userId: user.id,
            })
          );
        }
      };

      ws.onmessage = (ev) => {
        try {
          const data = JSON.parse(ev.data);
          const convId = String(data.conversationId || data.ticketId || "");
          if (
            (data.type === "NEW_CONVERSATION_MESSAGE" ||
              data.type === "MESSAGE_ACK" ||
              data.type === "MESSAGE_UPDATED") &&
            data.message
          ) {
            if (!convId || convId === String(selectedRoomRef.current)) {
              upsertMessage(data.message);
            }
            loadConversations();
          } else if (data.type === "CONVERSATION_UPDATED" && data.conversation) {
            if (convId === String(selectedRoomRef.current)) {
              setActiveConvDetail((prev) => ({
                ...data.conversation,
                customAlias: prev?.customAlias ?? data.conversation.customAlias,
              }));
            }
            loadConversations();
          } else if (
            (data.type === "ERROR" || data.type === "MESSAGE_ERROR") &&
            data.error
          ) {
            toast.error(String(data.error));
            if (data.clientTempId) {
              setMessages((prev) =>
                prev.filter((m) => m.clientTempId !== data.clientTempId)
              );
            }
          }
        } catch {
          // ignore
        }
      };
    } catch {
      // fallback polling below
    }

    const poll = setInterval(() => {
      if (selectedRoomRef.current) {
        loadActiveRoomMessages(selectedRoomRef.current);
      }
    }, 15000);

    return () => {
      active = false;
      clearInterval(poll);
      try {
        wsRef.current?.close();
      } catch {
        // ignore
      }
    };
  }, [user, token, upsertMessage, loadActiveRoomMessages, loadConversations]);

  const activeConversation: ChatConversation | null = useMemo(() => {
    const found =
      activeConvDetail ||
      conversations.find((c) => String(c.id) === String(selectedRoomId)) ||
      null;
    if (found) return found;
    if (selectedRoomId === cskhRoomId) {
      return {
        id: cskhRoomId,
        type: "CSKH",
        title: "HỖ TRỢ KỸ THUẬT & CSKH AUSTEC",
      };
    }
    return null;
  }, [activeConvDetail, conversations, selectedRoomId, cskhRoomId]);

  const isGroupConversation =
    String(activeConversation?.type || "").toUpperCase() === "GROUP";
  const isCskhConversation =
    String(activeConversation?.type || "").toUpperCase() === "CSKH" ||
    selectedRoomId.startsWith("cskh-");

  const pinnedMessages = useMemo(
    () => messages.filter((m) => m.isPinned && !m.isRecalled).reverse(),
    [messages]
  );

  const galleryImages: LightboxImageItem[] = useMemo(() => {
    const list: LightboxImageItem[] = [];
    for (const m of messages) {
      if (m.isRecalled) continue;
      for (const att of extractMessageAttachments(m)) {
        if (att.mediaType === "image") {
          list.push({
            url: resolveChatMediaUrl(att.url),
            name: att.filename || att.name,
            senderName: m.senderName,
            time: formatMessageTime(m),
          });
        }
      }
    }
    return list;
  }, [messages]);

  const sharedFiles: ChatAttachment[] = useMemo(() => {
    const list: ChatAttachment[] = [];
    for (const m of messages) {
      if (m.isRecalled) continue;
      for (const att of extractMessageAttachments(m)) {
        if (att.mediaType !== "image") list.push(att);
      }
    }
    return list.reverse();
  }, [messages]);

  const jumpToMessage = (msgId: number) => {
    const el = document.getElementById(`chat-msg-${msgId}`);
    if (el) {
      el.scrollIntoView({ behavior: "smooth", block: "center" });
    }
    setHighlightedMsgId(msgId);
    setTimeout(() => setHighlightedMsgId((curr) => (curr === msgId ? null : curr)), 1800);
  };

  const openLightboxByUrl = (fullUrl: string) => {
    const idx = galleryImages.findIndex((i) => i.url === fullUrl);
    setLightboxState({ open: true, index: idx >= 0 ? idx : 0 });
  };

  const buildSelectedDevicePayload = (d: DeviceItem) => ({
    hardwareId: d.hardwareId,
    deviceName: d.name,
    name: d.name,
    modelName: d.modelName,
    category: d.category,
    roomName: d.roomName,
    isOnline: d.isOnline,
    warrantyUntil: d.warrantyUntil,
  });

  const handleUploadChatFile = async (file: File): Promise<ChatAttachment | null> => {
    const endpoint = file.type.startsWith("image/") ? "/api/upload/image" : "/api/upload/file";
    const up = await customerApi.uploadFile(file, endpoint, "chat-media");
    const url = up.url || up.data?.url;
    if (up.success && url) {
      return {
        url,
        filename: up.filename || file.name,
        name: up.filename || file.name,
        size: up.size || file.size,
        mimeType: up.mimeType || file.type,
        mediaType: up.mediaType || (file.type.startsWith("image/") ? "image" : file.type.startsWith("video/") ? "video" : "file"),
      };
    }
    return null;
  };

  const handleComposerSend = async ({
    text,
    attachments,
  }: {
    text: string;
    attachments: ChatAttachment[];
  }) => {
    if (!user || !selectedRoomId) return;
    const deviceToSend = pendingDevice;
    if (!text && attachments.length === 0 && !deviceToSend) return;

    const finalText =
      text ||
      (deviceToSend ? `Cần hỗ trợ thiết bị: ${deviceToSend.name} (${deviceToSend.hardwareId})` : "");
    const messageType = deviceToSend
      ? "DEVICE_SNAPSHOT"
      : attachments.length > 0
        ? attachments[0].mediaType === "video"
          ? "VIDEO"
          : attachments[0].mediaType === "file"
            ? "FILE"
            : "IMAGE"
        : "TEXT";
    const metadata = deviceToSend
      ? { selectedDevice: buildSelectedDevicePayload(deviceToSend) }
      : {};
    const replyToId =
      replyingTo && Number.isFinite(Number(replyingTo.id)) ? Number(replyingTo.id) : null;
    const clientTempId = `web-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;

    setInputText("");
    setPendingDevice(null);
    setReplyingTo(null);

    // Optimistic insert
    upsertMessage({
      id: clientTempId,
      clientTempId,
      conversationId: selectedRoomId,
      senderId: user.id,
      senderRole: "CUSTOMER",
      senderName: user.fullName,
      senderAvatar: user.avatarUrl,
      messageType,
      content: finalText,
      attachments,
      metadata,
      replyToId,
      replySnapshot: replyingTo && replyToId
        ? {
            id: replyToId,
            senderName: replyingTo.senderName || "Thành viên",
            content: replyingTo.content || replyingTo.text || "[Đính kèm]",
            messageType: replyingTo.messageType,
            stickerId: replyingTo.metadata?.stickerId,
          }
        : null,
      reactions: {},
      createdAt: new Date().toISOString(),
    });

    const ws = wsRef.current;
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(
        JSON.stringify({
          type: "SEND_CONVERSATION_MESSAGE",
          conversationId: selectedRoomId,
          content: finalText,
          messageType,
          attachments,
          metadata,
          replyToId,
          senderId: user.id,
          senderName: user.fullName,
          senderAvatar: user.avatarUrl,
          senderRole: "CUSTOMER",
          clientTempId,
        })
      );
    } else {
      const res = await customerApi.post(
        `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/messages`,
        {
          content: finalText,
          messageType,
          attachments,
          metadata,
          replyToId,
          clientTempId,
        }
      );
      if (res.success && res.message && typeof res.message === "object") {
        upsertMessage(res.message as unknown as ChatMessage);
      } else if (!res.success) {
        toast.error(res.error || "Không thể gửi tin nhắn");
      }
    }
  };

  const handleSendSticker = async (sticker: ChatStickerItem) => {
    if (!user || !selectedRoomId) return;
    const clientTempId = `web-stk-${Date.now()}`;
    const replyToId =
      replyingTo && Number.isFinite(Number(replyingTo.id)) ? Number(replyingTo.id) : null;
    const metadata = {
      stickerId: sticker.id,
      stickerPack: sticker.packId,
      stickerLabel: sticker.label,
    };

    setReplyingTo(null);
    upsertMessage({
      id: clientTempId,
      clientTempId,
      conversationId: selectedRoomId,
      senderId: user.id,
      senderRole: "CUSTOMER",
      senderName: user.fullName,
      senderAvatar: user.avatarUrl,
      messageType: "STICKER",
      content: "[Sticker]",
      attachments: [],
      metadata,
      replyToId,
      reactions: {},
      createdAt: new Date().toISOString(),
    });

    const ws = wsRef.current;
    if (ws && ws.readyState === WebSocket.OPEN) {
      ws.send(
        JSON.stringify({
          type: "SEND_CONVERSATION_MESSAGE",
          conversationId: selectedRoomId,
          content: "[Sticker]",
          messageType: "STICKER",
          attachments: [],
          metadata,
          replyToId,
          senderId: user.id,
          senderName: user.fullName,
          senderAvatar: user.avatarUrl,
          senderRole: "CUSTOMER",
          clientTempId,
        })
      );
    } else {
      const res = await customerApi.post(
        `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/messages`,
        { content: "[Sticker]", messageType: "STICKER", metadata, replyToId, clientTempId }
      );
      if (res.success && res.message && typeof res.message === "object") {
        upsertMessage(res.message as unknown as ChatMessage);
      }
    }
  };

  const handleReactMessage = async (msg: ChatMessage, emoji: string) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const res = await customerApi.post(`/api/chat/messages/${id}/reactions`, { emoji });
    if (res.success && res.message && typeof res.message === "object") {
      upsertMessage(res.message as unknown as ChatMessage);
    }
  };

  const handleTogglePinMessage = async (msg: ChatMessage) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const nextPinned = !msg.isPinned;
    const res = await customerApi.patch(`/api/chat/messages/${id}/pin`, { pinned: nextPinned });
    if (res.success && res.message && typeof res.message === "object") {
      upsertMessage(res.message as unknown as ChatMessage);
      toast.success(nextPinned ? "Đã ghim tin nhắn" : "Đã bỏ ghim tin nhắn");
    }
  };

  const handleRecallMessage = async (msg: ChatMessage) => {
    const id = Number(msg.id);
    if (!Number.isFinite(id) || id <= 0) return;
    const res = await customerApi.post(`/api/chat/messages/${id}/recall`);
    if (res.success && res.message && typeof res.message === "object") {
      upsertMessage(res.message as unknown as ChatMessage);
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
      const res = await customerApi.post(`/api/chat/messages/${id}/forward`, {
        targetConversationIds: forwardTargets,
      });
      if (res.success) {
        toast.success("Đã chuyển tiếp tin nhắn");
        setForwardingMsg(null);
        setForwardTargets([]);
        loadConversations();
      } else {
        toast.error(res.error || "Không thể chuyển tiếp");
      }
    } finally {
      setForwarding(false);
    }
  };

  const handleUploadGroupAvatar = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file || !selectedRoomId || !isGroupConversation) return;
    setUploadingGroupAvatar(true);
    try {
      const up = await customerApi.uploadFile(file, "/api/upload/image", "chat-avatars");
      const url = up.url || up.data?.url;
      if (up.success && url) {
        const res = await customerApi.patch(
          `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}`,
          { avatarUrl: url }
        );
        if (res.success && res.conversation) {
          setActiveConvDetail(res.conversation);
          loadConversations();
          toast.success("Đã cập nhật ảnh đại diện nhóm");
        }
      } else {
        toast.error(up.error || "Không thể tải ảnh nhóm");
      }
    } finally {
      setUploadingGroupAvatar(false);
    }
  };

  const handleRemoveGroupAvatar = async () => {
    if (!selectedRoomId || !isGroupConversation) return;
    const res = await customerApi.patch(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}`,
      { avatarUrl: null }
    );
    if (res.success && res.conversation) {
      setActiveConvDetail(res.conversation);
      loadConversations();
      toast.success("Đã gỡ ảnh nhóm (hiển thị ảnh ghép thành viên)");
    }
  };

  const handleSaveGroupName = async () => {
    const clean = groupNameInput.trim();
    if (!clean || !selectedRoomId) return;
    const res = await customerApi.patch(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}`,
      { title: clean }
    );
    if (res.success && res.conversation) {
      setActiveConvDetail(res.conversation);
      setEditingGroupName(false);
      loadConversations();
      toast.success("Đã đổi tên nhóm");
    } else {
      toast.error(res.error || "Không thể đổi tên nhóm");
    }
  };

  const handleSaveAlias = async () => {
    if (!selectedRoomId) return;
    const res = await customerApi.patch(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/alias`,
      { alias: aliasInput.trim() || null }
    );
    if (res.success && res.conversation) {
      setActiveConvDetail(res.conversation);
      setEditingAlias(false);
      loadConversations();
      toast.success(aliasInput.trim() ? "Đã lưu tên gợi nhớ" : "Đã xóa tên gợi nhớ");
    }
  };

  const handleSearchUsers = async (q: string) => {
    setUserSearchQuery(q);
    if (q.trim().length < 2) {
      setSearchedUsers([]);
      return;
    }
    const res = await customerApi.get("/api/chat/users/search", { q: q.trim() });
    setSearchedUsers(Array.isArray(res.users) ? res.users : []);
  };

  const handleStartDirectChat = async (targetUserId: string) => {
    const res = await customerApi.post("/api/chat/conversations/direct", { targetUserId });
    const convId = res.conversationId || res.conversation?.id;
    if (res.success && convId) {
      setShowNewChatModal(false);
      await loadConversations();
      setSelectedRoomId(String(convId));
    } else {
      toast.error(res.error || "Không thể tạo cuộc trò chuyện");
    }
  };

  const handleCreateGroupChat = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!groupTitle.trim() || selectedUserIds.length === 0) {
      toast.error("Vui lòng nhập tên nhóm và chọn ít nhất 1 thành viên");
      return;
    }
    const res = await customerApi.post("/api/chat/conversations/group", {
      title: groupTitle.trim(),
      memberIds: selectedUserIds,
      avatarUrl: newGroupAvatarUrl || undefined,
    });
    const convId = res.conversationId || res.conversation?.id;
    if (res.success && convId) {
      setShowNewChatModal(false);
      setGroupTitle("");
      setNewGroupAvatarUrl(null);
      setSelectedUserIds([]);
      await loadConversations();
      setSelectedRoomId(String(convId));
      toast.success("Đã tạo nhóm mới");
    } else {
      toast.error(res.error || "Không thể tạo nhóm");
    }
  };

  const handleSearchGroupMember = async (q: string) => {
    setGroupMemberQuery(q);
    if (q.trim().length < 2) {
      setGroupMemberResults([]);
      return;
    }
    const res = await customerApi.get("/api/chat/users/search", { q: q.trim() });
    setGroupMemberResults(Array.isArray(res.users) ? res.users : []);
  };

  const handleAddMemberToActiveGroup = async (memberId: string) => {
    if (!selectedRoomId) return;
    const res = await customerApi.post(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/members`,
      { memberIds: [memberId] }
    );
    if (res.success) {
      toast.success("Đã thêm thành viên vào nhóm");
      setShowAddGroupMember(false);
      setGroupMemberQuery("");
      setGroupMemberResults([]);
      loadConversationDetail(selectedRoomId);
      loadConversations();
    } else {
      toast.error(res.error || "Không thể thêm thành viên");
    }
  };

  const handleRemoveGroupMember = async (targetUserId: string) => {
    if (!selectedRoomId) return;
    const res = await customerApi.delete(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/members/${encodeURIComponent(targetUserId)}`
    );
    if (res.success) {
      toast.success("Đã cập nhật thành viên nhóm");
      loadConversationDetail(selectedRoomId);
      loadConversations();
    } else {
      toast.error(res.error || "Không thể xóa thành viên");
    }
  };

  const handleToggleGroupMemberRole = async (targetUserId: string, currentRole: string) => {
    if (!selectedRoomId) return;
    const nextRole = String(currentRole).toUpperCase() === "ADMIN" ? "MEMBER" : "ADMIN";
    const res = await customerApi.put(
      `/api/chat/conversations/${encodeURIComponent(selectedRoomId)}/members/${encodeURIComponent(targetUserId)}/role`,
      { role: nextRole }
    );
    if (res.success) {
      toast.success("Đã cập nhật quyền thành viên");
      loadConversationDetail(selectedRoomId);
    } else {
      toast.error(res.error || "Không thể cập nhật quyền");
    }
  };

  const loadBlockedUsers = useCallback(async () => {
    setLoadingBlocks(true);
    try {
      const res = await customerApi.get("/api/chat/blocks");
      const list = res.blocks || res.data?.blocks || [];
      setBlockedUsers(Array.isArray(list) ? list : []);
    } finally {
      setLoadingBlocks(false);
    }
  }, []);

  const handleOpenBlockedModal = () => {
    setShowBlockedModal(true);
    loadBlockedUsers();
  };

  const handleBlockUser = async (targetUserId: string, displayName: string) => {
    if (!targetUserId || blockActionBusy) return;
    if (
      !window.confirm(
        `Chặn ${displayName}? Sau khi chặn, hai bên không thể nhắn tin 1-1 và tin nhắn của người này trong nhóm chung sẽ bị ẩn với bạn.`
      )
    ) {
      return;
    }
    setBlockActionBusy(true);
    try {
      const res = await customerApi.post("/api/chat/blocks", { userId: targetUserId });
      if (res.success) {
        toast.success(`Đã chặn ${displayName}`);
        if (selectedRoomId) {
          await loadConversationDetail(selectedRoomId);
          await loadActiveRoomMessages(selectedRoomId);
        }
        await loadConversations();
        if (showBlockedModal) loadBlockedUsers();
      } else {
        toast.error(res.error || "Không thể chặn người dùng");
      }
    } finally {
      setBlockActionBusy(false);
    }
  };

  const handleUnblockUser = async (targetUserId: string, displayName: string) => {
    if (!targetUserId || blockActionBusy) return;
    setBlockActionBusy(true);
    try {
      const res = await customerApi.delete(
        `/api/chat/blocks/${encodeURIComponent(targetUserId)}`
      );
      if (res.success) {
        toast.success(`Đã bỏ chặn ${displayName}`);
        if (selectedRoomId) {
          await loadConversationDetail(selectedRoomId);
          await loadActiveRoomMessages(selectedRoomId);
        }
        await loadConversations();
        if (showBlockedModal) loadBlockedUsers();
      } else {
        toast.error(res.error || "Không thể bỏ chặn");
      }
    } finally {
      setBlockActionBusy(false);
    }
  };

  const handleUploadTicketImage = async (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    e.target.value = "";
    if (!file) return;
    setUploadingTicketImg(true);
    try {
      const up = await customerApi.uploadFile(file, "/api/upload/image", "tickets");
      const url = up.url || up.data?.url;
      if (up.success && url) {
        setTicketImages((prev) => [...prev, url]);
        toast.success("Đã đính kèm ảnh");
      } else {
        toast.error(up.error || "Không thể tải ảnh");
      }
    } finally {
      setUploadingTicketImg(false);
    }
  };

  const handleCreateSupportTicket = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!ticketDesc.trim() || !user) return;
    const dev = devices.find((d) => d.hardwareId === ticketHwId);
    const res = await customerApi.post("/api/cskh/requests", {
      customerId: user.id,
      customerName: user.fullName,
      customerPhone: user.phoneNumber,
      customerEmail: user.email,
      hardwareId: ticketHwId || "GENERAL",
      deviceName: dev?.name || "Hỗ trợ chung",
      requestType: ticketType,
      requestTypeName:
        ticketType === "WARRANTY"
          ? "Yêu cầu bảo hành chính hãng"
          : ticketType === "TECHNICAL"
            ? "Hỗ trợ kỹ thuật từ xa"
            : "Tư vấn nâng cấp lắp đặt",
      description: ticketDesc.trim(),
      images: ticketImages,
      replyChannel: "APP_CHAT",
    });
    if (res.success) {
      toast.success("Đã gửi phiếu hỗ trợ");
      setShowNewTicketModal(false);
      setTicketDesc("");
      setTicketImages([]);
      loadSupportRequests();
    } else {
      toast.error(res.error || "Không thể tạo phiếu hỗ trợ");
    }
  };

  const filteredConversations = useMemo(() => {
    const q = roomSearch.trim().toLowerCase();
    const list = conversations.length > 0
      ? conversations
      : [{ id: cskhRoomId, type: "CSKH", title: "HỖ TRỢ KỸ THUẬT & CSKH AUSTEC" } as ChatConversation];
    if (!q) return list;
    return list.filter(
      (c) =>
        (c.title || "").toLowerCase().includes(q) ||
        (c.originalTitle || "").toLowerCase().includes(q) ||
        (c.lastMessage || "").toLowerCase().includes(q)
    );
  }, [conversations, roomSearch, cskhRoomId]);

  const matchedRoomMessages = useMemo(() => {
    const q = roomMsgSearch.trim().toLowerCase();
    if (!q) return [];
    return messages
      .filter((m) => !m.isRecalled && (m.content || m.text || "").toLowerCase().includes(q))
      .reverse();
  }, [messages, roomMsgSearch]);

  const participants = activeConversation?.participants || activeConversation?.members || [];
  const directPeer =
    !isGroupConversation && !isCskhConversation
      ? participants.find((p) => String(p.userId) !== String(user?.id)) || null
      : null;
  const isBlockedDirect =
    !isGroupConversation &&
    !isCskhConversation &&
    Boolean(activeConversation?.blockedByMe || activeConversation?.blockedMe);

  return (
    <div className="h-full min-h-0 rounded-2xl border border-black/[0.08] dark:border-white/[0.08] bg-white dark:bg-[#151A22] overflow-hidden grid grid-cols-1 lg:grid-cols-12 shadow-sm">
      {/* COLUMN 1: CONVERSATIONS & TICKETS */}
      <div className="lg:col-span-3 border-r border-black/[0.08] dark:border-white/[0.08] flex flex-col min-h-0 overflow-hidden">
        <div className="shrink-0 p-3 border-b border-black/[0.08] dark:border-white/[0.08] space-y-2.5">
          <div className="flex items-center justify-between">
            <h2 className="text-sm font-bold">Tin nhắn</h2>
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                onClick={() => {
                  setChatModalMode("direct");
                  setShowNewChatModal(true);
                }}
                title="Nhắn tin mới / Tạo nhóm"
                className="w-7 h-7 rounded-lg bg-[#0068FF] text-white hover:bg-[#0055D4] flex items-center justify-center cursor-pointer"
              >
                <Plus className="w-4 h-4" />
              </button>
              <button
                type="button"
                onClick={() => setShowNewTicketModal(true)}
                title="Gửi phiếu bảo hành / hỗ trợ"
                className="w-7 h-7 rounded-lg bg-[#EEF1F5] dark:bg-[#1C232E] hover:bg-[#0068FF] hover:text-white flex items-center justify-center cursor-pointer"
              >
                <FileText className="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                onClick={handleOpenBlockedModal}
                title="Danh sách người dùng đã chặn"
                className="w-7 h-7 rounded-lg bg-[#EEF1F5] dark:bg-[#1C232E] hover:bg-rose-500 hover:text-white flex items-center justify-center cursor-pointer"
              >
                <Ban className="w-3.5 h-3.5" />
              </button>
            </div>
          </div>

          <div className="grid grid-cols-2 gap-1 p-0.5 rounded-lg bg-[#EEF1F5] dark:bg-[#1C232E]">
            <button
              type="button"
              onClick={() => setLeftTab("chats")}
              className={`py-1.5 rounded-md text-xs font-semibold cursor-pointer ${
                leftTab === "chats"
                  ? "bg-white dark:bg-[#151A22] text-[#0068FF] shadow-2xs"
                  : "text-[#525D6F] dark:text-[#9BA4B2]"
              }`}
            >
              Trò chuyện
            </button>
            <button
              type="button"
              onClick={() => setLeftTab("tickets")}
              className={`py-1.5 rounded-md text-xs font-semibold cursor-pointer ${
                leftTab === "tickets"
                  ? "bg-white dark:bg-[#151A22] text-[#0068FF] shadow-2xs"
                  : "text-[#525D6F] dark:text-[#9BA4B2]"
              }`}
            >
              Phiếu hỗ trợ ({supportRequests.length})
            </button>
          </div>

          {leftTab === "chats" && (
            <div className="relative">
              <Search className="w-3.5 h-3.5 absolute left-2.5 top-1/2 -translate-y-1/2 text-slate-400" />
              <input
                type="text"
                value={roomSearch}
                onChange={(e) => setRoomSearch(e.target.value)}
                placeholder="Tìm cuộc trò chuyện..."
                className="w-full h-8 pl-8 pr-3 rounded-lg bg-[#F3F6FA] dark:bg-[#1C232E] text-xs focus:outline-none focus:ring-1 focus:ring-[#0068FF]/50"
              />
            </div>
          )}
        </div>

        <div className="flex-1 min-h-0 overflow-y-auto divide-y divide-black/[0.05] dark:divide-white/[0.05]">
          {leftTab === "chats" ? (
            filteredConversations.map((c) => {
              const active = String(c.id) === String(selectedRoomId);
              const isCskh = String(c.type || "").toUpperCase() === "CSKH" || c.id.startsWith("cskh-");
              const unread = Number(c.unreadCount || 0);
              return (
                <button
                  key={c.id}
                  type="button"
                  onClick={() => setSelectedRoomId(String(c.id))}
                  className={`w-full px-3 py-2.5 text-left flex items-center gap-2.5 transition-colors cursor-pointer ${
                    active
                      ? "bg-[#0068FF]/10 border-l-[3px] border-[#0068FF]"
                      : "hover:bg-[#F6F8FC] dark:hover:bg-[#1C232E] border-l-[3px] border-transparent"
                  }`}
                >
                  <ChatConversationAvatar
                    conversation={c}
                    size={42}
                    currentUserId={user?.id}
                  />
                  <div className="min-w-0 flex-1">
                    <div className="flex items-center justify-between gap-1.5">
                      <span className={`text-[12px] truncate ${unread > 0 ? "font-bold" : "font-semibold"}`}>
                        {isCskh ? "HỖ TRỢ KỸ THUẬT & CSKH AUSTEC" : c.title}
                      </span>
                      {unread > 0 && (
                        <span className="px-1.5 py-0.2 rounded-full bg-rose-500 text-white text-[10px] font-bold shrink-0">
                          {unread > 99 ? "99+" : unread}
                        </span>
                      )}
                    </div>
                    <p className="text-[11px] text-[#7B8596] truncate mt-0.5">
                      {c.lastMessage || "Bắt đầu cuộc trò chuyện"}
                    </p>
                  </div>
                </button>
              );
            })
          ) : (
            <div className="p-2.5 space-y-2">
              <button
                type="button"
                onClick={() => setShowNewTicketModal(true)}
                className="w-full py-2 px-3 rounded-lg bg-[#0068FF] text-white text-xs font-semibold cursor-pointer"
              >
                + Tạo phiếu bảo hành / hỗ trợ mới
              </button>
              {supportRequests.length === 0 ? (
                <div className="p-6 text-center text-xs text-[#7B8596]">
                  Chưa có phiếu yêu cầu hỗ trợ nào.
                </div>
              ) : (
                supportRequests.map((req) => (
                  <div
                    key={req.id}
                    className="p-2.5 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] space-y-1 text-xs"
                  >
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-semibold truncate">{req.requestTypeName || req.requestType}</span>
                      <span className="px-1.5 py-0.5 rounded bg-[#0068FF]/12 text-[#0068FF] text-[10px] font-mono">
                        {req.status || "OPEN"}
                      </span>
                    </div>
                    <p className="text-[11px] text-[#525D6F] dark:text-[#9BA4B2]">{req.description}</p>
                    {req.adminResponse && (
                      <div className="p-2 rounded-md bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 text-[11px] mt-1">
                        <span className="font-semibold">Phản hồi CSKH:</span> {req.adminResponse}
                      </div>
                    )}
                  </div>
                ))
              )}
            </div>
          )}
        </div>
      </div>

      {/* COLUMN 2: MAIN CHAT AREA */}
      <div
        className={`${
          showSettingsCol ? "lg:col-span-6" : "lg:col-span-9"
        } flex flex-col min-h-0 overflow-hidden border-r border-black/[0.08] dark:border-white/[0.08]`}
      >
        {/* Room Header */}
        <div className="shrink-0 px-4 py-2.5 border-b border-black/[0.08] dark:border-white/[0.08] flex items-center justify-between gap-3 bg-white dark:bg-[#151A22]">
          <div className="flex items-center gap-2.5 min-w-0">
            {activeConversation && (
              <ChatConversationAvatar
                conversation={activeConversation}
                size={38}
                currentUserId={user?.id}
                showOnlineDot={!isGroupConversation}
              />
            )}
            <div className="min-w-0">
              <h3 className="text-[14px] font-bold truncate">
                {isCskhConversation
                  ? "HỖ TRỢ KỸ THUẬT & CSKH AUSTEC"
                  : activeConversation?.title || "Cuộc trò chuyện"}
              </h3>
              <p className="text-[11px] text-emerald-600 dark:text-emerald-400 flex items-center gap-1">
                <span className="w-1.5 h-1.5 rounded-full bg-emerald-500" />
                <span>
                  {isGroupConversation
                    ? `${activeConversation?.memberCount || participants.length} thành viên`
                    : "Đang hoạt động"}
                </span>
              </p>
            </div>
          </div>

          <div className="flex items-center gap-1.5 shrink-0">
            <button
              type="button"
              onClick={() => setShowRoomMsgSearch((v) => !v)}
              title="Tìm tin nhắn"
              className={`w-8 h-8 rounded-lg flex items-center justify-center cursor-pointer transition-colors ${
                showRoomMsgSearch
                  ? "bg-[#0068FF]/15 text-[#0068FF]"
                  : "hover:bg-slate-100 dark:hover:bg-white/[0.07] text-slate-500"
              }`}
            >
              <Search className="w-4 h-4" />
            </button>
            <button
              type="button"
              onClick={() => setShowSettingsCol((v) => !v)}
              title="Cài đặt cuộc trò chuyện"
              className={`w-8 h-8 rounded-lg flex items-center justify-center cursor-pointer transition-colors ${
                showSettingsCol
                  ? "bg-[#0068FF]/15 text-[#0068FF]"
                  : "hover:bg-slate-100 dark:hover:bg-white/[0.07] text-slate-500"
              }`}
            >
              <Settings className="w-4 h-4" />
            </button>
          </div>
        </div>

        {/* Inline Message Search Bar */}
        {showRoomMsgSearch && (
          <div className="shrink-0 px-4 py-2 border-b border-black/[0.06] dark:border-white/[0.06] bg-slate-50 dark:bg-[#1B2332] space-y-2">
            <div className="flex items-center gap-2">
              <Search className="w-3.5 h-3.5 text-slate-400 shrink-0" />
              <input
                type="text"
                autoFocus
                value={roomMsgSearch}
                onChange={(e) => setRoomMsgSearch(e.target.value)}
                placeholder="Tìm từ khóa trong cuộc trò chuyện..."
                className="flex-1 bg-transparent text-xs focus:outline-none"
              />
              <button
                type="button"
                onClick={() => {
                  setRoomMsgSearch("");
                  setShowRoomMsgSearch(false);
                }}
                className="p-1 text-slate-400 hover:text-slate-600 cursor-pointer"
              >
                <X className="w-3.5 h-3.5" />
              </button>
            </div>
            {roomMsgSearch.trim() && (
              <div className="max-h-36 overflow-y-auto divide-y divide-black/[0.05] dark:divide-white/[0.05]">
                {matchedRoomMessages.length === 0 ? (
                  <div className="text-[11px] text-slate-400 py-1.5">Không tìm thấy tin nhắn khớp.</div>
                ) : (
                  matchedRoomMessages.slice(0, 8).map((m) => (
                    <button
                      key={String(m.id)}
                      type="button"
                      onClick={() => jumpToMessage(Number(m.id))}
                      className="w-full py-1.5 text-left hover:bg-[#0068FF]/10 px-2 rounded text-xs flex items-center justify-between gap-2 cursor-pointer"
                    >
                      <span className="truncate">
                        <strong className="text-[#0068FF]">{m.senderName}:</strong> {m.content}
                      </span>
                      <span className="text-[10px] text-slate-400 shrink-0">{formatMessageTime(m)}</span>
                    </button>
                  ))
                )}
              </div>
            )}
          </div>
        )}

        {/* Pinned Messages Banner */}
        {pinnedMessages.length > 0 && (
          <div className="shrink-0 px-4 py-2 border-b border-black/[0.07] dark:border-white/[0.07] bg-amber-50/70 dark:bg-amber-500/[0.07]">
            <div className="flex items-center justify-between gap-2">
              <button
                type="button"
                onClick={() => jumpToMessage(Number(pinnedMessages[0].id))}
                className="flex items-center gap-2 min-w-0 flex-1 text-left cursor-pointer"
              >
                <Pin className="w-3.5 h-3.5 text-amber-500 shrink-0" />
                <div className="min-w-0">
                  <div className="text-[10.5px] font-bold text-amber-600 dark:text-amber-400">
                    Tin nhắn đã ghim · {pinnedMessages[0].senderName}
                  </div>
                  <div className="text-xs text-slate-700 dark:text-slate-200 truncate">
                    {pinnedMessages[0].messageType === "STICKER"
                      ? "[Sticker]"
                      : pinnedMessages[0].content || "[Đính kèm]"}
                  </div>
                </div>
              </button>
              {pinnedMessages.length > 1 && (
                <button
                  type="button"
                  onClick={() => setShowPinnedDrawer((v) => !v)}
                  className="px-2 py-0.5 rounded-full bg-amber-500/15 text-amber-600 dark:text-amber-400 text-[10.5px] font-bold cursor-pointer shrink-0"
                >
                  +{pinnedMessages.length - 1} ghim
                </button>
              )}
            </div>
            {showPinnedDrawer && pinnedMessages.length > 1 && (
              <div className="mt-2 pt-2 border-t border-amber-500/20 space-y-1 max-h-36 overflow-y-auto">
                {pinnedMessages.slice(1).map((pm) => (
                  <button
                    key={String(pm.id)}
                    type="button"
                    onClick={() => jumpToMessage(Number(pm.id))}
                    className="w-full text-left px-2 py-1 rounded hover:bg-amber-500/10 text-xs flex items-center justify-between gap-2 cursor-pointer"
                  >
                    <span className="truncate">
                      <strong>{pm.senderName}:</strong> {pm.content || "[Đính kèm]"}
                    </span>
                    <span className="text-[10px] text-slate-400 shrink-0">{formatMessageTime(pm)}</span>
                  </button>
                ))}
              </div>
            )}
          </div>
        )}

        {/* Message Stream */}
        <div className="flex-1 min-h-0 overflow-y-auto px-3.5 py-3 space-y-0.5 bg-[#E8EFF7] dark:bg-[#0B111C]">
          {messages.length === 0 ? (
            <div className="h-full flex flex-col items-center justify-center text-center p-6 space-y-2">
              <MessageSquare className="w-8 h-8 text-[#0068FF]" />
              <p className="text-xs font-bold">Bắt đầu cuộc trò chuyện</p>
              <p className="text-[11.5px] text-[#7B8596] max-w-sm">
                Gửi tin nhắn, ảnh, sticker hoặc thông tin thiết bị để kết nối nhanh chóng.
              </p>
            </div>
          ) : (
            messages.map((m, idx) => {
              const prev = idx > 0 ? messages[idx - 1] : null;
              const next = idx < messages.length - 1 ? messages[idx + 1] : null;
              const curKey = getDateKey(m.createdAt);
              const showDate = !prev || getDateKey(prev.createdAt) !== curKey;
              const sameAsPrev = !showDate && prev?.senderId === m.senderId && prev?.messageType !== "SYSTEM";
              const sameAsNext =
                Boolean(next) &&
                next?.senderId === m.senderId &&
                next?.messageType !== "SYSTEM" &&
                getDateKey(next?.createdAt) === curKey;
              const isMe = String(m.senderId || "") === String(user?.id || "");
              const numId = Number(m.id);

              return (
                <React.Fragment key={String(m.id || m.clientTempId || idx)}>
                  {showDate && m.createdAt && (
                    <div className="my-3 flex justify-center">
                      <span className="px-3 py-0.5 rounded-full text-[11px] font-semibold bg-[#DCE6F2] dark:bg-white/[0.08] text-slate-600 dark:text-slate-300">
                        {formatDateDividerLabel(m.createdAt)}
                      </span>
                    </div>
                  )}
                  <ChatMessageItem
                    message={m}
                    isMe={isMe}
                    currentUserId={user?.id}
                    showAvatar={!sameAsNext}
                    showSenderName={!sameAsPrev && (isGroupConversation || !isMe)}
                    isFirstInGroup={!sameAsPrev}
                    isLastInGroup={!sameAsNext}
                    isHighlighted={Number.isFinite(numId) && highlightedMsgId === numId}
                    canRecall={isMe}
                    onReply={(msg) => setReplyingTo(msg)}
                    onReact={handleReactMessage}
                    onTogglePin={handleTogglePinMessage}
                    onForward={(msg) => {
                      setForwardingMsg(msg);
                      setForwardTargets([]);
                    }}
                    onRecall={handleRecallMessage}
                    onReport={
                      !isMe && !isCskhConversation
                        ? (msg) =>
                            setReportTarget({
                              targetType: "MESSAGE",
                              targetId: String(msg.id),
                              targetUserId: msg.senderId,
                              conversationId: selectedRoomId,
                              title: "Báo cáo tin nhắn vi phạm",
                              subtitle: `${msg.senderName || "Thành viên"}: ${(
                                msg.content ||
                                msg.text ||
                                "[Đính kèm]"
                              ).slice(0, 70)}`,
                            })
                        : undefined
                    }
                    onJumpToMessage={jumpToMessage}
                    onImageClick={openLightboxByUrl}
                  />
                </React.Fragment>
              );
            })
          )}
          <div ref={messagesEndRef} />
        </div>

        {/* Blocked Banner or Sleek Flat Composer */}
        {isBlockedDirect ? (
          <div className="shrink-0 px-4 py-3 border-t border-black/[0.08] dark:border-white/[0.08] bg-slate-50 dark:bg-[#131924] flex items-center justify-between gap-3">
            <div className="flex items-center gap-2 text-xs text-slate-600 dark:text-slate-300 min-w-0">
              <Ban className="w-4 h-4 text-rose-500 shrink-0" />
              <span className="truncate">
                {activeConversation?.blockedByMe
                  ? "Bạn đã chặn người dùng này. Bỏ chặn để tiếp tục nhắn tin."
                  : "Bạn hiện không thể gửi tin nhắn cho cuộc trò chuyện này."}
              </span>
            </div>
            {activeConversation?.blockedByMe && directPeer && (
              <button
                type="button"
                disabled={blockActionBusy}
                onClick={() => handleUnblockUser(String(directPeer.userId), directPeer.fullName)}
                className="px-3 py-1.5 rounded-lg bg-[#0068FF] hover:bg-[#0055D4] text-white text-xs font-semibold shrink-0 cursor-pointer"
              >
                Bỏ chặn
              </button>
            )}
          </div>
        ) : (
        <ChatComposer
          value={inputText}
          onChange={setInputText}
          onSend={handleComposerSend}
          onSendSticker={handleSendSticker}
          onUploadFile={handleUploadChatFile}
          replyingTo={replyingTo}
          onCancelReply={() => setReplyingTo(null)}
          onOpenDevicePicker={() => setShowDevicePicker(true)}
          pendingDeviceBanner={
            pendingDevice ? (
              <div className="px-3.5 py-1.5 border-b border-black/[0.06] dark:border-white/[0.06] bg-[#0068FF]/[0.07] flex items-center justify-between text-[11.5px]">
                <div className="flex items-center gap-1.5 text-[#0068FF] truncate">
                  <Cpu className="w-3.5 h-3.5 shrink-0" />
                  <span className="font-semibold truncate">
                    Đính kèm thiết bị: {pendingDevice.name} ({pendingDevice.hardwareId})
                  </span>
                </div>
                <button
                  type="button"
                  onClick={() => setPendingDevice(null)}
                  className="p-0.5 hover:text-rose-500 cursor-pointer"
                >
                  <X className="w-3.5 h-3.5" />
                </button>
              </div>
            ) : undefined
          }
        />
        )}
      </div>

      {/* COLUMN 3: SETTINGS / GROUP INFO / MEDIA / DEVICES */}
      {showSettingsCol && (
        <div className="hidden lg:flex lg:col-span-3 flex-col min-h-0 overflow-hidden bg-white dark:bg-[#151A22]">
          {/* Right Panel Tabs */}
          <div className="shrink-0 p-2.5 border-b border-black/[0.08] dark:border-white/[0.08] grid grid-cols-3 gap-1">
            {[
              { id: "info", label: "Thông tin" },
              { id: "media", label: `Ảnh/File` },
              { id: "devices", label: "Thiết bị" },
            ].map((t) => (
              <button
                key={t.id}
                type="button"
                onClick={() => setRightSection(t.id as any)}
                className={`py-1.5 rounded-lg text-[11.5px] font-semibold cursor-pointer ${
                  rightSection === t.id
                    ? "bg-[#0068FF]/12 text-[#0068FF]"
                    : "text-slate-500 hover:bg-slate-100 dark:hover:bg-white/[0.05]"
                }`}
              >
                {t.label}
              </button>
            ))}
          </div>

          <div className="flex-1 min-h-0 overflow-y-auto p-3.5 space-y-4">
            {rightSection === "info" && activeConversation && (
              <>
                {/* Profile Header + Group Avatar Upload */}
                <div className="flex flex-col items-center text-center">
                  <div className="relative">
                    <ChatConversationAvatar
                      conversation={activeConversation}
                      size={72}
                      currentUserId={user?.id}
                    />
                    {isGroupConversation && (
                      <label
                        title="Đổi ảnh đại diện nhóm"
                        className="absolute -bottom-1 -right-1 w-7 h-7 rounded-full bg-[#0068FF] hover:bg-[#0055D4] text-white border-2 border-white dark:border-[#151A22] flex items-center justify-center cursor-pointer shadow-sm"
                      >
                        {uploadingGroupAvatar ? (
                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                        ) : (
                          <Camera className="w-3.5 h-3.5" />
                        )}
                        <input
                          type="file"
                          accept="image/*"
                          onChange={handleUploadGroupAvatar}
                          className="hidden"
                        />
                      </label>
                    )}
                  </div>

                  <div className="mt-2.5 font-bold text-sm">{activeConversation.title}</div>
                  {activeConversation.customAlias && activeConversation.originalTitle && (
                    <div className="text-[11px] text-slate-400">({activeConversation.originalTitle})</div>
                  )}
                  {isGroupConversation && resolveChatMediaUrl(activeConversation.avatarUrl) && (
                    <button
                      type="button"
                      onClick={handleRemoveGroupAvatar}
                      className="mt-1.5 text-[11px] text-rose-500 hover:underline cursor-pointer"
                    >
                      Gỡ ảnh nhóm (dùng ảnh ghép)
                    </button>
                  )}
                </div>

                {/* Customization: Rename Group & Personal Nickname (Tên gợi nhớ) */}
                {!isCskhConversation && (
                  <div className="space-y-2 pt-2 border-t border-black/[0.06] dark:border-white/[0.06]">
                    {isGroupConversation && (
                      <div className="p-2.5 rounded-xl bg-slate-50 dark:bg-[#1C232E] space-y-2">
                        <div className="flex items-center justify-between">
                          <span className="text-[11.5px] font-semibold flex items-center gap-1.5">
                            <Pencil className="w-3.5 h-3.5 text-[#0068FF]" />
                            Tên nhóm
                          </span>
                          {!editingGroupName && (
                            <button
                              type="button"
                              onClick={() => {
                                setGroupNameInput(activeConversation.originalTitle || activeConversation.title);
                                setEditingGroupName(true);
                              }}
                              className="text-[11px] text-[#0068FF] font-semibold hover:underline cursor-pointer"
                            >
                              Đổi tên
                            </button>
                          )}
                        </div>
                        {editingGroupName && (
                          <div className="flex gap-1.5">
                            <input
                              type="text"
                              value={groupNameInput}
                              onChange={(e) => setGroupNameInput(e.target.value)}
                              className="flex-1 h-7 px-2 rounded-lg border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] text-xs"
                            />
                            <button
                              type="button"
                              onClick={handleSaveGroupName}
                              className="px-2.5 h-7 rounded-lg bg-[#0068FF] text-white text-[11px] font-semibold cursor-pointer"
                            >
                              Lưu
                            </button>
                          </div>
                        )}
                      </div>
                    )}

                    {/* Personal Nickname / Alias */}
                    <div className="p-2.5 rounded-xl bg-slate-50 dark:bg-[#1C232E] space-y-2">
                      <div className="flex items-center justify-between">
                        <span className="text-[11.5px] font-semibold flex items-center gap-1.5">
                          <Tag className="w-3.5 h-3.5 text-violet-500" />
                          Tên gợi nhớ
                        </span>
                        {!editingAlias && (
                          <button
                            type="button"
                            onClick={() => {
                              setAliasInput(activeConversation.customAlias || "");
                              setEditingAlias(true);
                            }}
                            className="text-[11px] text-[#0068FF] font-semibold hover:underline cursor-pointer"
                          >
                            {activeConversation.customAlias ? "Sửa" : "Đặt tên"}
                          </button>
                        )}
                      </div>
                      {!editingAlias && (
                        <div className="text-[11px] text-slate-500">
                          {activeConversation.customAlias || "Chưa đặt (chỉ hiển thị với bạn)"}
                        </div>
                      )}
                      {editingAlias && (
                        <div className="flex gap-1.5">
                          <input
                            type="text"
                            value={aliasInput}
                            onChange={(e) => setAliasInput(e.target.value)}
                            placeholder="Để trống để xóa..."
                            className="flex-1 h-7 px-2 rounded-lg border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] text-xs"
                          />
                          <button
                            type="button"
                            onClick={handleSaveAlias}
                            className="px-2.5 h-7 rounded-lg bg-[#0068FF] text-white text-[11px] font-semibold cursor-pointer"
                          >
                            Lưu
                          </button>
                        </div>
                      )}
                    </div>
                  </div>
                )}

                {/* Group Members */}
                {isGroupConversation && (
                  <div className="pt-2 border-t border-black/[0.06] dark:border-white/[0.06] space-y-2">
                    <div className="flex items-center justify-between">
                      <h4 className="text-[11.5px] font-bold text-slate-500 uppercase flex items-center gap-1.5">
                        <Users className="w-3.5 h-3.5" />
                        Thành viên ({participants.length})
                      </h4>
                      <button
                        type="button"
                        onClick={() => setShowAddGroupMember((v) => !v)}
                        className="text-[11px] font-semibold text-[#0068FF] hover:underline flex items-center gap-1 cursor-pointer"
                      >
                        <UserPlus className="w-3.5 h-3.5" />
                        Thêm
                      </button>
                    </div>

                    {showAddGroupMember && (
                      <div className="space-y-1.5 p-2 rounded-xl bg-slate-50 dark:bg-[#1C232E]">
                        <input
                          type="text"
                          value={groupMemberQuery}
                          onChange={(e) => handleSearchGroupMember(e.target.value)}
                          placeholder="Tìm SĐT, Email hoặc tên..."
                          className="w-full h-7 px-2.5 rounded-lg border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] text-[11.5px]"
                        />
                        {groupMemberResults.map((u) => (
                          <div key={u.id} className="flex items-center justify-between gap-2 text-xs py-1">
                            <div className="flex items-center gap-2 min-w-0">
                              <ChatUserAvatar name={u.fullName || "U"} avatarUrl={u.avatarUrl} size={26} />
                              <span className="truncate font-medium">{u.fullName || u.name}</span>
                            </div>
                            <button
                              type="button"
                              onClick={() => handleAddMemberToActiveGroup(String(u.id))}
                              className="px-2 py-0.5 rounded bg-[#0068FF] text-white text-[10.5px] font-semibold cursor-pointer shrink-0"
                            >
                              Thêm
                            </button>
                          </div>
                        ))}
                      </div>
                    )}

                    <div className="space-y-1.5">
                      {participants.map((mem) => {
                        const memId = String(mem.userId);
                        const isSelf = memId === String(user?.id);
                        const role = String(mem.chatRole || mem.role || "MEMBER").toUpperCase();
                        return (
                          <div
                            key={memId}
                            className="p-2 rounded-xl bg-slate-50 dark:bg-[#1C232E] flex items-center justify-between gap-2"
                          >
                            <div className="flex items-center gap-2 min-w-0">
                              <ChatUserAvatar name={mem.fullName} avatarUrl={mem.avatarUrl} size={30} />
                              <div className="min-w-0">
                                <div className="text-xs font-semibold truncate">
                                  {mem.fullName} {isSelf ? "(Bạn)" : ""}
                                </div>
                                <div className="text-[10px] text-slate-400">
                                  {role === "ADMIN" ? "Trưởng nhóm" : "Thành viên"}
                                </div>
                              </div>
                            </div>
                            {!isSelf && (
                              <div className="flex items-center gap-0.5 shrink-0">
                                {String(mem.role || "").toUpperCase() !== "ADMIN" &&
                                  String(mem.role || "").toUpperCase() !== "CSKH" && (
                                    <>
                                      <button
                                        type="button"
                                        onClick={() => handleBlockUser(memId, mem.fullName)}
                                        title="Chặn thành viên này"
                                        className="p-1 rounded hover:bg-amber-500/15 text-amber-600 dark:text-amber-400 cursor-pointer"
                                      >
                                        <Ban className="w-3.5 h-3.5" />
                                      </button>
                                      <button
                                        type="button"
                                        onClick={() =>
                                          setReportTarget({
                                            targetType: "USER",
                                            targetId: memId,
                                            targetUserId: memId,
                                            conversationId: selectedRoomId,
                                            title: "Báo cáo người dùng vi phạm",
                                            subtitle: mem.fullName,
                                          })
                                        }
                                        title="Báo cáo thành viên"
                                        className="p-1 rounded hover:bg-rose-500/15 text-rose-500 cursor-pointer"
                                      >
                                        <Flag className="w-3.5 h-3.5" />
                                      </button>
                                    </>
                                  )}
                                <button
                                  type="button"
                                  onClick={() => handleToggleGroupMemberRole(memId, role)}
                                  title="Đổi quyền trưởng nhóm"
                                  className="p-1 rounded hover:bg-[#0068FF]/15 text-[#0068FF] cursor-pointer"
                                >
                                  <Shield className="w-3.5 h-3.5" />
                                </button>
                                <button
                                  type="button"
                                  onClick={() => handleRemoveGroupMember(memId)}
                                  title="Xóa khỏi nhóm"
                                  className="p-1 rounded hover:bg-rose-500/15 text-rose-500 cursor-pointer"
                                >
                                  <Trash2 className="w-3.5 h-3.5" />
                                </button>
                              </div>
                            )}
                          </div>
                        );
                      })}
                    </div>
                  </div>
                )}

                {/* Safety & Moderation Controls (Apple Guideline 1.2) */}
                {!isCskhConversation && (
                  <div className="pt-2 border-t border-black/[0.06] dark:border-white/[0.06] space-y-1.5">
                    <h4 className="text-[11px] font-bold text-slate-500 uppercase tracking-wide">
                      An toàn & Kiểm duyệt
                    </h4>
                    {!isGroupConversation && directPeer && (
                      <>
                        <button
                          type="button"
                          disabled={blockActionBusy}
                          onClick={() =>
                            activeConversation.blockedByMe
                              ? handleUnblockUser(String(directPeer.userId), directPeer.fullName)
                              : handleBlockUser(String(directPeer.userId), directPeer.fullName)
                          }
                          className={`w-full px-3 py-2 rounded-xl text-xs font-semibold flex items-center gap-2 cursor-pointer transition-colors ${
                            activeConversation.blockedByMe
                              ? "bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 hover:bg-emerald-500/20"
                              : "bg-amber-500/10 text-amber-700 dark:text-amber-400 hover:bg-amber-500/20"
                          }`}
                        >
                          {activeConversation.blockedByMe ? (
                            <>
                              <ShieldOff className="w-3.5 h-3.5" />
                              <span>Bỏ chặn người dùng này</span>
                            </>
                          ) : (
                            <>
                              <Ban className="w-3.5 h-3.5" />
                              <span>Chặn người dùng này</span>
                            </>
                          )}
                        </button>
                        <button
                          type="button"
                          onClick={() =>
                            setReportTarget({
                              targetType: "USER",
                              targetId: String(directPeer.userId),
                              targetUserId: String(directPeer.userId),
                              conversationId: selectedRoomId,
                              title: "Báo cáo người dùng vi phạm",
                              subtitle: directPeer.fullName,
                            })
                          }
                          className="w-full px-3 py-2 rounded-xl bg-rose-500/10 hover:bg-rose-500/20 text-rose-600 dark:text-rose-400 text-xs font-semibold flex items-center gap-2 cursor-pointer transition-colors"
                        >
                          <Flag className="w-3.5 h-3.5" />
                          <span>Báo cáo người dùng vi phạm</span>
                        </button>
                      </>
                    )}
                    {isGroupConversation && (
                      <button
                        type="button"
                        onClick={() =>
                          setReportTarget({
                            targetType: "CONVERSATION",
                            targetId: selectedRoomId,
                            conversationId: selectedRoomId,
                            title: "Báo cáo nhóm vi phạm",
                            subtitle: activeConversation.title,
                          })
                        }
                        className="w-full px-3 py-2 rounded-xl bg-rose-500/10 hover:bg-rose-500/20 text-rose-600 dark:text-rose-400 text-xs font-semibold flex items-center gap-2 cursor-pointer transition-colors"
                      >
                        <Flag className="w-3.5 h-3.5" />
                        <span>Báo cáo nhóm này</span>
                      </button>
                    )}
                    <button
                      type="button"
                      onClick={handleOpenBlockedModal}
                      className="w-full px-3 py-2 rounded-xl bg-slate-100 dark:bg-[#1C232E] hover:bg-slate-200/80 dark:hover:bg-white/[0.08] text-slate-600 dark:text-slate-300 text-xs font-medium flex items-center gap-2 cursor-pointer transition-colors"
                    >
                      <Ban className="w-3.5 h-3.5" />
                      <span>Danh sách người dùng đã chặn</span>
                    </button>
                  </div>
                )}
              </>
            )}

            {rightSection === "media" && (
              <div className="space-y-4">
                <div>
                  <div className="text-[11.5px] font-bold text-slate-500 uppercase mb-2 flex items-center gap-1.5">
                    <ImageIcon className="w-3.5 h-3.5 text-[#0068FF]" />
                    Ảnh đã gửi ({galleryImages.length})
                  </div>
                  {galleryImages.length === 0 ? (
                    <div className="text-xs text-slate-400 py-3">Chưa có hình ảnh nào.</div>
                  ) : (
                    <div className="grid grid-cols-3 gap-1.5">
                      {galleryImages.map((img, i) => (
                        <button
                          key={i}
                          type="button"
                          onClick={() => setLightboxState({ open: true, index: i })}
                          className="aspect-square rounded-lg overflow-hidden border border-black/10 dark:border-white/10 cursor-pointer hover:opacity-90"
                        >
                          <img src={img.url} alt="" className="w-full h-full object-cover" />
                        </button>
                      ))}
                    </div>
                  )}
                </div>

                <div>
                  <div className="text-[11.5px] font-bold text-slate-500 uppercase mb-2 flex items-center gap-1.5">
                    <FolderOpen className="w-3.5 h-3.5 text-emerald-500" />
                    Tệp & Tài liệu ({sharedFiles.length})
                  </div>
                  {sharedFiles.length === 0 ? (
                    <div className="text-xs text-slate-400 py-3">Chưa có tệp nào.</div>
                  ) : (
                    <div className="space-y-1.5">
                      {sharedFiles.map((f, i) => (
                        <a
                          key={i}
                          href={resolveChatMediaUrl(f.url)}
                          target="_blank"
                          rel="noreferrer"
                          className="p-2 rounded-xl bg-slate-50 dark:bg-[#1C232E] hover:bg-[#0068FF]/10 flex items-center justify-between gap-2 text-xs"
                        >
                          <span className="truncate font-medium">{f.filename || f.name || "Tệp đính kèm"}</span>
                          <Download className="w-3.5 h-3.5 text-slate-400 shrink-0" />
                        </a>
                      ))}
                    </div>
                  )}
                </div>
              </div>
            )}

            {rightSection === "devices" && (
              <div className="space-y-2">
                <div className="text-[11px] text-slate-500">
                  Gửi nhanh thẻ thiết bị vào cuộc trò chuyện để hỗ trợ kỹ thuật
                </div>
                {devices.map((d) => (
                  <div
                    key={d.hardwareId}
                    className="p-2.5 rounded-xl border border-black/[0.07] dark:border-white/[0.08] bg-[#F6F8FC] dark:bg-[#1C232E] space-y-1.5 text-xs"
                  >
                    <div className="font-semibold truncate">{d.name}</div>
                    <div className="text-[10.5px] text-slate-500 font-mono truncate">
                      {d.hardwareId} · {d.isOnline ? "Trực tuyến" : "Ngoại tuyến"}
                    </div>
                    <button
                      type="button"
                      onClick={() => setPendingDevice(d)}
                      className="w-full py-1.5 rounded-lg bg-[#0068FF]/12 hover:bg-[#0068FF] hover:text-white text-[#0068FF] font-semibold text-[11px] transition-colors cursor-pointer"
                    >
                      Đính kèm vào khung chat
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>
      )}

      {/* Modal: Forward Message */}
      {forwardingMsg && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setForwardingMsg(null)}
        >
          <div
            className="w-full max-w-md rounded-2xl border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] p-4 space-y-3 shadow-2xl"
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
              {conversations.map((c) => {
                const selected = forwardTargets.includes(c.id);
                return (
                  <button
                    key={c.id}
                    type="button"
                    onClick={() =>
                      setForwardTargets((prev) =>
                        selected ? prev.filter((id) => id !== c.id) : [...prev, c.id]
                      )
                    }
                    className={`w-full p-2 rounded-xl border text-left flex items-center justify-between gap-2 cursor-pointer ${
                      selected
                        ? "border-[#0068FF] bg-[#0068FF]/10"
                        : "border-black/[0.07] dark:border-white/[0.08]"
                    }`}
                  >
                    <div className="flex items-center gap-2.5 min-w-0">
                      <ChatConversationAvatar conversation={c} size={36} currentUserId={user?.id} />
                      <span className="text-xs font-semibold truncate">{c.title}</span>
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

      {/* Modal: Device Picker */}
      {showDevicePicker && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setShowDevicePicker(false)}
        >
          <div
            className="w-full max-w-md rounded-2xl border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] p-4 space-y-3"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold">Chọn thiết bị</h3>
              <button type="button" onClick={() => setShowDevicePicker(false)} className="p-1 cursor-pointer">
                <X className="w-4 h-4" />
              </button>
            </div>
            <div className="space-y-1.5 max-h-64 overflow-y-auto">
              {devices.map((d) => (
                <button
                  key={d.hardwareId}
                  type="button"
                  onClick={() => {
                    setShowDevicePicker(false);
                    setPendingDevice(d);
                  }}
                  className="w-full p-2.5 rounded-xl border border-black/[0.08] dark:border-white/[0.08] hover:border-[#0068FF] text-left text-xs flex items-center justify-between cursor-pointer"
                >
                  <div className="min-w-0">
                    <div className="font-semibold truncate">{d.name}</div>
                    <div className="text-[11px] font-mono text-[#7B8596]">{d.hardwareId}</div>
                  </div>
                  <span className="text-[#0068FF] font-semibold shrink-0">Chọn</span>
                </button>
              ))}
            </div>
          </div>
        </div>
      )}

      {/* Modal: New Direct or Group Chat */}
      {showNewChatModal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setShowNewChatModal(false)}
        >
          <div
            className="w-full max-w-md rounded-2xl border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] p-4 space-y-3"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold">Tạo cuộc trò chuyện mới</h3>
              <button type="button" onClick={() => setShowNewChatModal(false)} className="p-1 cursor-pointer">
                <X className="w-4 h-4" />
              </button>
            </div>
            <div className="grid grid-cols-2 gap-1.5">
              <button
                type="button"
                onClick={() => setChatModalMode("direct")}
                className={`py-1.5 rounded-lg text-xs font-semibold cursor-pointer ${
                  chatModalMode === "direct" ? "bg-[#0068FF] text-white" : "bg-[#EEF1F5] dark:bg-[#1C232E]"
                }`}
              >
                Chat 1-1
              </button>
              <button
                type="button"
                onClick={() => setChatModalMode("group")}
                className={`py-1.5 rounded-lg text-xs font-semibold cursor-pointer ${
                  chatModalMode === "group" ? "bg-[#0068FF] text-white" : "bg-[#EEF1F5] dark:bg-[#1C232E]"
                }`}
              >
                Tạo nhóm mới
              </button>
            </div>

            {chatModalMode === "group" && (
              <div className="flex items-center gap-2.5">
                <label className="w-11 h-11 rounded-full bg-[#0068FF]/12 text-[#0068FF] border border-[#0068FF]/30 flex items-center justify-center overflow-hidden shrink-0 cursor-pointer">
                  {newGroupAvatarUrl ? (
                    <img src={resolveChatMediaUrl(newGroupAvatarUrl)} alt="" className="w-full h-full object-cover" />
                  ) : (
                    <Camera className="w-4 h-4" />
                  )}
                  <input
                    type="file"
                    accept="image/*"
                    className="hidden"
                    onChange={async (e) => {
                      const f = e.target.files?.[0];
                      e.target.value = "";
                      if (!f) return;
                      const up = await customerApi.uploadFile(f, "/api/upload/image", "chat-avatars");
                      if (up.success && (up.url || up.data?.url)) {
                        setNewGroupAvatarUrl(up.url || up.data?.url);
                      }
                    }}
                  />
                </label>
                <input
                  type="text"
                  value={groupTitle}
                  onChange={(e) => setGroupTitle(e.target.value)}
                  placeholder="Tên nhóm..."
                  className="flex-1 px-3 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] text-xs"
                />
              </div>
            )}

            <input
              type="text"
              value={userSearchQuery}
              onChange={(e) => handleSearchUsers(e.target.value)}
              placeholder="Tìm theo SĐT, Email hoặc Tên..."
              className="w-full px-3 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] text-xs"
            />

            <div className="space-y-1.5 max-h-48 overflow-y-auto">
              {searchedUsers.map((u) => (
                <div
                  key={u.id}
                  className="p-2 rounded-xl border border-black/[0.07] dark:border-white/[0.08] flex items-center justify-between text-xs gap-2"
                >
                  <div className="flex items-center gap-2 min-w-0">
                    <ChatUserAvatar name={u.fullName || "U"} avatarUrl={u.avatarUrl} size={32} />
                    <div className="min-w-0">
                      <div className="font-semibold truncate">{u.fullName || u.name}</div>
                      <div className="text-[11px] font-mono text-[#7B8596] truncate">
                        {u.phoneNumber || u.email}
                      </div>
                    </div>
                  </div>
                  {chatModalMode === "direct" ? (
                    <button
                      type="button"
                      onClick={() => handleStartDirectChat(String(u.id))}
                      className="px-2.5 py-1 rounded-lg bg-[#0068FF] text-white text-[11px] font-semibold cursor-pointer shrink-0"
                    >
                      Nhắn tin
                    </button>
                  ) : (
                    <input
                      type="checkbox"
                      checked={selectedUserIds.includes(String(u.id))}
                      onChange={(e) =>
                        setSelectedUserIds((prev) =>
                          e.target.checked
                            ? [...prev, String(u.id)]
                            : prev.filter((id) => id !== String(u.id))
                        )
                      }
                    />
                  )}
                </div>
              ))}
            </div>

            {chatModalMode === "group" && (
              <button
                type="button"
                onClick={handleCreateGroupChat}
                className="w-full py-2 rounded-xl bg-[#0068FF] text-white text-xs font-bold cursor-pointer"
              >
                Tạo nhóm ({selectedUserIds.length} thành viên)
              </button>
            )}
          </div>
        </div>
      )}

      {/* Modal: Create Support Ticket */}
      {showNewTicketModal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setShowNewTicketModal(false)}
        >
          <form
            onSubmit={handleCreateSupportTicket}
            onClick={(e) => e.stopPropagation()}
            className="w-full max-w-md rounded-2xl border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] p-5 space-y-3.5"
          >
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold">Gửi phiếu yêu cầu bảo hành / kỹ thuật</h3>
              <button type="button" onClick={() => setShowNewTicketModal(false)} className="p-1 cursor-pointer">
                <X className="w-4 h-4" />
              </button>
            </div>
            <div>
              <label className="block text-xs font-medium mb-1">Thiết bị cần hỗ trợ</label>
              <select
                value={ticketHwId}
                onChange={(e) => setTicketHwId(e.target.value)}
                className="w-full px-3 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] text-xs"
              >
                <option value="">Hỗ trợ chung toàn hệ thống</option>
                {devices.map((d) => (
                  <option key={d.hardwareId} value={d.hardwareId}>
                    {d.name} ({d.hardwareId})
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label className="block text-xs font-medium mb-1">Loại yêu cầu</label>
              <select
                value={ticketType}
                onChange={(e) => setTicketType(e.target.value)}
                className="w-full px-3 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] text-xs"
              >
                <option value="WARRANTY">Bảo hành chính hãng tại nhà</option>
                <option value="TECHNICAL">Xử lý sự cố thiết bị</option>
                <option value="INSTALL">Tư vấn lắp đặt thiết bị mới</option>
              </select>
            </div>
            <div>
              <label className="block text-xs font-medium mb-1">Mô tả chi tiết *</label>
              <textarea
                rows={3}
                value={ticketDesc}
                onChange={(e) => setTicketDesc(e.target.value)}
                placeholder="Mô tả tình trạng hoặc yêu cầu hỗ trợ..."
                className="w-full px-3 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] bg-[#F6F7F9] dark:bg-[#1C232E] text-xs"
                required
              />
            </div>
            <div>
              <label className="block text-xs font-medium mb-1">Ảnh đính kèm ({ticketImages.length})</label>
              <div className="flex flex-wrap items-center gap-2">
                {ticketImages.map((img, i) => (
                  <div key={i} className="relative w-14 h-14 rounded-lg overflow-hidden border border-black/10">
                    <img src={resolveChatMediaUrl(img)} alt="" className="w-full h-full object-cover" />
                    <button
                      type="button"
                      onClick={() => setTicketImages((prev) => prev.filter((_, idx) => idx !== i))}
                      className="absolute top-0.5 right-0.5 w-4 h-4 rounded-full bg-black/70 text-white flex items-center justify-center cursor-pointer"
                    >
                      <X className="w-2.5 h-2.5" />
                    </button>
                  </div>
                ))}
                <label className="h-14 px-3 rounded-lg border border-dashed border-black/15 dark:border-white/15 hover:border-[#0068FF] flex items-center gap-1.5 text-[11px] cursor-pointer">
                  {uploadingTicketImg ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <ImageIcon className="w-3.5 h-3.5" />}
                  <span>Thêm ảnh</span>
                  <input type="file" accept="image/*" onChange={handleUploadTicketImage} className="hidden" />
                </label>
              </div>
            </div>
            <div className="flex justify-end gap-2 pt-1">
              <button
                type="button"
                onClick={() => setShowNewTicketModal(false)}
                className="px-3.5 py-2 rounded-lg border border-black/[0.08] dark:border-white/[0.08] text-xs font-medium cursor-pointer"
              >
                Hủy
              </button>
              <button
                type="submit"
                className="px-4 py-2 rounded-lg bg-[#0068FF] text-white text-xs font-semibold cursor-pointer"
              >
                Gửi phiếu
              </button>
            </div>
          </form>
        </div>
      )}

      {/* Swipeable Full-Screen Gallery Lightbox */}
      {lightboxState.open && (
        <ChatMediaLightbox
          images={galleryImages}
          initialIndex={lightboxState.index}
          onClose={() => setLightboxState({ open: false, index: 0 })}
        />
      )}

      {/* Report Content / User / Group Modal */}
      <ReportContentModal
        target={reportTarget}
        onClose={() => setReportTarget(null)}
      />

      {/* Blocked Users Modal */}
      {showBlockedModal && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4"
          onClick={() => setShowBlockedModal(false)}
        >
          <div
            className="w-full max-w-md rounded-2xl border border-black/10 dark:border-white/10 bg-white dark:bg-[#151A22] p-5 space-y-3.5 shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between">
              <h3 className="text-sm font-bold flex items-center gap-2">
                <Ban className="w-4 h-4 text-rose-500" />
                <span>Danh sách đã chặn ({blockedUsers.length})</span>
              </h3>
              <button
                type="button"
                onClick={() => setShowBlockedModal(false)}
                className="p-1 rounded-lg hover:bg-slate-100 dark:hover:bg-white/10 cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>
            <p className="text-[11.5px] text-slate-500 dark:text-slate-400">
              Người dùng bị chặn không thể nhắn tin 1-1 với bạn và tin nhắn của họ trong nhóm chung sẽ bị ẩn.
            </p>
            <div className="max-h-72 overflow-y-auto space-y-2">
              {loadingBlocks ? (
                <div className="py-8 flex justify-center">
                  <Loader2 className="w-5 h-5 animate-spin text-[#0068FF]" />
                </div>
              ) : blockedUsers.length === 0 ? (
                <div className="py-8 text-center text-xs text-slate-400">
                  Bạn chưa chặn người dùng nào.
                </div>
              ) : (
                blockedUsers.map((bu) => (
                  <div
                    key={bu.userId}
                    className="p-2.5 rounded-xl bg-slate-50 dark:bg-[#1C232E] flex items-center justify-between gap-2"
                  >
                    <div className="flex items-center gap-2.5 min-w-0">
                      <ChatUserAvatar
                        name={bu.fullName}
                        avatarUrl={bu.avatarUrl}
                        size={34}
                      />
                      <div className="min-w-0">
                        <div className="text-xs font-semibold truncate">{bu.fullName}</div>
                        {bu.blockedAt && (
                          <div className="text-[10.5px] text-slate-400">
                            Đã chặn{" "}
                            {new Date(bu.blockedAt).toLocaleDateString("vi-VN")}
                          </div>
                        )}
                      </div>
                    </div>
                    <button
                      type="button"
                      disabled={blockActionBusy}
                      onClick={() => handleUnblockUser(bu.userId, bu.fullName)}
                      className="px-2.5 py-1 rounded-lg bg-[#0068FF]/12 hover:bg-[#0068FF] hover:text-white text-[#0068FF] text-[11px] font-semibold transition-colors cursor-pointer shrink-0"
                    >
                      Bỏ chặn
                    </button>
                  </div>
                ))
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

export default function CustomerChatPage() {
  return (
    <Suspense fallback={<div className="p-8 text-center text-xs">Đang tải...</div>}>
      <CustomerChatContent />
    </Suspense>
  );
}
