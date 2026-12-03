import dotenv from 'dotenv';
import path from 'path';
import http from 'http';
import crypto from 'crypto';
import bcrypt from 'bcryptjs';
import { WebSocket } from 'ws';

dotenv.config({ path: path.resolve(process.cwd(), '.env') });
process.env.NODE_ENV = 'test';
if (!process.env.JWT_SECRET) {
  process.env.JWT_SECRET = 'test-jwt-secret-' + crypto.randomBytes(16).toString('hex');
}

import { createApp } from '../src/app.js';
import { postgresClient } from '../src/core/database/postgres.client.js';
import { EmailOtpService } from '../src/services/email-otp.service.js';
import { ZaloZnsService } from '../src/services/zalo-zns.service.js';
import { AuthService } from '../src/services/auth.service.js';

let passed = 0;
let failed = 0;
const failures: string[] = [];

function assert(cond: boolean, name: string, detail?: string) {
  if (cond) {
    console.log(`  [PASS] ${name}`);
    passed++;
  } else {
    const msg = `${name}${detail ? ` (${detail})` : ''}`;
    console.error(`  [FAIL] ${msg}`);
    failed++;
    failures.push(msg);
  }
}

async function reqJson(
  baseUrl: string,
  method: string,
  urlPath: string,
  opts?: { token?: string; body?: any; headers?: Record<string, string> }
): Promise<{ status: number; data: any; rawText: string }> {
  const headers: Record<string, string> = {
    ...(opts?.body !== undefined ? { 'Content-Type': 'application/json' } : {}),
    ...(opts?.token ? { Authorization: `Bearer ${opts.token}` } : {}),
    ...(opts?.headers || {}),
  };
  const res = await fetch(`${baseUrl}${urlPath}`, {
    method,
    headers,
    body: opts?.body !== undefined ? JSON.stringify(opts.body) : undefined,
  });
  const rawText = await res.text();
  let data: any = null;
  try {
    data = JSON.parse(rawText);
  } catch {
    data = rawText;
  }
  return { status: res.status, data, rawText };
}

async function runSuite() {
  console.log('==================================================================');
  console.log('AUSTEC IOT PLATFORM — SECURITY & END-TO-END FLOW REGRESSION SUITE');
  console.log('==================================================================');

  // Intercept OTP delivery so tests send ZERO real emails / Zalo ZNS and capture exact 6-digit codes
  const capturedOtps: Array<{ channel: string; target: string; code: string; purpose: string }> = [];
  (EmailOtpService as any).sendOtp = async (params: any) => {
    capturedOtps.push({ channel: 'EMAIL', target: params.toEmail, code: params.code, purpose: params.purpose });
    return { sent: true, devConsoleFallback: true };
  };
  (ZaloZnsService as any).isEnabled = () => true;
  (ZaloZnsService as any).sendOtp = async (params: any) => {
    capturedOtps.push({ channel: 'ZALO', target: params.phoneNumber, code: params.code, purpose: params.purpose });
    return { sent: true, devConsoleFallback: true, msgId: 'TEST-ZNS-1' };
  };

  const { server } = createApp();

  // Wait for Postgres connection & initTables
  const connected = await postgresClient.connect();
  if (!connected) {
    console.error('FATAL: PostgreSQL is not reachable — cannot run integration security suite.');
    process.exit(1);
  }
  await new Promise((r) => setTimeout(r, 1500));

  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  const addr = server.address() as any;
  const port = addr.port;
  const baseUrl = `http://127.0.0.1:${port}`;
  const wsUrl = `ws://127.0.0.1:${port}/ws/chat`;

  const suffix = Date.now().toString(36) + crypto.randomBytes(2).toString('hex');
  const custAEmail = `custa_${suffix}@austec-sec-test.local`;
  const custAPhone = `09991${String(Math.floor(10000 + Math.random() * 89999))}`;
  const custBEmail = `custb_${suffix}@austec-sec-test.local`;
  const custBPhone = `09992${String(Math.floor(10000 + Math.random() * 89999))}`;
  const cskhEmail = `cskh_${suffix}@austec-sec-test.local`;
  const cskhPhone = `09993${String(Math.floor(10000 + Math.random() * 89999))}`;
  const adminEmail = `admin_${suffix}@austec-sec-test.local`;
  const adminPhone = `09994${String(Math.floor(10000 + Math.random() * 89999))}`;
  const adminId = `SEC-ADMIN-${suffix}`;
  const testHwDoor = `WIFIRF_TT_SEC_${suffix.toUpperCase()}`;
  const testHwCam = `CAM_SEC_${suffix.toUpperCase()}`;
  const testProdId = `SEC-PROD-${suffix}`;
  const createdOrderIds: string[] = [];

  try {
    // Seed 1 temporary ADMIN directly in DB (bcrypt password) for testing 2FA & approvals
    const adminHash = await bcrypt.hash('AdminPass!2026', 10);
    await postgresClient.query(
      `INSERT INTO public.users (id, full_name, email, phone_number, role, password, has_password, auth_provider, email_verified, phone_verified, approval_status, admin_portal_status, is_active, token_version, registered_at)
       VALUES ($1, 'Test Admin', $2, $3, 'ADMIN', $4, true, 'local', true, true, 'APPROVED', 'APPROVED', true, 0, NOW()::text)`,
      [adminId, adminEmail, adminPhone, adminHash]
    );

    // ------------------------------------------------------------------
    // 1. PUBLIC ENDPOINTS REGRESSION
    // ------------------------------------------------------------------
    console.log('\n[1] Public Endpoints Regression');
    const health = await reqJson(baseUrl, 'GET', '/api/health');
    assert(health.status === 200 && health.data?.dbConnected === true, 'GET /api/health returns 200 with dbConnected=true');

    const runtime = await reqJson(baseUrl, 'GET', '/api/config/runtime');
    assert(runtime.status === 200 && runtime.data?.success === true && Boolean(runtime.data?.mqtt?.host), 'GET /api/config/runtime returns dynamic MQTT/MediaMTX config');

    const pubCfg = await reqJson(baseUrl, 'GET', '/api/auth/public-config');
    assert(pubCfg.status === 200 && pubCfg.data?.success === true, 'GET /api/auth/public-config returns 200');

    const catalog = await reqJson(baseUrl, 'GET', '/api/protocols/catalog');
    assert(catalog.status === 200 && catalog.data?.success === true, 'GET /api/protocols/catalog returns 200');

    // ------------------------------------------------------------------
    // 2. MANDATORY REGISTRATION OTP + INDEPENDENT EMAIL/ZALO COOLDOWN
    // ------------------------------------------------------------------
    console.log('\n[2] Mandatory Registration OTP & Independent Gmail/Zalo Cooldown');
    const regNoOtp = await reqJson(baseUrl, 'POST', '/api/auth/register', {
      body: {
        fullName: 'Khach Hang A',
        email: custAEmail,
        phoneNumber: custAPhone,
        password: 'Password123!',
        portal: 'web',
      },
    });
    assert(regNoOtp.status === 400, 'Register without OTP is rejected (400)', `got ${regNoOtp.status}`);

    const otpEmailRes = await reqJson(baseUrl, 'POST', '/api/auth/register/request-otp', {
      body: { email: custAEmail, phoneNumber: custAPhone, channel: 'EMAIL', portal: 'web' },
    });
    assert(otpEmailRes.status === 200 && otpEmailRes.data?.success === true, 'Request Register OTP via EMAIL succeeds');

    const otpEmailDup = await reqJson(baseUrl, 'POST', '/api/auth/register/request-otp', {
      body: { email: custAEmail, phoneNumber: custAPhone, channel: 'EMAIL', portal: 'web' },
    });
    assert(otpEmailDup.status === 400, 'Immediate resend on SAME channel (EMAIL) blocked by cooldown');

    const otpZaloRes = await reqJson(baseUrl, 'POST', '/api/auth/register/request-otp', {
      body: { email: custAEmail, phoneNumber: custAPhone, channel: 'ZALO', portal: 'web' },
    });
    assert(otpZaloRes.status === 200 && otpZaloRes.data?.success === true, 'Immediate switch EMAIL -> ZALO succeeds with 0s wait!');

    const custAZaloOtp = capturedOtps.filter((o) => o.channel === 'ZALO' && o.target === custAPhone).pop();
    assert(Boolean(custAZaloOtp?.code), 'Captured 6-digit Register OTP sent via Zalo');

    const regCustA = await reqJson(baseUrl, 'POST', '/api/auth/register', {
      body: {
        fullName: 'Khach Hang A',
        email: custAEmail,
        phoneNumber: custAPhone,
        password: 'Password123!',
        portal: 'web',
        otpCode: custAZaloOtp!.code,
        otpChallengeId: otpZaloRes.data.challengeId,
        otpChannel: 'ZALO',
      },
    });
    assert(
      regCustA.status === 200 && regCustA.data?.success === true && regCustA.data?.user?.role === 'CUSTOMER' && Boolean(regCustA.data?.token),
      'Customer registers with OTP and activates IMMEDIATELY without admin approval'
    );
    const custAToken: string = regCustA.data.token;
    const custAId: string = regCustA.data.user.id;

    // Register Customer B
    const otpCustB = await reqJson(baseUrl, 'POST', '/api/auth/register/request-otp', {
      body: { email: custBEmail, phoneNumber: custBPhone, channel: 'EMAIL', portal: 'mobile' },
    });
    const custBOtp = capturedOtps.filter((o) => o.channel === 'EMAIL' && o.target === custBEmail).pop();
    const regCustB = await reqJson(baseUrl, 'POST', '/api/auth/register', {
      body: {
        fullName: 'Khach Hang B',
        email: custBEmail,
        phoneNumber: custBPhone,
        password: 'Password123!',
        portal: 'mobile',
        otpCode: custBOtp!.code,
        otpChallengeId: otpCustB.data.challengeId,
      },
    });
    assert(regCustB.status === 200 && Boolean(regCustB.data?.token), 'Customer B registers cleanly on mobile portal');
    const custBToken: string = regCustB.data.token;

    // ------------------------------------------------------------------
    // 3. ADMIN 2FA (EMAIL -> ZALO BUG FIX) & AUDIENCE SEPARATION
    // ------------------------------------------------------------------
    console.log('\n[3] Admin 2FA (Email -> Zalo switch) & Token Audience Separation');
    const adminMobileLogin = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: adminEmail, password: 'AdminPass!2026', portal: 'mobile' },
    });
    assert(adminMobileLogin.status === 200 && Boolean(adminMobileLogin.data?.token), 'Admin login on mobile portal returns customer-scoped token');
    const adminMobileToken: string = adminMobileLogin.data.token;

    const bypassAttempt = await reqJson(baseUrl, 'GET', '/api/admin/staff', { token: adminMobileToken });
    assert(bypassAttempt.status === 403, 'CRITICAL: Admin mobile token (aud=customer) REJECTED (403) on /api/admin/staff (2FA bypass killed!)', `got ${bypassAttempt.status}`);

    const adminWebLogin = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: adminEmail, password: 'AdminPass!2026', portal: 'admin' },
    });
    assert(
      adminWebLogin.status === 200 && adminWebLogin.data?.require2FA === true && Boolean(adminWebLogin.data?.preAuthToken) && !adminWebLogin.data?.token,
      'Admin login on admin portal enforces 2FA preAuthToken'
    );
    const preAuthToken: string = adminWebLogin.data.preAuthToken;

    const twoFaEmail = await reqJson(baseUrl, 'POST', '/api/auth/verify/request', {
      body: { purpose: 'ADMIN_LOGIN_2FA', channel: 'EMAIL', preAuthToken },
    });
    assert(twoFaEmail.status === 200 && twoFaEmail.data?.success === true, 'Admin 2FA send via EMAIL succeeds');

    const twoFaZalo = await reqJson(baseUrl, 'POST', '/api/auth/verify/request', {
      body: { purpose: 'ADMIN_LOGIN_2FA', channel: 'ZALO', preAuthToken },
    });
    assert(twoFaZalo.status === 200 && twoFaZalo.data?.success === true, 'Admin 2FA immediate switch EMAIL -> ZALO succeeds (user bug fixed!)');

    const adminZaloOtp = capturedOtps.filter((o) => o.purpose === 'ADMIN_LOGIN_2FA' && o.channel === 'ZALO').pop();
    const verify2fa = await reqJson(baseUrl, 'POST', '/api/auth/login/verify-2fa', {
      body: { preAuthToken, code: adminZaloOtp!.code, challengeId: twoFaZalo.data.challengeId },
    });
    assert(verify2fa.status === 200 && Boolean(verify2fa.data?.token), 'Admin 2FA verification with Zalo OTP returns admin-scoped JWT');
    const adminToken: string = verify2fa.data.token;

    const adminStaffCheck = await reqJson(baseUrl, 'GET', '/api/admin/staff', { token: adminToken });
    assert(adminStaffCheck.status === 200 && adminStaffCheck.data?.success === true, 'Verified Admin JWT (aud=admin) accesses /api/admin/staff (200)');

    // ------------------------------------------------------------------
    // 4. CSKH REGISTRATION APPROVAL & CUSTOMER UPGRADE REQUEST
    // ------------------------------------------------------------------
    console.log('\n[4] CSKH Registration, Admin-Only Approval & Customer->CSKH Upgrade');
    const otpCskh = await reqJson(baseUrl, 'POST', '/api/auth/register/request-otp', {
      body: { email: cskhEmail, phoneNumber: cskhPhone, channel: 'EMAIL', portal: 'admin' },
    });
    const cskhCode = capturedOtps.filter((o) => o.target === cskhEmail).pop();
    const regCskh = await reqJson(baseUrl, 'POST', '/api/auth/register', {
      body: {
        fullName: 'Nhan Vien CSKH',
        email: cskhEmail,
        phoneNumber: cskhPhone,
        password: 'CskhPassword1!',
        portal: 'admin',
        otpCode: cskhCode!.code,
        otpChallengeId: otpCskh.data.challengeId,
      },
    });
    assert(regCskh.status === 200 && regCskh.data?.pendingApproval === true && !regCskh.data?.token, 'New CSKH on Admin Web requires approval (pendingApproval=true, no token)');
    const cskhId: string = regCskh.data.user.id;

    const cskhLoginBefore = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: cskhEmail, password: 'CskhPassword1!', portal: 'admin' },
    });
    assert(cskhLoginBefore.data?.pendingApproval === true && !cskhLoginBefore.data?.token, 'Unapproved CSKH cannot enter Admin portal');

    // Customer A enters Admin Web -> submits CSKH upgrade while keeping Customer access
    const custAAdminTry = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: custAEmail, password: 'Password123!', portal: 'admin' },
    });
    assert(custAAdminTry.status === 200 && custAAdminTry.data?.pendingApproval === true, 'Existing Customer entering Admin Web submits pending CSKH request');

    const custAStillWorks = await reqJson(baseUrl, 'GET', '/api/auth/me', { token: custAToken });
    assert(custAStillWorks.status === 200 && custAStillWorks.data?.user?.role === 'CUSTOMER', 'Customer A keeps normal Customer access while CSKH request is pending');

    // Admin approves CSKH
    const approveCskh = await reqJson(baseUrl, 'POST', `/api/admin/staff/${cskhId}/approve`, { token: adminToken });
    assert(approveCskh.status === 200 && approveCskh.data?.success === true, 'ADMIN approves pending CSKH staff');

    // Customer login on User Web & Mobile App NEVER requires 2FA OTP
    const custWebLogin = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: custAEmail, password: 'Password123!', portal: 'web' },
    });
    assert(
      custWebLogin.status === 200 && custWebLogin.data?.require2FA === false && Boolean(custWebLogin.data?.token),
      'Customer login on User Web (portal=web) succeeds immediately WITHOUT 2FA OTP'
    );

    const custMobileLogin = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: custAEmail, password: 'Password123!', portal: 'mobile' },
    });
    assert(
      custMobileLogin.status === 200 && custMobileLogin.data?.require2FA === false && Boolean(custMobileLogin.data?.token),
      'Customer login on Mobile App (portal=mobile) succeeds immediately WITHOUT 2FA OTP'
    );

    // Approved CSKH logs into Admin portal -> MUST complete 2FA OTP (all Admin Web logins require 2FA)
    const cskhLoginAfter = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: cskhEmail, password: 'CskhPassword1!', portal: 'admin' },
    });
    assert(
      cskhLoginAfter.status === 200 &&
        cskhLoginAfter.data?.require2FA === true &&
        Boolean(cskhLoginAfter.data?.preAuthToken) &&
        !cskhLoginAfter.data?.token,
      'Approved CSKH logging into Admin Web requires 2FA OTP (no bypass)'
    );

    const cskh2faReq = await reqJson(baseUrl, 'POST', '/api/auth/verify/request', {
      body: { purpose: 'ADMIN_LOGIN_2FA', channel: 'EMAIL', preAuthToken: cskhLoginAfter.data.preAuthToken },
    });
    assert(cskh2faReq.status === 200 && cskh2faReq.data?.success === true, 'CSKH 2FA OTP request via EMAIL succeeds');
    const cskh2faOtp = capturedOtps.filter((o) => o.purpose === 'ADMIN_LOGIN_2FA' && o.target === cskhEmail).pop();
    const cskh2faVerify = await reqJson(baseUrl, 'POST', '/api/auth/login/verify-2fa', {
      body: {
        preAuthToken: cskhLoginAfter.data.preAuthToken,
        code: cskh2faOtp!.code,
        challengeId: cskh2faReq.data.challengeId,
      },
    });
    assert(
      cskh2faVerify.status === 200 && Boolean(cskh2faVerify.data?.token),
      'Approved CSKH completes 2FA OTP and receives admin-scoped JWT'
    );
    const cskhToken: string = cskh2faVerify.data.token;

    // Approved CSKH logging into User Web or Mobile App does NOT require 2FA OTP (customer-scoped)
    const cskhMobileLogin = await reqJson(baseUrl, 'POST', '/api/auth/login', {
      body: { identifier: cskhEmail, password: 'CskhPassword1!', portal: 'mobile' },
    });
    assert(
      cskhMobileLogin.status === 200 && cskhMobileLogin.data?.require2FA === false && Boolean(cskhMobileLogin.data?.token),
      'CSKH logging into Mobile App (portal=mobile) skips 2FA and gets customer-scoped token'
    );

    // CSKH CANNOT approve Customer A's pending CSKH request (ONLY ADMIN can approve!)
    const cskhApproveTry = await reqJson(baseUrl, 'POST', `/api/admin/staff/${custAId}/approve`, { token: cskhToken });
    assert(cskhApproveTry.status === 403, 'CSKH is FORBIDDEN (403) from approving pending Admin/CSKH accounts', `got ${cskhApproveTry.status}`);

    // CSKH CANNOT escalate/modify ADMIN via /api/admin/customers/:adminId
    const cskhEscalate = await reqJson(baseUrl, 'PUT', `/api/admin/customers/${adminId}`, {
      token: cskhToken,
      body: { fullName: 'Hacked Admin', isActive: false },
    });
    assert(cskhEscalate.status === 400 || cskhEscalate.status === 403, 'CSKH blocked from editing ADMIN via customer endpoint', `got ${cskhEscalate.status}`);

    // ------------------------------------------------------------------
    // 5. FOREIGN CHALLENGE-ID PASSWORD RESET ATTACK BLOCKED
    // ------------------------------------------------------------------
    console.log('\n[5] Foreign challengeId Password Reset Takeover Blocked');
    const fpReqB = await reqJson(baseUrl, 'POST', '/api/auth/forgot-password/request', {
      body: { identifier: custBEmail, channel: 'EMAIL' },
    });
    const fpOtpB = capturedOtps.filter((o) => o.purpose === 'FORGOT_PASSWORD' && o.target === custBEmail).pop();
    const fpHijack = await reqJson(baseUrl, 'POST', '/api/auth/forgot-password/confirm', {
      body: {
        identifier: custAEmail,
        challengeId: fpReqB.data.challengeId,
        code: fpOtpB!.code,
        newPassword: 'HackedPassword!99',
        confirmPassword: 'HackedPassword!99',
      },
    });
    assert(fpHijack.status === 400, 'CRITICAL: Foreign challengeId password reset against Victim A REJECTED (400)', `got ${fpHijack.status}`);

    // ------------------------------------------------------------------
    // 6. UNAUTHENTICATED & RBAC LOCKDOWN CHECKS
    // ------------------------------------------------------------------
    console.log('\n[6] Unauthenticated & RBAC Lockdown Verification');
    for (const [m, p] of [
      ['POST', '/api/mqtt/publish'],
      ['GET', '/api/dashboard/stats'],
      ['GET', '/api/admin/orders'],
      ['GET', '/api/admin/settings'],
      ['GET', '/api/admin/roles'],
      ['GET', '/api/notifications'],
      ['POST', '/api/upload/image'],
      ['POST', '/api/blackbox/logs'],
      ['GET', `/api/devices/${testHwCam}/camera/stream`],
      ['GET', `/api/devices/${testHwCam}/camera/snapshot`],
    ]) {
      const r = await reqJson(baseUrl, m, p, { body: m === 'POST' ? {} : undefined });
      assert(r.status === 401, `Unauthenticated ${m} ${p} -> 401`, `got ${r.status}`);
    }

    for (const [m, p] of [
      ['POST', '/api/mqtt/publish'],
      ['GET', '/api/dashboard/stats'],
      ['GET', '/api/admin/orders'],
      ['GET', '/api/admin/settings'],
      ['GET', '/api/admin/roles'],
      ['POST', '/api/blackbox/logs'],
    ]) {
      const r = await reqJson(baseUrl, m, p, { token: custAToken, body: m === 'POST' ? {} : undefined });
      assert(r.status === 403, `Customer ${m} ${p} -> 403 Forbidden`, `got ${r.status}`);
    }

    // ------------------------------------------------------------------
    // 7. DEVICE PAIRING (NO QR REQUIRED), ANTI-IDOR, ANTI-HIJACK & CAMERA STREAM
    // ------------------------------------------------------------------
    console.log('\n[7] Device Pairing (no QR required), Anti-IDOR, Anti-Hijack & Signed Camera Stream');
    const pairA = await reqJson(baseUrl, 'POST', '/api/devices/pair', {
      token: custAToken,
      body: { hardwareId: testHwDoor, customName: 'Cua Cuon Test A', location: 'Gara A' },
    });
    assert(pairA.status === 200 && pairA.data?.success === true, 'Customer A pairs device without qrHash (decision #5)');

    const pairCamA = await reqJson(baseUrl, 'POST', '/api/devices/pair', {
      token: custAToken,
      body: { hardwareId: testHwCam, customName: 'Camera Test A', location: 'Cong A' },
    });
    assert(pairCamA.status === 200 && pairCamA.data?.success === true, 'Customer A pairs camera device');

    // Customer B IDOR attempts against Customer A's devices
    const idorCtrl = await reqJson(baseUrl, 'POST', '/api/devices/control', {
      token: custBToken,
      body: { hardwareId: testHwDoor, command: 'OPEN' },
    });
    assert(idorCtrl.status === 403, 'Customer B blocked (403) from controlling Customer A device', `got ${idorCtrl.status}`);

    const idorHist = await reqJson(baseUrl, 'GET', `/api/devices/${testHwDoor}/history`, { token: custBToken });
    assert(idorHist.status === 403, 'Customer B blocked (403) from reading Customer A device history');

    const idorMembers = await reqJson(baseUrl, 'POST', `/api/devices/${testHwDoor}/members`, {
      token: custBToken,
      body: { memberName: 'Hacker', phoneNumber: custBPhone, role: 'OWNER' },
    });
    assert(idorMembers.status === 403, 'Customer B blocked (403) from adding self as OWNER member on Customer A device');

    const idorCam = await reqJson(baseUrl, 'GET', `/api/devices/${testHwCam}/camera/stream`, { token: custBToken });
    assert(idorCam.status === 403, 'Customer B blocked (403) from viewing Customer A camera stream');

    const hijackOnline = await reqJson(baseUrl, 'POST', '/api/devices/pair', {
      token: custBToken,
      body: { hardwareId: testHwDoor, customName: 'Hijacked Door' },
    });
    assert(hijackOnline.status === 403 || hijackOnline.status === 409, 'Customer B blocked (403/409) from remotely hijacking Customer A online device', `got ${hijackOnline.status}`);

    // Customer A accesses own camera stream & signed snapshot
    const ownCamStream = await reqJson(baseUrl, 'GET', `/api/devices/${testHwCam}/camera/stream`, { token: custAToken });
    assert(
      ownCamStream.status === 200 && Boolean(ownCamStream.data?.streamToken) && String(ownCamStream.data?.endpoints?.snapshot || '').includes('token='),
      'Customer A gets signed streamToken & authenticated snapshot URL'
    );
    const snapRes = await reqJson(baseUrl, 'GET', ownCamStream.data.endpoints.snapshot);
    assert(snapRes.status === 200, 'Signed snapshot URL returns 200 OK', `got ${snapRes.status}`);

    // ------------------------------------------------------------------
    // 8. ORDER PRICE TAMPERING BLOCKED
    // ------------------------------------------------------------------
    console.log('\n[8] Order Server-Side Price Calculation (Anti-Price-Tampering)');
    await postgresClient.query(
      `INSERT INTO products (id, name, category_tag, price, stock_quantity, is_published, created_at, updated_at)
       VALUES ($1, 'San Pham Test Gia', 'DOOR', 10000000, 10, true, NOW()::text, NOW()::text)`,
      [testProdId]
    );
    const tamperedOrder = await reqJson(baseUrl, 'POST', '/api/shop/orders', {
      token: custAToken,
      body: {
        customerName: 'Khach Hang A',
        customerPhone: custAPhone,
        shippingAddress: 'Ha Noi',
        totalAmount: 1,
        status: 'COMPLETED',
        items: [{ productId: testProdId, quantity: 2, unitPrice: 1 }],
      },
    });
    if (tamperedOrder.data?.order?.id) createdOrderIds.push(tamperedOrder.data.order.id);
    assert(
      tamperedOrder.status === 200 &&
        Number(tamperedOrder.data?.order?.totalAmount) === 20000000 &&
        tamperedOrder.data?.order?.status === 'PENDING',
      'Server ignores forged unitPrice=1 / status=COMPLETED and computes 20,000,000 VND + PENDING',
      `got total=${tamperedOrder.data?.order?.totalAmount} status=${tamperedOrder.data?.order?.status}`
    );

    // ------------------------------------------------------------------
    // 9. WEBSOCKET /ws/chat JWT AUTHENTICATION & ISOLATION
    // ------------------------------------------------------------------
    console.log('\n[9] WebSocket /ws/chat JWT Auth & Unauthenticated Forgery Rejection');
    const unauthWsClosed = await new Promise<{ gotError: boolean; closeCode: number }>((resolve) => {
      let gotError = false;
      const ws = new WebSocket(wsUrl);
      ws.on('open', () => {
        ws.send(JSON.stringify({ type: 'JOIN', role: 'ADMIN', userId: 'fake-admin' }));
      });
      ws.on('message', (buf) => {
        try {
          const parsed = JSON.parse(buf.toString());
          if (parsed.type === 'ERROR') gotError = true;
        } catch {}
      });
      ws.on('close', (code) => resolve({ gotError, closeCode: code }));
      setTimeout(() => {
        try { ws.close(); } catch {}
        resolve({ gotError, closeCode: -1 });
      }, 3000);
    });
    assert(unauthWsClosed.gotError && unauthWsClosed.closeCode === 4401, 'Unauthenticated WS JOIN {role: ADMIN} rejected with ERROR + close 4401', JSON.stringify(unauthWsClosed));

    const authedWsOk = await new Promise<boolean>((resolve) => {
      const ws = new WebSocket(`${wsUrl}?token=${encodeURIComponent(custAToken)}`);
      ws.on('open', () => {
        ws.send(JSON.stringify({ type: 'JOIN', token: custAToken }));
      });
      ws.on('message', (buf) => {
        try {
          const parsed = JSON.parse(buf.toString());
          if (parsed.type === 'JOINED' && parsed.role === 'CUSTOMER') {
            ws.close();
            resolve(true);
          }
        } catch {}
      });
      setTimeout(() => {
        try { ws.close(); } catch {}
        resolve(false);
      }, 3000);
    });
    assert(authedWsOk, 'Authenticated Customer JWT connects & receives JOINED on /ws/chat');

    // ------------------------------------------------------------------
    // 10. LOGOUT & IMMEDIATE TOKEN REVOCATION
    // ------------------------------------------------------------------
    console.log('\n[10] Logout & Immediate JWT Revocation (token_version)');
    const logoutRes = await reqJson(baseUrl, 'POST', '/api/auth/logout', { token: custAToken });
    assert(logoutRes.status === 200 && logoutRes.data?.success === true, 'POST /api/auth/logout succeeds');

    const afterLogout = await reqJson(baseUrl, 'GET', '/api/auth/me', { token: custAToken });
    assert(afterLogout.status === 401, 'Revoked JWT is IMMEDIATELY rejected (401) after logout', `got ${afterLogout.status}`);
  } finally {
    // Cleanup ALL temporary test rows so PostgreSQL stays 100% spotless
    try {
      for (const oid of createdOrderIds) {
        await postgresClient.query('DELETE FROM orders WHERE id = $1', [oid]).catch(() => {});
      }
      await postgresClient.query('DELETE FROM products WHERE id = $1', [testProdId]).catch(() => {});
      await postgresClient.query('DELETE FROM device_permissions WHERE LOWER(hardware_id) IN (LOWER($1), LOWER($2))', [testHwDoor, testHwCam]).catch(() => {});
      await postgresClient.query('DELETE FROM device_instances WHERE LOWER(hardware_id) IN (LOWER($1), LOWER($2))', [testHwDoor, testHwCam]).catch(() => {});
      await postgresClient.query('DELETE FROM device_inventory WHERE LOWER(hardware_id) IN (LOWER($1), LOWER($2))', [testHwDoor, testHwCam]).catch(() => {});
      await postgresClient.query('DELETE FROM blackbox_logs WHERE LOWER(hardware_id) IN (LOWER($1), LOWER($2))', [testHwDoor, testHwCam]).catch(() => {});
      await postgresClient.query(
        `DELETE FROM otp_verifications WHERE target IN ($1, $2, $3, $4, $5, $6, $7, $8)`,
        [custAEmail, custAPhone, custBEmail, custBPhone, cskhEmail, cskhPhone, adminEmail, adminPhone]
      ).catch(() => {});
      await postgresClient.query(
        `DELETE FROM public.users WHERE email IN ($1, $2, $3, $4)`,
        [custAEmail, custBEmail, cskhEmail, adminEmail]
      ).catch(() => {});
      AuthService.invalidateUserCache();
    } catch (_) {}

    server.close();
    await postgresClient.getPool()?.end().catch(() => {});
  }

  console.log('\n==================================================================');
  console.log(`SUMMARY: ${passed} PASSED, ${failed} FAILED`);
  if (failures.length > 0) {
    console.log('FAILED CASES:\n - ' + failures.join('\n - '));
  }
  console.log('==================================================================');
  process.exit(failed > 0 ? 1 : 0);
}

runSuite().catch((err) => {
  console.error('UNCAUGHT TEST ERROR:', err);
  process.exit(1);
});
