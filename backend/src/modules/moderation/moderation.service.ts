import { ModerationRepository } from './moderation.repository.js';
import { CreateReportDto, ResolveReportDto } from './dto/moderation.dto.js';

export class ModerationService {
  constructor(private repo: ModerationRepository = new ModerationRepository()) {}

  public async blockUser(blockerId: string, blockedId: string) {
    return this.repo.blockUser(blockerId, blockedId);
  }

  public async unblockUser(blockerId: string, blockedId: string) {
    return this.repo.unblockUser(blockerId, blockedId);
  }

  public async listBlockedUsers(blockerId: string) {
    return this.repo.listBlockedUsers(blockerId);
  }

  public async getBlockedIdsByMe(userId: string) {
    return this.repo.getBlockedIdsByMe(userId);
  }

  public async getMutuallyBlockedIds(userId: string) {
    return this.repo.getMutuallyBlockedIds(userId);
  }

  public async getBlockRelation(userIdA: string, userIdB: string) {
    return this.repo.getBlockRelation(userIdA, userIdB);
  }

  public async createReport(reporterId: string, dto: CreateReportDto) {
    return this.repo.createReport(reporterId, dto);
  }

  public async listReports(params: { status?: string; targetType?: string; limit?: number }) {
    return this.repo.listReports(params);
  }

  public async resolveReport(reportId: number, adminId: string, dto: ResolveReportDto) {
    return this.repo.resolveReport(reportId, adminId, dto);
  }
}

