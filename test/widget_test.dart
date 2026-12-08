import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'package:license_plate/app.dart';
import 'package:license_plate/models/scan_history.dart';
import 'package:license_plate/screens/scanner_screen.dart';
import 'package:license_plate/services/history_db_service.dart';
import 'package:license_plate/services/plate_api_service.dart';

final List<int> _validPng1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeImagePicker extends ImagePicker {
  _FakeImagePicker(this.fileToReturn);

  final XFile? fileToReturn;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    return fileToReturn;
  }
}

class _FakePlateApiService extends PlateApiService {
  _FakePlateApiService(this.result);

  final PlatePredictionResult result;

  @override
  Future<PlatePredictionResult> predictPlate(XFile imageFile) async {
    return result;
  }
}

class _FakeHistoryDbService extends HistoryDbService {
  final List<ScanHistory> saved = [];

  @override
  Future<int> insertHistory(ScanHistory item) async {
    saved.add(item);
    return saved.length;
  }

  @override
  Future<List<ScanHistory>> getAllHistory() async => List.of(saved);

  @override
  Future<int> deleteHistory(int id) async => 1;

  @override
  Future<int> clearHistory() async {
    saved.clear();
    return 1;
  }
}

void main() {
  testWidgets('Opens directly without login and shows Beranda, Scan, Riwayat', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const PlateScanApp());

    expect(find.text('Masuk'), findsNothing);
    expect(find.text('Siap untuk scan?'), findsOneWidget);
    expect(find.text('Riwayat'), findsOneWidget);

    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();

    expect(find.text('Kamera & Scan'), findsOneWidget);
    expect(find.text('Pilih dari Galeri'), findsOneWidget);
    expect(find.text('Ambil Foto'), findsOneWidget);
  });

  testWidgets('ScannerScreen displays confidence and saves edited plate', (
    WidgetTester tester,
  ) async {
    final tempDir = Directory.systemTemp.createTempSync('plate_test_');
    final tempImage = File('${tempDir.path}/sample.png')
      ..writeAsBytesSync(_validPng1x1);
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final apiService = _FakePlateApiService(
      const PlatePredictionResult(
        success: true,
        plateNumber: 'N 5709 HB',
        confidence: 0.91,
        bbox: [10, 20, 200, 80],
        processingTimeMs: 145,
      ),
    );
    final fakeDb = _FakeHistoryDbService();
    var notified = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScannerScreen(
            apiService: apiService,
            imagePicker: _FakeImagePicker(XFile(tempImage.path)),
            historyDbService: fakeDb,
            onHistorySaved: () => notified = true,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Pilih dari Galeri'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Confidence 91%'), findsOneWidget);
    expect(find.text('145 MS'), findsOneWidget);

    final fieldFinder = find.byType(TextFormField);
    expect(fieldFinder, findsOneWidget);
    expect(find.text('N 5709 HB'), findsOneWidget);

    await tester.enterText(fieldFinder, 'N 5708 HB');
    final listFinder = find.byType(ListView);
    await tester.drag(listFinder, const Offset(0, -300));
    await tester.pump();
    await tester.tap(find.text('Simpan & Konfirmasi Plat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Terkonfirmasi: N 5708 HB'), findsOneWidget);
    expect(notified, isTrue);
    expect(fakeDb.saved.single.plateNumber, 'N 5708 HB');
    expect(fakeDb.saved.single.regionName, 'Malang, Pasuruan, Probolinggo');
  });

  testWidgets('Server URL dialog opens and saves without dispose assertion', (
    WidgetTester tester,
  ) async {
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({'status': 'ok', 'model_loaded': true}),
        200,
      );
    });
    final apiService = PlateApiService(
      baseUrl: 'http://192.168.1.106:8000',
      client: mockClient,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ScannerScreen(apiService: apiService)),
      ),
    );

    await tester.tap(find.text('Ubah'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'http://192.168.0.106:8000');
    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('Server: http://192.168.0.106:8000'), findsOneWidget);
  });

  test('ScanHistory detects Indonesian plate regions', () {
    expect(
      ScanHistory.detectIndonesianRegion('N 5709 HB'),
      'Malang, Pasuruan, Probolinggo',
    );
    expect(
      ScanHistory.detectIndonesianRegion('AB 1895 KA'),
      'DI Yogyakarta',
    );
    expect(
      ScanHistory.detectIndonesianRegion('B 1067 NBF'),
      'Jabodetabek',
    );
  });

  test('PlateApiService sends multipart image and parses JSON', () async {
    final tempDir = await Directory.systemTemp.createTemp('plate_api_ok_');
    final tempImage = File('${tempDir.path}/sample.jpg')
      ..writeAsBytesSync(<int>[0xFF, 0xD8, 0xFF, 0xD9]);
    addTearDown(() => tempDir.delete(recursive: true));

    final mockClient = MockClient((request) async {
      expect(request.url.path, '/predict');
      expect(request.method, 'POST');
      return http.Response(
        jsonEncode({
          'success': true,
          'plate_number': 'N 5709 HB',
          'confidence': 0.91,
          'bbox': [10, 20, 200, 80],
          'processing_time_ms': 145,
        }),
        200,
      );
    });

    final service = PlateApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: mockClient,
    );

    final result = await service.predictPlate(XFile(tempImage.path));
    expect(result.plateNumber, 'N 5709 HB');
    expect(result.confidencePercent, 91);
    expect(result.processingTimeMs, 145);
  });

  test('PlateApiService maps 422 error to PlateApiException', () async {
    final tempDir = await Directory.systemTemp.createTemp('plate_api_test_');
    final tempImage = File('${tempDir.path}/sample.png')
      ..writeAsBytesSync(_validPng1x1);
    addTearDown(() => tempDir.delete(recursive: true));

    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': 'Plat nomor tidak terdeteksi pada gambar.'}),
        422,
      );
    });

    final service = PlateApiService(
      baseUrl: 'http://10.0.2.2:8000',
      client: mockClient,
    );

    expect(
      () => service.predictPlate(XFile(tempImage.path)),
      throwsA(
        isA<PlateApiException>()
            .having((e) => e.statusCode, 'statusCode', 422)
            .having(
              (e) => e.message,
              'message',
              'Plat nomor tidak terdeteksi pada gambar.',
            ),
      ),
    );
  });
}
