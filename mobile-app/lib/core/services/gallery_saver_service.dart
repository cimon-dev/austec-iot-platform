import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class GallerySaveResult {
  final bool success;
  final String? savedPath;
  final String? error;

  const GallerySaveResult({
    required this.success,
    this.savedPath,
    this.error,
  });
}

class GallerySaverService {
  static const MethodChannel _channel = MethodChannel('vn.austec.smarthome/gallery');

  /// Lưu trực tiếp mảng byte JPEG vào kho ảnh thiết bị (Android MediaStore -> Pictures/Austec).
  static Future<GallerySaveResult> saveJpeg(
    Uint8List bytes, {
    required String fileName,
    String album = 'Austec',
  }) async {
    if (bytes.isEmpty) {
      return const GallerySaveResult(success: false, error: 'Dữ liệu ảnh trống.');
    }

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final dynamic savedPath = await _channel.invokeMethod('saveImageToGallery', {
          'bytes': bytes,
          'fileName': fileName,
          'album': album,
        });
        return GallerySaveResult(
          success: true,
          savedPath: savedPath?.toString() ??
              (Platform.isIOS ? 'Photos/$fileName' : 'Pictures/$album/$fileName'),
        );
      } catch (e) {
        return GallerySaveResult(
          success: false,
          error: e.toString(),
        );
      }
    }

    // Dự phòng trên các nền tảng khác (iOS/Desktop)
    try {
      final folder = Directory('${Directory.systemTemp.path}/$album');
      if (!await folder.exists()) {
        await folder.create(recursive: true);
      }
      final file = File('${folder.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      return GallerySaveResult(success: true, savedPath: file.path);
    } catch (e) {
      return GallerySaveResult(success: false, error: e.toString());
    }
  }
}
