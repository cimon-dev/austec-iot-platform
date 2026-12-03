import { Response } from 'express';
import { ChatService } from './chat.service.js';
import {
  CreateDirectChatSchema,
  CreateGroupChatSchema,
  AddGroupMembersSchema,
  SendChatMessageSchema,
} from './dto/chat.dto.js';
import { AuthenticatedRequest } from '../../services/auth.service.js';
import { Controller, Get, Post, Put, Delete } from '../../core/decorators/index.js';
import { authenticate } from '../../core/middlewares/auth.middleware.js';

@Controller('/chat')
export class ChatController {
  constructor(private service: ChatService = new ChatService()) {}

  private async assertConversationAccess(
    req: AuthenticatedRequest,
    res: Response,
    conversationId: string,
    requireGroupAdmin: boolean = false
  ): Promise<boolean> {
    const user = req.user!;
    const isStaff = (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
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

  /**
   * GET /api/chat/users/search?q=...
   * Tìm kiếm người dùng theo SĐT hoặc Email
   */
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

  /**
   * GET /api/chat/conversations
   * Lấy danh sách cuộc trò chuyện của người dùng hiện tại
   */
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

  /**
   * GET /api/chat/conversations/:id
   * Chi tiết cuộc trò chuyện và danh sách thành viên
   */
  @Get('/conversations/:id', authenticate)
  public async getConversation(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      const conversation = await this.service.getConversationById(conversationId, req.user!.id);
      if (!conversation) {
        return res.status(404).json({ success: false, error: 'Cuộc trò chuyện không tồn tại!' });
      }
      res.json({ success: true, conversation });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/chat/conversations/direct
   * Tạo hoặc mở cuộc trò chuyện 1-1 với một người dùng khác
   */
  @Post('/conversations/direct', authenticate)
  public async createDirectChat(req: AuthenticatedRequest, res: Response) {
    try {
      const parsed = CreateDirectChatSchema.parse(req.body);
      const currentUserId = req.user!.id;
      const conversationId = await this.service.getOrCreateDirectChat(currentUserId, parsed.targetUserId);
      const conversation = await this.service.getConversationById(conversationId, currentUserId);
      res.status(201).json({ success: true, conversationId, conversation });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/chat/conversations/group
   * Tạo nhóm trò chuyện mới
   */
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
        message: 'Tạo nhóm trò chuyện thành công!',
        conversationId,
        conversation,
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/chat/conversations/:id/members
   * Thêm thành viên vào nhóm chat
   */
  @Post('/conversations/:id/members', authenticate)
  public async addGroupMembers(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId, true))) return;
      const parsed = AddGroupMembersSchema.parse(req.body);
      const user = req.user!;
      await this.service.addGroupMembers(
        conversationId,
        user.id,
        user.fullName || 'Người dùng',
        parsed.memberIds
      );
      const conversation = await this.service.getConversationById(conversationId, user.id);
      res.json({
        success: true,
        message: 'Thêm thành viên vào nhóm thành công!',
        conversation,
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * DELETE /api/chat/conversations/:id/members/:userId
   * Xóa thành viên khỏi nhóm hoặc tự rời nhóm
   */
  @Delete('/conversations/:id/members/:userId', authenticate)
  public async removeGroupMember(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      const targetUserId = req.params.userId as string;
      const user = req.user!;
      if (!(await this.assertConversationAccess(req, res, conversationId, targetUserId !== user.id))) return;
      await this.service.removeGroupMember(
        conversationId,
        user.id,
        user.fullName || 'Người dùng',
        targetUserId
      );
      res.json({ success: true, message: 'Đã cập nhật danh sách thành viên nhóm!' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * PUT /api/chat/conversations/:id/members/:userId/role
   * Phân quyền vai trò thành viên nhóm (ADMIN <-> MEMBER)
   */
  @Put('/conversations/:id/members/:userId/role', authenticate)
  public async updateMemberRole(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      const targetUserId = req.params.userId as string;
      if (!(await this.assertConversationAccess(req, res, conversationId, true))) return;
      const { role } = req.body;
      if (role !== 'ADMIN' && role !== 'MEMBER') {
        return res.status(400).json({ success: false, error: 'Vai trò không hợp lệ (phải là ADMIN hoặc MEMBER)' });
      }
      await this.service.updateGroupMemberRole(conversationId, targetUserId, role);
      res.json({ success: true, message: `Đã cập nhật vai trò thành viên thành ${role}!` });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/chat/conversations/:id/messages
   * Lấy danh sách tin nhắn của cuộc trò chuyện
   */
  @Get('/conversations/:id/messages', authenticate)
  public async getMessages(req: AuthenticatedRequest, res: Response) {
    try {
      const conversationId = req.params.id as string;
      if (!(await this.assertConversationAccess(req, res, conversationId))) return;
      const limit = Number(req.query.limit) || 50;
      const beforeId = req.query.beforeId ? Number(req.query.beforeId) : undefined;
      const messages = await this.service.getMessages(conversationId, limit, beforeId);
      res.json({ success: true, messages });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/chat/conversations/:id/messages
   * Gửi tin nhắn qua REST (Hỗ trợ fallback khi không dùng WebSocket)
   */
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
        senderRole: user.role,
        senderName: user.fullName || 'Người dùng Austec',
        dto: parsed,
      });
      res.status(201).json({ success: true, message });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }
}
