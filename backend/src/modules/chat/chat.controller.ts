import { Response } from 'express';
import { ChatService } from './chat.service.js';
import {
  CreateDirectChatSchema,
  CreateGroupChatSchema,
  UpdateConversationSchema,
  UpdateAliasSchema,
  AddGroupMembersSchema,
  SendChatMessageSchema,
  ToggleReactionSchema,
  PinMessageSchema,
  ForwardMessageSchema,
} from './dto/chat.dto.js';
import { AuthenticatedRequest } from '../../services/auth.service.js';
import { Controller, Get, Post, Put, Patch, Delete } from '../../core/decorators/index.js';
import { authenticate } from '../../core/middlewares/auth.middleware.js';

export type ChatEventBroadcaster = (conversationId: string, event: Record<string, any>) => Promise<void> | void;

@Controller('/chat')
export class ChatController {
  constructor(
    private service: ChatService = new ChatService(),
    private broadcastEvent?: ChatEventBroadcaster
  ) {}

  private isStaffUser(user: NonNullable<AuthenticatedRequest['user']>): boolean {
    return (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
  }

  private async assertConversationAccess(
    req: AuthenticatedRequest,
    res: Response,
    conversationId: string,
    requireGroupAdmin: boolean = false
  ): Promise<boolean> {
    const user = req.user!;
    const isStaff = this.isStaffUser(user);
    if (conversationId.startsWith('cskh-')) {
      if (isStaff || conversationId === `cskh-conv-${user.id}` || conversationId.endsWith(`-${user.id}`)) {
        return true;
      }
    }
    const memberRole = await this.service.getParticipantRole(conversationId, user.id);
    if (!memberRole) {
      res.status(403).json({ success: false, error: 'Bạn không phải là thành viên của cuộc trò chuyện này.' });
      return false;
    }
    if (requireGroupAdmin && memberRole !== 'ADMIN' && !isStaff) {
      res.status(403).json({ success: false, error: 'Chỉ quản trị viên nhóm mới có quyền thực hiện thao tác này.' });
      return false;
    }
    return true;
  }

  @Get('/users/search', authenticate)
  public async searchUsers(req: AuthenticatedRequest, res: Response) {
    try {
      const q = (req.query.q as string) || '';
      const currentUserId = req.user!.id;
      const users = await this.service.searchUsers(q, currentUserId);
      res.json({ success: true, users });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Get('/conversations', authenticate)
  public async getConversations(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const conversations = await this.service.getConversations(user.id, user.role);
      res.json({ success: true, conversations });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  private stripPrivateAliasForBroadcast(conversation: any) {
    if (!conversation) return conversation;
    return {
      ...conversation,
      title: conversation.originalTitle || conversation.title,
      customAlias: null,
    };
  }

  @Get('/conversations/:id', authenticate)
  public async getConversation(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      if (conversationId === `cskh-conv-${req.user!.id}`) {
        await this.service.ensureCskhConversation(req.user!.id, req.user!.fullName);
      }
      const conversation = await this.service.getConversationById(conversationId, req.user!.id);
      if (!conversation) {
        return res.status(404).json({ success: false, error: 'Cuộc trò chuyện không tồn tại.' });
      }
      res.json({ success: true, conversation });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/conversations/direct', authenticate)
  public async createDirectChat(req: AuthenticatedRequest, res: Response) {
    try {
      const parsed = CreateDirectChatSchema.parse(req.body);
      const currentUserId = req.user!.id;
      const conversationId = await this.service.getOrCreateDirectChat(currentUserId, parsed.targetUserId);
      const conversation = await this.service.getConversationById(conversationId, currentUserId);
      res.status(201).json({ success: true, conversationId, conversation });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  @Post('/conversations/group', authenticate)
  public async createGroupChat(req: AuthenticatedRequest, res: Response) {
    try {
      const parsed = CreateGroupChatSchema.parse(req.body);
      const user = req.user!;
      const conversationId = await this.service.createGroupChat(
        user.id,
        user.fullName || 'Người dùng',
        parsed
      );
      const conversation = await this.service.getConversationById(conversationId, user.id);
      res.status(201).json({
        success: true,
        message: 'Tạo nhóm thành công!',
        conversationId,
        conversation,
      });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * PATCH /api/chat/conversations/:id
   * Đổi tên nhóm hoặc ảnh đại diện nhóm
   */
  @Patch('/conversations/:id', authenticate)
  public async updateConversation(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      const parsed = UpdateConversationSchema.parse(req.body);
      const user = req.user!;
      const result = await this.service.updateGroupConversation(
        conversationId,
        user.id,
        user.fullName || 'Thành viên',
        parsed
      );
      const conversation = await this.service.getConversationById(conversationId, user.id);

      if (this.broadcastEvent) {
        await this.broadcastEvent(conversationId, {
          type: 'CONVERSATION_UPDATED',
          conversationId,
          conversation: this.stripPrivateAliasForBroadcast(conversation),
        });
        if (result.systemMessage) {
          await this.broadcastEvent(conversationId, {
            type: 'NEW_CONVERSATION_MESSAGE',
            conversationId,
            message: result.systemMessage,
          });
        }
      }

      res.json({
        success: true,
        message: 'Đã cập nhật thông tin nhóm.',
        conversation,
      });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * PATCH /api/chat/conversations/:id/alias
   * Đặt / xóa tên gợi nhớ cá nhân cho cuộc trò chuyện
   */
  @Patch('/conversations/:id/alias', authenticate)
  public async updateAlias(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      const parsed = UpdateAliasSchema.parse(req.body);
      const alias = await this.service.updateConversationAlias(conversationId, req.user!.id, parsed.alias);
      const conversation = await this.service.getConversationById(conversationId, req.user!.id);
      res.json({
        success: true,
        alias,
        conversation,
        message: alias ? 'Đã lưu tên gợi nhớ.' : 'Đã xóa tên gợi nhớ.',
      });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * POST /api/chat/conversations/:id/read
   */
  @Post('/conversations/:id/read', authenticate)
  public async markRead(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      await this.service.markConversationRead(conversationId, req.user!.id);
      res.json({ success: true });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  @Post('/conversations/:id/members', authenticate)
  public async addGroupMembers(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId, true))) return;
      const parsed = AddGroupMembersSchema.parse(req.body);
      const user = req.user!;
      const sysMsg = await this.service.addGroupMembers(
        conversationId,
        user.id,
        user.fullName || 'Người dùng',
        parsed.memberIds
      );
      const conversation = await this.service.getConversationById(conversationId, user.id);
      if (this.broadcastEvent) {
        await this.broadcastEvent(conversationId, {
          type: 'CONVERSATION_UPDATED',
          conversationId,
          conversation: this.stripPrivateAliasForBroadcast(conversation),
        });
        if (sysMsg) {
          await this.broadcastEvent(conversationId, {
            type: 'NEW_CONVERSATION_MESSAGE',
            conversationId,
            message: sysMsg,
          });
        }
      }
      res.json({
        success: true,
        message: 'Đã thêm thành viên vào nhóm.',
        conversation,
      });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  @Delete('/conversations/:id/members/:userId', authenticate)
  public async removeGroupMember(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      const targetUserId = req.params.userId as string;
      const user = req.user!;
      if (!(await this.assertConversationAccess(req, res, conversationId, targetUserId !== user.id))) return;
      const sysMsg = await this.service.removeGroupMember(
        conversationId,
        user.id,
        user.fullName || 'Người dùng',
        targetUserId
      );
      const conversation = await this.service.getConversationById(conversationId, user.id);
      if (this.broadcastEvent) {
        await this.broadcastEvent(conversationId, {
          type: 'CONVERSATION_UPDATED',
          conversationId,
          conversation: this.stripPrivateAliasForBroadcast(conversation),
        });
        if (sysMsg) {
          await this.broadcastEvent(conversationId, {
            type: 'NEW_CONVERSATION_MESSAGE',
            conversationId,
            message: sysMsg,
          });
        }
      }
      res.json({ success: true, message: 'Đã cập nhật thành viên nhóm.' });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  @Put('/conversations/:id/members/:userId/role', authenticate)
  public async updateMemberRole(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      const targetUserId = req.params.userId as string;
      if (!(await this.assertConversationAccess(req, res, conversationId, true))) return;
      const { role } = req.body;
      if (role !== 'ADMIN' && role !== 'MEMBER') {
        return res.status(400).json({ success: false, error: 'Vai trò không hợp lệ.' });
      }
      await this.service.updateGroupMemberRole(conversationId, targetUserId, role);
      res.json({ success: true, message: 'Đã cập nhật quyền thành viên.' });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  @Get('/conversations/:id/messages', authenticate)
  public async getMessages(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      if (conversationId === `cskh-conv-${req.user!.id}`) {
        await this.service.ensureCskhConversation(req.user!.id, req.user!.fullName);
      }
      const limit = Math.min(Number(req.query.limit) || 80, 200);
      const beforeId = req.query.beforeId ? Number(req.query.beforeId) : undefined;
      const messages = await this.service.getMessages(conversationId, limit, beforeId, req.user!.id);
      await this.service.markConversationRead(conversationId, req.user!.id);
      res.json({ success: true, messages });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/conversations/:id/messages', authenticate)
  public async sendMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      const parsed = SendChatMessageSchema.parse(req.body);
      const user = req.user!;
      const message = await this.service.sendMessage({
        conversationId,
        senderId: user.id,
        senderRole: this.isStaffUser(user) ? user.role : 'CUSTOMER',
        senderName: user.fullName || 'Người dùng Austec',
        dto: parsed,
      });

      if (this.broadcastEvent) {
        await this.broadcastEvent(conversationId, {
          type: 'NEW_CONVERSATION_MESSAGE',
          conversationId,
          message,
        });
      }

      res.status(201).json({ success: true, message });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * POST /api/chat/messages/:messageId/reactions
   * Thả hoặc gỡ biểu cảm tin nhắn
   */
  @Post('/messages/:messageId/reactions', authenticate)
  public async toggleReaction(req: AuthenticatedRequest, res: Response) {
    try {
      const messageId = Number(req.params.messageId);
      if (!Number.isFinite(messageId) || messageId <= 0) {
        return res.status(400).json({ success: false, error: 'Tin nhắn không hợp lệ.' });
      }
      const existing = await this.service.getMessageById(messageId);
      if (!existing) {
        return res.status(404).json({ success: false, error: 'Không tìm thấy tin nhắn.' });
      }
      if (!(await this.assertConversationAccess(req, res, existing.conversationId))) return;

      const parsed = ToggleReactionSchema.parse(req.body);
      const updated = await this.service.toggleReaction(messageId, req.user!.id, parsed.emoji);
      if (!updated) {
        return res.status(400).json({ success: false, error: 'Không thể thả biểu cảm tin nhắn này.' });
      }

      if (this.broadcastEvent) {
        await this.broadcastEvent(updated.conversationId, {
          type: 'MESSAGE_UPDATED',
          conversationId: updated.conversationId,
          message: updated,
        });
      }

      res.json({ success: true, message: updated });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * PATCH /api/chat/messages/:messageId/pin
   * Ghim hoặc bỏ ghim tin nhắn
   */
  @Patch('/messages/:messageId/pin', authenticate)
  public async pinMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const messageId = Number(req.params.messageId);
      if (!Number.isFinite(messageId) || messageId <= 0) {
        return res.status(400).json({ success: false, error: 'Tin nhắn không hợp lệ.' });
      }
      const existing = await this.service.getMessageById(messageId);
      if (!existing) {
        return res.status(404).json({ success: false, error: 'Không tìm thấy tin nhắn.' });
      }
      if (!(await this.assertConversationAccess(req, res, existing.conversationId))) return;

      const parsed = PinMessageSchema.parse(req.body);
      const user = req.user!;
      const result = await this.service.setMessagePinned(
        messageId,
        parsed.pinned,
        user.id,
        user.fullName || 'Thành viên'
      );
      if (!result) {
        return res.status(400).json({ success: false, error: 'Không thể cập nhật trạng thái ghim.' });
      }

      if (this.broadcastEvent) {
        await this.broadcastEvent(result.message.conversationId, {
          type: 'MESSAGE_UPDATED',
          conversationId: result.message.conversationId,
          message: result.message,
        });
        if (result.systemMessage) {
          await this.broadcastEvent(result.message.conversationId, {
            type: 'NEW_CONVERSATION_MESSAGE',
            conversationId: result.message.conversationId,
            message: result.systemMessage,
          });
        }
      }

      res.json({ success: true, message: result.message });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * POST /api/chat/messages/:messageId/recall
   * Thu hồi tin nhắn đã gửi
   */
  @Post('/messages/:messageId/recall', authenticate)
  public async recallMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const messageId = Number(req.params.messageId);
      if (!Number.isFinite(messageId) || messageId <= 0) {
        return res.status(400).json({ success: false, error: 'Tin nhắn không hợp lệ.' });
      }
      const existing = await this.service.getMessageById(messageId);
      if (!existing) {
        return res.status(404).json({ success: false, error: 'Không tìm thấy tin nhắn.' });
      }
      if (!(await this.assertConversationAccess(req, res, existing.conversationId))) return;

      const user = req.user!;
      const updated = await this.service.recallMessage(messageId, user.id, this.isStaffUser(user));
      if (!updated) {
        return res.status(400).json({ success: false, error: 'Không thể thu hồi tin nhắn.' });
      }

      if (this.broadcastEvent) {
        await this.broadcastEvent(updated.conversationId, {
          type: 'MESSAGE_UPDATED',
          conversationId: updated.conversationId,
          message: updated,
        });
      }

      res.json({ success: true, message: updated });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }

  /**
   * POST /api/chat/messages/:messageId/forward
   * Chuyển tiếp tin nhắn sang một hoặc nhiều cuộc trò chuyện
   */
  @Post('/messages/:messageId/forward', authenticate)
  public async forwardMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const messageId = Number(req.params.messageId);
      if (!Number.isFinite(messageId) || messageId <= 0) {
        return res.status(400).json({ success: false, error: 'Tin nhắn không hợp lệ.' });
      }
      const orig = await this.service.getMessageById(messageId);
      if (!orig || orig.isRecalled) {
        return res.status(404).json({ success: false, error: 'Không tìm thấy tin nhắn để chuyển tiếp.' });
      }
      if (!(await this.assertConversationAccess(req, res, orig.conversationId))) return;

      const parsed = ForwardMessageSchema.parse(req.body);
      const user = req.user!;
      const isStaff = this.isStaffUser(user);
      const forwardedMessages = [];

      for (const targetConvId of Array.from(new Set(parsed.targetConversationIds))) {
        const isCskhOwn =
          targetConvId.startsWith('cskh-') &&
          (isStaff || targetConvId === `cskh-conv-${user.id}` || targetConvId.endsWith(`-${user.id}`));
        const role = isCskhOwn ? 'MEMBER' : await this.service.getParticipantRole(targetConvId, user.id);
        if (!role) continue;

        const saved = await this.service.sendMessage({
          conversationId: targetConvId,
          senderId: user.id,
          senderRole: isStaff ? user.role : 'CUSTOMER',
          senderName: user.fullName || 'Người dùng Austec',
          dto: {
            content: orig.content,
            messageType: orig.messageType === 'SYSTEM' ? 'TEXT' : orig.messageType,
            attachments: orig.attachments || [],
            metadata: orig.metadata || {},
            forwardedFrom: {
              senderName: orig.senderName,
            },
          },
        });
        forwardedMessages.push(saved);

        if (this.broadcastEvent) {
          await this.broadcastEvent(targetConvId, {
            type: 'NEW_CONVERSATION_MESSAGE',
            conversationId: targetConvId,
            message: saved,
          });
        }
      }

      res.json({
        success: true,
        count: forwardedMessages.length,
        messages: forwardedMessages,
        message: 'Đã chuyển tiếp tin nhắn.',
      });
    } catch (e: any) {
      const msg = String(e?.message || 'Không thể gửi tin nhắn');
      if (msg.startsWith('[BLOCKED]')) {
        res.status(403).json({ success: false, error: msg.replace('[BLOCKED]', '').trim() });
        return;
      }
      res.status(400).json({ success: false, error: msg });
    }
  }
}
