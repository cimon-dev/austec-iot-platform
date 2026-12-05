import { postgresClient, PostgresClient } from '../../core/database/postgres.client.js';
import { computeHardwareExpiry, EXPIRING_SOON_DAYS } from '../../core/utils/hardware-expiry.js';
import {
  DeviceGroupEntity,
  DeviceTypeEntity,
  DevicePropertyEntity,
  DeviceModelEntity,
  DeviceInstanceEntity,
} from './entities/device.entity.js';

export class DevicesRepository {
  private client: PostgresClient;
  private fallbacks: {
    groups?: any[];
    types?: any[];
    properties?: any[];
    models?: any[];
  };

  constructor(
    client: PostgresClient = postgresClient,
    fallbacks: {
      groups?: any[];
      types?: any[];
      properties?: any[];
      models?: any[];
    } = {}
  ) {
    this.client = client;
    this.fallbacks = fallbacks;
  }

  // ==========================================
  // GROUPS
  // ==========================================
  public async getGroups(): Promise<DeviceGroupEntity[]> {
    try {
      const res = await this.client.query('SELECT * FROM device_groups ORDER BY display_order ASC, id ASC');
      return res.rows.map(r => ({
        id: r.id,
        code: r.code,
        groupName: r.group_name,
        description: r.description,
        imageUrl: r.image_url,
        bannerUrl: r.banner_url,
        displayOrder: r.display_order,
        createdAt: r.created_at,
        updatedAt: r.updated_at,
      }));
    } catch (e: any) {
      console.error('[DevicesRepository] getGroups error:', e.message);
      throw new Error('Lỗi truy vấn danh sách nhóm sản phẩm từ CSDL PostgreSQL: ' + e.message);
    }
  }

  public async createGroup(data: Partial<DeviceGroupEntity>): Promise<DeviceGroupEntity> {
    const code = data.code || `GROUP_${Date.now()}`;
    const name = data.groupName || (data as any).name || (data as any).group_name || 'Nhóm sản phẩm mới';
    const desc = data.description || (data as any).desc || '';
    const img = data.imageUrl || (data as any).image_url || '';
    const banner = data.bannerUrl || (data as any).banner_url || '';
    const order = data.displayOrder || 0;
    const now = new Date().toISOString();

    try {
      const res = await this.client.query(
        `INSERT INTO device_groups (code, group_name, description, image_url, banner_url, display_order, created_at, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
         RETURNING *`,
        [code, name, desc, img, banner, order, now, now]
      );
      const r = res.rows[0];
      return {
        id: r.id,
        code: r.code,
        groupName: r.group_name,
        description: r.description,
        imageUrl: r.image_url,
        bannerUrl: r.banner_url,
        displayOrder: r.display_order,
        createdAt: r.created_at,
      };
    } catch (e: any) {
      console.error('[DevicesRepository] createGroup error:', e.message);
      throw new Error('Lỗi thêm nhóm sản phẩm vào CSDL PostgreSQL: ' + e.message);
    }
  }

  public async updateGroup(id: number, data: Partial<DeviceGroupEntity>): Promise<DeviceGroupEntity | null> {
    const name = data.groupName || (data as any).name || (data as any).group_name;
    const desc = data.description || (data as any).desc;
    const img = data.imageUrl || (data as any).image_url;
    const banner = data.bannerUrl || (data as any).banner_url;
    const order = data.displayOrder;
    const now = new Date().toISOString();

    try {
      const res = await this.client.query(
        `UPDATE device_groups SET
           group_name = COALESCE($1, group_name),
           description = COALESCE($2, description),
           image_url = COALESCE($3, image_url),
           banner_url = COALESCE($4, banner_url),
           display_order = COALESCE($5, display_order),
           updated_at = $6
         WHERE id = $7
         RETURNING *`,
        [name, desc, img, banner, order, now, id]
      );
      if (res.rows.length > 0) {
        const r = res.rows[0];
        return {
          id: r.id,
          code: r.code,
          groupName: r.group_name,
          description: r.description,
          imageUrl: r.image_url,
          bannerUrl: r.banner_url,
          displayOrder: r.display_order,
          updatedAt: r.updated_at,
        };
      }
      return null;
    } catch (e: any) {
      console.error('[DevicesRepository] updateGroup error:', e.message);
      throw new Error('Lỗi cập nhật nhóm sản phẩm trong CSDL PostgreSQL: ' + e.message);
    }
  }

  public async deleteGroup(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM device_groups WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.error('[DevicesRepository] deleteGroup error:', e.message);
      throw new Error('Lỗi xóa nhóm sản phẩm trong CSDL PostgreSQL: ' + e.message);
    }
  }

  // ==========================================
  // DEVICE TYPES
  // ==========================================
  // DEVICE TYPES
  // ==========================================
  public async getDeviceTypes(): Promise<DeviceTypeEntity[]> {
    try {
      const res = await this.client.query('SELECT * FROM device_types ORDER BY id ASC');
      return res.rows.map(r => ({
        id: r.id,
        typeCode: r.type_code,
        typeName: r.type_name,
        description: r.description,
        imageUrl: r.icon_svg,
        iconSvg: r.icon_svg,
        assignedProperties: typeof r.default_properties === 'string' ? JSON.parse(r.default_properties) : (r.default_properties || []),
        createdAt: r.created_at,
      }));
    } catch (e: any) {
      console.error('[DevicesRepository] getDeviceTypes error:', e.message);
      throw new Error('Lỗi truy vấn danh sách loại thiết bị từ CSDL PostgreSQL: ' + e.message);
    }
  }

  public async createDeviceType(data: Partial<DeviceTypeEntity>): Promise<DeviceTypeEntity> {
    const code = data.typeCode || (data as any).type_code || `TYPE_${Date.now()}`;
    const name = data.typeName || (data as any).type_name || 'Loại thiết bị mới';
    const desc = data.description || '';
    const img = data.imageUrl || (data as any).image_url || data.iconSvg || '';
    const props = data.assignedProperties !== undefined ? data.assignedProperties : ((data as any).assigned_properties || (data as any).defaultProperties || (data as any).default_properties || []);
    const now = new Date().toISOString();

    try {
      const res = await this.client.query(
        `INSERT INTO device_types (type_code, type_name, description, icon_svg, default_properties, created_at)
         VALUES ($1, $2, $3, $4, $5, $6)
         RETURNING *`,
        [code, name, desc, img, JSON.stringify(props), now]
      );
      const r = res.rows[0];
      return { 
        id: r.id, 
        typeCode: r.type_code, 
        typeName: r.type_name, 
        description: r.description, 
        imageUrl: r.icon_svg, 
        assignedProperties: typeof r.default_properties === 'string' ? JSON.parse(r.default_properties) : (r.default_properties || []),
        createdAt: r.created_at 
      };
    } catch (e: any) {
      console.error('[DevicesRepository] createDeviceType error:', e.message);
      throw new Error('Lỗi thêm loại thiết bị vào CSDL PostgreSQL: ' + e.message);
    }
  }

  public async updateDeviceType(id: number, data: Partial<DeviceTypeEntity>): Promise<DeviceTypeEntity | null> {
    const name = data.typeName || (data as any).type_name;
    const desc = data.description;
    const img = data.imageUrl || (data as any).image_url || data.iconSvg;
    const props = data.assignedProperties !== undefined ? data.assignedProperties : ((data as any).assigned_properties || (data as any).defaultProperties || (data as any).default_properties);

    try {
      const res = await this.client.query(
        `UPDATE device_types SET
           type_name = COALESCE($1, type_name),
           description = COALESCE($2, description),
           icon_svg = COALESCE($3, icon_svg),
           default_properties = CASE WHEN $4::text IS NOT NULL THEN $4::jsonb ELSE default_properties END
         WHERE id = $5
         RETURNING *`,
        [name, desc, img, props !== undefined ? JSON.stringify(props) : null, id]
      );
      if (res.rows.length > 0) {
        const r = res.rows[0];
        return { 
          id: r.id, 
          typeCode: r.type_code, 
          typeName: r.type_name, 
          description: r.description, 
          imageUrl: r.icon_svg,
          assignedProperties: typeof r.default_properties === 'string' ? JSON.parse(r.default_properties) : (r.default_properties || [])
        };
      }
      return null;
    } catch (e: any) {
      console.error('[DevicesRepository] updateDeviceType error:', e.message);
      throw new Error('Lỗi cập nhật loại thiết bị trong CSDL PostgreSQL: ' + e.message);
    }
  }

  public async deleteDeviceType(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM device_types WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteDeviceType error:', e.message);
      return false;
    }
  }

  // ==========================================
  // PROPERTIES (DICTIONARY)
  // ==========================================
  public async getProperties(): Promise<DevicePropertyEntity[]> {
    try {
      const res = await this.client.query('SELECT * FROM device_properties ORDER BY id ASC');
      return res.rows.map(r => ({
        id: r.id,
        propertyKey: r.property_key,
        displayName: r.display_name,
        dataType: r.data_type,
        unit: r.unit,
        uiWidgetType: r.ui_widget_type,
        isControllable: r.is_controllable,
        minVal: r.min_val,
        maxVal: r.max_val,
        description: r.description,
        createdAt: r.created_at,
      }));
    } catch (e: any) {
      console.error('[DevicesRepository] getProperties error:', e.message);
      throw new Error('Lỗi truy vấn danh mục thuộc tính từ CSDL PostgreSQL: ' + e.message);
    }
  }

  public async createProperty(data: Partial<DevicePropertyEntity>): Promise<DevicePropertyEntity> {
    const key = data.propertyKey || (data as any).property_key || `prop_${Date.now()}`;
    const name = data.displayName || (data as any).display_name || 'Thuộc tính mới';
    const type = data.dataType || (data as any).data_type || 'BOOLEAN';
    const unit = data.unit || '';
    const widget = data.uiWidgetType || (data as any).ui_widget_type || 'TOGGLE';
    const controllable = data.isControllable ?? (data as any).is_controllable ?? true;
    const min = data.minVal ?? (data as any).min_val ?? null;
    const max = data.maxVal ?? (data as any).max_val ?? null;
    const desc = data.description || '';
    const now = new Date().toISOString();

    try {
      const res = await this.client.query(
        `INSERT INTO device_properties (property_key, display_name, data_type, unit, ui_widget_type, is_controllable, min_val, max_val, description, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
         RETURNING *`,
        [key, name, type, unit, widget, controllable, min, max, desc, now]
      );
      const r = res.rows[0];
      return {
        id: r.id,
        propertyKey: r.property_key,
        displayName: r.display_name,
        dataType: r.data_type,
        unit: r.unit,
        uiWidgetType: r.ui_widget_type,
        isControllable: r.is_controllable,
        minVal: r.min_val,
        maxVal: r.max_val,
        description: r.description,
        createdAt: r.created_at,
      };
    } catch (e: any) {
      console.error('[DevicesRepository] createProperty error:', e.message);
      throw new Error('Lỗi thêm thuộc tính vào CSDL PostgreSQL: ' + e.message);
    }
  }

  public async updateProperty(id: number, data: Partial<DevicePropertyEntity>): Promise<DevicePropertyEntity | null> {
    const name = data.displayName || (data as any).display_name;
    const unit = data.unit;
    const widget = data.uiWidgetType || (data as any).ui_widget_type;
    const controllable = data.isControllable ?? (data as any).is_controllable;
    const desc = data.description;

    try {
      const res = await this.client.query(
        `UPDATE device_properties SET
           display_name = COALESCE($1, display_name),
           unit = COALESCE($2, unit),
           ui_widget_type = COALESCE($3, ui_widget_type),
           is_controllable = COALESCE($4, is_controllable),
           description = COALESCE($5, description)
         WHERE id = $6
         RETURNING *`,
        [name, unit, widget, controllable, desc, id]
      );
      if (res.rows.length > 0) {
        const r = res.rows[0];
        return {
          id: r.id,
          propertyKey: r.property_key,
          displayName: r.display_name,
          dataType: r.data_type,
          unit: r.unit,
          uiWidgetType: r.ui_widget_type,
          isControllable: r.is_controllable,
        };
      }
      return null;
    } catch (e: any) {
      console.error('[DevicesRepository] updateProperty error:', e.message);
      throw new Error('Lỗi cập nhật thuộc tính trong CSDL PostgreSQL: ' + e.message);
    }
  }

  public async deleteProperty(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM device_properties WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteProperty error:', e.message);
      return false;
    }
  }

  // ==========================================
  // DEVICE MODELS
  // ==========================================
  public async getDeviceModels(): Promise<DeviceModelEntity[]> {
    try {
      const res = await this.client.query(`
        SELECT dm.*, dg.group_name, dt.type_name
        FROM device_models dm
        LEFT JOIN device_groups dg ON dg.id = dm.group_id
        LEFT JOIN device_types dt ON dt.id = dm.type_id
        ORDER BY dm.id ASC
      `);
      return res.rows.map(r => ({
        id: r.id,
        modelCode: r.model_code,
        modelName: r.model_name,
        groupId: r.group_id,
        typeId: r.type_id,
        firmwareVersionLatest: r.firmware_version_latest,
        hardwareVersion: r.hardware_version,
        supplier: r.supplier,
        imageUrl: r.image_url,
        assignedProperties: typeof r.properties_config === 'string' ? JSON.parse(r.properties_config) : (r.properties_config || []),
        controlCapabilities: typeof r.control_capabilities === 'string' ? JSON.parse(r.control_capabilities) : (r.control_capabilities || []),
        createdAt: r.created_at,
      }));
    } catch (e: any) {
      console.error('[DevicesRepository] getDeviceModels error:', e.message);
      throw new Error('Lỗi truy vấn danh sách khuôn mẫu từ CSDL PostgreSQL: ' + e.message);
    }
  }

  public async getModels(): Promise<DeviceModelEntity[]> {
    return this.getDeviceModels();
  }

  public async createDeviceModel(data: Partial<DeviceModelEntity>): Promise<DeviceModelEntity> {
    const code = data.modelCode || (data as any).model_code || `MODEL_${Date.now()}`;
    const name = data.modelName || (data as any).model_name || 'Mẫu thiết bị mới';
    const groupId = data.groupId || (data as any).group_id || null;
    const typeId = data.typeId || (data as any).type_id || null;
    const fw = data.firmwareVersionLatest || (data as any).firmware_version_latest || 'v1.0.0';
    const hw = data.hardwareVersion || (data as any).hardware_version || 'HW-REV-A';
    const img = data.imageUrl || (data as any).image_url || '';
    const props = data.assignedProperties || (data as any).assigned_properties || [];
    const caps = data.controlCapabilities || (data as any).control_capabilities || [];
    const now = new Date().toISOString();

    try {
      const res = await this.client.query(
        `INSERT INTO device_models (model_code, model_name, group_id, type_id, firmware_version_latest, hardware_version, image_url, properties_config, control_capabilities, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
         RETURNING *`,
        [code, name, groupId, typeId, fw, hw, img, JSON.stringify(props), JSON.stringify(caps), now]
      );
      const r = res.rows[0];
      return {
        id: r.id,
        modelCode: r.model_code,
        modelName: r.model_name,
        groupId: r.group_id,
        typeId: r.type_id,
        firmwareVersionLatest: r.firmware_version_latest,
        hardwareVersion: r.hardware_version,
        imageUrl: r.image_url,
        assignedProperties: typeof r.properties_config === 'string' ? JSON.parse(r.properties_config) : (r.properties_config || []),
        controlCapabilities: typeof r.control_capabilities === 'string' ? JSON.parse(r.control_capabilities) : (r.control_capabilities || []),
        createdAt: r.created_at,
      };
    } catch (e: any) {
      console.error('[DevicesRepository] createDeviceModel error:', e.message);
      throw new Error('Lỗi thêm khuôn mẫu vào CSDL PostgreSQL: ' + e.message);
    }
  }

  public async createModel(data: Partial<DeviceModelEntity>): Promise<DeviceModelEntity> {
    return this.createDeviceModel(data);
  }

  public async updateDeviceModel(id: number, data: Partial<DeviceModelEntity>): Promise<DeviceModelEntity | null> {
    const name = data.modelName || (data as any).model_name;
    const groupId = data.groupId !== undefined ? data.groupId : (data as any).group_id;
    const typeId = data.typeId !== undefined ? data.typeId : (data as any).type_id;
    const fw = data.firmwareVersionLatest || (data as any).firmware_version_latest;
    const hw = data.hardwareVersion || (data as any).hardware_version;
    const img = data.imageUrl || (data as any).image_url;
    const props = data.assignedProperties !== undefined ? data.assignedProperties : (data as any).assigned_properties;

    try {
      const res = await this.client.query(
        `UPDATE device_models SET
           model_name = COALESCE($1, model_name),
           group_id = COALESCE($2, group_id),
           type_id = COALESCE($3, type_id),
           firmware_version_latest = COALESCE($4, firmware_version_latest),
           hardware_version = COALESCE($5, hardware_version),
           image_url = COALESCE($6, image_url),
           properties_config = CASE WHEN $7::text IS NOT NULL THEN $7::jsonb ELSE properties_config END
         WHERE id = $8
         RETURNING *`,
        [name, groupId, typeId, fw, hw, img, props !== undefined ? JSON.stringify(props) : null, id]
      );
      if (res.rows.length > 0) {
        const r = res.rows[0];
        return {
          id: r.id,
          modelCode: r.model_code,
          modelName: r.model_name,
          groupId: r.group_id,
          typeId: r.type_id,
          firmwareVersionLatest: r.firmware_version_latest,
          hardwareVersion: r.hardware_version,
          imageUrl: r.image_url,
          assignedProperties: typeof r.properties_config === 'string' ? JSON.parse(r.properties_config) : (r.properties_config || []),
          controlCapabilities: typeof r.control_capabilities === 'string' ? JSON.parse(r.control_capabilities) : (r.control_capabilities || []),
        };
      }
      return null;
    } catch (e: any) {
      console.error('[DevicesRepository] updateDeviceModel error:', e.message);
      throw new Error('Lỗi cập nhật khuôn mẫu trong CSDL PostgreSQL: ' + e.message);
    }
  }

  public async updateModel(id: number, data: Partial<DeviceModelEntity>): Promise<DeviceModelEntity | null> {
    return this.updateDeviceModel(id, data);
  }

  public async deleteDeviceModel(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM device_models WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteDeviceModel error:', e.message);
      return false;
    }
  }

  public async deleteModel(id: number): Promise<boolean> {
    return this.deleteDeviceModel(id);
  }

  // ==========================================
  // DEVICE INSTANCES (LIVE DEVICES)
  // ==========================================
  public async getDevices(page: number = 1, limit: number = 100, status?: string, search?: string): Promise<{ devices: DeviceInstanceEntity[]; total: number }> {
    try {
      let query = `
        SELECT 
          di.*,
          COALESCE(NULLIF(di.owner_name, 'Chưa gán'), u.full_name, 'Chưa gán') as resolved_owner_name,
          COALESCE(NULLIF(di.owner_phone, '---'), u.phone_number, '---') as resolved_owner_phone,
          COALESCE(di.model_name, m.model_name, inv.model_name, 'AUSTEC-A900') as resolved_model_name,
          COALESCE(di.group_name, 'Chưa phân nhóm') as resolved_group_name,
          m.model_code,
          m.hardware_version as model_hardware_version,
          m.firmware_version_latest as model_firmware_version_latest,
          COALESCE(m.supplier, inv.supplier, 'Austec Smart Factory') as model_supplier,
          m.image_url as model_image_url,
          inv.batch_number,
          inv.production_date,
          inv.mac_address
        FROM device_instances di
        LEFT JOIN users u ON u.id = di.owner_id
        LEFT JOIN device_inventory inv ON inv.hardware_id = di.hardware_id
        LEFT JOIN device_models m ON (m.id = inv.model_id OR m.model_code = di.model_name OR m.model_name = di.model_name)
        WHERE 1=1
      `;
      const params: any[] = [];
      let idx = 1;

      const assignedSql = `(di.owner_id IS NOT NULL OR (di.owner_name IS NOT NULL AND TRIM(di.owner_name) <> '' AND di.owner_name <> 'Chưa gán'))`;
      if (status === 'online') {
        query += ` AND ${assignedSql} AND di.is_online = true`;
      } else if (status === 'offline') {
        query += ` AND ${assignedSql} AND COALESCE(di.is_online, false) = false`;
      } else if (status === 'in_stock') {
        query += ` AND NOT ${assignedSql}`;
      }

      if (search) {
        query += ` AND (LOWER(di.hardware_id) LIKE $${idx} OR LOWER(di.custom_name) LIKE $${idx} OR LOWER(COALESCE(di.owner_name, u.full_name, '')) LIKE $${idx} OR LOWER(COALESCE(di.group_name, '')) LIKE $${idx} OR LOWER(COALESCE(di.model_name, '')) LIKE $${idx})`;
        params.push(`%${search.toLowerCase()}%`);
        idx++;
      }

      const offset = (page - 1) * limit;
      query += ` ORDER BY di.created_at DESC LIMIT $${idx++} OFFSET $${idx++}`;
      params.push(limit, offset);

      const res = await this.client.query(query, params);
      const devices = res.rows.map(r => ({
        id: r.id,
        hwId: r.hardware_id,
        hardwareId: r.hardware_id,
        name: r.custom_name || r.hardware_id,
        customName: r.custom_name || r.hardware_id,
        ownerId: r.owner_id,
        owner: r.resolved_owner_name || 'Chưa gán',
        ownerName: r.resolved_owner_name || 'Chưa gán',
        phone: r.resolved_owner_phone || '---',
        ownerPhone: r.resolved_owner_phone || '---',
        type: r.device_type || 'DOOR',
        deviceType: r.device_type || 'DOOR',
        model: r.resolved_model_name || 'AUSTEC-A900',
        modelName: r.resolved_model_name || 'AUSTEC-A900',
        modelCode: r.model_code || '',
        group: r.resolved_group_name || 'Chưa phân nhóm',
        groupName: r.resolved_group_name || 'Chưa phân nhóm',
        firmwareVersionCurrent: r.firmware_version_current || 'v2.4.1',
        firmwareVersionLatest: r.model_firmware_version_latest || 'v2.4.2',
        hardwareVersion: r.model_hardware_version || 'HW-REV-A',
        supplier: r.model_supplier || 'Austec Smart Factory',
        imageUrl: r.model_image_url || '',
        batchNumber: r.batch_number || '',
        productionDate: r.production_date || '',
        macAddress: r.mac_address || '',
        isOnline: !!r.is_online && Boolean(r.owner_id || (r.resolved_owner_name && r.resolved_owner_name !== 'Chưa gán')),
        status: !(r.owner_id || (r.resolved_owner_name && r.resolved_owner_name !== 'Chưa gán'))
          ? 'in_stock'
          : (r.is_online ? 'online' : 'offline'),
        lastHeartbeat: r.last_heartbeat,
        currentProperties: r.current_properties || {},
        battery: (r.current_properties && r.current_properties.battery_level) || 100,
        openState: (r.current_properties && (r.current_properties.door_state || r.current_properties.state)) || (r.is_online ? 'CLOSED' : 'STOCK'),
        isLocked: !!(r.current_properties && r.current_properties.is_locked),
        signal: -65,
        warranty: r.warranty_end_at || '12/2028',
        warrantyStartAt: r.warranty_start_at,
        warrantyEndAt: r.warranty_end_at || '12/2028',
        ...(() => {
          const exp = computeHardwareExpiry({
            subscriptionType: r.subscription_type,
            subscriptionExpiresAt: r.subscription_expires_at,
            subscriptionStatus: r.subscription_status,
            warrantyEndAt: r.warranty_end_at,
          });
          return {
            subscriptionType: exp.subscriptionType,
            subscriptionExpiresAt: exp.subscriptionExpiresAt ?? undefined,
            subscriptionStatus: exp.subscriptionStatus,
            expiryState: exp.expiryState,
            isPerpetual: exp.isPerpetual,
            isExpired: exp.isExpired,
            isExpiringSoon: exp.isExpiringSoon,
            daysRemaining: exp.daysRemaining,
          };
        })(),
        address: r.address_display || 'Kho tổng Austec',
        addressDisplay: r.address_display || 'Kho tổng Austec',
        lat: r.location_lat != null ? parseFloat(r.location_lat) : 21.028511,
        lng: r.location_lng != null ? parseFloat(r.location_lng) : 105.854167,
        locationLat: r.location_lat != null ? parseFloat(r.location_lat) : 21.028511,
        locationLng: r.location_lng != null ? parseFloat(r.location_lng) : 105.854167,
        createdAt: r.created_at,
      }));

      return { devices, total: devices.length };
    } catch (e: any) {
      console.warn('[DevicesRepository] getDevices error:', e.message);
    }
    return { devices: [], total: 0 };
  }

  /**
   * Danh sách thiết bị sắp hết hạn / đã hết hạn phần cứng kèm thông tin chi tiết chủ sở hữu cho CSKH
   */
  public async getExpiringDevicesForCskh(params: {
    status?: string;
    days?: number;
    search?: string;
  }): Promise<{
    items: any[];
    summary: {
      expiredCount: number;
      expiringSoonCount: number;
      activeLimitedCount: number;
      lifetimeCount: number;
      totalAssigned: number;
    };
  }> {
    const windowDays = Math.max(1, Number(params.days) || EXPIRING_SOON_DAYS);
    const statusFilter = String(params.status || 'ATTENTION').toUpperCase();
    const searchQ = String(params.search || '').trim().toLowerCase();

    try {
      const res = await this.client.query(`
        SELECT di.id,
               di.hardware_id,
               di.custom_name,
               di.device_type,
               di.model_name,
               di.is_online,
               di.last_heartbeat,
               di.address_display,
               di.owner_id,
               di.owner_name,
               di.owner_phone,
               di.warranty_start_at,
               di.warranty_end_at,
               di.subscription_type,
               di.subscription_expires_at,
               di.subscription_status,
               di.created_at,
               u.id AS user_id,
               u.full_name AS user_full_name,
               u.email AS user_email,
               u.phone_number AS user_phone,
               u.address AS user_address,
               u.province AS user_province,
               u.avatar_url AS user_avatar
        FROM device_instances di
        LEFT JOIN LATERAL (
          SELECT id, full_name, email, phone_number, address, province, avatar_url
          FROM users u
          WHERE u.id = di.owner_id
             OR (di.owner_id IS NOT NULL AND LOWER(u.email) = LOWER(di.owner_id))
             OR (di.owner_phone IS NOT NULL AND di.owner_phone != '---' AND di.owner_phone != ''
                 AND REPLACE(REPLACE(u.phone_number, ' ', ''), '.', '') = REPLACE(REPLACE(di.owner_phone, ' ', ''), '.', ''))
          ORDER BY (u.id = di.owner_id) DESC,
                   (di.owner_id IS NOT NULL AND LOWER(u.email) = LOWER(di.owner_id)) DESC
          LIMIT 1
        ) u ON TRUE
        WHERE (di.owner_id IS NOT NULL AND di.owner_id != '')
           OR (di.owner_name IS NOT NULL AND di.owner_name != 'Chưa gán' AND di.owner_name != '')
        ORDER BY di.created_at DESC
      `);

      let expiredCount = 0;
      let expiringSoonCount = 0;
      let activeLimitedCount = 0;
      let lifetimeCount = 0;

      const allMapped = res.rows.map((r: any) => {
        const exp = computeHardwareExpiry({
          subscriptionType: r.subscription_type,
          subscriptionExpiresAt: r.subscription_expires_at,
          subscriptionStatus: r.subscription_status,
          warrantyEndAt: r.warranty_end_at,
        });
        const isWithinCustomDays =
          !exp.isPerpetual && !exp.isExpired && exp.daysRemaining !== null && exp.daysRemaining <= windowDays;
        const effectiveState = exp.isPerpetual
          ? 'LIFETIME'
          : exp.isExpired
            ? 'EXPIRED'
            : isWithinCustomDays
              ? 'EXPIRING_SOON'
              : 'ACTIVE';

        if (effectiveState === 'EXPIRED') expiredCount++;
        else if (effectiveState === 'EXPIRING_SOON') expiringSoonCount++;
        else if (effectiveState === 'LIFETIME') lifetimeCount++;
        else activeLimitedCount++;

        return {
          id: r.id,
          hardwareId: r.hardware_id,
          deviceName: r.custom_name || r.model_name || r.hardware_id,
          deviceType: r.device_type || 'Thiết bị Austec',
          modelName: r.model_name || 'Austec Smart Device',
          isOnline: Boolean(r.is_online),
          lastHeartbeat: r.last_heartbeat || null,
          addressDisplay: r.address_display || r.user_address || '',
          ownerId: r.user_id || r.owner_id || null,
          ownerName: r.user_full_name || r.owner_name || 'Khách hàng',
          ownerPhone: r.user_phone || (r.owner_phone && r.owner_phone !== '---' ? r.owner_phone : '') || '',
          ownerEmail: r.user_email || '',
          ownerAddress: [r.user_address, r.user_province].filter(Boolean).join(', ') || r.address_display || '',
          ownerAvatar: r.user_avatar || null,
          warrantyEndAt: r.warranty_end_at || null,
          subscriptionType: exp.subscriptionType,
          subscriptionExpiresAt: exp.subscriptionExpiresAt,
          subscriptionStatus: exp.subscriptionStatus,
          expiryState: effectiveState,
          isPerpetual: exp.isPerpetual,
          isExpired: exp.isExpired,
          isExpiringSoon: isWithinCustomDays,
          daysRemaining: exp.daysRemaining,
          createdAt: r.created_at || null,
        };
      });

      let filtered = allMapped.filter((item: any) => {
        if (statusFilter === 'EXPIRED') return item.expiryState === 'EXPIRED';
        if (statusFilter === 'EXPIRING_SOON') return item.expiryState === 'EXPIRING_SOON';
        if (statusFilter === 'ATTENTION') return item.expiryState === 'EXPIRED' || item.expiryState === 'EXPIRING_SOON';
        if (statusFilter === 'LIMITED') return !item.isPerpetual;
        return true;
      });

      if (searchQ) {
        filtered = filtered.filter((item: any) =>
          [
            item.hardwareId,
            item.deviceName,
            item.deviceType,
            item.ownerName,
            item.ownerPhone,
            item.ownerEmail,
            item.ownerAddress,
          ]
            .join(' ')
            .toLowerCase()
            .includes(searchQ)
        );
      }

      filtered.sort((a: any, b: any) => {
        const da = a.daysRemaining === null ? 999999 : a.daysRemaining;
        const db = b.daysRemaining === null ? 999999 : b.daysRemaining;
        return da - db;
      });

      return {
        items: filtered,
        summary: {
          expiredCount,
          expiringSoonCount,
          activeLimitedCount,
          lifetimeCount,
          totalAssigned: allMapped.length,
        },
      };
    } catch (e: any) {
      console.warn('[DevicesRepository] getExpiringDevicesForCskh error:', e.message);
      return {
        items: [],
        summary: { expiredCount: 0, expiringSoonCount: 0, activeLimitedCount: 0, lifetimeCount: 0, totalAssigned: 0 },
      };
    }
  }

  public async createDevice(data: any): Promise<any> {
    const hwId = (data.hwId || data.hardwareId || `AT-${Date.now()}`).trim();
    const name = data.name || data.customName || `Thiết bị ${hwId}`;
    const model = data.model || data.modelName || 'AUSTEC-A900';
    const type = data.type || data.deviceType || 'DOOR';
    const group = data.group || data.groupName || 'Chưa phân nhóm';
    const owner = data.owner || data.ownerName || 'Chưa gán';
    const phone = data.phone || data.ownerPhone || '---';
    const warranty = data.warranty || data.warrantyEndAt || '12/2028';
    const address = data.address || data.addressDisplay || 'Kho tổng Austec';
    const subType = data.subscriptionType || 'LIMITED';
    const subExpires = data.subscriptionExpiresAt || '2028-12-31T00:00:00.000Z';
    const subStatus = data.subscriptionStatus || 'ACTIVE';
    const id = data.id || `dev_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
    const now = new Date().toISOString();

    const finalLat = (data.lat != null && !isNaN(Number(data.lat))) ? Number(data.lat) : ((data.latitude != null && !isNaN(Number(data.latitude))) ? Number(data.latitude) : 21.028511);
    const finalLng = (data.lng != null && !isNaN(Number(data.lng))) ? Number(data.lng) : ((data.longitude != null && !isNaN(Number(data.longitude))) ? Number(data.longitude) : 105.854167);

    const batchNumber = data.batchNumber || data.batch_number || '';
    const macAddress = data.macAddress || data.mac_address || '';
    const productionDate = data.productionDate || data.production_date || '';

    try {
      // 1. Insert into device_inventory
      await this.client.query(
        `INSERT INTO device_inventory (hardware_id, model_name, device_type, batch_number, mac_address, production_date, supplier, status, created_at)
         VALUES ($1, $2, $3, $4, $5, $6, 'Austec Smart Factory', 'IN_WAREHOUSE', NOW())
         ON CONFLICT (hardware_id) DO UPDATE SET
           model_name = EXCLUDED.model_name,
           device_type = EXCLUDED.device_type,
           batch_number = COALESCE(NULLIF(EXCLUDED.batch_number, ''), device_inventory.batch_number),
           mac_address = COALESCE(NULLIF(EXCLUDED.mac_address, ''), device_inventory.mac_address),
           production_date = COALESCE(NULLIF(EXCLUDED.production_date, ''), device_inventory.production_date)`,
        [hwId, model, type, batchNumber, macAddress, productionDate]
      );

      // 2. Insert into device_instances
      const res = await this.client.query(
        `INSERT INTO device_instances (
           id, hardware_id, custom_name, device_type, is_online, address_display,
           model_name, group_name, owner_name, owner_phone,
           warranty_start_at, warranty_end_at, subscription_type, subscription_expires_at, subscription_status, created_at,
           location_lat, location_lng
         ) VALUES ($1, $2, $3, $4, false, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17)
         ON CONFLICT (hardware_id) DO UPDATE SET
           custom_name = EXCLUDED.custom_name,
           device_type = EXCLUDED.device_type,
           address_display = EXCLUDED.address_display,
           model_name = EXCLUDED.model_name,
           group_name = EXCLUDED.group_name,
           owner_name = EXCLUDED.owner_name,
           owner_phone = EXCLUDED.owner_phone,
           warranty_end_at = EXCLUDED.warranty_end_at,
           subscription_type = EXCLUDED.subscription_type,
           subscription_expires_at = EXCLUDED.subscription_expires_at,
           subscription_status = EXCLUDED.subscription_status,
           location_lat = COALESCE(EXCLUDED.location_lat, device_instances.location_lat),
           location_lng = COALESCE(EXCLUDED.location_lng, device_instances.location_lng)
         RETURNING *`,
        [id, hwId, name, type, address, model, group, owner, phone, now, warranty, subType, subExpires, subStatus, now, finalLat, finalLng]
      );
      const r = res.rows[0];
      return {
        id: r.id,
        hwId: r.hardware_id,
        hardwareId: r.hardware_id,
        name: r.custom_name,
        customName: r.custom_name,
        model: r.model_name || model,
        modelName: r.model_name || model,
        group: r.group_name || group,
        groupName: r.group_name || group,
        type: r.device_type,
        deviceType: r.device_type,
        owner: r.owner_name || owner,
        ownerName: r.owner_name || owner,
        phone: r.owner_phone || phone,
        ownerPhone: r.owner_phone || phone,
        status: (r.owner_name && r.owner_name !== 'Chưa gán') ? 'offline' : 'in_stock',
        isOnline: false,
        battery: 100,
        openState: 'STOCK',
        isLocked: false,
        signal: 0,
        warranty: r.warranty_end_at,
        warrantyEndAt: r.warranty_end_at,
        address: r.address_display,
        addressDisplay: r.address_display,
        subscriptionType: r.subscription_type,
        subscriptionExpiresAt: r.subscription_expires_at,
        subscriptionStatus: r.subscription_status,
        batchNumber: batchNumber,
        macAddress: macAddress,
        productionDate: productionDate,
        createdAt: r.created_at,
      };
    } catch (e: any) {
      console.warn('[DevicesRepository] createDevice error:', e.message);
      throw e;
    }
  }

  public async createDevicesBatch(items: any[]): Promise<{ count: number; devices: any[] }> {
    const created: any[] = [];
    for (const item of items) {
      try {
        const dev = await this.createDevice(item);
        created.push(dev);
      } catch (err: any) {
        console.warn(`[DevicesRepository] createDevicesBatch item error (${item.hwId || item.hardwareId}):`, err.message);
      }
    }
    return { count: created.length, devices: created };
  }

  public async updateDevice(hardwareId: string, data: any): Promise<any> {
    const hwId = hardwareId.trim();
    const name = data.name || data.customName;
    const model = data.model || data.modelName;
    const type = data.type || data.deviceType;
    const group = data.group || data.groupName;
    const owner = data.owner || data.ownerName;
    const phone = data.phone || data.ownerPhone;
    const address = data.address || data.addressDisplay;
    const warranty = data.warranty || data.warrantyEndAt;
    const subType = data.subscriptionType;
    const subExpires = data.subscriptionExpiresAt;
    const subStatus = data.subscriptionStatus;

    const lat = data.lat != null ? Number(data.lat) : (data.locationLat != null ? Number(data.locationLat) : null);
    const lng = data.lng != null ? Number(data.lng) : (data.locationLng != null ? Number(data.locationLng) : null);

    try {
      if (model || type) {
        await this.client.query(
          `UPDATE device_inventory SET
             model_name = COALESCE($1, model_name),
             device_type = COALESCE($2, device_type)
           WHERE hardware_id = $3`,
          [model, type, hwId]
        );
      }

      const res = await this.client.query(
        `UPDATE device_instances SET
           custom_name = COALESCE($1, custom_name),
           device_type = COALESCE($2, device_type),
           address_display = COALESCE($3, address_display),
           warranty_end_at = COALESCE($4, warranty_end_at),
           subscription_type = COALESCE($5, subscription_type),
           subscription_expires_at = COALESCE($6, subscription_expires_at),
           subscription_status = COALESCE($7, subscription_status),
           model_name = COALESCE($8, model_name),
           group_name = COALESCE($9, group_name),
           owner_name = COALESCE($10, owner_name),
           owner_phone = COALESCE($11, owner_phone),
           location_lat = COALESCE($12, location_lat),
           location_lng = COALESCE($13, location_lng)
         WHERE hardware_id = $14
         RETURNING *`,
        [name, type, address, warranty, subType, subExpires, subStatus, model, group, owner, phone, lat, lng, hwId]
      );

      if (res.rows.length === 0) {
        throw new Error(`Không tìm thấy thiết bị với Hardware ID: ${hwId}`);
      }

      const r = res.rows[0];
      return {
        id: r.id,
        hwId: r.hardware_id,
        hardwareId: r.hardware_id,
        name: r.custom_name,
        customName: r.custom_name,
        model: r.model_name || model || 'AUSTEC-A900',
        modelName: r.model_name || model || 'AUSTEC-A900',
        type: r.device_type,
        deviceType: r.device_type,
        group: r.group_name || group || 'Chưa phân nhóm',
        groupName: r.group_name || group || 'Chưa phân nhóm',
        owner: r.owner_name || owner || 'Chưa gán',
        ownerName: r.owner_name || owner || 'Chưa gán',
        phone: r.owner_phone || phone || '---',
        ownerPhone: r.owner_phone || phone || '---',
        status: !(r.owner_id || (r.owner_name && r.owner_name !== 'Chưa gán'))
          ? 'in_stock'
          : (r.is_online ? 'online' : 'offline'),
        isOnline: !!r.is_online && Boolean(r.owner_id || (r.owner_name && r.owner_name !== 'Chưa gán')),
        battery: 100,
        openState: r.is_online ? 'CLOSED' : 'STOCK',
        isLocked: false,
        signal: -65,
        warranty: r.warranty_end_at,
        warrantyEndAt: r.warranty_end_at,
        address: r.address_display,
        addressDisplay: r.address_display,
        subscriptionType: r.subscription_type,
        subscriptionExpiresAt: r.subscription_expires_at,
        subscriptionStatus: r.subscription_status,
        createdAt: r.created_at,
      };
    } catch (e: any) {
      console.warn('[DevicesRepository] updateDevice error:', e.message);
      throw e;
    }
  }

  public async revokeDeviceOwnership(hardwareId: string): Promise<any | null> {
    try {
      const hwId = hardwareId.trim();
      await this.client.query('DELETE FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      await this.client.query('DELETE FROM device_rf_remotes WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      await this.client.query('DELETE FROM device_ownership_transfers WHERE LOWER(hardware_id) = LOWER($1)', [hwId]).catch(() => {});

      const updRes = await this.client.query(
        `UPDATE device_instances
         SET owner_id = NULL,
             owner_name = 'Chưa gán',
             owner_phone = '---',
             address_display = 'Kho tổng Austec',
             is_online = false,
             last_heartbeat = NULL,
             current_properties = '{}'::jsonb
         WHERE LOWER(hardware_id) = LOWER($1)
         RETURNING *`,
        [hwId]
      );

      await this.client.query(
        `UPDATE device_inventory
         SET status = 'IN_WAREHOUSE'
         WHERE LOWER(hardware_id) = LOWER($1)`,
        [hwId]
      );

      const r = updRes.rows?.[0];
      if (!r) return null;
      return {
        id: r.id,
        hwId: r.hardware_id,
        hardwareId: r.hardware_id,
        name: r.custom_name || r.hardware_id,
        customName: r.custom_name || r.hardware_id,
        ownerId: null,
        owner: 'Chưa gán',
        ownerName: 'Chưa gán',
        phone: '---',
        ownerPhone: '---',
        address: 'Kho tổng Austec',
        addressDisplay: 'Kho tổng Austec',
        status: 'in_stock',
        isOnline: false,
        lastHeartbeat: null,
        warranty: r.warranty_end_at,
        warrantyEndAt: r.warranty_end_at,
        subscriptionType: r.subscription_type,
        subscriptionStatus: r.subscription_status,
      };
    } catch (e: any) {
      console.warn('[DevicesRepository] revokeDeviceOwnership error:', e.message);
      throw e;
    }
  }

  public async deleteDevice(hardwareId: string): Promise<boolean> {
    try {
      const hwId = hardwareId.trim();
      await this.client.query('DELETE FROM device_permissions WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      await this.client.query('DELETE FROM device_rf_remotes WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      await this.client.query('DELETE FROM device_ownership_transfers WHERE LOWER(hardware_id) = LOWER($1)', [hwId]).catch(() => {});
      await this.client.query('DELETE FROM device_instances WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      await this.client.query('DELETE FROM device_inventory WHERE LOWER(hardware_id) = LOWER($1)', [hwId]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteDevice error:', e.message);
      return false;
    }
  }

  // ==========================================
  // RF REMOTES
  // ==========================================
  public async getRfRemotes(hardwareId?: string): Promise<any[]> {
    try {
      let query = 'SELECT * FROM device_rf_remotes WHERE 1=1';
      const params: any[] = [];
      if (hardwareId) {
        query += ' AND hardware_id = $1';
        params.push(hardwareId);
      }
      query += ' ORDER BY id ASC';
      const res = await this.client.query(query, params);
      return res.rows.map(r => ({
        id: r.id,
        hardwareId: r.hardware_id,
        remoteCode: r.remote_code,
        remoteName: r.remote_name,
        pairedAt: r.paired_at,
        isBlocked: r.is_blocked,
      }));
    } catch (e: any) {
      console.warn('[DevicesRepository] getRfRemotes error:', e.message);
      return [];
    }
  }

  public async addRfRemote(data: any): Promise<any> {
    try {
      const res = await this.client.query(
        `INSERT INTO device_rf_remotes (hardware_id, remote_code, remote_name, paired_at, is_blocked)
         VALUES ($1, $2, $3, $4, false)
         RETURNING *`,
        [data.hardwareId, data.remoteCode || `RF-${Date.now()}`, data.remoteName || 'Remote mới', new Date().toISOString()]
      );
      return res.rows[0];
    } catch (e: any) {
      console.warn('[DevicesRepository] addRfRemote error:', e.message);
      return data;
    }
  }

  public async deleteRfRemote(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM device_rf_remotes WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteRfRemote error:', e.message);
      return false;
    }
  }

  public async toggleBlockRfRemote(id: number): Promise<boolean> {
    try {
      const res = await this.client.query(
        'UPDATE device_rf_remotes SET is_blocked = NOT is_blocked WHERE id = $1 RETURNING is_blocked',
        [id]
      );
      return res.rows[0]?.is_blocked ?? false;
    } catch (e: any) {
      console.warn('[DevicesRepository] toggleBlockRfRemote error:', e.message);
      return false;
    }
  }

  // ==========================================
  // FIRMWARE & OTA
  // ==========================================
  public async getFirmwareReleases(modelCode?: string): Promise<any[]> {
    try {
      let query = 'SELECT * FROM firmware_releases';
      const params: any[] = [];
      if (modelCode) {
        query += ' WHERE model_code = $1';
        params.push(modelCode);
      }
      query += ' ORDER BY id DESC';
      const res = await this.client.query(query, params);
      return res.rows.map(r => ({
        id: r.id,
        version: r.version,
        modelCode: r.model_code,
        binaryFilename: r.binary_filename,
        binaryUrl: r.binary_url,
        fileSizeBytes: r.file_size_bytes,
        sha256Checksum: r.sha256_checksum,
        releaseType: r.release_type,
        isActive: r.is_active,
        changelog: r.changelog,
        releasedBy: r.released_by,
        createdAt: r.created_at,
      }));
    } catch (e: any) {
      console.warn('[DevicesRepository] getFirmwareReleases error:', e.message);
      return [];
    }
  }

  public async createFirmwareRelease(data: any): Promise<any> {
    const version = data.version;
    const modelCode = data.modelCode || data.model_code || 'DOOR_GERMAN_ALU';
    const binaryFilename = data.binaryFilename || data.binary_filename || `firmware_${version}.bin`;
    const binaryUrl = data.binaryUrl || data.binary_url || `http://localhost:4000/firmware/${binaryFilename}`;
    const fileSizeBytes = data.fileSizeBytes || data.file_size_bytes || 1600000;
    const sha256Checksum = data.sha256Checksum || data.sha256_checksum || 'sha256-verified-release';
    const releaseType = data.releaseType || data.release_type || 'STABLE';
    const changelog = data.changelog || 'Cập nhật tính năng & vá lỗi';
    const releasedBy = data.releasedBy || data.released_by || 'ADMIN';

    const res = await this.client.query(
      `INSERT INTO firmware_releases (version, model_code, binary_filename, binary_url, file_size_bytes, sha256_checksum, release_type, is_active, changelog, released_by, created_at)
       VALUES ($1, $2, $3, $4, $5, $6, $7, true, $8, $9, $10)
       RETURNING *`,
      [version, modelCode, binaryFilename, binaryUrl, fileSizeBytes, sha256Checksum, releaseType, changelog, releasedBy, new Date().toISOString()]
    );
    return res.rows[0];
  }

  public async deleteFirmwareRelease(id: number): Promise<boolean> {
    try {
      await this.client.query('DELETE FROM firmware_releases WHERE id = $1', [id]);
      return true;
    } catch (e: any) {
      console.warn('[DevicesRepository] deleteFirmwareRelease error:', e.message);
      return false;
    }
  }

  public async getOtaCampaigns(): Promise<any[]> {
    try {
      const res = await this.client.query('SELECT * FROM ota_campaigns ORDER BY id DESC');
      return res.rows.map(r => ({
        id: r.id,
        campaignName: r.campaign_name,
        targetModel: r.target_model,
        targetVersion: r.target_version,
        rolloutType: r.rollout_type,
        status: r.status,
        totalDevices: r.total_devices,
        successCount: r.success_count,
        failedCount: r.failed_count,
        inProgressCount: r.in_progress_count,
        startedAt: r.started_at,
        completedAt: r.completed_at,
      }));
    } catch (e: any) {
      console.warn('[DevicesRepository] getOtaCampaigns error:', e.message);
      return [];
    }
  }

  public async getOtaCampaignDetails(campaignId: number): Promise<any> {
    try {
      const campRes = await this.client.query('SELECT * FROM ota_campaigns WHERE id = $1', [campaignId]);
      if (campRes.rows.length === 0) return null;
      const camp = campRes.rows[0];
      const recRes = await this.client.query('SELECT * FROM ota_device_records WHERE campaign_id = $1 ORDER BY id ASC', [campaignId]);
      return {
        campaign: {
          id: camp.id,
          campaignName: camp.campaign_name,
          targetModel: camp.target_model,
          targetVersion: camp.target_version,
          rolloutType: camp.rollout_type,
          status: camp.status,
          totalDevices: camp.total_devices,
          successCount: camp.success_count,
          failedCount: camp.failed_count,
          inProgressCount: camp.in_progress_count,
          startedAt: camp.started_at,
          completedAt: camp.completed_at,
        },
        records: recRes.rows.map(r => ({
          id: r.id,
          campaignId: r.campaign_id,
          hardwareId: r.hardware_id,
          customerName: r.customer_name,
          currentVersion: r.current_version,
          targetVersion: r.target_version,
          status: r.status,
          progressPct: r.progress_pct,
          lastAttemptAt: r.last_attempt_at,
          errorReason: r.error_reason,
          retryCount: r.retry_count,
        })),
      };
    } catch (e: any) {
      console.warn('[DevicesRepository] getOtaCampaignDetails error:', e.message);
      return null;
    }
  }

  public async createOtaCampaign(data: any): Promise<any> {
    const targetModel = String(data.targetModel || '').trim();
    const targetVersion = String(data.targetVersion || '').trim();
    if (!targetVersion) {
      throw new Error('Thiếu phiên bản firmware đích (targetVersion).');
    }

    // Truy vấn đúng thiết bị thực tế trong device_instances (KHÔNG sinh thiết bị mẫu giả!)
    const devRes = targetModel
      ? await this.client.query(
          `SELECT di.hardware_id, di.firmware_version_current AS firmware_version,
                  COALESCE(u.full_name, di.owner_name, 'Chưa gán') AS full_name
           FROM device_instances di
           LEFT JOIN users u ON di.owner_id = u.id
           WHERE LOWER(COALESCE(di.model_name, '')) LIKE LOWER($1)
              OR LOWER(COALESCE(di.device_type, '')) LIKE LOWER($1)`,
          [`%${targetModel}%`]
        )
      : await this.client.query(
          `SELECT di.hardware_id, di.firmware_version_current AS firmware_version,
                  COALESCE(u.full_name, di.owner_name, 'Chưa gán') AS full_name
           FROM device_instances di
           LEFT JOIN users u ON di.owner_id = u.id`
        );

    const matchedDevices = devRes.rows || [];
    if (matchedDevices.length === 0) {
      throw new Error(`Không tìm thấy thiết bị thực tế nào khớp model "${targetModel || 'Tất cả'}" để triển khai OTA.`);
    }

    const nowIso = new Date().toISOString();
    return await this.client.transaction(async (client) => {
      const campRes = await client.query(
        `INSERT INTO ota_campaigns (campaign_name, target_model, target_version, rollout_type, status, total_devices, success_count, failed_count, in_progress_count, started_at)
         VALUES ($1, $2, $3, $4, 'PENDING', $5, 0, 0, 0, $6)
         RETURNING *`,
        [
          data.name || `Chiến dịch nạp ${targetVersion} cho ${targetModel || 'Tất cả'}`,
          targetModel || 'ALL',
          targetVersion,
          data.rolloutType || 'ALL',
          matchedDevices.length,
          nowIso,
        ]
      );
      const camp = campRes.rows[0];
      for (const d of matchedDevices) {
        await client.query(
          `INSERT INTO ota_device_records (campaign_id, hardware_id, customer_name, current_version, target_version, status, progress_pct, last_attempt_at)
           VALUES ($1, $2, $3, $4, $5, 'QUEUED', 0, $6)`,
          [camp.id, d.hardware_id, d.full_name || 'Khách hàng Austec', d.firmware_version || 'v1.0.0', targetVersion, nowIso]
        );
      }
      return camp;
    });
  }

  public async retryOtaDeviceRecord(recordId: number): Promise<any> {
    const res = await this.client.query(
      `UPDATE ota_device_records 
       SET status = 'DOWNLOADING', progress_pct = 25, retry_count = retry_count + 1, error_reason = NULL, last_attempt_at = $1
       WHERE id = $2
       RETURNING *`,
      [new Date().toISOString(), recordId]
    );
    return res.rows[0];
  }

  public async getInstallationGuides(): Promise<any[]> {
    try {
      const res = await this.client.query('SELECT * FROM installation_guides ORDER BY id ASC');
      if (res.rows && res.rows.length > 0) {
        return res.rows.map(r => ({
          id: r.id,
          modelCode: r.model_code,
          productName: r.product_name,
          title: r.title,
          videoUrl: r.video_url,
          videoDuration: r.video_duration,
          resetPinDesc: r.reset_pin_desc,
          resetHoldSeconds: r.reset_hold_seconds,
          wiringDiagramUrl: r.wiring_diagram_url,
          steps: typeof r.steps === 'string' ? JSON.parse(r.steps) : r.steps,
          faqs: typeof r.faqs === 'string' ? JSON.parse(r.faqs) : r.faqs,
          updatedAt: r.updated_at,
        }));
      }
      return [];
    } catch (e: any) {
      console.warn('[DevicesRepository] getInstallationGuides error:', e.message);
      return [];
    }
  }

  public async upsertInstallationGuide(data: any): Promise<any> {
    try {
      const res = await this.client.query(
        `INSERT INTO installation_guides (model_code, product_name, title, video_url, video_duration, reset_pin_desc, reset_hold_seconds, wiring_diagram_url, steps, faqs, updated_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
         ON CONFLICT (model_code) DO UPDATE SET
           product_name = EXCLUDED.product_name,
           title = EXCLUDED.title,
           video_url = EXCLUDED.video_url,
           video_duration = EXCLUDED.video_duration,
           reset_pin_desc = EXCLUDED.reset_pin_desc,
           reset_hold_seconds = EXCLUDED.reset_hold_seconds,
           wiring_diagram_url = EXCLUDED.wiring_diagram_url,
           steps = EXCLUDED.steps,
           faqs = EXCLUDED.faqs,
           updated_at = EXCLUDED.updated_at
         RETURNING *`,
        [
          data.modelCode,
          data.productName,
          data.title,
          data.videoUrl,
          data.videoDuration || '04:00',
          data.resetPinDesc,
          data.resetHoldSeconds || 10,
          data.wiringDiagramUrl || '',
          JSON.stringify(data.steps || []),
          JSON.stringify(data.faqs || []),
          new Date().toISOString(),
        ]
      );
      return res.rows[0];
    } catch (e: any) {
      console.warn('[DevicesRepository] upsertInstallationGuide error:', e.message);
      return null;
    }
  }
}
