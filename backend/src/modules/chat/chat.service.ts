import { ChatRepository, ChatConversationEntity, ChatMessageEntity } from './chat.repository.js';
import {
  CreateGroupChatDto,
  SendChatMessageDto,
  UpdateConversationDto,
} from './dto/chat.dto.js';

export class ChatService {
  constructor(private repo: ChatRepository = new ChatRepository()) {}

  public async searchUsers(query: string, excludeUserId: string) {
    if (!query || query.trim().length === 0) return [];
    return this.repo.searchUsers(query, excludeUserId);
  }

  public async getConversations(userId: string, userRole?: string): Promise<ChatConversationEntity[]> {
    return this.repo.getConversationsForUser(userId, userRole);
  }

  public async getConversationById(conversationId: string, currentUserId: string): Promise<ChatConversationEntity | null> {
    return this.repo.getConversationById(conversationId, currentUserId);
  }

  public async getOrCreateDirectChat(currentUserId: string, targetUserId: string): Promise<string> {
    return this.repo.getOrCreateDirectConversation(currentUserId, targetUserId);
  }

  public async createGroupChat(creatorId: string, creatorName: string, dto: CreateGroupChatDto): Promise<string> {
    return this.repo.createGroupConversation(creatorId, creatorName, dto.title, dto.memberIds, dto.avatarUrl);
  }

  public async updateGroupConversation(
    conversationId: string,
    actorId: string,
    actorName: string,
    dto: UpdateConversationDto
  ) {
    return this.repo.updateGroupConversation(conversationId, actorId, actorName, dto);
  }

  public async updateConversationAlias(conversationId: string, userId: string, alias?: string | null) {
    return this.repo.updateConversationAlias(conversationId, userId, alias);
  }

  public async markConversationRead(conversationId: string, userId: string) {
    return this.repo.markConversationRead(conversationId, userId);
  }

  public async ensureCskhConversation(userId: string, userName?: string): Promise<string> {
    return this.repo.ensureCskhConversation(userId, userName);
  }

  public async addGroupMembers(conversationId: string, actorId: string, actorName: string, memberIds: string[]): Promise<ChatMessageEntity | null> {
    return this.repo.addMembersToGroup(conversationId, actorId, actorName, memberIds);
  }

  public async removeGroupMember(conversationId: string, actorId: string, actorName: string, targetUserId: string): Promise<ChatMessageEntity | null> {
    return this.repo.removeMemberFromGroup(conversationId, actorId, actorName, targetUserId);
  }

  public async updateGroupMemberRole(conversationId: string, targetUserId: string, role: 'ADMIN' | 'MEMBER'): Promise<void> {
    return this.repo.updateMemberRole(conversationId, targetUserId, role);
  }

  public async getMessages(
    conversationId: string,
    limit: number = 80,
    beforeId?: number,
    viewerUserId?: string
  ): Promise<ChatMessageEntity[]> {
    return this.repo.getMessages(conversationId, limit, beforeId, viewerUserId);
  }

  public async getMessageById(messageId: number): Promise<ChatMessageEntity | null> {
    return this.repo.getMessageById(messageId);
  }

  public async sendMessage(data: {
    conversationId: string;
    senderId: string;
    senderRole: string;
    senderName: string;
    senderAvatar?: string;
    dto: SendChatMessageDto;
  }): Promise<ChatMessageEntity> {
    return this.repo.saveMessage({
      conversationId: data.conversationId,
      senderId: data.senderId,
      senderRole: data.senderRole,
      senderName: data.senderName,
      senderAvatar: data.senderAvatar,
      messageType: data.dto.messageType,
      content: data.dto.content,
      attachments: data.dto.attachments,
      clientTempId: data.dto.clientTempId,
      metadata: data.dto.metadata,
      replyToId: data.dto.replyToId,
      forwardedFrom: data.dto.forwardedFrom,
    });
  }

  public async toggleReaction(messageId: number, userId: string, emoji: string): Promise<ChatMessageEntity | null> {
    return this.repo.toggleReaction(messageId, userId, emoji);
  }

  public async setMessagePinned(messageId: number, pinned: boolean, actorId: string, actorName: string) {
    return this.repo.setMessagePinned(messageId, pinned, actorId, actorName);
  }

  public async recallMessage(messageId: number, actorId: string, isStaff: boolean = false) {
    return this.repo.recallMessage(messageId, actorId, isStaff);
  }

  public async getParticipantUserIds(conversationId: string): Promise<string[]> {
    return this.repo.getParticipantUserIds(conversationId);
  }

  public async getParticipantRole(conversationId: string, userId: string): Promise<'ADMIN' | 'MEMBER' | null> {
    return this.repo.getParticipantRole(conversationId, userId);
  }
}
