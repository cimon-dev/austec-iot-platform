const { S3Client, PutObjectCommand } = require('@aws-sdk/client-s3');
const fs = require('fs');
const path = require('path');
const dotenv = require('dotenv');

// Đọc khóa R2 từ backend/.env thay vì fix cứng trong Git
dotenv.config({ path: path.resolve(__dirname, '../.env') });

const accountId = (process.env.R2_ACCOUNT_ID || '').trim();
const accessKeyId = (process.env.R2_ACCESS_KEY_ID || '').trim();
const secretAccessKey = (process.env.R2_SECRET_ACCESS_KEY || '').trim();
const bucketName = (process.env.R2_BUCKET_NAME || 'austec-media').trim();
const publicDomain = (process.env.R2_PUBLIC_DOMAIN || '').trim().replace(/\/+$/, '');

if (!accountId || !accessKeyId || !secretAccessKey) {
  console.error('Missing R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, or R2_SECRET_ACCESS_KEY in backend/.env');
  process.exit(1);
}

const s3 = new S3Client({
  region: 'auto',
  endpoint: `https://${accountId}.r2.cloudflarestorage.com`,
  credentials: { accessKeyId, secretAccessKey },
});

async function main() {
  let verName = process.argv[2] || '';
  if (!verName) {
    try {
      const pubspec = fs.readFileSync(path.resolve(__dirname, '../../mobile-app/pubspec.yaml'), 'utf8');
      const m = pubspec.match(/^version:\s*([^\s+]+)/m);
      if (m) verName = m[1].trim();
    } catch (_) {}
  }

  const versionFileName = verName ? `Austec_IoT_v${verName}.apk` : 'Austec_IoT_latest.apk';
  const candidatePath = path.resolve(__dirname, `../../dist-apk/${versionFileName}`);
  const apkPath = fs.existsSync(candidatePath)
    ? candidatePath
    : path.resolve(__dirname, '../../dist-apk/Austec_IoT_latest.apk');
  const uploadVersionKey = `releases/${path.basename(apkPath)}`;

  console.log('Reading APK from:', apkPath);
  const file = fs.readFileSync(apkPath);
  console.log('Size:', (file.length / (1024 * 1024)).toFixed(2), 'MB');

  if (uploadVersionKey !== 'releases/Austec_IoT_latest.apk') {
    console.log(`1. Uploading ${uploadVersionKey}...`);
    await s3.send(new PutObjectCommand({
      Bucket: bucketName,
      Key: uploadVersionKey,
      Body: file,
      ContentType: 'application/vnd.android.package-archive',
      CacheControl: 'public, max-age=31536000, immutable',
    }));
    console.log(`-> Success: ${publicDomain}/${uploadVersionKey}`);
  }

  console.log('2. Uploading releases/Austec_IoT_latest.apk...');
  await s3.send(new PutObjectCommand({
    Bucket: bucketName,
    Key: 'releases/Austec_IoT_latest.apk',
    Body: file,
    ContentType: 'application/vnd.android.package-archive',
    CacheControl: 'public, max-age=60, no-cache',
  }));
  console.log(`-> Success: ${publicDomain}/releases/Austec_IoT_latest.apk`);
}

main().catch(err => {
  console.error('Upload failed:', err);
  process.exit(1);
});
