import { Request, Response } from 'express';
import { NotificationsService } from './notifications.service.js';
import { Controller, Get, Post, Delete, Put } from '../../core/decorators/index.js';
import { authenticate, AuthenticatedRequest, requireRole } from '../../core/middlewares/auth.middleware.js';

@Controller()
export class NotificationsController {
  constructor(private service: NotificationsService) {}

  // Admin endpoint: chỉ ADMIN / CSKH xem toàn bộ chiến dịch (SENT, SCHEDULED, DRAFT)
  @Get('/admin/notifications', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getAdminNotifications(_req: Request, res: Response) {
    try {
      const notifications = await this.service.getAll();
      res.json({ success: true, notifications });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  // Client endpoint: yêu cầu đăng nhập, luôn lấy userId & role từ JWT (không tin query string userId)
  @Get('/notifications', authenticate)
  @Get('/customer/notifications', authenticate)
  public async getClientNotifications(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const filter = {
        userId: user.id,
        model: req.query.model ? String(req.query.model) : undefined,
        role: user.role || 'CUSTOMER',
        campaignType: req.query.campaignType ? String(req.query.campaignType) : undefined,
      };
      const notifications = await this.service.getPublicNotifications(filter);
      res.json({ success: true, notifications });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/admin/notifications', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async createNotification(req: Request, res: Response) {
    try {
      const notification = await this.service.create(req.body);
      res.json({
        success: true,
        notification,
        message: notification.status === 'SCHEDULED'
          ? 'Đã lên lịch phát sóng thông báo thành công!'
          : 'Đã phát sóng thông báo thành công!',
      });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Delete('/admin/notifications/:id', authenticate, requireRole(['ADMIN']))
  public async deleteNotification(req: Request, res: Response) {
    try {
      const id = Number(req.params.id);
      await this.service.delete(id);
      res.json({ success: true, message: 'Đã xóa thông báo khỏi hệ thống!' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Put('/notifications/:id/read', authenticate)
  @Put('/admin/notifications/:id/read', authenticate)
  public async markAsRead(req: AuthenticatedRequest, res: Response) {
    try {
      const id = Number(req.params.id);
      await this.service.markAsRead(id);
      res.json({ success: true, message: 'Đã đánh dấu đã đọc!' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }
}
