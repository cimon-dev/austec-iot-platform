const { S3Client, PutObjectCommand } = require('@aws-sdk/client-s3');
const fs = require('fs');
const path = require('path');

const s3 = new S3Client({
  region: 'auto',
  endpoint: 'https://3a2142b45c2f1bc8c78db6a8f7abb11d.r2.cloudflarestorage.com',
  credentials: {
    accessKeyId: 'cec868128e2417eef6a9c76c6592aa8c',
    secretAccessKey: '8a3d5f86feb452d95a2b6e7ed3acc4079b1250ea8134f448728d98097bbcec4b'
  }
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
      Bucket: 'austec-media',
      Key: uploadVersionKey,
      Body: file,
      ContentType: 'application/vnd.android.package-archive',
      CacheControl: 'public, max-age=31536000, immutable'
    }));
    console.log(`-> Success: https://pub-fd6df13a6cc4417c8cf0051aebc9758d.r2.dev/${uploadVersionKey}`);
  }

  console.log('2. Uploading releases/Austec_IoT_latest.apk...');
  await s3.send(new PutObjectCommand({
    Bucket: 'austec-media',
    Key: 'releases/Austec_IoT_latest.apk',
    Body: file,
    ContentType: 'application/vnd.android.package-archive',
    CacheControl: 'public, max-age=60, no-cache'
  }));
  console.log('-> Success: https://pub-fd6df13a6cc4417c8cf0051aebc9758d.r2.dev/releases/Austec_IoT_latest.apk');
}

main().catch(err => {
  console.error('Upload failed:', err);
  process.exit(1);
});

