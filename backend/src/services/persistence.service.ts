import { UnifiedUser } from '../server.js';
import {
  Product,
  DeviceMemberPermission,
  CustomerSupportRequest,
  SupportTicket,
  LiveChatMessage,
  DeviceInstance,
  DeviceInventory,
  DeviceBlackboxLog,
} from '@austec/database';
import { PostgresService } from './postgres.service.js';

export interface PersistentDataPayload {
  users: UnifiedUser[];
  permissions: DeviceMemberPermission[];
  requests: CustomerSupportRequest[];
  products: Product[];
  supportTickets: SupportTicket[];
  supportMessages: LiveChatMessage[];
  deviceInstances?: DeviceInstance[];
  deviceInventory?: DeviceInventory[];
  blackboxLogs?: DeviceBlackboxLog[];
  lastSavedAt?: string;
  version?: string;
}

/**
 * PersistenceService — PostgreSQL là nguồn dữ liệu duy nhất (Single Source of Truth).
 * ĐÃ VÔ HIỆU HÓA hoàn toàn cơ chế đọc/ghi file JSON `data/austec_database.json` và `syncAllToPostgres`
 * để chấm dứt tình trạng dữ liệu RAM cũ ghi đè lên DB thật hoặc hồi sinh tài khoản đã xóa.
 */
export class PersistenceService {
  private postgresService: PostgresService | null = null;

  constructor(_customPath?: string) {
    const dbUrl = (process.env.DATABASE_URL || '').trim();
    this.postgresService = new PostgresService(dbUrl);
    if (dbUrl) {
      this.initPostgres().catch(err => {
        console.warn('[PersistenceService] Postgres chưa sẵn sàng:', err.message);
      });
    } else {
      console.warn('[PersistenceService] Thiếu DATABASE_URL trong biến môi trường.');
    }
  }

  private async initPostgres(): Promise<void> {
    if (!this.postgresService) return;
    await this.postgresService.connect();
  }

  public getPostgresService(): PostgresService | null {
    return this.postgresService;
  }

  public load(): PersistentDataPayload | null {
    return null;
  }

  public save(_data: PersistentDataPayload, _immediate: boolean = false): void {
    // No-op: mọi thao tác CRUD đã ghi trực tiếp vào PostgreSQL
  }

  public writeToDisk(_data: PersistentDataPayload): void {
    // No-op
  }
}
