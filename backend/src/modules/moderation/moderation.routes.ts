import { Router } from 'express';
import { PostgresClient, postgresClient } from '../../core/database/postgres.client.js';
import { createRouterFromController } from '../../core/decorators/index.js';
import { ModerationRepository } from './moderation.repository.js';
import { ModerationService } from './moderation.service.js';
import { ModerationController } from './moderation.controller.js';
import { ChatRepository } from '../chat/chat.repository.js';
import { ChatEventBroadcaster } from '../chat/chat.controller.js';

export function createModerationRouter(
  client: PostgresClient = postgresClient,
  broadcastEvent?: ChatEventBroadcaster
): Router {
  const repo = new ModerationRepository(client);
  const service = new ModerationService(repo);
  const chatRepo = new ChatRepository(client);
  const controller = new ModerationController(service, chatRepo, broadcastEvent);
  return createRouterFromController(controller);
}

