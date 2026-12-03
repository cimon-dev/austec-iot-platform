import { Request, Response } from 'express';
import { DashboardService } from './dashboard.service.js';
import { Controller, Get } from '../../core/decorators/index.js';
import { authenticate, requireRole } from '../../core/middlewares/auth.middleware.js';

@Controller('/dashboard')
export class DashboardController {
  constructor(private service: DashboardService = new DashboardService()) {}

  @Get('/stats', authenticate, requireRole(['ADMIN', 'CSKH']))
  public async getStats(_req: Request, res: Response) {
    try {
      const stats = await this.service.getStats();
      res.json({ success: true, stats });
    } catch (e: any) {
      res.status(500).json({ success: false, error: e.message });
    }
  }
}
