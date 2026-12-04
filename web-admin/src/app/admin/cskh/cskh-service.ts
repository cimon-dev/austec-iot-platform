import { apiClient } from "@/services/api-client";
import { Ticket, SupportRequestTicket } from "./types";
import { ChatAttachment } from "@/components/chat/chat-types";

export const cskhService = {
  async getTickets(): Promise<Ticket[]> {
    const res = await apiClient.get<{ tickets: Ticket[] }>("/api/cskh/tickets");
    if (res.success && Array.isArray(res.tickets)) {
      return res.tickets;
    }
    return [];
  },

  async sendMessage(
    ticketId: string,
    message: {
      text: string;
      sender: string;
      senderRole?: string;
      attachmentUrls?: string[];
    }
  ): Promise<{ success: boolean; message?: any; error?: string }> {
    const res = await apiClient.post<{ message?: any }>(
      `/api/cskh/tickets/${ticketId}/message`,
      message
    );
    return {
      success: !!res.success,
      message: res.message,
      error: res.error,
    };
  },

  async uploadChatAttachment(file: File): Promise<ChatAttachment | null> {
    const endpoint = file.type.startsWith("image/") ? "/api/upload/image" : "/api/upload/file";
    const up = await apiClient.uploadFile(file, endpoint, "chat-media");
    const url = up.url || up.data?.url;
    if (up.success && url) {
      return {
        url,
        filename: up.filename || file.name,
        name: up.filename || file.name,
        size: up.size || file.size,
        mimeType: up.mimeType || file.type,
        mediaType:
          up.mediaType ||
          (file.type.startsWith("image/")
            ? "image"
            : file.type.startsWith("video/")
              ? "video"
              : "file"),
      };
    }
    return null;
  },

  async sendConversationMessage(
    conversationId: string,
    payload: {
      content: string;
      messageType?: string;
      attachments?: ChatAttachment[];
      metadata?: Record<string, any>;
      replyToId?: number | null;
      clientTempId?: string;
    }
  ) {
    return apiClient.post(`/api/chat/conversations/${encodeURIComponent(conversationId)}/messages`, payload);
  },

  async toggleReaction(messageId: number, emoji: string) {
    return apiClient.post(`/api/chat/messages/${messageId}/reactions`, { emoji });
  },

  async setMessagePinned(messageId: number, pinned: boolean) {
    return apiClient.patch(`/api/chat/messages/${messageId}/pin`, { pinned });
  },

  async recallMessage(messageId: number) {
    return apiClient.post(`/api/chat/messages/${messageId}/recall`);
  },

  async forwardMessage(messageId: number, targetConversationIds: string[]) {
    return apiClient.post(`/api/chat/messages/${messageId}/forward`, {
      targetConversationIds,
    });
  },

  async updateTicketStatus(ticketId: string, status: string): Promise<{ success: boolean; error?: string }> {
    const res = await apiClient.put<{ message?: string }>(
      `/api/cskh/tickets/${ticketId}/status`,
      { status }
    );
    return {
      success: !!res.success,
      error: res.error,
    };
  },

  async getSupportRequests(): Promise<SupportRequestTicket[]> {
    const res = await apiClient.get<{ requests: SupportRequestTicket[] }>("/api/cskh/requests");
    if (res.success && Array.isArray(res.requests)) {
      return res.requests;
    }
    return [];
  },

  async respondToRequest(
    requestId: string,
    adminResponse: string,
    status: string
  ): Promise<{ success: boolean; error?: string }> {
    const res = await apiClient.put<{ message?: string }>(
      `/api/cskh/requests/${requestId}/response`,
      { adminResponse, status }
    );
    return {
      success: !!res.success,
      error: res.error,
    };
  },

  async rebootDevice(hardwareId: string): Promise<{ success: boolean; error?: string }> {
    const res = await apiClient.post<{ message?: string }>(`/api/devices/${hardwareId}/reboot`, {});
    return {
      success: !!res.success,
      error: res.error,
    };
  },
};
