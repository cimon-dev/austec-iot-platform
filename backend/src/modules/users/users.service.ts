import crypto from 'crypto';
import bcrypt from 'bcryptjs';
import { UsersRepository } from './users.repository.js';
import { LoginDto, RegisterDto, CreateStaffDto, CreateCustomerDto } from './dto/user.dto.js';
import { AuthService, TokenAudience } from '../../services/auth.service.js';
import { GoogleAuthService } from '../../services/google-auth.service.js';
import { AppleAuthService } from '../../services/apple-auth.service.js';
import { OtpChannel, VerificationService } from '../../services/verification.service.js';
import { AdminPortalStatus, UserEntity } from './entities/user.entity.js';
import { UnifiedUser } from '../../app.js';

const BCRYPT_ROUNDS = 10;
const MIN_NEW_PASSWORD_LENGTH = 8;

export class UsersService {
  constructor(private repo: UsersRepository) {}

  public async findByIdAsync(userId: string) {
    return this.repo.findByIdAsync(userId);
  }

  public resolveAdminPortalStatus(userRecord: UserEntity): AdminPortalStatus {
    if (
      userRecord.adminPortalStatus &&
      ['NONE', 'PENDING', 'APPROVED', 'REJECTED'].includes(userRecord.adminPortalStatus)
    ) {
      if (
        (userRecord.role === 'ADMIN' || userRecord.role === 'CSKH') &&
        userRecord.adminPortalStatus === 'NONE'
      ) {
        return userRecord.approvalStatus === 'PENDING'
          ? 'PENDING'
          : userRecord.approvalStatus === 'REJECTED'
          ? 'REJECTED'
          : 'APPROVED';
      }
      return userRecord.adminPortalStatus;
    }
    if (userRecord.role === 'ADMIN' || userRecord.role === 'CSKH') {
      if (userRecord.approvalStatus === 'PENDING') return 'PENDING';
      if (userRecord.approvalStatus === 'REJECTED') return 'REJECTED';
      return 'APPROVED';
    }
    return 'NONE';
  }

  public buildUserPayload(userRecord: UserEntity) {
    return {
      id: userRecord.id,
      email: userRecord.email,
      phoneNumber: userRecord.phoneNumber,
      role: userRecord.role,
      fullName: userRecord.fullName,
      address: userRecord.address,
      province: userRecord.province,
      avatarUrl: userRecord.avatarUrl,
      company: userRecord.company,
      department: userRecord.department,
      empID: userRecord.empID,
      googleLinked: Boolean(userRecord.googleId),
      appleLinked: Boolean(userRecord.appleId),
      hasPassword: userRecord.hasPassword !== false && Boolean(userRecord.password),
      emailVerified: Boolean(userRecord.emailVerified),
      phoneVerified: Boolean(userRecord.phoneVerified),
      approvalStatus: userRecord.approvalStatus || 'APPROVED',
      adminPortalStatus: this.resolveAdminPortalStatus(userRecord),
    };
  }

  private async verifyPasswordStrict(
    userRecord: UserEntity,
    plainPassword: string
  ): Promise<boolean> {
    if (!plainPassword || !userRecord.password) {
      return false;
    }

    // Chỉ chấp nhận mật khẩu đã băm bằng bcrypt ($2a/$2b/$2y) — tuyệt đối không so sánh plaintext
    if (!userRecord.password.startsWith('$2')) {
      return false;
    }
    return bcrypt.compare(plainPassword, userRecord.password);
  }

  public async login(dto: LoginDto) {
    const targetInput = (dto.identifier || dto.email || dto.phone || dto.phoneNumber || '')
      .trim()
      .toLowerCase();
    const cleanPhone = targetInput.replace(/[\s.-]/g, '');

    if (!targetInput) {
      throw new Error('Vui lòng nhập Email hoặc Số điện thoại.');
    }
    if (!dto.password || !dto.password.trim()) {
      throw new Error('Vui lòng nhập mật khẩu.');
    }

    const userRecord = await this.repo.findUserForAuthAsync(targetInput, cleanPhone);
    if (!userRecord) {
      throw new Error('Tài khoản hoặc mật khẩu không chính xác.');
    }

    if (!userRecord.password || userRecord.hasPassword === false) {
      throw new Error('Tài khoản hoặc mật khẩu không chính xác. Nếu bạn đăng ký bằng Google hoặc Apple, vui lòng dùng nút đăng nhập tương ứng.');
    }

    const isMatched = await this.verifyPasswordStrict(userRecord, dto.password);
    if (!isMatched) {
      throw new Error('Tài khoản hoặc mật khẩu không chính xác.');
    }

    const adminStatus = this.resolveAdminPortalStatus(userRecord);

    if (dto.portal === 'admin') {
      if (adminStatus === 'PENDING') {
        return {
          pendingApproval: true,
          require2FA: false,
          user: this.buildUserPayload(userRecord),
          message:
            'Tài khoản của bạn đã gửi yêu cầu truy cập Cổng Quản Trị (CSKH) và đang chờ Quản trị viên phê duyệt.',
        };
      }
      if (adminStatus === 'REJECTED') {
        throw new Error('Yêu cầu cấp quyền Cổng Quản Trị của tài khoản này đã bị Quản trị viên từ chối.');
      }
      if (!userRecord.isActive) {
        throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ quản trị viên.');
      }
      // User (CUSTOMER) lỡ đăng nhập vào /admin -> tự động gửi yêu cầu nâng quyền CSKH chờ Admin duyệt
      if (adminStatus === 'NONE' || userRecord.role === 'CUSTOMER') {
        const updated = (await this.repo.requestAdminPortalAccess(userRecord.id)) || userRecord;
        return {
          pendingApproval: true,
          require2FA: false,
          user: this.buildUserPayload(updated),
          message:
            'Đã gửi yêu cầu cấp quyền truy cập Cổng Quản Trị (CSKH) cho tài khoản của bạn. Vui lòng chờ Quản trị viên phê duyệt — trong thời gian chờ bạn vẫn sử dụng tài khoản Nhà thông minh bình thường.',
        };
      }

      // Bắt buộc xác thực bước 2 (2FA OTP qua Gmail hoặc Zalo) cho TẤT CẢ tài khoản đăng nhập Cổng Quản Trị (ADMIN & CSKH)
      const preAuthToken = AuthService.signPreAuthToken({
        id: userRecord.id,
        email: userRecord.email,
        role: userRecord.role,
      });
      const channels = VerificationService.getAvailableChannels(userRecord);
      return {
        require2FA: true,
        preAuthToken,
        channels,
        user: this.buildUserPayload(userRecord),
        message: 'Mật khẩu hợp lệ. Vui lòng chọn kênh Gmail hoặc Zalo để nhận mã OTP 2FA.',
      };
    }

    // Luồng User (Web Customer / Mobile App): cấp phiên aud='customer' (KHÔNG gọi được API Cổng Quản Trị)
    if (userRecord.approvalStatus === 'PENDING') {
      throw new Error('Tài khoản của bạn đang chờ Quản trị viên phê duyệt.');
    }
    if (userRecord.approvalStatus === 'REJECTED') {
      throw new Error('Yêu cầu đăng ký tài khoản của bạn đã bị Quản trị viên từ chối.');
    }
    if (!userRecord.isActive) {
      throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ quản trị viên.');
    }

    const payload = this.buildUserPayload(userRecord);
    const token = AuthService.signToken(payload as any, {
      audience: 'customer',
      tokenVersion: userRecord.tokenVersion || 0,
    });
    return { token, user: payload, require2FA: false };
  }

  public async verifyAdminLogin2FA(preAuthToken: string, code: string, challengeId?: string) {
    const preAuth = AuthService.verifyPreAuthToken(preAuthToken);
    if (!preAuth) {
      throw new Error('Phiên xác thực 2FA không hợp lệ hoặc đã hết hạn. Vui lòng đăng nhập lại.');
    }

    await VerificationService.verifyOtp({
      userId: preAuth.userId,
      purpose: 'ADMIN_LOGIN_2FA',
      code,
      challengeId,
    });

    const userRecord = await this.repo.findByIdAsync(preAuth.userId);
    const adminStatus = userRecord ? this.resolveAdminPortalStatus(userRecord) : 'NONE';
    if (
      !userRecord ||
      !userRecord.isActive ||
      (userRecord.role !== 'ADMIN' && userRecord.role !== 'CSKH') ||
      adminStatus !== 'APPROVED'
    ) {
      throw new Error('Tài khoản Cổng Quản Trị không khả dụng hoặc chưa được phê duyệt.');
    }

    const payload = this.buildUserPayload(userRecord);
    const token = AuthService.signToken(payload as any, {
      audience: 'admin',
      tokenVersion: userRecord.tokenVersion || 0,
    });
    return { token, user: payload };
  }

  public async logout(userId: string): Promise<void> {
    await this.repo.incrementTokenVersion(userId);
  }

  public async refreshSession(userId: string, audience: TokenAudience) {
    const userRecord = await this.repo.findByIdAsync(userId);
    if (!userRecord || !userRecord.isActive || userRecord.approvalStatus !== 'APPROVED') {
      throw new Error('Tài khoản không còn hợp lệ để làm mới phiên.');
    }
    if (audience === 'admin') {
      const adminStatus = this.resolveAdminPortalStatus(userRecord);
      if ((userRecord.role !== 'ADMIN' && userRecord.role !== 'CSKH') || adminStatus !== 'APPROVED') {
        throw new Error('Quyền truy cập Cổng Quản Trị không còn hiệu lực.');
      }
    }
    const payload = this.buildUserPayload(userRecord);
    const token = AuthService.signToken(payload as any, {
      audience,
      tokenVersion: userRecord.tokenVersion || 0,
    });
    return { token, user: payload };
  }

  public async googleAuth(params: {
    idToken?: string;
    accessToken?: string;
    portal: 'admin' | 'mobile';
    mode?: 'login' | 'register';
    phoneNumber?: string;
    department?: string;
    company?: string;
  }) {
    const profile = await GoogleAuthService.verifyCredential({
      idToken: params.idToken,
      accessToken: params.accessToken,
    });
    const mode = params.mode || 'login';
    const cleanPhone = (params.phoneNumber || '').trim().replace(/[\s.-]/g, '');

    let userRecord =
      (await this.repo.findByGoogleIdAsync(profile.googleId)) ||
      (await this.repo.findByEmailOrPhoneAsync(profile.email, ''));

    // ========================
    // LUỒNG WEB ADMIN
    // ========================
    if (params.portal === 'admin') {
      if (mode === 'register') {
        if (userRecord) {
          const existingAdminStatus = this.resolveAdminPortalStatus(userRecord);
          if (existingAdminStatus === 'PENDING') {
            throw new Error(
              'Email Google này đã gửi yêu cầu cấp quyền CSKH và đang chờ Quản trị viên phê duyệt.'
            );
          }
          if (existingAdminStatus === 'APPROVED') {
            throw new Error(
              'Email Google này đã có quyền truy cập Cổng Quản Trị. Vui lòng chuyển sang Đăng nhập.'
            );
          }
          if (!userRecord.isActive) {
            throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ quản trị viên.');
          }
          // Bảo mật: không tự liên kết Google vào tài khoản local chưa xác minh email (chống pre-account takeover)
          if (!userRecord.googleId) {
            if (!userRecord.emailVerified && userRecord.hasPassword !== false && userRecord.password) {
              throw new Error(
                'Email này đã tồn tại trên hệ thống nhưng chưa xác minh Email. Vui lòng đăng nhập bằng mật khẩu rồi liên kết Google trong Bảo mật tài khoản.'
              );
            }
            userRecord =
              (await this.repo.linkGoogleAccount(userRecord.id, profile.googleId, profile.avatarUrl)) ||
              userRecord;
          }
          const updated =
            (await this.repo.requestAdminPortalAccess(userRecord.id, {
              phoneNumber: cleanPhone || undefined,
              department: params.department,
              company: params.company,
            })) || userRecord;
          return {
            pendingApproval: true,
            message:
              'Đã gửi yêu cầu cấp quyền Cổng Quản Trị (CSKH) cho tài khoản hiện có của bạn! Vui lòng chờ Quản trị viên phê duyệt (tài khoản Nhà thông minh vẫn dùng bình thường).',
            user: this.buildUserPayload(updated),
          };
        }

        const newStaff: UnifiedUser = {
          id: `STF-${crypto.randomUUID()}`,
          fullName: profile.fullName,
          email: profile.email,
          phoneNumber: cleanPhone || undefined,
          company: params.company?.trim() || 'AUSTEC GROUP',
          department: params.department?.trim() || 'Chăm Sóc Khách Hàng',
          role: 'CSKH',
          roleTitle: 'CSKH Support',
          password: undefined,
          googleId: profile.googleId,
          authProvider: 'google',
          hasPassword: false,
          emailVerified: true,
          phoneVerified: false,
          approvalStatus: 'PENDING',
          adminPortalStatus: 'PENDING',
          avatarUrl: profile.avatarUrl,
          isActive: false,
          registeredAt: new Date().toISOString().split('T')[0],
          updatedBy: 'Self-Register (Google)',
        };

        await this.repo.add(newStaff);
        return {
          pendingApproval: true,
          message:
            'Đăng ký tài khoản CSKH bằng Google thành công! Tài khoản đang chờ Quản trị viên phê duyệt.',
          user: this.buildUserPayload(newStaff),
        };
      }

      // Admin/CSKH Login bằng Google
      if (!userRecord) {
        throw new Error(
          'Tài khoản Google này chưa được đăng ký trên hệ thống. Bạn có thể đăng ký tài khoản CSKH chờ duyệt.'
        );
      }

      const adminStatus = this.resolveAdminPortalStatus(userRecord);
      if (adminStatus === 'PENDING') {
        return {
          pendingApproval: true,
          require2FA: false,
          user: this.buildUserPayload(userRecord),
          message:
            'Tài khoản của bạn đang chờ Quản trị viên phê duyệt quyền truy cập Cổng Quản Trị (CSKH).',
        };
      }
      if (adminStatus === 'REJECTED') {
        throw new Error('Yêu cầu cấp quyền Cổng Quản Trị của tài khoản này đã bị Quản trị viên từ chối.');
      }
      if (!userRecord.isActive) {
        throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ quản trị viên.');
      }

      if (!userRecord.googleId) {
        if (!userRecord.emailVerified && userRecord.hasPassword !== false && userRecord.password) {
          throw new Error(
            'Email này đã đăng ký bằng mật khẩu nhưng chưa xác minh Email. Vui lòng đăng nhập bằng mật khẩu trước.'
          );
        }
        userRecord =
          (await this.repo.linkGoogleAccount(userRecord.id, profile.googleId, profile.avatarUrl)) ||
          userRecord;
      }

      // User (CUSTOMER) đăng nhập sang /admin bằng Google -> tự động gửi yêu cầu chờ Admin duyệt
      if (adminStatus === 'NONE' || userRecord.role === 'CUSTOMER') {
        const updated = (await this.repo.requestAdminPortalAccess(userRecord.id)) || userRecord;
        return {
          pendingApproval: true,
          require2FA: false,
          user: this.buildUserPayload(updated),
          message:
            'Đã gửi yêu cầu cấp quyền truy cập Cổng Quản Trị (CSKH) cho tài khoản Google của bạn. Vui lòng chờ Quản trị viên phê duyệt — bạn vẫn sử dụng ứng dụng Nhà thông minh bình thường.',
        };
      }

      // Bắt buộc xác thực bước 2 (2FA OTP qua Gmail hoặc Zalo) cho TẤT CẢ tài khoản đăng nhập Cổng Quản Trị (ADMIN & CSKH)
      const preAuthToken = AuthService.signPreAuthToken({
        id: userRecord.id,
        email: userRecord.email,
        role: userRecord.role,
      });
      const channels = VerificationService.getAvailableChannels(userRecord);
      return {
        require2FA: true,
        preAuthToken,
        channels,
        user: this.buildUserPayload(userRecord),
        message:
          'Xác thực Google thành công. Vui lòng chọn kênh Gmail hoặc Zalo để nhận mã OTP 2FA.',
      };
    }

    // ========================
    // LUỒNG USER (WEB CUSTOMER & MOBILE APP)
    // ========================
    if (userRecord) {
      if (userRecord.approvalStatus === 'PENDING') {
        throw new Error('Tài khoản đang chờ phê duyệt.');
      }
      if (userRecord.approvalStatus === 'REJECTED') {
        throw new Error('Yêu cầu đăng ký tài khoản của bạn đã bị từ chối.');
      }
      if (!userRecord.isActive) {
        throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ tổng đài hỗ trợ.');
      }
      if (!userRecord.googleId) {
        if (!userRecord.emailVerified && userRecord.hasPassword !== false && userRecord.password) {
          throw new Error(
            'Email này đã đăng ký bằng mật khẩu nhưng chưa xác minh Email. Vui lòng đăng nhập bằng mật khẩu rồi liên kết Google trong Bảo mật tài khoản.'
          );
        }
        userRecord =
          (await this.repo.linkGoogleAccount(userRecord.id, profile.googleId, profile.avatarUrl)) ||
          userRecord;
      }
      const payload = this.buildUserPayload(userRecord);
      const token = AuthService.signToken(payload as any, {
        audience: 'customer',
        tokenVersion: userRecord.tokenVersion || 0,
      });
      return { token, user: payload, isNewUser: false, require2FA: false };
    }

    const newId = `USR-${crypto.randomUUID()}`;
    const newCustomer: UnifiedUser = {
      id: newId,
      fullName: profile.fullName,
      email: profile.email,
      phoneNumber: cleanPhone || undefined,
      address: '',
      province: 'Hà Nội',
      role: 'CUSTOMER',
      roleTitle: 'Khách hàng',
      password: undefined,
      googleId: profile.googleId,
      authProvider: 'google',
      hasPassword: false,
      emailVerified: true,
      phoneVerified: false,
      approvalStatus: 'APPROVED',
      adminPortalStatus: 'NONE',
      avatarUrl: profile.avatarUrl,
      isActive: true,
      registeredAt: new Date().toISOString().split('T')[0],
      devices: [],
    };

    await this.repo.add(newCustomer);
    const payload = this.buildUserPayload(newCustomer);
    const token = AuthService.signToken(payload as any, {
      audience: 'customer',
      tokenVersion: 0,
    });
    return { token, user: payload, isNewUser: true, require2FA: false };
  }

  public async appleAuth(params: {
    identityToken: string;
    authorizationCode?: string;
    rawNonce?: string;
    fullName?: string;
    email?: string;
    phoneNumber?: string;
  }) {
    const profile = await AppleAuthService.verifyIdentityToken({
      identityToken: params.identityToken,
      rawNonce: params.rawNonce,
      fallbackFullName: params.fullName,
      fallbackEmail: params.email,
    });
    const cleanPhone = (params.phoneNumber || '').trim().replace(/[\s.-]/g, '');

    let userRecord =
      (await this.repo.findByAppleIdAsync(profile.appleId)) ||
      (profile.email && !profile.email.startsWith(profile.appleId)
        ? await this.repo.findByEmailOrPhoneAsync(profile.email, '')
        : null);

    if (userRecord) {
      if (userRecord.approvalStatus === 'PENDING') {
        throw new Error('Tài khoản đang chờ phê duyệt.');
      }
      if (userRecord.approvalStatus === 'REJECTED') {
        throw new Error('Yêu cầu đăng ký tài khoản của bạn đã bị từ chối.');
      }
      if (!userRecord.isActive) {
        throw new Error('Tài khoản này đang bị tạm khóa. Vui lòng liên hệ tổng đài hỗ trợ.');
      }
      if (!userRecord.appleId) {
        if (!userRecord.emailVerified && userRecord.hasPassword !== false && userRecord.password) {
          throw new Error(
            'Email này đã đăng ký bằng mật khẩu nhưng chưa xác minh Email. Vui lòng đăng nhập bằng mật khẩu trước.'
          );
        }
        userRecord =
          (await this.repo.linkAppleAccount(userRecord.id, profile.appleId)) || userRecord;
      }
      const payload = this.buildUserPayload(userRecord);
      if (params.authorizationCode) {
        const refreshToken = await AppleAuthService.exchangeAuthorizationCode(params.authorizationCode);
        if (refreshToken) {
          await this.repo.saveAppleRefreshToken(userRecord.id, AppleAuthService.encryptToken(refreshToken));
        }
      }
      const token = AuthService.signToken(payload as any, {
        audience: 'customer',
        tokenVersion: userRecord.tokenVersion || 0,
      });
      return { token, user: payload, isNewUser: false, require2FA: false };
    }

    const newId = `USR-${crypto.randomUUID()}`;
    const newCustomer: UnifiedUser = {
      id: newId,
      fullName: profile.fullName,
      email: profile.email,
      phoneNumber: cleanPhone || undefined,
      address: '',
      province: 'Hà Nội',
      role: 'CUSTOMER',
      roleTitle: 'Khách hàng',
      password: undefined,
      appleId: profile.appleId,
      authProvider: 'apple',
      hasPassword: false,
      emailVerified: profile.emailVerified,
      phoneVerified: false,
      approvalStatus: 'APPROVED',
      adminPortalStatus: 'NONE',
      isActive: true,
      registeredAt: new Date().toISOString().split('T')[0],
      devices: [],
    };

    await this.repo.add(newCustomer);
    if (params.authorizationCode) {
      const refreshToken = await AppleAuthService.exchangeAuthorizationCode(params.authorizationCode);
      if (refreshToken) {
        await this.repo.saveAppleRefreshToken(newCustomer.id, AppleAuthService.encryptToken(refreshToken));
      }
    }
    const payload = this.buildUserPayload(newCustomer);
    const token = AuthService.signToken(payload as any, {
      audience: 'customer',
      tokenVersion: 0,
    });
    return { token, user: payload, isNewUser: true, require2FA: false };
  }

  public async requestRegisterOtp(params: {
    email: string;
    phoneNumber?: string;
    channel: OtpChannel;
    fullName?: string;
    portal?: 'admin' | 'mobile' | 'web';
  }) {
    const cleanEmail = (params.email || '').trim().toLowerCase();
    const cleanPhone = (params.phoneNumber || '').trim().replace(/[\s.-]/g, '');
    const channel: OtpChannel = params.channel === 'ZALO' ? 'ZALO' : 'EMAIL';

    if (!cleanEmail || !cleanEmail.includes('@')) {
      throw new Error('Địa chỉ Email không hợp lệ.');
    }
    if (channel === 'ZALO' && (!cleanPhone || cleanPhone.replace(/\D/g, '').length < 9)) {
      throw new Error('Vui lòng nhập Số điện thoại hợp lệ (tối thiểu 9 số) để nhận mã OTP qua Zalo.');
    }

    const existing = await this.repo.findByEmailOrPhoneAsync(cleanEmail, cleanPhone);
    if (existing) {
      const existingAdminStatus = this.resolveAdminPortalStatus(existing);
      if (params.portal === 'admin' && existing.role === 'CUSTOMER') {
        if (existingAdminStatus === 'PENDING') {
          throw new Error('Tài khoản này đã gửi yêu cầu cấp quyền CSKH và đang chờ Quản trị viên phê duyệt.');
        }
        if (existingAdminStatus === 'APPROVED') {
          throw new Error('Tài khoản này đã có quyền truy cập Cổng Quản Trị. Vui lòng đăng nhập.');
        }
        return {
          existingCustomerUpgrade: true,
          message:
            'Email/SĐT đã thuộc tài khoản Khách hàng Austec. Bạn chỉ cần nhập đúng mật khẩu hiện có để gửi yêu cầu duyệt quyền CSKH (không cần tạo tài khoản mới).',
        };
      }
      throw new Error('Email hoặc số điện thoại này đã được đăng ký trong hệ thống.');
    }

    const target = channel === 'EMAIL' ? cleanEmail : cleanPhone;
    const otpRes = await VerificationService.requestOtp({
      identifier: cleanEmail,
      purpose: 'REGISTER_VERIFY',
      channel,
      target,
      recipientName: params.fullName?.trim() || 'Khách hàng mới',
    });

    return {
      existingCustomerUpgrade: false,
      ...otpRes,
      message: otpRes.devConsoleMode
        ? `Mã OTP đăng ký (Dev) đã được in ra Terminal Backend cho ${otpRes.maskedTarget}.`
        : channel === 'EMAIL'
        ? `Đã gửi mã xác thực 6 chữ số tới Gmail ${otpRes.maskedTarget}.`
        : `Đã gửi mã xác thực 6 chữ số qua Zalo tới SĐT ${otpRes.maskedTarget}.`,
    };
  }

  public async register(dto: RegisterDto) {
    const cleanEmail = (dto.email || '').trim().toLowerCase();
    const cleanPhone = (dto.phoneNumber || '').trim().replace(/[\s.-]/g, '');

    if (!dto.fullName || dto.fullName.trim().length < 2) {
      throw new Error('Họ và tên không được để trống.');
    }
    if (!cleanEmail || !cleanEmail.includes('@')) {
      throw new Error('Địa chỉ Email không hợp lệ.');
    }
    if (!dto.password || dto.password.length < MIN_NEW_PASSWORD_LENGTH) {
      throw new Error(`Mật khẩu phải có ít nhất ${MIN_NEW_PASSWORD_LENGTH} ký tự.`);
    }

    const isAdminPortal = dto.portal === 'admin';
    const existing = await this.repo.findByEmailOrPhoneAsync(cleanEmail, cleanPhone);
    if (existing) {
      const existingAdminStatus = this.resolveAdminPortalStatus(existing);
      if (isAdminPortal && existing.role === 'CUSTOMER') {
        if (existingAdminStatus === 'PENDING') {
          throw new Error(
            'Tài khoản này đã gửi yêu cầu cấp quyền CSKH và đang chờ Quản trị viên phê duyệt.'
          );
        }
        if (existingAdminStatus === 'APPROVED') {
          throw new Error('Tài khoản này đã có quyền truy cập Cổng Quản Trị. Vui lòng đăng nhập.');
        }
        // Bảo mật: phải chứng minh đúng chủ tài khoản hiện có (khớp mật khẩu hiện tại)
        if (!existing.password || existing.hasPassword === false) {
          throw new Error(
            'Email/SĐT này thuộc tài khoản Khách hàng đăng ký bằng Google. Vui lòng bấm Đăng nhập bằng Google tại trang Đăng nhập Quản trị để gửi yêu cầu duyệt CSKH.'
          );
        }
        const matched = await this.verifyPasswordStrict(existing, dto.password);
        if (!matched) {
          throw new Error(
            'Email hoặc số điện thoại này đã thuộc tài khoản Nhà thông minh Austec. Vui lòng nhập đúng mật khẩu hiện có hoặc đăng nhập tại trang Đăng nhập Quản trị để gửi yêu cầu duyệt CSKH.'
          );
        }
        const updated =
          (await this.repo.requestAdminPortalAccess(existing.id, {
            phoneNumber: cleanPhone || undefined,
            department: dto.department,
            company: dto.company,
          })) || existing;
        return {
          pendingApproval: true,
          user: this.buildUserPayload(updated),
          message:
            'Đã gửi yêu cầu cấp quyền Cổng Quản Trị (CSKH) cho tài khoản hiện có của bạn! Vui lòng chờ Quản trị viên phê duyệt.',
        };
      }
      throw new Error('Email hoặc số điện thoại này đã được đăng ký trong hệ thống.');
    }

    // BẮT BUỘC xác minh OTP (Email hoặc Zalo) trước khi tạo tài khoản mới
    const otpCode = String(dto.otpCode || dto.code || '').trim();
    const otpChallengeId = String(dto.otpChallengeId || dto.challengeId || '').trim() || undefined;
    if (!otpCode) {
      throw new Error('Vui lòng xác thực mã OTP 6 chữ số (Gmail hoặc Zalo) trước khi hoàn tất đăng ký.');
    }

    const otpVerified = await VerificationService.verifyOtp({
      identifier: cleanEmail,
      purpose: 'REGISTER_VERIFY',
      code: otpCode,
      challengeId: otpChallengeId,
    });

    // Đảm bảo target đã xác minh OTP khớp đúng Email hoặc SĐT đang đăng ký
    const verifiedTargetClean = otpVerified.target.trim().toLowerCase().replace(/[\s.-]/g, '');
    if (otpVerified.channel === 'EMAIL' && otpVerified.target.trim().toLowerCase() !== cleanEmail) {
      throw new Error('Mã OTP Gmail không khớp với địa chỉ Email đăng ký.');
    }
    if (otpVerified.channel === 'ZALO' && (!cleanPhone || verifiedTargetClean !== cleanPhone.toLowerCase())) {
      throw new Error('Mã OTP Zalo không khớp với Số điện thoại đăng ký.');
    }

    const hashedPassword = await bcrypt.hash(dto.password, BCRYPT_ROUNDS);

    // Web Admin /register: Luôn mặc định CSKH + trạng thái PENDING chờ Admin phê duyệt
    if (isAdminPortal) {
      const newStaff: UnifiedUser = {
        id: `STF-${crypto.randomUUID()}`,
        fullName: dto.fullName.trim(),
        email: cleanEmail,
        phoneNumber: cleanPhone || undefined,
        company: dto.company?.trim() || 'AUSTEC GROUP',
        department: dto.department?.trim() || 'Chăm Sóc Khách Hàng',
        role: 'CSKH',
        roleTitle: 'CSKH Support',
        password: hashedPassword,
        authProvider: 'local',
        hasPassword: true,
        emailVerified: otpVerified.channel === 'EMAIL',
        phoneVerified: otpVerified.channel === 'ZALO',
        approvalStatus: 'PENDING',
        adminPortalStatus: 'PENDING',
        isActive: false,
        registeredAt: new Date().toISOString().split('T')[0],
        updatedBy: 'Self-Register',
      };

      await this.repo.add(newStaff);
      return {
        pendingApproval: true,
        user: this.buildUserPayload(newStaff),
        message: 'Đã gửi yêu cầu đăng ký tài khoản CSKH! Vui lòng chờ Quản trị viên phê duyệt.',
      };
    }

    // Khách hàng (User Web / Mobile App): kích hoạt ngay sau khi xác minh OTP (không cần Admin duyệt)
    const newId = `USR-${crypto.randomUUID()}`;
    const newUser: UnifiedUser = {
      id: newId,
      fullName: dto.fullName.trim(),
      email: cleanEmail,
      phoneNumber: cleanPhone || undefined,
      address: dto.address ? dto.address.trim() : '',
      province: dto.province || 'Hà Nội',
      role: 'CUSTOMER',
      roleTitle: 'Khách hàng',
      password: hashedPassword,
      authProvider: 'local',
      hasPassword: true,
      emailVerified: otpVerified.channel === 'EMAIL',
      phoneVerified: otpVerified.channel === 'ZALO',
      approvalStatus: 'APPROVED',
      adminPortalStatus: 'NONE',
      isActive: true,
      registeredAt: new Date().toISOString().split('T')[0],
      devices: [],
    };

    try {
      await this.repo.add(newUser);
    } catch (dbErr: any) {
      if (dbErr.message?.includes('duplicate key') || dbErr.message?.includes('unique constraint')) {
        throw new Error('Email hoặc số điện thoại này đã tồn tại trong hệ thống.');
      }
      throw dbErr;
    }

    const payload = this.buildUserPayload(newUser);
    const token = AuthService.signToken(payload as any, {
      audience: 'customer',
      tokenVersion: 0,
    });
    return { token, user: payload, pendingApproval: false };
  }

  public async changePassword(
    userId: string,
    currentPass: string | undefined,
    newPass: string,
    currentAudience: TokenAudience = 'customer'
  ) {
    if (!newPass || newPass.length < MIN_NEW_PASSWORD_LENGTH) {
      throw new Error(`Mật khẩu mới phải có ít nhất ${MIN_NEW_PASSWORD_LENGTH} ký tự.`);
    }

    const userRecord = await this.repo.findByIdAsync(userId);
    if (!userRecord) {
      throw new Error('Không tìm thấy tài khoản người dùng.');
    }

    const userHasPassword = userRecord.hasPassword !== false && Boolean(userRecord.password);
    if (userHasPassword) {
      if (!currentPass) {
        throw new Error('Vui lòng nhập mật khẩu hiện tại.');
      }
      if (currentPass === newPass) {
        throw new Error('Mật khẩu mới không được trùng với mật khẩu hiện tại.');
      }
      const matched = await this.verifyPasswordStrict(userRecord, currentPass);
      if (!matched) {
        throw new Error('Mật khẩu hiện tại không chính xác!');
      }
    }

    const hashed = await bcrypt.hash(newPass, BCRYPT_ROUNDS);
    await this.repo.updatePasswordHash(userId, hashed);
    const updatedUser = await this.repo.findByIdAsync(userId);
    const userPayload = updatedUser ? this.buildUserPayload(updatedUser) : undefined;
    const newToken =
      updatedUser && userPayload
        ? AuthService.signToken(userPayload as any, {
            audience: currentAudience,
            tokenVersion: updatedUser.tokenVersion || 0,
          })
        : undefined;
    return {
      wasInitialSetup: !userHasPassword,
      user: userPayload,
      token: newToken,
      message: userHasPassword
        ? 'Đổi mật khẩu thành công! Các phiên đăng nhập cũ trên thiết bị khác đã được đăng xuất.'
        : 'Thiết lập mật khẩu thành công! Tài khoản của bạn giờ có thể đăng nhập bằng cả Google lẫn Email/SĐT + Mật khẩu.',
    };
  }

  public async getForgotPasswordOptions(identifier: string) {
    const cleanId = (identifier || '').trim().toLowerCase();
    const cleanPhone = cleanId.replace(/[\s.-]/g, '');
    if (!cleanId) {
      throw new Error('Vui lòng nhập Email hoặc Số điện thoại đã đăng ký.');
    }
    const user = await this.repo.findUserForAuthAsync(cleanId, cleanPhone);
    if (!user || user.approvalStatus === 'PENDING' || !user.isActive) {
      throw new Error('Không thể khôi phục mật khẩu cho thông tin vừa nhập. Vui lòng kiểm tra lại.');
    }

    // Chống lộ PII: chỉ trả danh sách kênh che dấu, KHÔNG trả userId / fullName
    return {
      channels: VerificationService.getAvailableChannels(user),
    };
  }

  public async requestForgotPasswordOtp(identifier: string, channel: OtpChannel) {
    const cleanId = (identifier || '').trim().toLowerCase();
    const cleanPhone = cleanId.replace(/[\s.-]/g, '');
    const user = await this.repo.findUserForAuthAsync(cleanId, cleanPhone);
    if (!user || !user.isActive || user.approvalStatus === 'PENDING') {
      throw new Error('Không tìm thấy tài khoản hợp lệ để khôi phục mật khẩu.');
    }

    const target = channel === 'EMAIL' ? user.email : user.phoneNumber || '';
    return VerificationService.requestOtp({
      userId: user.id,
      identifier: cleanId,
      purpose: 'FORGOT_PASSWORD',
      channel,
      target,
      recipientName: user.fullName,
    });
  }

  public async confirmForgotPassword(
    identifier: string,
    code: string,
    newPassword: string,
    challengeId?: string
  ) {
    if (!newPassword || newPassword.length < MIN_NEW_PASSWORD_LENGTH) {
      throw new Error(`Mật khẩu mới phải có ít nhất ${MIN_NEW_PASSWORD_LENGTH} ký tự.`);
    }

    const cleanId = (identifier || '').trim().toLowerCase();
    const cleanPhone = cleanId.replace(/[\s.-]/g, '');
    const user = await this.repo.findUserForAuthAsync(cleanId, cleanPhone);
    if (!user) {
      throw new Error('Thông tin xác thực hoặc mã OTP không hợp lệ.');
    }

    await VerificationService.verifyOtp({
      userId: user.id,
      identifier: cleanId,
      purpose: 'FORGOT_PASSWORD',
      code,
      challengeId,
    });

    const hashed = await bcrypt.hash(newPassword, BCRYPT_ROUNDS);
    await this.repo.updatePasswordHash(user.id, hashed);
    return { message: 'Đặt lại mật khẩu mới thành công! Vui lòng đăng nhập lại.' };
  }

  public async updateProfile(
    userId: string,
    data: { fullName?: string; address?: string; province?: string; avatarUrl?: string }
  ) {
    const updated = await this.repo.updateProfile(userId, {
      fullName: data.fullName,
      address: data.address,
      province: data.province,
      avatarUrl: data.avatarUrl,
    });
    if (!updated) {
      throw new Error('Không tìm thấy tài khoản người dùng.');
    }
    return this.buildUserPayload(updated);
  }

  public async updateContact(
    userId: string,
    data: { email?: string; phoneNumber?: string }
  ) {
    const cleanEmail = data.email ? data.email.trim().toLowerCase() : undefined;
    const cleanPhone = data.phoneNumber ? data.phoneNumber.trim().replace(/[\s.-]/g, '') : undefined;

    if (!cleanEmail && !cleanPhone) {
      throw new Error('Vui lòng cung cấp Email hoặc Số điện thoại mới cần cập nhật.');
    }
    if (cleanEmail && !cleanEmail.includes('@')) {
      throw new Error('Địa chỉ Email mới không đúng định dạng.');
    }
    if (cleanPhone && cleanPhone.length < 9) {
      throw new Error('Số điện thoại mới không hợp lệ.');
    }

    const dup = await this.repo.findByEmailOrPhoneAsync(cleanEmail, cleanPhone, userId);
    if (dup) {
      throw new Error('Email hoặc Số điện thoại này đã được sử dụng bởi một tài khoản khác.');
    }

    const updated = await this.repo.updateContact(userId, {
      email: cleanEmail,
      phoneNumber: cleanPhone,
      emailVerified: cleanEmail ? true : undefined,
      phoneVerified: cleanPhone ? true : undefined,
    });
    if (!updated) {
      throw new Error('Không tìm thấy tài khoản người dùng.');
    }
    return this.buildUserPayload(updated);
  }

  public async linkGoogleAccount(userId: string, idToken: string) {
    const profile = await GoogleAuthService.verifyIdToken(idToken);
    const existingByGoogle = await this.repo.findByGoogleIdAsync(profile.googleId);
    if (existingByGoogle && existingByGoogle.id !== userId) {
      throw new Error('Tài khoản Google này đã được liên kết với một tài khoản Austec khác.');
    }
    const updated = await this.repo.linkGoogleAccount(userId, profile.googleId, profile.avatarUrl);
    if (!updated) {
      throw new Error('Không tìm thấy tài khoản người dùng.');
    }
    return this.buildUserPayload(updated);
  }

  public async unlinkGoogleAccount(userId: string) {
    const user = await this.repo.findByIdAsync(userId);
    if (!user) {
      throw new Error('Không tìm thấy tài khoản người dùng.');
    }
    if (!user.googleId) {
      throw new Error('Tài khoản hiện chưa liên kết với Google.');
    }
    if (user.hasPassword === false || !user.password) {
      throw new Error(
        'Bạn cần thiết lập mật khẩu trước khi hủy liên kết Google để tránh bị khóa khỏi tài khoản.'
      );
    }
    const updated = await this.repo.unlinkGoogleAccount(userId);
    if (!updated) {
      throw new Error('Không thể hủy liên kết Google.');
    }
    return this.buildUserPayload(updated);
  }

  public async getAccountDeletionPreview(userId: string) {
    return this.repo.getAccountDeletionPreview(userId);
  }

  public async confirmPasswordStepUpForDelete(userId: string, password: string) {
    const cleanPass = String(password || '');
    if (!cleanPass) {
      throw new Error('Vui lòng nhập mật khẩu hiện tại để xác nhận.');
    }
    const user = await this.repo.findByIdAsync(userId);
    if (!user) {
      throw new Error('Không tìm thấy tài khoản.');
    }
    if (user.hasPassword === false || !user.password) {
      throw new Error('Tài khoản chưa có mật khẩu. Vui lòng xác nhận bằng mã OTP.');
    }
    const ok = await bcrypt.compare(cleanPass, user.password);
    if (!ok) {
      throw new Error('Mật khẩu không chính xác. Vui lòng thử lại.');
    }
    const issued = AuthService.signStepUpToken(userId, 'DELETE_ACCOUNT', 'PASSWORD', user.email);
    return {
      stepUpToken: issued.token,
      expiresInSeconds: issued.expiresInSeconds,
      purpose: 'DELETE_ACCOUNT',
      channel: 'PASSWORD',
    };
  }

  public async deleteOwnAccount(userId: string) {
    const res = await this.repo.deleteOwnAccount(userId);
    if (res.appleRefreshToken) {
      await AppleAuthService.revokeRefreshToken(res.appleRefreshToken).catch(() => false);
    }
    return {
      deletedUserId: res.deletedUserId,
      email: res.email,
      releasedDevicesCount: res.releasedDevicesCount,
    };
  }

  // ==========================================
  // STAFF & APPROVAL QUEUE
  // ==========================================
  public isAdminRoleInput(role?: string, systemRole?: string): boolean {
    const val = `${systemRole || ''} ${role || ''}`.toUpperCase();
    return val.includes('ADMIN');
  }

  public async getStaff() {
    const staffList = await this.repo.getStaff();
    return staffList.map((u, idx) => ({
      id: u.id,
      empID: u.empID || `AUSTEC${String(idx + 1).padStart(3, '0')}`,
      name: u.fullName,
      fullName: u.fullName,
      email: u.email,
      phone: u.phoneNumber || '',
      phoneNumber: u.phoneNumber || '',
      company: u.company || 'AUSTEC GROUP',
      department: u.department || 'Ban Điều Hành',
      role: u.roleTitle || (u.role === 'ADMIN' ? 'Administrator' : 'CSKH Support'),
      systemRole: u.role,
      authProvider: u.authProvider || 'local',
      googleLinked: Boolean(u.googleId),
      approvalStatus: u.approvalStatus || 'APPROVED',
      isActive: u.isActive,
      updatedBy: u.updatedBy || 'System',
      updatedAt: u.updatedAt || u.registeredAt,
    }));
  }

  public async getPendingStaff() {
    const list = await this.repo.getPendingStaff();
    return list.map(u => ({
      id: u.id,
      name: u.fullName,
      fullName: u.fullName,
      email: u.email,
      phone: u.phoneNumber || '',
      phoneNumber: u.phoneNumber || '',
      company: u.company || 'AUSTEC GROUP',
      department: u.department || 'Chăm Sóc Khách Hàng',
      role: u.roleTitle || 'CSKH Support',
      systemRole: u.role,
      authProvider: u.authProvider || 'local',
      googleLinked: Boolean(u.googleId),
      avatarUrl: u.avatarUrl,
      approvalStatus: 'PENDING' as const,
      adminPortalStatus: this.resolveAdminPortalStatus(u),
      fromExistingCustomer: u.role === 'CUSTOMER',
      registeredAt: u.registeredAt,
    }));
  }

  public async approvePendingStaff(id: string, approverEmail: string) {
    const existingStaff = await this.repo.getStaff();
    const newEmpId = `AUSTEC${String(existingStaff.length + 1).padStart(3, '0')}`;
    const approved = await this.repo.approvePendingStaff(id, approverEmail, newEmpId);
    if (!approved) {
      throw new Error('Không tìm thấy yêu cầu đăng ký chờ duyệt này (có thể đã được xử lý).');
    }
    return approved;
  }

  public async rejectPendingStaff(id: string, approverEmail: string) {
    const ok = await this.repo.rejectPendingStaff(id, approverEmail);
    if (!ok) {
      throw new Error('Không tìm thấy yêu cầu đăng ký chờ duyệt này.');
    }
    return true;
  }

  public async createStaff(dto: CreateStaffDto, creatorEmail: string) {
    const cleanEmail = dto.email.trim().toLowerCase();
    const cleanPhone = (dto.phoneNumber || dto.phone || '').trim().replace(/[\s.-]/g, '');

    const existing = await this.repo.findByEmailOrPhoneAsync(cleanEmail, cleanPhone);
    if (existing) {
      throw new Error('Email hoặc số điện thoại này đã tồn tại trong hệ thống.');
    }

    const actualRole: 'ADMIN' | 'CSKH' = this.isAdminRoleInput(dto.role, dto.systemRole)
      ? 'ADMIN'
      : 'CSKH';
    const staffList = await this.repo.getStaff();
    const newEmpId = `AUSTEC${String(staffList.length + 1).padStart(3, '0')}`;

    const rawPassword =
      dto.password && dto.password.trim().length >= MIN_NEW_PASSWORD_LENGTH ? dto.password.trim() : null;
    if (!rawPassword) {
      throw new Error(`Vui lòng nhập mật khẩu khởi tạo (tối thiểu ${MIN_NEW_PASSWORD_LENGTH} ký tự) cho cán bộ mới.`);
    }
    const hashedPassword = await bcrypt.hash(rawPassword, BCRYPT_ROUNDS);

    const newStaff: UnifiedUser = {
      id: `STF-${crypto.randomUUID()}`,
      empID: newEmpId,
      fullName: dto.fullName.trim(),
      email: cleanEmail,
      phoneNumber: cleanPhone || undefined,
      company: dto.company || 'AUSTEC',
      department:
        dto.department ||
        (actualRole === 'ADMIN' ? 'Phòng Kỹ Thuật IoT' : 'Chăm Sóc Khách Hàng'),
      role: actualRole,
      roleTitle: dto.role || (actualRole === 'ADMIN' ? 'Administrator' : 'CSKH Support'),
      password: hashedPassword,
      authProvider: 'local',
      hasPassword: true,
      emailVerified: true,
      approvalStatus: 'APPROVED',
      adminPortalStatus: 'APPROVED',
      isActive: true,
      registeredAt: new Date().toISOString().split('T')[0],
      updatedAt: new Date().toISOString().split('T')[0],
      updatedBy: creatorEmail,
    };

    await this.repo.add(newStaff);
    return newStaff;
  }

  public async updateStaff(id: string, updates: any, updaterEmail: string) {
    let staff = await this.repo.findByIdAsync(id);
    if (!staff || staff.role === 'CUSTOMER') {
      throw new Error('Không tìm thấy cán bộ quản trị.');
    }

    const prevRole = staff.role;
    let shouldRevokeTokens = false;

    if (updates.fullName || updates.name) staff.fullName = (updates.fullName || updates.name).trim();
    if (updates.email) staff.email = updates.email.trim().toLowerCase();
    if (updates.phone || updates.phoneNumber) {
      staff.phoneNumber = (updates.phoneNumber || updates.phone).trim();
    }
    if (updates.company) staff.company = updates.company;
    if (updates.department) staff.department = updates.department;
    if (updates.role) {
      staff.roleTitle = updates.role;
      staff.role = this.isAdminRoleInput(updates.role, updates.systemRole) ? 'ADMIN' : 'CSKH';
    } else if (updates.systemRole) {
      const normalizedSysRole = String(updates.systemRole).toUpperCase();
      if (normalizedSysRole !== 'ADMIN' && normalizedSysRole !== 'CSKH') {
        throw new Error('Vai trò hệ thống không hợp lệ (chỉ chấp nhận ADMIN hoặc CSKH).');
      }
      staff.role = normalizedSysRole;
    }
    if (staff.role !== prevRole) {
      shouldRevokeTokens = true;
    }
    if (updates.password && updates.password.trim().length >= MIN_NEW_PASSWORD_LENGTH) {
      staff.password = await bcrypt.hash(updates.password.trim(), BCRYPT_ROUNDS);
      staff.hasPassword = true;
      shouldRevokeTokens = true;
    } else {
      delete (updates as any).password;
    }
    staff.updatedAt = new Date().toISOString().split('T')[0];
    staff.updatedBy = updaterEmail;

    await this.repo.update(id, staff);
    if (shouldRevokeTokens) {
      await this.repo.incrementTokenVersion(staff.id);
    }
    return staff;
  }

  public async deleteStaff(id: string) {
    const staff = await this.repo.findByIdAsync(id);
    if (!staff || staff.role === 'CUSTOMER') {
      throw new Error('Không tìm thấy cán bộ.');
    }
    return await this.repo.remove(id);
  }

  public async toggleStaffStatus(id: string, isActive?: boolean) {
    const staff = await this.repo.findByIdAsync(id);
    if (!staff || staff.role === 'CUSTOMER') {
      throw new Error('Không tìm thấy cán bộ.');
    }
    staff.isActive = isActive !== undefined ? Boolean(isActive) : !staff.isActive;
    staff.updatedAt = new Date().toISOString().split('T')[0];
    await this.repo.update(id, staff);
    if (!staff.isActive) {
      await this.repo.incrementTokenVersion(staff.id);
    }
    return staff;
  }

  public async getCustomers() {
    return await this.repo.getCustomers();
  }

  public async createCustomer(dto: CreateCustomerDto) {
    const cleanEmail = (dto.email || '').trim().toLowerCase();
    const cleanPhone = (dto.phoneNumber || '').trim().replace(/[\s.-]/g, '');

    const existing = await this.repo.findByEmailOrPhoneAsync(cleanEmail, cleanPhone);
    if (existing) {
      throw new Error('Khách hàng với Email hoặc Số điện thoại này đã tồn tại.');
    }

    const newId = `USR-${crypto.randomUUID()}`;
    const rawPassword =
      dto.password && dto.password.trim().length >= MIN_NEW_PASSWORD_LENGTH ? dto.password.trim() : null;
    if (!rawPassword) {
      throw new Error(`Vui lòng nhập mật khẩu (tối thiểu ${MIN_NEW_PASSWORD_LENGTH} ký tự) cho tài khoản khách hàng.`);
    }
    const hashedPassword = await bcrypt.hash(rawPassword, BCRYPT_ROUNDS);

    const newCust: UnifiedUser = {
      id: newId,
      fullName: dto.fullName.trim(),
      email: cleanEmail || `${cleanPhone}@customer.austec.vn`,
      phoneNumber: cleanPhone,
      address: dto.address ? dto.address.trim() : '',
      province: dto.province || 'Hà Nội',
      role: 'CUSTOMER',
      roleTitle: 'Khách hàng',
      password: hashedPassword,
      authProvider: 'local',
      hasPassword: true,
      approvalStatus: 'APPROVED',
      adminPortalStatus: 'NONE',
      isActive: dto.isActive !== false,
      registeredAt: new Date().toISOString().split('T')[0],
      devices: [],
    };

    await this.repo.add(newCust);
    return newCust;
  }

  public async toggleCustomerStatus(id: string, isActive?: boolean) {
    const cust = await this.repo.findByIdAsync(id);
    if (!cust || cust.role !== 'CUSTOMER') {
      throw new Error('Không tìm thấy tài khoản khách hàng hợp lệ.');
    }
    cust.isActive = isActive !== undefined ? Boolean(isActive) : !cust.isActive;
    await this.repo.update(id, cust);
    if (!cust.isActive) {
      await this.repo.incrementTokenVersion(cust.id);
    }
    return cust;
  }

  public async updateCustomer(id: string, updates: any) {
    const cust = await this.repo.findByIdAsync(id);
    if (!cust || cust.role !== 'CUSTOMER') {
      throw new Error('Không tìm thấy tài khoản khách hàng hợp lệ.');
    }

    if (updates.fullName || updates.name) cust.fullName = (updates.fullName || updates.name).trim();
    if (updates.email) cust.email = updates.email.trim().toLowerCase();
    if (updates.phone || updates.phoneNumber) {
      cust.phoneNumber = (updates.phoneNumber || updates.phone).trim();
    }
    if (updates.address !== undefined) cust.address = updates.address.trim();
    if (updates.province !== undefined) cust.province = updates.province.trim();
    if (updates.isActive !== undefined) cust.isActive = Boolean(updates.isActive);
    cust.updatedAt = new Date().toISOString().split('T')[0];

    await this.repo.update(id, cust);
    if (cust.isActive === false) {
      await this.repo.incrementTokenVersion(cust.id);
    }
    return cust;
  }

  public async deleteCustomer(id: string) {
    const cust = await this.repo.findByIdAsync(id);
    if (!cust || cust.role !== 'CUSTOMER') {
      throw new Error('Không tìm thấy tài khoản khách hàng hợp lệ.');
    }
    return await this.repo.remove(id);
  }

  public async getRoles() {
    return this.repo.getRoles();
  }

  public async updateRole(roleId: number, data: { name: string; description?: string }) {
    return this.repo.updateRole(roleId, data);
  }

  public async updateRolePermissions(roleId: number, permissions: any[]) {
    return this.repo.updateRolePermissions(roleId, permissions);
  }

  public async saveRoles(roles: any[]) {
    return this.repo.saveRoles(roles);
  }

  public async deleteRole(roleId: number) {
    return this.repo.deleteRole(roleId);
  }
}
