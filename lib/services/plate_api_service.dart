import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:image_picker/image_picker.dart';

class PlatePredictionResult {
  const PlatePredictionResult({
    required this.success,
    required this.plateNumber,
    required this.confidence,
    this.bbox,
    required this.processingTimeMs,
  });

  factory PlatePredictionResult.fromJson(Map<String, dynamic> json) {
    final rawBbox = json['bbox'];
    List<int>? parsedBbox;
    if (rawBbox is List && rawBbox.length == 4) {
      parsedBbox = rawBbox
          .map((item) => (item as num).round())
          .toList(growable: false);
    }

    return PlatePredictionResult(
      success: json['success'] as bool? ?? true,
      plateNumber: (json['plate_number'] as String? ?? '').trim(),
      confidence: (json['confidence'] as num? ?? 0).toDouble().clamp(0.0, 1.0),
      bbox: parsedBbox,
      processingTimeMs: (json['processing_time_ms'] as num? ?? 0).round(),
    );
  }

  final bool success;
  final String plateNumber;
  final double confidence;
  final List<int>? bbox;
  final int processingTimeMs;

  int get confidencePercent => (confidence * 100).round();
}

class PlateApiException implements Exception {
  const PlateApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class PlateApiService {
  PlateApiService({
    String? baseUrl,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 25),
  }) : baseUrl = _normalizeBaseUrl(baseUrl ?? defaultBaseUrl),
       _client = client ?? http.Client();

  /// URL default untuk Android Emulator agar terhubung ke localhost komputer host.
  static const String defaultBaseUrl = 'http://10.0.2.2:8000';

  /// Contoh URL untuk perangkat fisik di jaringan Wi-Fi lokal yang sama:
  /// static const String localWifiBaseUrl = 'http://192.168.1.100:8000';
  final String baseUrl;
  final Duration requestTimeout;
  final http.Client _client;

  static String _normalizeBaseUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Future<Map<String, dynamic>> checkHealth() async {
    final uri = Uri.parse('$baseUrl/health');
    try {
      final response = await _client
          .get(uri)
          .timeout(const Duration(seconds: 6));
      final body = _decodeJsonMap(response.body);
      if (response.statusCode != 200) {
        throw PlateApiException(
          body['detail']?.toString() ??
              'Server merespons dengan kode ${response.statusCode}.',
          statusCode: response.statusCode,
        );
      }
      return body;
    } on TimeoutException {
      throw const PlateApiException(
        'Koneksi ke server timeout saat memeriksa status backend.',
      );
    } on SocketException {
      throw PlateApiException(
        'Tidak dapat menjangkau server di $baseUrl. Pastikan FastAPI berjalan.',
      );
    } on http.ClientException catch (exc) {
      throw PlateApiException('Gagal menghubungi server: ${exc.message}');
    }
  }

  Future<PlatePredictionResult> predictPlate(XFile imageFile) async {
    final uri = Uri.parse('$baseUrl/predict');
    final request = http.MultipartRequest('POST', uri);

    try {
      final mediaType = _resolveImageMediaType(imageFile.path);
      final bytes = await imageFile.readAsBytes();
      final fileName = imageFile.name.isNotEmpty
          ? imageFile.name
          : imageFile.path.split(Platform.pathSeparator).last;
      final multipartFile = http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: fileName.isNotEmpty ? fileName : 'plate.jpg',
        contentType: mediaType,
      );
      request.files.add(multipartFile);

      final streamedResponse = await _client
          .send(request)
          .timeout(requestTimeout);
      final response = await http.Response.fromStream(
        streamedResponse,
      ).timeout(requestTimeout);

      final body = _decodeJsonMap(response.body);
      if (response.statusCode == 200) {
        final result = PlatePredictionResult.fromJson(body);
        if (result.plateNumber.isEmpty) {
          throw const PlateApiException(
            'Plat nomor tidak terdeteksi pada gambar.',
            statusCode: 422,
          );
        }
        return result;
      }

      final detail = body['detail']?.toString();
      switch (response.statusCode) {
        case 400:
          throw PlateApiException(
            detail ?? 'Format gambar tidak valid.',
            statusCode: 400,
          );
        case 422:
          throw PlateApiException(
            detail ?? 'Plat nomor tidak terdeteksi pada gambar.',
            statusCode: 422,
          );
        case 500:
          throw PlateApiException(
            detail ?? 'Terjadi kesalahan internal pada server ML.',
            statusCode: 500,
          );
        default:
          throw PlateApiException(
            detail ?? 'Gagal memproses gambar (HTTP ${response.statusCode}).',
            statusCode: response.statusCode,
          );
      }
    } on PlateApiException {
      rethrow;
    } on TimeoutException {
      throw const PlateApiException(
        'Waktu permintaan habis. Periksa koneksi jaringan atau coba gambar lebih kecil.',
      );
    } on SocketException {
      throw PlateApiException(
        'Tidak dapat terhubung ke server ($baseUrl). Pastikan backend FastAPI aktif.',
      );
    } on http.ClientException catch (exc) {
      throw PlateApiException('Koneksi gagal: ${exc.message}');
    }
  }

  MediaType _resolveImageMediaType(String filePath) {
    final lower = filePath.toLowerCase();
    if (lower.endsWith('.png')) {
      return MediaType('image', 'png');
    }
    if (lower.endsWith('.webp')) {
      return MediaType('image', 'webp');
    }
    return MediaType('image', 'jpeg');
  }

  Map<String, dynamic> _decodeJsonMap(String rawBody) {
    if (rawBody.trim().isEmpty) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Abaikan respons non-JSON dan kembalikan map kosong sebagai fallback pesan error.
    }
    return const <String, dynamic>{};
  }
}
