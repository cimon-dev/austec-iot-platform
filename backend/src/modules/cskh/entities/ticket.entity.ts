export interface SupportTicketEntity {
  id: string;
  customerId: string;
  customerName?: string;
  customerPhone?: string;
  customerEmail?: string;
  customerAvatar?: string | null;
  hardwareId?: string;
  deviceName?: string;
  subject: string;
  status: 'OPEN' | 'PROCESSING' | 'RESOLVED';
  priority: 'URGENT' | 'NORMAL' | 'LOW';
  assignedCskhId?: string;
  selectedDevice?: Record<string, any>;
  createdAt: string;
  updatedAt?: string;
  messages?: ChatMessageEntity[];
  lastMessage?: {
    text: string;
    sender: 'CSKH' | 'CUSTOMER';
    time: string;
  };
}

export interface ChatMessageEntity {
  id: number | string;
  ticketId: string;
  conversationId?: string;
  senderId?: string;
  senderName?: string;
  senderAvatar?: string | null;
  sender: 'CSKH' | 'user';
  senderRole: 'CSKH' | 'CUSTOMER' | string;
  messageType?: string;
  text: string;
  message: string;
  content?: string;
  time: string;
  createdAt: string;
  attachmentUrls?: string[];
  images?: string[];
  attachments?: any[];
  metadata?: Record<string, any>;
  replyToId?: number | null;
  replySnapshot?: Record<string, any> | null;
  reactions?: Record<string, string[]>;
  isPinned?: boolean;
  pinnedBy?: string | null;
  pinnedByName?: string | null;
  isRecalled?: boolean;
  forwardedFrom?: { senderName?: string; conversationTitle?: string } | null;
  selectedDevice?: Record<string, any>;
  hasSnapshot?: boolean;
  deviceSnapshot?: Record<string, any>;
}
