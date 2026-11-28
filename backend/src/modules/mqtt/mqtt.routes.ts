import { Router } from 'express';
import { MqttGateway } from '../../services/mqtt.gateway.js';
import { MqttController } from './mqtt.controller.js';
import { createRouterFromController } from '../../core/decorators/index.js';
import { ProtocolRegistryService } from '../protocols/protocol-registry.service.js';

export function createMqttRouter(
  mqttGateway: MqttGateway,
  protocolRegistry?: ProtocolRegistryService
): Router {
  const controller = new MqttController(mqttGateway, protocolRegistry);
  return createRouterFromController(controller);
}

