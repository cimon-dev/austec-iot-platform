import { Response } from 'express';
import { Controller, Delete, Get, Patch, Post } from '../../core/decorators/index.js';
import { authenticate, AuthenticatedRequest, requireRole } from '../../core/middlewares/auth.middleware.js';
import { ModerationService } from './moderation.service.js';
import { BlockUserSchema, CreateReportSchema, ResolveReportSchema } from './dto/moderation.dto.js';
import { ChatEventBroadcaster } from '../chat/chat.controller.js';
import { ChatRepository } from '../chat/chat.repository.js';

@Controller()
export class ModerationController {
  constructor(
    private service: ModerationService,
    private chatRepo?: ChatRepository,
    private broadcastEvent?: ChatEventBroadcaster
  ) {}

  @Get('/chat/blocks', authenticate)
  public async listBlockedUsers(req: AuthenticatedRequest, res: Response) {
    try {
      const blocks = await this.service.listBlockedUsers(req.user!.id);
      res.json({ success: true, blocks });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/chat/blocks', authenticate)
  public async blockUser(req: AuthenticatedRequest, res: Response) {
    try {
      const parsed = BlockUserSchema.safeParse(req.body);
      if (!parsed.success) {
        return res.status(400).json({ success: false, error: parsed.error.issues[0]?.message || 'Dữ liệu không hợp lệ' });
      }
      await this.service.blockUser(req.user!.id, parsed.data.userId);
      res.json({ success: true, blockedUserId: parsed.data.userId });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Delete('/chat/blocks/:userId', authenticate)
  public async unblockUser(req: AuthenticatedRequest, res: Response) {
    try {
      const targetId = String(req.params.userId || '').trim();
      if (!targetId) {
        return res.status(400).json({ success: false, error: 'Thiếu userId' });
      }
      await this.service.unblockUser(req.user!.id, targetId);
      res.json({ success: true, unblockedUserId: targetId });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Post('/reports', authenticate)
  public async createReport(req: AuthenticatedRequest, res: Response) {
    try {
      const parsed = CreateReportSchema.safeParse(req.body);
      if (!parsed.success) {
        return res.status(400).json({ success: false, error: parsed.error.issues[0]?.message || 'Dữ liệu báo cáo không hợp lệ' });
      }
      const result = await this.service.createReport(req.user!.id, parsed.data);
      res.json({
        success: true,
        reportId: result.id,
        alreadyReported: result.alreadyReported,
        message: result.alreadyReported
          ? 'Bạn đã gửi báo cáo cho nội dung này trước đó. Đội ngũ Austec đang xem xét.'
          : 'Cảm ơn bạn đã báo cáo. Chúng tôi sẽ xem xét và xử lý trong vòng 24 giờ.',
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Get('/admin/reports', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async listReports(req: AuthenticatedRequest, res: Response) {
    try {
      const status = req.query.status ? String(req.query.status) : 'ALL';
      const targetType = req.query.targetType ? String(req.query.targetType) : 'ALL';
      const limit = req.query.limit ? Number(req.query.limit) : 100;
      const data = await this.service.listReports({ status, targetType, limit });
      res.json({ success: true, ...data });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Patch('/admin/reports/:id', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async resolveReport(req: AuthenticatedRequest, res: Response) {
    try {
      const reportId = Number(req.params.id);
      if (isNaN(reportId)) {
        return res.status(400).json({ success: false, error: 'Mã báo cáo không hợp lệ' });
      }
      const parsed = ResolveReportSchema.safeParse(req.body);
      if (!parsed.success) {
        return res.status(400).json({ success: false, error: parsed.error.issues[0]?.message || 'Hành động xử lý không hợp lệ' });
      }
      const result = await this.service.resolveReport(reportId, req.user!.id, parsed.data);
      if (!result.report) {
        return res.status(404).json({ success: false, error: 'Không tìm thấy báo cáo' });
      }

      // Đồng bộ real-time nếu Admin vừa ẩn một tin nhắn chat
      if (result.hiddenMessage && this.broadcastEvent && this.chatRepo) {
        try {
          const updatedMsg = await this.chatRepo.getMessageById(result.hiddenMessage.id);
          if (updatedMsg) {
            this.broadcastEvent(result.hiddenMessage.conversationId, {
              type: 'MESSAGE_UPDATED',
              conversationId: result.hiddenMessage.conversationId,
              message: updatedMsg,
            });
          }
        } catch (_) {}
      }

      res.json({ success: true, report: result.report });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }
}

