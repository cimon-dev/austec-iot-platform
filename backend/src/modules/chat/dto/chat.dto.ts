import { z } from 'zod';

export const CreateDirectChatSchema = z.object({
  targetUserId: z.string().min(1, 'Target user ID is required'),
});

export const CreateGroupChatSchema = z.object({
  title: z.string().min(1, 'Tên nhóm không được để trống').max(200),
  memberIds: z.array(z.string()).min(1, 'Vui lòng chọn ít nhất 1 thành viên'),
  avatarUrl: z.string().nullable().optional(),
});

export const UpdateConversationSchema = z.object({
  title: z.string().trim().min(1, 'Tên nhóm không được để trống').max(200).optional(),
  avatarUrl: z.string().nullable().optional(),
});

export const UpdateAliasSchema = z.object({
  alias: z.string().max(120).nullable().optional(),
});

export const AddGroupMembersSchema = z.object({
  memberIds: z.array(z.string()).min(1, 'Danh sách thành viên không được để trống'),
});

export const SendChatMessageSchema = z.object({
  content: z.string().default(''),
  messageType: z
    .enum(['TEXT', 'IMAGE', 'VIDEO', 'FILE', 'STICKER', 'DEVICE_SNAPSHOT', 'SYSTEM'])
    .default('TEXT'),
  attachments: z.array(z.any()).default([]),
  clientTempId: z.string().optional(),
  metadata: z.record(z.any()).optional(),
  replyToId: z.number().int().positive().nullable().optional(),
  forwardedFrom: z
    .object({
      senderName: z.string().optional(),
      conversationTitle: z.string().optional(),
    })
    .nullable()
    .optional(),
});

export const ToggleReactionSchema = z.object({
  emoji: z.string().min(1).max(16),
});

export const PinMessageSchema = z.object({
  pinned: z.boolean(),
});

export const ForwardMessageSchema = z.object({
  targetConversationIds: z.array(z.string().min(1)).min(1, 'Chọn ít nhất 1 cuộc trò chuyện'),
});

export type CreateDirectChatDto = z.infer<typeof CreateDirectChatSchema>;
export type CreateGroupChatDto = z.infer<typeof CreateGroupChatSchema>;
export type UpdateConversationDto = z.infer<typeof UpdateConversationSchema>;
export type UpdateAliasDto = z.infer<typeof UpdateAliasSchema>;
export type AddGroupMembersDto = z.infer<typeof AddGroupMembersSchema>;
export type SendChatMessageDto = z.infer<typeof SendChatMessageSchema>;
export type ToggleReactionDto = z.infer<typeof ToggleReactionSchema>;
export type PinMessageDto = z.infer<typeof PinMessageSchema>;
export type ForwardMessageDto = z.infer<typeof ForwardMessageSchema>;
