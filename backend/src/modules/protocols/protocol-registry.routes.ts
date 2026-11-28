import { Router } from 'express';
import { createRouterFromController } from '../../core/decorators/index.js';
import { ProtocolRegistryService } from './protocol-registry.service.js';
import { ProtocolRegistryController } from './protocol-registry.controller.js';

export function createProtocolsRouter(registryService: ProtocolRegistryService): Router {
  const controller = new ProtocolRegistryController(registryService);
  return createRouterFromController(controller);
}

