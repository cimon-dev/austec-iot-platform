export type UserDeviceCategoryKey =
  | 'rollerDoor'
  | 'lightSwitch'
  | 'energyManage'
  | 'camera'
  | 'environment'
  | 'othersControl';

export type OnlineVerifyMode =
  | 'ONBOARD_AND_PING'
  | 'TELEMETRY_WINDOW'
  | 'STATUS_ONCE'
  | 'BLE_ONLY_BYPASS';

export type CommandAckMode =
  | 'STRICT_2WAY_ACK'
  | 'TELEMETRY_GUARD'
  | 'WEBHOOK_STREAM'
  | 'FIRE_AND_FORGET';

export interface FixedCategoryMeta {
  key: UserDeviceCategoryKey;
  label: string;
  appTabName: string;
  description: string;
  badgeColor: string;
}

export interface ControlCommandRule {
  id: string;
  label: string;
  canonicalAction: string;
  sendCode: string;
  expectedAckCodes: string;
  timeoutMs: number;
  note: string;
}

export interface OfflineBleControlSpec {
  supported: boolean;
  bleServiceUuid: string;
  bleRxCharUuid: string;
  bleTxCharUuid: string;
  sendTemplate: string;
  replyTemplate: string;
  note: string;
}

export interface UplinkEventRule {
  id: string;
  name: string;
  topic: string;
  frequency: string;
  payloadSample: string;
  fieldMappingNote: string;
}

export interface DeviceProtocolDefinition {
  id: string;
  category: UserDeviceCategoryKey;
  name: string;
  modelCode: string;
  enabled: boolean;
  description: string;
  matchPrefixes: string[];
  excludePrefixes: string[];
  pairing: {
    bleServiceUuid: string;
    bleRxCharUuid: string;
    bleTxCharUuid: string;
    blePayloadTemplate: string;
    bleReplyExpected: string;
    softApTemplate: string;
    mqttOnboardTopic: string;
    mqttOnboardPayload: string;
    onlineVerifyMode: OnlineVerifyMode;
    heartbeatSendTopic: string;
    heartbeatSendCode: string;
    heartbeatReplyTopic: string;
    heartbeatReplyCode: string;
    offlineTimeoutSec: number;
  };
  control: {
    downlinkTopic: string;
    uplinkTopic: string;
    ackMode: CommandAckMode;
    defaultTimeoutMs: number;
    commands: ControlCommandRule[];
    offlineBle: OfflineBleControlSpec;
  };
  uplinkEvents: UplinkEventRule[];
}

export interface ProtocolRegistryVersion {
  version: number;
  title: string;
  authorName: string;
  reason: string;
  createdAt: string;
  diffSummary: string[];
  devices: DeviceProtocolDefinition[];
}

export interface RegistryStoreState {
  currentVersion: number;
  versions: ProtocolRegistryVersion[];
}

export const FIXED_USER_CATEGORIES: FixedCategoryMeta[] = [
  {
    key: 'rollerDoor',
    label: 'Cửa cuốn & Cửa tự động',
    appTabName: 'Doors',
    description: 'Cửa cuốn trung tâm, âm tường, cửa kính lùa, cửa tay quay...',
    badgeColor: 'blue',
  },
  {
    key: 'lightSwitch',
    label: 'Ổ cắm & Công tắc',
    appTabName: 'Lights & Switch',
    description: 'Ổ cắm thông minh, công tắc chiếu sáng, rơ-le đóng cắt...',
    badgeColor: 'emerald',
  },
  {
    key: 'energyManage',
    label: 'Quản lý năng lượng',
    appTabName: 'Energy Manages',
    description: 'Công tơ chống giật, Pin lưu trữ BMS, Bộ lưu điện UPS...',
    badgeColor: 'amber',
  },
  {
    key: 'camera',
    label: 'Camera an ninh',
    appTabName: 'Camera',
    description: 'Camera AI ESP32-CAM RTSP và các dòng camera tích hợp...',
    badgeColor: 'cyan',
  },
  {
    key: 'environment',
    label: 'Cảm biến môi trường',
    appTabName: 'Environment',
    description: 'Cảm biến nhiệt độ, khí Gas, nồng độ Oxy, báo cháy...',
    badgeColor: 'teal',
  },
  {
    key: 'othersControl',
    label: 'Thiết bị khác',
    appTabName: 'Others Control',
    description: 'Khóa thông minh & thiết bị chưa khớp tiền tố nào ở trên...',
    badgeColor: 'slate',
  },
];

