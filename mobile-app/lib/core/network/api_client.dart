import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../constants/api_config.dart';
import '../services/auth_service.dart';

class ApiResponse<T> {
  final bool success;
  final T? data;
  final String? message;
  final int statusCode;

  ApiResponse({
    required this.success,
    this.data,
    this.message,
    required this.statusCode,
  });
}

class ApiClient {
  static final ApiClient _instance = ApiClient._internal();
  factory ApiClient() => _instance;
  ApiClient._internal();

  String get baseUrl => ApiConfig.baseUrl;

  Map<String, String> _getHeaders({Map<String, String>? extraHeaders}) {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
    final token = AuthService().token;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    if (extraHeaders != null) {
      headers.addAll(extraHeaders);
    }
    return headers;
  }

  Future<ApiResponse<dynamic>> get(
    String endpoint, {
    Map<String, String>? queryParams,
    Map<String, String>? headers,
  }) async {
    try {
      var uri = Uri.parse('$baseUrl$endpoint');
      if (queryParams != null && queryParams.isNotEmpty) {
        uri = uri.replace(queryParameters: queryParams);
      }
      final response = await http.get(uri, headers: _getHeaders(extraHeaders: headers));
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] GET $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  Future<ApiResponse<dynamic>> post(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http.post(
        uri,
        headers: _getHeaders(extraHeaders: headers),
        body: body != null ? jsonEncode(body) : null,
      );
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] POST $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  Future<ApiResponse<dynamic>> put(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http.put(
        uri,
        headers: _getHeaders(extraHeaders: headers),
        body: body != null ? jsonEncode(body) : null,
      );
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] PUT $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  Future<ApiResponse<dynamic>> patch(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http.patch(
        uri,
        headers: _getHeaders(extraHeaders: headers),
        body: body != null ? jsonEncode(body) : null,
      );
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] PATCH $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  Future<ApiResponse<dynamic>> delete(
    String endpoint, {
    dynamic body,
    Map<String, String>? headers,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final response = await http.delete(
        uri,
        headers: _getHeaders(extraHeaders: headers),
        body: body != null ? jsonEncode(body) : null,
      );
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] DELETE $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  static MediaType _detectMediaType(String filename, List<int> bytes) {
    // 1. Magic bytes check for common image / PDF types (handles Android/iOS temp names)
    if (bytes.length >= 12) {
      if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
        return MediaType('image', 'jpeg');
      }
      if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) {
        return MediaType('image', 'png');
      }
      if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38) {
        return MediaType('image', 'gif');
      }
      if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
          bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50) {
        return MediaType('image', 'webp');
      }
      if (bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46) {
        return MediaType('application', 'pdf');
      }
    }

    // 2. Extension fallback
    final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
    switch (ext) {
      case 'jpg':
      case 'jpeg':
        return MediaType('image', 'jpeg');
      case 'png':
        return MediaType('image', 'png');
      case 'webp':
        return MediaType('image', 'webp');
      case 'gif':
        return MediaType('image', 'gif');
      case 'bmp':
        return MediaType('image', 'bmp');
      case 'heic':
        return MediaType('image', 'heic');
      case 'heif':
        return MediaType('image', 'heif');
      case 'mp4':
        return MediaType('video', 'mp4');
      case 'mov':
        return MediaType('video', 'quicktime');
      case 'webm':
        return MediaType('video', 'webm');
      case '3gp':
        return MediaType('video', '3gpp');
      case 'mp3':
        return MediaType('audio', 'mpeg');
      case 'm4a':
        return MediaType('audio', 'mp4');
      case 'wav':
        return MediaType('audio', 'wav');
      case 'ogg':
        return MediaType('audio', 'ogg');
      case 'pdf':
        return MediaType('application', 'pdf');
      case 'doc':
        return MediaType('application', 'msword');
      case 'docx':
        return MediaType('application', 'vnd.openxmlformats-officedocument.wordprocessingml.document');
      case 'xls':
        return MediaType('application', 'vnd.ms-excel');
      case 'xlsx':
        return MediaType('application', 'vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      case 'ppt':
        return MediaType('application', 'vnd.ms-powerpoint');
      case 'pptx':
        return MediaType('application', 'vnd.openxmlformats-officedocument.presentationml.presentation');
      case 'zip':
        return MediaType('application', 'zip');
      case 'txt':
        return MediaType('text', 'plain');
      case 'csv':
        return MediaType('text', 'csv');
      default:
        return MediaType('application', 'octet-stream');
    }
  }

  Future<ApiResponse<dynamic>> uploadMultipart(
    String endpoint, {
    required List<int> fileBytes,
    required String filename,
    String fieldName = 'file',
    Map<String, String>? fields,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl$endpoint');
      final request = http.MultipartRequest('POST', uri);

      final token = AuthService().token;
      if (token != null && token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }

      if (fields != null) {
        request.fields.addAll(fields);
      }

      final detectedMediaType = _detectMediaType(filename, fileBytes);
      final safeFilename = filename.contains('.')
          ? filename
          : (detectedMediaType.type == 'image'
              ? '${filename.isEmpty ? "photo" : filename}.${detectedMediaType.subtype == "jpeg" ? "jpg" : detectedMediaType.subtype}'
              : (filename.isEmpty ? 'attachment.bin' : filename));

      final multipartFile = http.MultipartFile.fromBytes(
        fieldName,
        fileBytes,
        filename: safeFilename,
        contentType: detectedMediaType,
      );
      request.files.add(multipartFile);

      final streamedResponse = await request.send().timeout(const Duration(seconds: 45));
      final response = await http.Response.fromStream(streamedResponse);
      return _parseResponse(response);
    } catch (e) {
      debugPrint('[ApiClient] UPLOAD $endpoint error: $e');
      return ApiResponse(success: false, message: e.toString(), statusCode: 500);
    }
  }

  ApiResponse<dynamic> _parseResponse(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      final bool isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      if (body is Map<String, dynamic>) {
        final bool statusSuccess = body['success'] == true || (isSuccess && !body.containsKey('success'));
        return ApiResponse(
          success: statusSuccess,
          data: body['data'] ?? body,
          message: body['message'] ?? body['error'],
          statusCode: response.statusCode,
        );
      }
      return ApiResponse(
        success: isSuccess,
        data: body,
        statusCode: response.statusCode,
      );
    } catch (_) {
      return ApiResponse(
        success: response.statusCode >= 200 && response.statusCode < 300,
        message: response.body,
        statusCode: response.statusCode,
      );
    }
  }
}
