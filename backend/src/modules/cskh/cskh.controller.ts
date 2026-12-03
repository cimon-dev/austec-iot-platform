import { Request, Response } from 'express';
import { CskhService } from './cskh.service.js';
import { CreateTicketSchema, SendMessageSchema } from './dto/cskh.dto.js';
import { AuthenticatedRequest } from '../../services/auth.service.js';
import { Controller, Get, Post, Put } from '../../core/decorators/index.js';
import { authenticate, requireRole } from '../../core/middlewares/auth.middleware.js';
import { PostgresClient, postgresClient } from '../../core/database/postgres.client.js';

@Controller('/cskh')
export class CskhController {
  constructor(
    private service: CskhService = new CskhService(),
    private client: PostgresClient = postgresClient
  ) {}

  @Get('/tickets', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getTickets(_req: Request, res: Response) {
    try {
      const tickets = await this.service.getTickets();
      res.json({ success: true, total: tickets.length, tickets });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Get('/active-chat', authenticate)
  public async getActiveChat(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const isStaff = (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
      const customerId = isStaff ? ((req.query.customerId as string) || user.id) : user.id;
      if (!customerId) {
        return res.status(400).json({ success: false, error: 'Thiếu customerId' });
      }
      const data = await this.service.getActiveChat(customerId);
      res.json({
        success: true,
        hasActiveConversation: !!data.ticket,
        ticket: data.ticket,
        messages: data.messages,
      });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  @Post('/tickets', authenticate)
  public async createTicket(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const isStaff = (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
      const parsed = CreateTicketSchema.parse({
        ...req.body,
        customerId: isStaff ? (req.body.customerId || user.id) : user.id,
      });
      const ticket = await this.service.createTicket(parsed);
      res.status(201).json({ success: true, message: 'Đã tạo yêu cầu hỗ trợ thành công!', ticket });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Put('/tickets/:id/status', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async updateStatus(req: Request, res: Response) {
    try {
      const { status } = req.body;
      await this.service.updateStatus(String(req.params.id), status);
      res.json({ success: true, message: 'Cập nhật trạng thái ticket thành công!' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Post('/tickets/:ticketId/messages', authenticate)
  public async sendMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const ticketId = String(req.params.ticketId || req.body.ticketId || '').trim();
      const isStaff = (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
      if (!isStaff && this.client.getConnected()) {
        const ownCheck = await this.client.query(
          'SELECT customer_id FROM support_tickets WHERE id = $1 LIMIT 1',
          [ticketId]
        );
        if (ownCheck.rows.length > 0 && ownCheck.rows[0].customer_id !== user.id) {
          return res.status(403).json({ success: false, error: 'Bạn không có quyền gửi tin nhắn vào phiếu hỗ trợ này.' });
        }
      }
      const parsed = SendMessageSchema.parse({
        ...req.body,
        ticketId,
        senderId: user.id,
        senderRole: isStaff ? 'CSKH' : 'CUSTOMER',
      });
      const message = await this.service.sendMessage(parsed);
      res.status(201).json({ success: true, message: 'Gửi tin nhắn thành công!', data: message });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  @Post('/tickets/:ticketId/message', authenticate)
  public async sendMessageSingle(req: AuthenticatedRequest, res: Response) {
    return this.sendMessage(req, res);
  }

  @Post('/active-chat/messages', authenticate)
  public async sendActiveChatMessage(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      const isStaff = (user.role === 'ADMIN' || user.role === 'CSKH') && (!user.aud || user.aud === 'admin');
      const customerId = isStaff ? (req.body.customerId || user.id) : user.id;
      const text = req.body.text || req.body.message || '';
      const attachments = req.body.attachmentUrls || req.body.images || [];

      // Find active CSKH ticket/conversation
      const data = await this.service.getActiveChat(customerId);
      let ticketId = data.ticket?.id;

      if (!ticketId) {
        const newTicket = await this.service.createTicket({
          customerId,
          subject: 'Hỗ trợ CSKH trực tuyến',
          priority: 'NORMAL',
          initialMessage: text,
        });
        ticketId = newTicket.id;
      } else {
        await this.service.sendMessage({
          ticketId,
          senderId: customerId,
          senderRole: 'CUSTOMER',
          message: text,
          attachmentUrls: attachments,
        });
      }

      res.status(201).json({ success: true, message: 'Gửi tin nhắn CSKH thành công!', ticketId });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * GET /api/cskh/requests
   * Lấy danh sách phiếu yêu cầu hỗ trợ kỹ thuật của khách hàng
   */
  @Get('/requests', authenticate)
  public async getRequests(req: AuthenticatedRequest, res: Response) {
    try {
      const user = req.user!;
      if (this.client.getConnected()) {
        const scope = String(req.query.scope || '').toLowerCase();
        let query = 'SELECT * FROM customer_support_requests ORDER BY created_at DESC';
        let params: any[] = [];
        if (scope === 'my' || (user.role !== 'ADMIN' && user.role !== 'CSKH')) {
          query = 'SELECT * FROM customer_support_requests WHERE customer_id = $1 OR customer_phone = $2 ORDER BY created_at DESC';
          params = [user.id, user.phoneNumber || ''];
        }
        const result = await this.client.query(query, params);
        const requests = result.rows.map(r => ({
          id: r.id,
          customerId: r.customer_id,
          customerName: r.customer_name,
          customerPhone: r.customer_phone,
          customerEmail: r.customer_email,
          hardwareId: r.hardware_id,
          deviceName: r.device_name,
          requestType: r.request_type,
          requestTypeName: r.request_type_name,
          description: r.description,
          images: typeof r.images === 'string' ? JSON.parse(r.images) : (r.images || []),
          replyChannel: r.reply_channel,
          status: r.status,
          adminResponse: r.admin_response,
          createdAt: r.created_at,
          resolvedAt: r.resolved_at,
        }));
        return res.json({ success: true, requests, total: requests.length });
      }
      res.json({ success: true, requests: [], total: 0 });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }

  /**
   * POST /api/cskh/requests
   * Tạo phiếu yêu cầu hỗ trợ kỹ thuật / bảo hành mới từ Mobile
   */
  @Post('/requests', authenticate)
  public async createRequest(req: AuthenticatedRequest, res: Response) {
    try {
      const {
        customerName,
        customerPhone,
        customerEmail,
        hardwareId,
        deviceName,
        requestType,
        description,
        images,
        replyChannel,
      } = req.body;
      const user = req.user!;
      // Luôn sinh ID mới phía server — tuyệt đối không dùng ON CONFLICT DO UPDATE (chống ghi đè phiếu người khác)
      const ticketId = `REQ-${Date.now()}-${Math.random().toString(36).slice(2, 6).toUpperCase()}`;
      const now = new Date().toISOString();

      if (this.client.getConnected()) {
        await this.client.query(
          `INSERT INTO customer_support_requests (
             id, customer_id, customer_name, customer_phone, customer_email,
             hardware_id, device_name, request_type, request_type_name,
             description, images, reply_channel, status, created_at, updated_at
           ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, 'PENDING', $13, $13)`,
          [
            ticketId,
            user.id,
            customerName || user.fullName || 'Khách hàng',
            customerPhone || user.phoneNumber || '',
            customerEmail || user.email || '',
            hardwareId || 'GENERAL_INQUIRY',
            deviceName || 'Thiết bị Austec',
            requestType || 'TECHNICAL',
            requestType || 'TECHNICAL',
            description,
            JSON.stringify(images || []),
            replyChannel || 'PUSH',
            now,
          ]
        );
        return res.status(201).json({
          success: true,
          message: 'Đã gửi phiếu hỗ trợ CSKH thành công!',
          ticketId,
        });
      }
      res.json({ success: true, ticketId });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }

  /**
   * PUT /api/cskh/requests/:requestId/response
   * Quản trị viên / CSKH phản hồi phiếu yêu cầu hỗ trợ kỹ thuật
   */
  @Put('/requests/:requestId/response', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async respondToRequest(req: AuthenticatedRequest, res: Response) {
    try {
      const requestId = String(req.params.requestId);
      const { adminResponse, status } = req.body || {};
      const nextStatus = status || 'RESOLVED';
      const now = new Date().toISOString();

      if (this.client.getConnected()) {
        await this.client.query(
          `UPDATE customer_support_requests
           SET admin_response = COALESCE($2, admin_response),
               status = $3,
               resolved_at = CASE WHEN $3 IN ('RESOLVED', 'CLOSED') THEN $4 ELSE resolved_at END,
               updated_at = $4
           WHERE id = $1`,
          [requestId, adminResponse ?? null, nextStatus, now]
        );
      }
      res.json({ success: true, message: 'Đã gửi phản hồi phiếu hỗ trợ thành công!' });
    } catch (e: any) {
      res.status(400).json({ success: false, error: e.message });
    }
  }
}

