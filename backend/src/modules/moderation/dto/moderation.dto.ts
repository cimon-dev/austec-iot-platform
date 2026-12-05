import { z } from 'zod';

export const BlockUserSchema = z.object({
  userId: z.string().min(1, 'Thiếu userId cần chặn'),
});

export const CreateReportSchema = z.object({
  targetType: z.enum(['MESSAGE', 'USER', 'REVIEW', 'CONVERSATION']),
  targetId: z.union([z.string().min(1), z.number()]).transform((v) => String(v)),
  targetUserId: z.string().optional().nullable(),
  conversationId: z.string().optional().nullable(),
  reasonCode: z.enum(['SPAM', 'HARASSMENT', 'SEXUAL', 'VIOLENCE', 'SCAM', 'OTHER']),
  note: z.string().max(1000).optional().nullable(),
});

export const ResolveReportSchema = z.object({
  action: z.enum(['DISMISS', 'HIDE_CONTENT', 'LOCK_USER']),
  note: z.string().max(1000).optional().nullable(),
});

export type CreateReportDto = z.infer<typeof CreateReportSchema>;
export type ResolveReportDto = z.infer<typeof ResolveReportSchema>;

