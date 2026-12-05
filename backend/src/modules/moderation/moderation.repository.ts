import { PostgresClient, postgresClient } from '../../core/database/postgres.client.js';
import { AuthService } from '../../services/auth.service.js';
import { CreateReportDto, ResolveReportDto } from './dto/moderation.dto.js';

export interface BlockedUserItem {
  userId: string;
  fullName: string;
  avatarUrl: string | null;
  blockedAt: string;
}

export interface ContentReportItem {
  id: number;
  reporterId: string;
  reporterName: string;
  reporterEmail: string;
  targetType: 'MESSAGE' | 'USER' | 'REVIEW' | 'CONVERSATION';
  targetId: string;
  targetUserId: string | null;
  targetUserName: string | null;
  targetUserEmail: string | null;
  targetUserActive: boolean | null;
  conversationId: string | null;
  reasonCode: string;
  note: string | null;
  snapshot: Record<string, any> | null;
  status: 'OPEN' | 'RESOLVED' | 'DISMISSED';
  actionTaken: string | null;
  resolutionNote: string | null;
  resolvedBy: string | null;
  resolvedByName: string | null;
  resolvedAt: string | null;
  createdAt: string;
}

export class ModerationRepository {
  private static tablesReady = false;

  constructor(private client: PostgresClient = postgresClient) {}

  public async ensureTables(): Promise<void> {
    if (ModerationRepository.tablesReady) return;
    if (!this.client.getConnected()) return;
    const statements = [
      `CREATE TABLE IF NOT EXISTS user_blocks (
        id SERIAL PRIMARY KEY,
        blocker_id VARCHAR(100) NOT NULL,
        blocked_id VARCHAR(100) NOT NULL,
        created_at TIMESTAMPTZ DEFAULT NOW(),
        UNIQUE (blocker_id, blocked_id)
      )`,
      `CREATE INDEX IF NOT EXISTS idx_user_blocks_blocker ON user_blocks(blocker_id)`,
      `CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON user_blocks(blocked_id)`,
      `CREATE TABLE IF NOT EXISTS content_reports (
        id SERIAL PRIMARY KEY,
        reporter_id VARCHAR(100) NOT NULL,
        target_type VARCHAR(20) NOT NULL,
        target_id VARCHAR(100) NOT NULL,
        target_user_id VARCHAR(100),
        conversation_id VARCHAR(100),
        reason_code VARCHAR(30) NOT NULL,
        note TEXT,
        snapshot JSONB,
        status VARCHAR(20) DEFAULT 'OPEN',
        action_taken VARCHAR(30),
        resolution_note TEXT,
        resolved_by VARCHAR(100),
        resolved_at TIMESTAMPTZ,
        created_at TIMESTAMPTZ DEFAULT NOW()
      )`,
      `CREATE INDEX IF NOT EXISTS idx_content_reports_status ON content_reports(status, created_at DESC)`,
      `CREATE INDEX IF NOT EXISTS idx_content_reports_reporter ON content_reports(reporter_id, target_type, target_id)`,
    ];
    try {
      for (const sql of statements) {
        await this.client.query(sql);
      }
      ModerationRepository.tablesReady = true;
    } catch (e: any) {
      console.warn('[ModerationRepository] ensureTables warning:', e.message);
    }
  }

  public async blockUser(blockerId: string, blockedId: string): Promise<void> {
    await this.ensureTables();
    if (blockerId === blockedId) {
      throw new Error('Không thể tự chặn chính mình.');
    }
    const targetRes = await this.client.query(
      `SELECT id, role FROM users WHERE id = $1 LIMIT 1`,
      [blockedId]
    );
    if (targetRes.rows.length === 0) {
      throw new Error('Không tìm thấy người dùng.');
    }
    const role = String(targetRes.rows[0].role || '').toUpperCase();
    if (role === 'ADMIN' || role === 'CSKH') {
      throw new Error('Không thể chặn tài khoản Hỗ trợ kỹ thuật & CSKH Austec.');
    }
    await this.client.query(
      `INSERT INTO user_blocks (blocker_id, blocked_id)
       VALUES ($1, $2)
       ON CONFLICT (blocker_id, blocked_id) DO NOTHING`,
      [blockerId, blockedId]
    );
  }

  public async unblockUser(blockerId: string, blockedId: string): Promise<void> {
    await this.ensureTables();
    await this.client.query(
      `DELETE FROM user_blocks WHERE blocker_id = $1 AND blocked_id = $2`,
      [blockerId, blockedId]
    );
  }

  public async listBlockedUsers(blockerId: string): Promise<BlockedUserItem[]> {
    await this.ensureTables();
    const res = await this.client.query(
      `SELECT ub.blocked_id as "userId",
              COALESCE(u.full_name, 'Người dùng Austec') as "fullName",
              u.avatar_url as "avatarUrl",
              ub.created_at as "blockedAt"
       FROM user_blocks ub
       LEFT JOIN users u ON u.id = ub.blocked_id
       WHERE ub.blocker_id = $1
       ORDER BY ub.created_at DESC`,
      [blockerId]
    );
    return res.rows.map((r: any) => ({
      userId: String(r.userId),
      fullName: String(r.fullName || 'Người dùng Austec'),
      avatarUrl: r.avatarUrl && !String(r.avatarUrl).includes('ui-avatars.com/api') ? String(r.avatarUrl) : null,
      blockedAt: r.blockedAt instanceof Date ? r.blockedAt.toISOString() : String(r.blockedAt || ''),
    }));
  }

  /**
   * Trả về danh sách userId mà userId hiện tại đã chặn (1 chiều)
   */
  public async getBlockedIdsByMe(userId: string): Promise<Set<string>> {
    await this.ensureTables();
    try {
      const res = await this.client.query(
        `SELECT blocked_id FROM user_blocks WHERE blocker_id = $1`,
        [userId]
      );
      return new Set(res.rows.map((r: any) => String(r.blocked_id)));
    } catch {
      return new Set();
    }
  }

  /**
   * Trả về cặp trạng thái chặn giữa 2 người dùng
   */
  public async getBlockRelation(
    userIdA: string,
    userIdB: string
  ): Promise<{ blockedByA: boolean; blockedByB: boolean }> {
    await this.ensureTables();
    try {
      const res = await this.client.query(
        `SELECT blocker_id, blocked_id FROM user_blocks
         WHERE (blocker_id = $1 AND blocked_id = $2)
            OR (blocker_id = $2 AND blocked_id = $1)`,
        [userIdA, userIdB]
      );
      let blockedByA = false;
      let blockedByB = false;
      for (const r of res.rows) {
        if (r.blocker_id === userIdA && r.blocked_id === userIdB) blockedByA = true;
        if (r.blocker_id === userIdB && r.blocked_id === userIdA) blockedByB = true;
      }
      return { blockedByA, blockedByB };
    } catch {
      return { blockedByA: false, blockedByB: false };
    }
  }

  /**
   * Tất cả userId liên quan chặn 2 chiều (mình chặn họ HOẶC họ chặn mình)
   */
  public async getMutuallyBlockedIds(userId: string): Promise<Set<string>> {
    await this.ensureTables();
    try {
      const res = await this.client.query(
        `SELECT blocker_id, blocked_id FROM user_blocks WHERE blocker_id = $1 OR blocked_id = $1`,
        [userId]
      );
      const set = new Set<string>();
      for (const r of res.rows) {
        if (r.blocker_id === userId) set.add(String(r.blocked_id));
        if (r.blocked_id === userId) set.add(String(r.blocker_id));
      }
      return set;
    } catch {
      return new Set();
    }
  }

  public async createReport(reporterId: string, dto: CreateReportDto): Promise<{ id: number; alreadyReported: boolean }> {
    await this.ensureTables();

    // Chống spam: 1 người chỉ gửi 1 báo cáo đang mở cho cùng 1 nội dung
    const dupRes = await this.client.query(
      `SELECT id FROM content_reports
       WHERE reporter_id = $1 AND target_type = $2 AND target_id = $3 AND status = 'OPEN'
       LIMIT 1`,
      [reporterId, dto.targetType, dto.targetId]
    );
    if (dupRes.rows.length > 0) {
      return { id: Number(dupRes.rows[0].id), alreadyReported: true };
    }

    let targetUserId: string | null = dto.targetUserId || null;
    let conversationId: string | null = dto.conversationId || null;
    let snapshot: Record<string, any> = {};

    try {
      if (dto.targetType === 'MESSAGE') {
        const msgId = Number(dto.targetId);
        if (!isNaN(msgId)) {
          const mRes = await this.client.query(
            `SELECT id, conversation_id, sender_id, sender_name, message_type, content, attachments, created_at
             FROM chat_messages WHERE id = $1 LIMIT 1`,
            [msgId]
          );
          if (mRes.rows.length > 0) {
            const m = mRes.rows[0];
            targetUserId = targetUserId || m.sender_id || null;
            conversationId = conversationId || m.conversation_id || null;
            snapshot = {
              messageId: m.id,
              senderId: m.sender_id,
              senderName: m.sender_name,
              messageType: m.message_type,
              content: m.content,
              attachments: m.attachments,
              createdAt: m.created_at,
            };
          }
        }
      } else if (dto.targetType === 'REVIEW') {
        const revRes = await this.client.query(
          `SELECT id, product_id, user_id, user_name, rating, comment, created_at
           FROM product_reviews WHERE id = $1 LIMIT 1`,
          [dto.targetId]
        );
        if (revRes.rows.length > 0) {
          const rev = revRes.rows[0];
          targetUserId = targetUserId || rev.user_id || null;
          snapshot = {
            reviewId: rev.id,
            productId: rev.product_id,
            userName: rev.user_name,
            rating: rev.rating,
            comment: rev.comment,
            createdAt: rev.created_at,
          };
        }
      } else if (dto.targetType === 'USER') {
        targetUserId = dto.targetId;
        const uRes = await this.client.query(
          `SELECT id, full_name, email, phone_number, role FROM users WHERE id = $1 LIMIT 1`,
          [dto.targetId]
        );
        if (uRes.rows.length > 0) {
          const u = uRes.rows[0];
          snapshot = {
            userId: u.id,
            fullName: u.full_name,
            email: u.email,
            phoneNumber: u.phone_number,
            role: u.role,
          };
        }
      } else if (dto.targetType === 'CONVERSATION') {
        conversationId = dto.targetId;
        const cRes = await this.client.query(
          `SELECT id, type, title, creator_id FROM chat_conversations WHERE id = $1 LIMIT 1`,
          [dto.targetId]
        );
        if (cRes.rows.length > 0) {
          const c = cRes.rows[0];
          targetUserId = targetUserId || c.creator_id || null;
          snapshot = {
            conversationId: c.id,
            type: c.type,
            title: c.title,
            creatorId: c.creator_id,
          };
        }
      }
    } catch (e: any) {
      console.warn('[ModerationRepository] snapshot fetch warning:', e.message);
    }

    const insRes = await this.client.query(
      `INSERT INTO content_reports
        (reporter_id, target_type, target_id, target_user_id, conversation_id, reason_code, note, snapshot, status)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb, 'OPEN')
       RETURNING id`,
      [
        reporterId,
        dto.targetType,
        dto.targetId,
        targetUserId,
        conversationId,
        dto.reasonCode,
        dto.note ? dto.note.trim() : null,
        JSON.stringify(snapshot),
      ]
    );
    return { id: Number(insRes.rows[0].id), alreadyReported: false };
  }

  public async listReports(params: {
    status?: string;
    targetType?: string;
    limit?: number;
  }): Promise<{ reports: ContentReportItem[]; openCount: number }> {
    await this.ensureTables();
    const conditions: string[] = [];
    const values: any[] = [];

    if (params.status && params.status !== 'ALL') {
      values.push(params.status.toUpperCase());
      conditions.push(`cr.status = $${values.length}`);
    }
    if (params.targetType && params.targetType !== 'ALL') {
      values.push(params.targetType.toUpperCase());
      conditions.push(`cr.target_type = $${values.length}`);
    }

    const where = conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '';
    const limit = Math.min(Math.max(Number(params.limit) || 100, 1), 200);
    values.push(limit);

    const res = await this.client.query(
      `SELECT cr.*,
              rep.full_name as reporter_name,
              rep.email as reporter_email,
              tgt.full_name as target_user_name,
              tgt.email as target_user_email,
              tgt.is_active as target_user_active,
              adm.full_name as resolved_by_name
       FROM content_reports cr
       LEFT JOIN users rep ON rep.id = cr.reporter_id
       LEFT JOIN users tgt ON tgt.id = cr.target_user_id
       LEFT JOIN users adm ON adm.id = cr.resolved_by
       ${where}
       ORDER BY CASE WHEN cr.status = 'OPEN' THEN 0 ELSE 1 END, cr.created_at DESC
       LIMIT $${values.length}`,
      values
    );

    const cntRes = await this.client.query(
      `SELECT COUNT(*)::int as cnt FROM content_reports WHERE status = 'OPEN'`
    );
    const openCount = Number(cntRes.rows[0]?.cnt || 0);

    const reports: ContentReportItem[] = res.rows.map((r: any) => ({
      id: Number(r.id),
      reporterId: String(r.reporter_id),
      reporterName: r.reporter_name || 'Người dùng',
      reporterEmail: r.reporter_email || '',
      targetType: r.target_type,
      targetId: String(r.target_id),
      targetUserId: r.target_user_id ? String(r.target_user_id) : null,
      targetUserName: r.target_user_name || null,
      targetUserEmail: r.target_user_email || null,
      targetUserActive: r.target_user_active !== null && r.target_user_active !== undefined ? Boolean(r.target_user_active) : null,
      conversationId: r.conversation_id ? String(r.conversation_id) : null,
      reasonCode: String(r.reason_code),
      note: r.note || null,
      snapshot: typeof r.snapshot === 'string' ? JSON.parse(r.snapshot) : r.snapshot || null,
      status: r.status,
      actionTaken: r.action_taken || null,
      resolutionNote: r.resolution_note || null,
      resolvedBy: r.resolved_by || null,
      resolvedByName: r.resolved_by_name || null,
      resolvedAt: r.resolved_at ? new Date(r.resolved_at).toISOString() : null,
      createdAt: r.created_at ? new Date(r.created_at).toISOString() : new Date().toISOString(),
    }));

    return { reports, openCount };
  }

  public async resolveReport(
    reportId: number,
    adminId: string,
    dto: ResolveReportDto
  ): Promise<{
    report: ContentReportItem | null;
    hiddenMessage?: { id: number; conversationId: string };
  }> {
    await this.ensureTables();
    const curRes = await this.client.query(
      `SELECT * FROM content_reports WHERE id = $1 LIMIT 1`,
      [reportId]
    );
    if (curRes.rows.length === 0) {
      return { report: null };
    }
    const row = curRes.rows[0];
    let hiddenMessage: { id: number; conversationId: string } | undefined;

    if (dto.action === 'HIDE_CONTENT' || dto.action === 'LOCK_USER') {
      // Ẩn nội dung bị báo cáo
      if (row.target_type === 'MESSAGE') {
        const msgId = Number(row.target_id);
        if (!isNaN(msgId)) {
          const nowIso = new Date().toISOString();
          const updMsg = await this.client.query(
            `UPDATE chat_messages
             SET is_recalled = TRUE,
                 recalled_at = $2,
                 content = 'Nội dung đã bị gỡ do vi phạm tiêu chuẩn cộng đồng',
                 attachments = '[]'::jsonb,
                 reactions = '{}'::jsonb,
                 is_pinned = FALSE
             WHERE id = $1
             RETURNING id, conversation_id`,
            [msgId, nowIso]
          );
          if (updMsg.rows.length > 0) {
            hiddenMessage = {
              id: Number(updMsg.rows[0].id),
              conversationId: String(updMsg.rows[0].conversation_id),
            };
          }
        }
      } else if (row.target_type === 'REVIEW') {
        const revUpd = await this.client.query(
          `UPDATE product_reviews
           SET is_hidden = TRUE, updated_at = NOW()
           WHERE id = $1
           RETURNING product_id`,
          [row.target_id]
        );
        if (revUpd.rows.length > 0) {
          const pid = revUpd.rows[0].product_id;
          const agg = await this.client.query(
            `SELECT COUNT(*)::int AS cnt, COALESCE(ROUND(AVG(rating)::numeric, 1), 5.0) AS avg_rating
             FROM product_reviews WHERE product_id = $1 AND is_hidden = FALSE`,
            [pid]
          );
          await this.client.query(
            `UPDATE store_products SET rating = $2, reviews_count = $3 WHERE id = $1`,
            [pid, Number(agg.rows[0]?.avg_rating || 5.0), Number(agg.rows[0]?.cnt || 0)]
          ).catch(() => {});
        }
      }
    }

    if (dto.action === 'LOCK_USER' && row.target_user_id) {
      const targetUserRes = await this.client.query(
        `SELECT role FROM users WHERE id = $1 LIMIT 1`,
        [row.target_user_id]
      );
      const role = String(targetUserRes.rows[0]?.role || '').toUpperCase();
      if (role !== 'ADMIN') {
        await this.client.query(
          `UPDATE users
           SET is_active = FALSE,
               token_version = COALESCE(token_version, 0) + 1
           WHERE id = $1`,
          [row.target_user_id]
        );
        AuthService.invalidateUserCache(String(row.target_user_id));
      }
    }

    const newStatus = dto.action === 'DISMISS' ? 'DISMISSED' : 'RESOLVED';
    await this.client.query(
      `UPDATE content_reports
       SET status = $2,
           action_taken = $3,
           resolution_note = $4,
           resolved_by = $5,
           resolved_at = NOW()
       WHERE id = $1`,
      [reportId, newStatus, dto.action, dto.note ? dto.note.trim() : null, adminId]
    );

    const { reports } = await this.listReports({ status: 'ALL', limit: 200 });
    const updated = reports.find((x) => x.id === reportId) || null;
    return { report: updated, hiddenMessage };
  }
}

