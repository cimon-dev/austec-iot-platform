import { PostgresClient, postgresClient } from '../../core/database/postgres.client.js';

export interface ChatParticipantInfo {
  userId: string;
  fullName: string;
  email: string;
  phoneNumber?: string;
  avatarUrl?: string | null;
  role: string;
  chatRole: 'ADMIN' | 'MEMBER';
  joinedAt?: string;
}

export interface ChatReplySnapshot {
  id: number;
  senderId: string;
  senderName: string;
  content: string;
  messageType: string;
  attachmentUrl?: string | null;
  stickerId?: string | null;
}

export interface ChatConversationEntity {
  id: string;
  type: 'CSKH' | 'DIRECT' | 'GROUP';
  title: string;
  originalTitle?: string;
  customAlias?: string | null;
  avatarUrl?: string | null;
  creatorId?: string;
  lastMessage?: string;
  lastMessageSenderName?: string;
  lastMessageAt?: string;
  memberCount?: number;
  unreadCount?: number;
  pinnedCount?: number;
  metadata?: Record<string, any>;
  participants?: ChatParticipantInfo[];
  createdAt: string;
  updatedAt: string;
}

export interface ChatMessageEntity {
  id: number;
  conversationId: string;
  senderId: string;
  senderRole: string;
  senderName: string;
  senderAvatar?: string | null;
  messageType: 'TEXT' | 'IMAGE' | 'VIDEO' | 'FILE' | 'STICKER' | 'DEVICE_SNAPSHOT' | 'SYSTEM';
  content: string;
  attachments: any[];
  clientTempId?: string;
  metadata?: Record<string, any>;
  replyToId?: number | null;
  replySnapshot?: ChatReplySnapshot | null;
  reactions: Record<string, string[]>;
  isPinned: boolean;
  pinnedBy?: string | null;
  pinnedByName?: string | null;
  pinnedAt?: string | null;
  isRecalled: boolean;
  recalledAt?: string | null;
  forwardedFrom?: { senderName?: string; conversationTitle?: string } | null;
  createdAt: string;
}

function sanitizeAvatarUrl(raw?: string | null): string | null {
  if (!raw) return null;
  const trimmed = String(raw).trim();
  if (!trimmed) return null;
  // Strip legacy placeholder URLs so clients render clean local initials / Zalo multi-circle group avatars
  if (trimmed.includes('ui-avatars.com/api') || trimmed.includes('images.unsplash.com/photo-1534528741775')) {
    return null;
  }
  return trimmed;
}

function parseJsonSafe<T>(raw: any, fallback: T): T {
  if (raw === null || raw === undefined) return fallback;
  if (typeof raw === 'string') {
    try {
      return JSON.parse(raw) as T;
    } catch {
      return fallback;
    }
  }
  return raw as T;
}

let chatSchemaEnsured = false;

export class ChatRepository {
  private client: PostgresClient;

  constructor(client: PostgresClient = postgresClient) {
    this.client = client;
  }

  public async ensureSchemaColumns(): Promise<void> {
    if (chatSchemaEnsured || !this.client.getConnected()) return;
    chatSchemaEnsured = true;
    const stmts = [
      `ALTER TABLE chat_participants ADD COLUMN IF NOT EXISTS conversation_alias VARCHAR(120)`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS reply_to_id INT`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS reply_snapshot JSONB`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS reactions JSONB DEFAULT '{}'::jsonb`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS is_pinned BOOLEAN DEFAULT FALSE`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS pinned_by VARCHAR(100)`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS pinned_by_name VARCHAR(255)`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS pinned_at VARCHAR(50)`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS is_recalled BOOLEAN DEFAULT FALSE`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS recalled_at VARCHAR(50)`,
      `ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS forwarded_from JSONB`,
    ];
    for (const s of stmts) {
      try {
        await this.client.query(s);
      } catch (_) {}
    }
  }

  /**
   * Tìm kiếm người dùng theo số điện thoại, email hoặc tên
   */
  public async searchUsers(query: string, excludeUserId: string): Promise<any[]> {
    const q = `%${query.trim().toLowerCase()}%`;
    try {
      const res = await this.client.query(
        `SELECT id, full_name as "fullName", email, phone_number as "phoneNumber",
                avatar_url as "avatarUrl", role, company, department
         FROM users
         WHERE id != $1
           AND (LOWER(COALESCE(phone_number, '')) LIKE $2 OR LOWER(COALESCE(email, '')) LIKE $2 OR LOWER(COALESCE(full_name, '')) LIKE $2)
         ORDER BY full_name ASC
         LIMIT 20`,
        [excludeUserId, q]
      );
      return res.rows.map((r: any) => ({
        ...r,
        avatarUrl: sanitizeAvatarUrl(r.avatarUrl),
      }));
    } catch (e: any) {
      console.warn('[ChatRepository] searchUsers error:', e.message);
      return [];
    }
  }

  /**
   * Đảm bảo luôn có 1 kênh CSKH sẵn cho khách hàng (ghim đầu danh sách)
   */
  public async ensureCskhConversation(userId: string, _userName?: string): Promise<string> {
    await this.ensureSchemaColumns();
    const convId = `cskh-conv-${userId}`;
    const now = new Date().toISOString();

    try {
      const exist = await this.client.query(
        `SELECT id FROM chat_conversations WHERE id = $1 LIMIT 1`,
        [convId]
      );

      if (exist.rows.length === 0) {
        // Tìm 1 tài khoản ADMIN/CSKH thực tế trong DB (tránh lỗi FK nếu không có 'admin-001')
        const staffRes = await this.client.query(
          `SELECT id FROM users WHERE role IN ('CSKH', 'ADMIN') ORDER BY CASE WHEN id = 'admin-001' THEN 0 ELSE 1 END LIMIT 1`
        );
        const staffId = staffRes.rows[0]?.id || null;

        await this.client.query(
          `INSERT INTO chat_conversations (id, type, title, avatar_url, creator_id, last_message, last_message_sender_name, last_message_at, created_at, updated_at)
           VALUES ($1, 'CSKH', 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', NULL, $2, 'Dạ em chào Quý khách! Kỹ thuật viên Austec đã sẵn sàng hỗ trợ trực tuyến 24/7.', 'Kỹ thuật viên Austec', $3, $3, $3)`,
          [convId, userId, now]
        );

        await this.client.query(
          `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at, last_read_at)
           VALUES ($1, $2, 'MEMBER', $3, $3)
           ON CONFLICT DO NOTHING`,
          [convId, userId, now]
        );

        if (staffId && staffId !== userId) {
          await this.client.query(
            `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
             VALUES ($1, $2, 'ADMIN', $3)
             ON CONFLICT DO NOTHING`,
            [convId, staffId, now]
          );

          await this.client.query(
            `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
             VALUES ($1, $2, 'CSKH', 'Kỹ thuật viên Austec', 'TEXT', 'Dạ em chào Quý khách! Kỹ thuật viên Austec đã tiếp nhận kết nối. Em có thể hỗ trợ gì cho anh/chị ạ?', $3)`,
            [convId, staffId, now]
          );
        }
      }
    } catch (e: any) {
      console.warn('[ChatRepository] ensureCskhConversation error:', e.message);
    }
    return convId;
  }

  private async getParticipantsForConversations(
    conversationIds: string[]
  ): Promise<Map<string, ChatParticipantInfo[]>> {
    const map = new Map<string, ChatParticipantInfo[]>();
    if (conversationIds.length === 0) return map;
    try {
      const res = await this.client.query(
        `SELECT cp.conversation_id as "conversationId",
                u.id as "userId",
                u.full_name as "fullName",
                u.email,
                u.phone_number as "phoneNumber",
                u.avatar_url as "avatarUrl",
                u.role,
                cp.role as "chatRole",
                cp.joined_at as "joinedAt"
         FROM chat_participants cp
         JOIN users u ON u.id = cp.user_id
         WHERE cp.conversation_id = ANY($1::text[])
         ORDER BY cp.role ASC, u.full_name ASC`,
        [conversationIds]
      );
      for (const r of res.rows) {
        const list = map.get(r.conversationId) || [];
        list.push({
          userId: r.userId,
          fullName: r.fullName || r.phoneNumber || r.email || 'Thành viên',
          email: r.email || '',
          phoneNumber: r.phoneNumber || undefined,
          avatarUrl: sanitizeAvatarUrl(r.avatarUrl),
          role: r.role || 'CUSTOMER',
          chatRole: String(r.chatRole || 'MEMBER').toUpperCase() === 'ADMIN' ? 'ADMIN' : 'MEMBER',
          joinedAt: r.joinedAt,
        });
        map.set(r.conversationId, list);
      }
    } catch (e: any) {
      console.warn('[ChatRepository] getParticipantsForConversations error:', e.message);
    }
    return map;
  }

  /**
   * Lấy danh sách hội thoại của người dùng (kèm avatar thật 1-1, danh sách thành viên cho avatar nhóm kiểu Zalo, tên gợi nhớ & số tin chưa đọc)
   */
  public async getConversationsForUser(userId: string, userRole?: string): Promise<ChatConversationEntity[]> {
    await this.ensureSchemaColumns();
    if (userRole === 'CUSTOMER' || !userRole) {
      await this.ensureCskhConversation(userId);
    }

    try {
      const res = await this.client.query(
        `SELECT c.*,
                p.role as my_role,
                p.conversation_alias as my_alias,
                p.last_read_at as my_last_read_at,
                (SELECT COUNT(*) FROM chat_participants cp WHERE cp.conversation_id = c.id) as member_count,
                (SELECT COUNT(*) FROM chat_messages cm WHERE cm.conversation_id = c.id AND cm.is_pinned = TRUE AND COALESCE(cm.is_recalled, FALSE) = FALSE) as pinned_count,
                (SELECT COUNT(*) FROM chat_messages cm
                  WHERE cm.conversation_id = c.id
                    AND cm.sender_id != $1
                    AND cm.message_type != 'SYSTEM'
                    AND COALESCE(cm.is_recalled, FALSE) = FALSE
                    AND cm.created_at > COALESCE(p.last_read_at, p.joined_at, '')) as unread_count
         FROM chat_conversations c
         JOIN chat_participants p ON p.conversation_id = c.id AND p.user_id = $1
         ORDER BY
           CASE WHEN c.type = 'CSKH' THEN 0 ELSE 1 END,
           c.last_message_at DESC NULLS LAST,
           c.created_at DESC`,
        [userId]
      );

      const convIds = res.rows.map((r: any) => String(r.id));
      const participantsMap = await this.getParticipantsForConversations(convIds);
      const conversations: ChatConversationEntity[] = [];

      for (const row of res.rows) {
        const parts = participantsMap.get(row.id) || [];
        const customAlias = row.my_alias ? String(row.my_alias).trim() : null;
        let originalTitle = row.title || 'Cuộc trò chuyện';
        let displayAvatar: string | null = sanitizeAvatarUrl(row.avatar_url);

        if (row.type === 'DIRECT') {
          const partner = parts.find((p) => p.userId !== userId);
          if (partner) {
            originalTitle = partner.fullName || partner.phoneNumber || partner.email || 'Người dùng Austec';
            displayAvatar = partner.avatarUrl || null;
          }
        } else if (row.type === 'CSKH') {
          originalTitle = 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC';
          displayAvatar = sanitizeAvatarUrl(row.avatar_url);
        }

        const displayTitle = customAlias && customAlias.length > 0 ? customAlias : originalTitle;

        conversations.push({
          id: row.id,
          type: row.type,
          title: displayTitle,
          originalTitle,
          customAlias,
          avatarUrl: displayAvatar,
          creatorId: row.creator_id,
          lastMessage: row.last_message,
          lastMessageSenderName: row.last_message_sender_name,
          lastMessageAt: row.last_message_at,
          memberCount: Number(row.member_count || parts.length || 2),
          unreadCount: Number(row.unread_count || 0),
          pinnedCount: Number(row.pinned_count || 0),
          metadata: parseJsonSafe(row.metadata, {}),
          participants: parts,
          createdAt: row.created_at,
          updatedAt: row.updated_at,
        });
      }

      return conversations;
    } catch (e: any) {
      console.warn('[ChatRepository] getConversationsForUser error:', e.message);
      return [];
    }
  }

  /**
   * Lấy chi tiết một cuộc trò chuyện kèm danh sách thành viên, avatar thật và tên gợi nhớ
   */
  public async getConversationById(conversationId: string, currentUserId: string): Promise<ChatConversationEntity | null> {
    await this.ensureSchemaColumns();
    try {
      const res = await this.client.query(
        `SELECT c.*,
                p.conversation_alias as my_alias,
                (SELECT COUNT(*) FROM chat_participants cp WHERE cp.conversation_id = c.id) as member_count,
                (SELECT COUNT(*) FROM chat_messages cm WHERE cm.conversation_id = c.id AND cm.is_pinned = TRUE AND COALESCE(cm.is_recalled, FALSE) = FALSE) as pinned_count
         FROM chat_conversations c
         LEFT JOIN chat_participants p ON p.conversation_id = c.id AND p.user_id = $2
         WHERE c.id = $1`,
        [conversationId, currentUserId]
      );

      if (res.rows.length === 0) return null;
      const row = res.rows[0];
      const partsMap = await this.getParticipantsForConversations([conversationId]);
      const parts = partsMap.get(conversationId) || [];

      const customAlias = row.my_alias ? String(row.my_alias).trim() : null;
      let originalTitle = row.title || 'Cuộc trò chuyện';
      let displayAvatar: string | null = sanitizeAvatarUrl(row.avatar_url);

      if (row.type === 'DIRECT') {
        const partner = parts.find((p) => p.userId !== currentUserId);
        if (partner) {
          originalTitle = partner.fullName || partner.phoneNumber || partner.email || 'Người dùng Austec';
          displayAvatar = partner.avatarUrl || null;
        }
      } else if (row.type === 'CSKH') {
        originalTitle = 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC';
      }

      const displayTitle = customAlias && customAlias.length > 0 ? customAlias : originalTitle;

      return {
        id: row.id,
        type: row.type,
        title: displayTitle,
        originalTitle,
        customAlias,
        avatarUrl: displayAvatar,
        creatorId: row.creator_id,
        lastMessage: row.last_message,
        lastMessageSenderName: row.last_message_sender_name,
        lastMessageAt: row.last_message_at,
        memberCount: Number(row.member_count || parts.length),
        pinnedCount: Number(row.pinned_count || 0),
        metadata: parseJsonSafe(row.metadata, {}),
        participants: parts,
        createdAt: row.created_at,
        updatedAt: row.updated_at,
      };
    } catch (e: any) {
      console.warn('[ChatRepository] getConversationById error:', e.message);
      return null;
    }
  }

  /**
   * Tạo hoặc lấy cuộc trò chuyện 1-1 giữa 2 người dùng
   */
  public async getOrCreateDirectConversation(userId1: string, userId2: string): Promise<string> {
    await this.ensureSchemaColumns();
    if (userId1 === userId2) {
      throw new Error('Không thể tự trò chuyện với chính mình!');
    }

    const existRes = await this.client.query(
      `SELECT c.id
       FROM chat_conversations c
       JOIN chat_participants p1 ON p1.conversation_id = c.id AND p1.user_id = $1
       JOIN chat_participants p2 ON p2.conversation_id = c.id AND p2.user_id = $2
       WHERE c.type = 'DIRECT'
       LIMIT 1`,
      [userId1, userId2]
    );

    if (existRes.rows.length > 0) {
      return existRes.rows[0].id;
    }

    const convId = `dir-${Date.now()}-${Math.random().toString(36).substring(2, 7)}`;
    const now = new Date().toISOString();

    await this.client.query(
      `INSERT INTO chat_conversations (id, type, title, creator_id, created_at, updated_at)
       VALUES ($1, 'DIRECT', 'Cuộc trò chuyện trực tiếp', $2, $3, $3)`,
      [convId, userId1, now]
    );

    await this.client.query(
      `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
       VALUES ($1, $2, 'ADMIN', $4), ($1, $3, 'MEMBER', $4)`,
      [convId, userId1, userId2, now]
    );

    return convId;
  }

  /**
   * Tạo nhóm trò chuyện mới (để avatar_url = NULL nếu chưa chọn ảnh để hiển thị ghép avatar nhiều thành viên kiểu Zalo)
   */
  public async createGroupConversation(
    creatorId: string,
    creatorName: string,
    title: string,
    memberIds: string[],
    avatarUrl?: string | null
  ): Promise<string> {
    await this.ensureSchemaColumns();
    const convId = `grp-${Date.now()}-${Math.random().toString(36).substring(2, 7)}`;
    const now = new Date().toISOString();
    const cleanAvatar = sanitizeAvatarUrl(avatarUrl);

    await this.client.query(
      `INSERT INTO chat_conversations (id, type, title, avatar_url, creator_id, last_message, last_message_sender_name, last_message_at, created_at, updated_at)
       VALUES ($1, 'GROUP', $2, $3, $4, $5, 'Hệ thống', $6, $6, $6)`,
      [convId, title.trim(), cleanAvatar, creatorId, `${creatorName} đã tạo nhóm "${title.trim()}"`, now]
    );

    await this.client.query(
      `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
       VALUES ($1, $2, 'ADMIN', $3)`,
      [convId, creatorId, now]
    );

    const uniqueMembers = Array.from(new Set(memberIds)).filter((id) => id !== creatorId);
    for (const mId of uniqueMembers) {
      await this.client.query(
        `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
         VALUES ($1, $2, 'MEMBER', $3)
         ON CONFLICT DO NOTHING`,
        [convId, mId, now]
      );
    }

    await this.client.query(
      `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
       VALUES ($1, $2, 'SYSTEM', 'Hệ thống', 'SYSTEM', $3, $4)`,
      [convId, creatorId, `${creatorName} đã tạo nhóm "${title.trim()}"`, now]
    );

    return convId;
  }

  /**
   * Đổi tên nhóm hoặc ảnh đại diện nhóm
   */
  public async updateGroupConversation(
    conversationId: string,
    actorId: string,
    actorName: string,
    updates: { title?: string; avatarUrl?: string | null }
  ): Promise<{ systemMessage?: ChatMessageEntity }> {
    await this.ensureSchemaColumns();
    const now = new Date().toISOString();
    const check = await this.client.query(
      `SELECT id, type, title, avatar_url FROM chat_conversations WHERE id = $1 LIMIT 1`,
      [conversationId]
    );
    if (check.rows.length === 0) {
      throw new Error('Cuộc trò chuyện không tồn tại.');
    }
    const conv = check.rows[0];
    if (conv.type !== 'GROUP') {
      throw new Error('Chỉ áp dụng đổi tên/ảnh cho nhóm trò chuyện.');
    }

    const nextTitle = updates.title !== undefined ? updates.title.trim() : conv.title;
    const nextAvatar =
      updates.avatarUrl !== undefined ? sanitizeAvatarUrl(updates.avatarUrl) : conv.avatar_url;

    const changes: string[] = [];
    if (updates.title !== undefined && nextTitle && nextTitle !== conv.title) {
      changes.push(`${actorName} đã đổi tên nhóm thành "${nextTitle}"`);
    }
    if (updates.avatarUrl !== undefined && nextAvatar !== conv.avatar_url) {
      changes.push(
        nextAvatar
          ? `${actorName} đã cập nhật ảnh đại diện nhóm`
          : `${actorName} đã gỡ ảnh đại diện nhóm`
      );
    }

    await this.client.query(
      `UPDATE chat_conversations
       SET title = $1, avatar_url = $2, updated_at = $3
       WHERE id = $4`,
      [nextTitle, nextAvatar, now, conversationId]
    );

    let systemMessage: ChatMessageEntity | undefined;
    if (changes.length > 0) {
      const sysText = changes.join(' • ');
      const sysRes = await this.client.query(
        `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
         VALUES ($1, $2, 'SYSTEM', 'Hệ thống', 'SYSTEM', $3, $4)
         RETURNING *`,
        [conversationId, actorId, sysText, now]
      );
      await this.client.query(
        `UPDATE chat_conversations SET last_message = $1, last_message_sender_name = 'Hệ thống', last_message_at = $2, updated_at = $2 WHERE id = $3`,
        [sysText, now, conversationId]
      );
      systemMessage = this.mapMessageRow(sysRes.rows[0]);
    }

    return { systemMessage };
  }

  /**
   * Đặt hoặc xóa tên gợi nhớ (alias cá nhân) cho một cuộc trò chuyện
   */
  public async updateConversationAlias(
    conversationId: string,
    userId: string,
    alias?: string | null
  ): Promise<string | null> {
    await this.ensureSchemaColumns();
    const cleaned = alias ? alias.trim().slice(0, 120) : '';
    const finalAlias = cleaned.length > 0 ? cleaned : null;
    await this.client.query(
      `UPDATE chat_participants SET conversation_alias = $1 WHERE conversation_id = $2 AND user_id = $3`,
      [finalAlias, conversationId, userId]
    );
    return finalAlias;
  }

  /**
   * Đánh dấu đã đọc cuộc trò chuyện
   */
  public async markConversationRead(conversationId: string, userId: string): Promise<void> {
    const now = new Date().toISOString();
    try {
      await this.client.query(
        `UPDATE chat_participants SET last_read_at = $1 WHERE conversation_id = $2 AND user_id = $3`,
        [now, conversationId, userId]
      );
    } catch (_) {}
  }

  public async getParticipantRole(
    conversationId: string,
    userId: string
  ): Promise<'ADMIN' | 'MEMBER' | null> {
    try {
      const res = await this.client.query(
        `SELECT role FROM chat_participants WHERE conversation_id = $1 AND user_id = $2 LIMIT 1`,
        [conversationId, userId]
      );
      if (res.rows.length === 0) return null;
      return String(res.rows[0].role || 'MEMBER').toUpperCase() === 'ADMIN' ? 'ADMIN' : 'MEMBER';
    } catch {
      return null;
    }
  }

  public async addMembersToGroup(
    conversationId: string,
    actorId: string,
    actorName: string,
    memberIds: string[]
  ): Promise<ChatMessageEntity | null> {
    const now = new Date().toISOString();
    const uniqueMembers = Array.from(new Set(memberIds));
    for (const mId of uniqueMembers) {
      await this.client.query(
        `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
         VALUES ($1, $2, 'MEMBER', $3)
         ON CONFLICT DO NOTHING`,
        [conversationId, mId, now]
      );
    }

    const sysText = `${actorName} đã thêm thành viên mới vào nhóm`;
    const sysRes = await this.client.query(
      `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
       VALUES ($1, $2, 'SYSTEM', 'Hệ thống', 'SYSTEM', $3, $4)
       RETURNING *`,
      [conversationId, actorId, sysText, now]
    );

    await this.client.query(
      `UPDATE chat_conversations SET last_message = $1, last_message_sender_name = 'Hệ thống', last_message_at = $2, updated_at = $2 WHERE id = $3`,
      [sysText, now, conversationId]
    );

    return sysRes.rows[0] ? this.mapMessageRow(sysRes.rows[0]) : null;
  }

  public async removeMemberFromGroup(
    conversationId: string,
    actorId: string,
    actorName: string,
    targetUserId: string
  ): Promise<ChatMessageEntity | null> {
    const now = new Date().toISOString();
    await this.client.query(
      `DELETE FROM chat_participants WHERE conversation_id = $1 AND user_id = $2`,
      [conversationId, targetUserId]
    );

    const isSelf = actorId === targetUserId;
    const text = isSelf ? `${actorName} đã rời khỏi nhóm` : `${actorName} đã xóa một thành viên khỏi nhóm`;

    const sysRes = await this.client.query(
      `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
       VALUES ($1, $2, 'SYSTEM', 'Hệ thống', 'SYSTEM', $3, $4)
       RETURNING *`,
      [conversationId, actorId, text, now]
    );

    await this.client.query(
      `UPDATE chat_conversations SET last_message = $1, last_message_sender_name = 'Hệ thống', last_message_at = $2, updated_at = $2 WHERE id = $3`,
      [text, now, conversationId]
    );

    return sysRes.rows[0] ? this.mapMessageRow(sysRes.rows[0]) : null;
  }

  public async updateMemberRole(
    conversationId: string,
    targetUserId: string,
    newRole: 'ADMIN' | 'MEMBER'
  ): Promise<void> {
    await this.client.query(
      `UPDATE chat_participants SET role = $1 WHERE conversation_id = $2 AND user_id = $3`,
      [newRole, conversationId, targetUserId]
    );
  }

  /**
   * Lấy lịch sử tin nhắn (kèm avatar thật từ bảng users, reply, reactions, pin, recall, forward)
   */
  public async getMessages(conversationId: string, limit: number = 80, beforeId?: number): Promise<ChatMessageEntity[]> {
    await this.ensureSchemaColumns();
    try {
      let query = `
        SELECT m.*,
               COALESCE(NULLIF(m.sender_avatar, ''), u.avatar_url) as resolved_avatar
        FROM chat_messages m
        LEFT JOIN users u ON u.id = m.sender_id
        WHERE m.conversation_id = $1
      `;
      const params: any[] = [conversationId];

      if (beforeId) {
        query += ` AND m.id < $2`;
        params.push(beforeId);
      }

      query += ` ORDER BY m.id DESC LIMIT $${params.length + 1}`;
      params.push(limit);

      const res = await this.client.query(query, params);
      const rows = res.rows.reverse();

      return rows.map((r: any) => this.mapMessageRow(r));
    } catch (e: any) {
      console.warn('[ChatRepository] getMessages error:', e.message);
      return [];
    }
  }

  public async getMessageById(messageId: number): Promise<ChatMessageEntity | null> {
    await this.ensureSchemaColumns();
    try {
      const res = await this.client.query(
        `SELECT m.*,
                COALESCE(NULLIF(m.sender_avatar, ''), u.avatar_url) as resolved_avatar
         FROM chat_messages m
         LEFT JOIN users u ON u.id = m.sender_id
         WHERE m.id = $1
         LIMIT 1`,
        [messageId]
      );
      if (res.rows.length === 0) return null;
      return this.mapMessageRow(res.rows[0]);
    } catch {
      return null;
    }
  }

  /**
   * Lưu tin nhắn mới (hỗ trợ replyToId, sticker, forwardedFrom, deduplication qua clientTempId)
   */
  public async saveMessage(data: {
    conversationId: string;
    senderId: string;
    senderRole: string;
    senderName: string;
    senderAvatar?: string | null;
    messageType?: 'TEXT' | 'IMAGE' | 'VIDEO' | 'FILE' | 'STICKER' | 'DEVICE_SNAPSHOT' | 'SYSTEM';
    content: string;
    attachments?: any[];
    clientTempId?: string;
    metadata?: Record<string, any>;
    replyToId?: number | null;
    forwardedFrom?: { senderName?: string; conversationTitle?: string } | null;
  }): Promise<ChatMessageEntity> {
    await this.ensureSchemaColumns();
    const now = new Date().toISOString();

    if (data.clientTempId) {
      const existing = await this.client.query(
        `SELECT m.*, COALESCE(NULLIF(m.sender_avatar, ''), u.avatar_url) as resolved_avatar
         FROM chat_messages m
         LEFT JOIN users u ON u.id = m.sender_id
         WHERE m.conversation_id = $1 AND m.client_temp_id = $2
         LIMIT 1`,
        [data.conversationId, data.clientTempId]
      );
      if (existing.rows.length > 0) {
        return this.mapMessageRow(existing.rows[0]);
      }
    }

    // Đảm bảo conversation tồn tại
    try {
      const convCheck = await this.client.query(
        `SELECT id FROM chat_conversations WHERE id = $1 LIMIT 1`,
        [data.conversationId]
      );
      if (convCheck.rows.length === 0) {
        await this.client.query(
          `INSERT INTO chat_conversations (id, type, title, creator_id, created_at, updated_at)
           VALUES ($1, $2, $3, $4, $5, $5)
           ON CONFLICT (id) DO NOTHING`,
          [data.conversationId, data.conversationId.startsWith('cskh-') ? 'CSKH' : 'DIRECT', 'HỖ TRỢ KỸ THUẬT & CSKH AUSTEC', data.senderId, now]
        );
        await this.client.query(
          `INSERT INTO chat_participants (conversation_id, user_id, role, joined_at)
           VALUES ($1, $2, 'MEMBER', $3)
           ON CONFLICT DO NOTHING`,
          [data.conversationId, data.senderId, now]
        );
      }
    } catch (_) {}

    // Lấy avatar thực tế của người gửi nếu chưa truyền
    let resolvedSenderAvatar = sanitizeAvatarUrl(data.senderAvatar);
    if (!resolvedSenderAvatar) {
      try {
        const uRes = await this.client.query(
          `SELECT avatar_url FROM users WHERE id = $1 LIMIT 1`,
          [data.senderId]
        );
        resolvedSenderAvatar = sanitizeAvatarUrl(uRes.rows[0]?.avatar_url);
      } catch (_) {}
    }

    // Xây dựng reply_snapshot nếu đang trả lời một tin nhắn
    let replySnapshot: ChatReplySnapshot | null = null;
    if (data.replyToId) {
      const orig = await this.getMessageById(data.replyToId);
      if (orig && orig.conversationId === data.conversationId) {
        const firstAtt = orig.attachments?.[0];
        replySnapshot = {
          id: orig.id,
          senderId: orig.senderId,
          senderName: orig.senderName,
          content: orig.isRecalled
            ? 'Tin nhắn đã được thu hồi'
            : orig.messageType === 'STICKER'
              ? `[Sticker] ${orig.metadata?.stickerLabel || ''}`.trim()
              : orig.content ||
                (firstAtt?.mediaType === 'image'
                  ? '[Hình ảnh]'
                  : firstAtt?.mediaType === 'video'
                    ? '[Video]'
                    : firstAtt
                      ? `[Tệp: ${firstAtt.filename || firstAtt.name || 'Đính kèm'}]`
                      : ''),
          messageType: orig.messageType,
          attachmentUrl: !orig.isRecalled && firstAtt?.mediaType === 'image' ? firstAtt.url : null,
          stickerId: !orig.isRecalled && orig.messageType === 'STICKER' ? orig.metadata?.stickerId || null : null,
        };
      }
    }

    const msgType = data.messageType || 'TEXT';
    const res = await this.client.query(
      `INSERT INTO chat_messages (
         conversation_id, sender_id, sender_role, sender_name, sender_avatar,
         message_type, content, attachments, client_temp_id, metadata,
         reply_to_id, reply_snapshot, forwarded_from, reactions, is_pinned, is_recalled, created_at
       )
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, '{}'::jsonb, FALSE, FALSE, $14)
       RETURNING *`,
      [
        data.conversationId,
        data.senderId,
        data.senderRole,
        data.senderName,
        resolvedSenderAvatar,
        msgType,
        data.content || '',
        JSON.stringify(data.attachments || []),
        data.clientTempId || null,
        JSON.stringify(data.metadata || {}),
        data.replyToId || null,
        replySnapshot ? JSON.stringify(replySnapshot) : null,
        data.forwardedFrom ? JSON.stringify(data.forwardedFrom) : null,
        now,
      ]
    );

    const row = res.rows[0];
    row.resolved_avatar = resolvedSenderAvatar;

    let snippet = data.content;
    if (msgType === 'STICKER') {
      snippet = `[Sticker] ${data.metadata?.stickerLabel || ''}`.trim();
    } else if (!snippet && data.attachments && data.attachments.length > 0) {
      const first = data.attachments[0];
      snippet =
        first.mediaType === 'image'
          ? '[Hình ảnh]'
          : first.mediaType === 'video'
            ? '[Video]'
            : `[Tệp: ${first.filename || first.name || 'Đính kèm'}]`;
    }

    await this.client.query(
      `UPDATE chat_conversations
       SET last_message = $1, last_message_sender_name = $2, last_message_at = $3, updated_at = $3
       WHERE id = $4`,
      [snippet || 'Đã gửi tin nhắn', data.senderName, now, data.conversationId]
    );

    // Đánh dấu người gửi đã đọc tới thời điểm hiện tại
    await this.markConversationRead(data.conversationId, data.senderId);

    return this.mapMessageRow(row);
  }

  /**
   * Thả hoặc bỏ biểu cảm (reaction) trên tin nhắn
   */
  public async toggleReaction(
    messageId: number,
    userId: string,
    emoji: string
  ): Promise<ChatMessageEntity | null> {
    await this.ensureSchemaColumns();
    const existing = await this.getMessageById(messageId);
    if (!existing || existing.isRecalled) return null;

    const reactions: Record<string, string[]> = { ...(existing.reactions || {}) };
    const currentUsers = Array.isArray(reactions[emoji]) ? [...reactions[emoji]] : [];
    const idx = currentUsers.indexOf(userId);
    if (idx >= 0) {
      currentUsers.splice(idx, 1);
      if (currentUsers.length === 0) {
        delete reactions[emoji];
      } else {
        reactions[emoji] = currentUsers;
      }
    } else {
      currentUsers.push(userId);
      reactions[emoji] = currentUsers;
    }

    await this.client.query(
      `UPDATE chat_messages SET reactions = $1::jsonb WHERE id = $2`,
      [JSON.stringify(reactions), messageId]
    );

    return this.getMessageById(messageId);
  }

  /**
   * Ghim hoặc bỏ ghim tin nhắn
   */
  public async setMessagePinned(
    messageId: number,
    pinned: boolean,
    actorId: string,
    actorName: string
  ): Promise<{ message: ChatMessageEntity; systemMessage?: ChatMessageEntity } | null> {
    await this.ensureSchemaColumns();
    const existing = await this.getMessageById(messageId);
    if (!existing || existing.isRecalled) return null;

    const now = new Date().toISOString();
    await this.client.query(
      `UPDATE chat_messages
       SET is_pinned = $1,
           pinned_by = $2,
           pinned_by_name = $3,
           pinned_at = $4
       WHERE id = $5`,
      [pinned, pinned ? actorId : null, pinned ? actorName : null, pinned ? now : null, messageId]
    );

    const sysText = pinned ? `${actorName} đã ghim một tin nhắn` : `${actorName} đã bỏ ghim một tin nhắn`;
    const sysRes = await this.client.query(
      `INSERT INTO chat_messages (conversation_id, sender_id, sender_role, sender_name, message_type, content, created_at)
       VALUES ($1, $2, 'SYSTEM', 'Hệ thống', 'SYSTEM', $3, $4)
       RETURNING *`,
      [existing.conversationId, actorId, sysText, now]
    );

    const updated = await this.getMessageById(messageId);
    if (!updated) return null;
    return {
      message: updated,
      systemMessage: this.mapMessageRow(sysRes.rows[0]),
    };
  }

  /**
   * Thu hồi tin nhắn
   */
  public async recallMessage(
    messageId: number,
    actorId: string,
    isStaff: boolean = false
  ): Promise<ChatMessageEntity | null> {
    await this.ensureSchemaColumns();
    const existing = await this.getMessageById(messageId);
    if (!existing) return null;
    if (existing.senderId !== actorId && !isStaff) {
      throw new Error('Bạn chỉ có thể thu hồi tin nhắn của chính mình.');
    }

    const now = new Date().toISOString();
    await this.client.query(
      `UPDATE chat_messages
       SET is_recalled = TRUE,
           recalled_at = $1,
           is_pinned = FALSE,
           content = '',
           attachments = '[]'::jsonb,
           reactions = '{}'::jsonb
       WHERE id = $2`,
      [now, messageId]
    );

    // Nếu đây là tin nhắn mới nhất của hội thoại -> cập nhật last_message
    const latestRes = await this.client.query(
      `SELECT id FROM chat_messages WHERE conversation_id = $1 ORDER BY id DESC LIMIT 1`,
      [existing.conversationId]
    );
    if (latestRes.rows[0]?.id === messageId) {
      await this.client.query(
        `UPDATE chat_conversations SET last_message = 'Tin nhắn đã được thu hồi', updated_at = $1 WHERE id = $2`,
        [now, existing.conversationId]
      );
    }

    return this.getMessageById(messageId);
  }

  /**
   * Lấy danh sách user IDs tham gia vào một cuộc trò chuyện
   */
  public async getParticipantUserIds(conversationId: string): Promise<string[]> {
    try {
      const res = await this.client.query(
        `SELECT user_id FROM chat_participants WHERE conversation_id = $1`,
        [conversationId]
      );
      return res.rows.map((r: any) => r.user_id);
    } catch {
      return [];
    }
  }

  private mapMessageRow(r: any): ChatMessageEntity {
    const isRecalled = Boolean(r.is_recalled);
    return {
      id: Number(r.id),
      conversationId: r.conversation_id,
      senderId: r.sender_id,
      senderRole: r.sender_role,
      senderName: r.sender_name || 'Thành viên',
      senderAvatar: sanitizeAvatarUrl(r.resolved_avatar || r.sender_avatar),
      messageType: r.message_type || 'TEXT',
      content: isRecalled ? '' : (r.content || ''),
      attachments: isRecalled ? [] : parseJsonSafe<any[]>(r.attachments, []),
      clientTempId: r.client_temp_id || undefined,
      metadata: parseJsonSafe<Record<string, any>>(r.metadata, {}),
      replyToId: r.reply_to_id ? Number(r.reply_to_id) : null,
      replySnapshot: parseJsonSafe<ChatReplySnapshot | null>(r.reply_snapshot, null),
      reactions: isRecalled ? {} : parseJsonSafe<Record<string, string[]>>(r.reactions, {}),
      isPinned: isRecalled ? false : Boolean(r.is_pinned),
      pinnedBy: r.pinned_by || null,
      pinnedByName: r.pinned_by_name || null,
      pinnedAt: r.pinned_at || null,
      isRecalled,
      recalledAt: r.recalled_at || null,
      forwardedFrom: parseJsonSafe<{ senderName?: string; conversationTitle?: string } | null>(r.forwarded_from, null),
      createdAt: r.created_at,
    };
  }
}
