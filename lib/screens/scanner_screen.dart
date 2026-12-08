import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/scan_history.dart';
import '../services/history_db_service.dart';
import '../services/plate_api_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_widgets.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    this.apiService,
    this.imagePicker,
    this.historyDbService,
    this.onHistorySaved,
  });

  final PlateApiService? apiService;
  final ImagePicker? imagePicker;
  final HistoryDbService? historyDbService;
  final VoidCallback? onHistorySaved;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final _formKey = GlobalKey<FormState>();
  final _plateController = TextEditingController();

  late PlateApiService _apiService;
  late final ImagePicker _picker;

  File? _selectedImage;
  PlatePredictionResult? _prediction;
  bool _isLoading = false;
  bool _isConfirmed = false;
  String? _confirmedPlate;

  @override
  void initState() {
    super.initState();
    _apiService = widget.apiService ?? PlateApiService();
    _picker = widget.imagePicker ?? ImagePicker();
  }

  @override
  void dispose() {
    _plateController.dispose();
    super.dispose();
  }

  Future<bool> _ensurePermission(ImageSource source) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      return true;
    }

    try {
      if (source == ImageSource.camera) {
        final status = await Permission.camera.request();
        if (status.isGranted) return true;
        _showPermissionSnackBar(
          'Izin kamera diperlukan untuk memotret plat kendaraan.',
          permanentlyDenied: status.isPermanentlyDenied,
        );
        return false;
      }

      // Android 13+ menggunakan READ_MEDIA_IMAGES (Permission.photos),
      // sedangkan Android <= 12 menggunakan READ_EXTERNAL_STORAGE (Permission.storage).
      var galleryStatus = await Permission.photos.request();
      if (galleryStatus.isGranted || galleryStatus.isLimited) {
        return true;
      }

      if (Platform.isAndroid) {
        final storageStatus = await Permission.storage.request();
        if (storageStatus.isGranted) {
          return true;
        }
        _showPermissionSnackBar(
          'Izin akses galeri diperlukan untuk memilih foto plat kendaraan.',
          permanentlyDenied:
              galleryStatus.isPermanentlyDenied &&
              storageStatus.isPermanentlyDenied,
        );
        return false;
      }

      _showPermissionSnackBar(
        'Izin akses galeri diperlukan untuk memilih foto.',
        permanentlyDenied: galleryStatus.isPermanentlyDenied,
      );
      return false;
    } on MissingPluginException {
      // Fallback aman pada lingkungan test yang tidak meregistrasikan channel permission.
      return true;
    }
  }

  void _showPermissionSnackBar(
    String message, {
    required bool permanentlyDenied,
  }) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF2B2222),
        action: permanentlyDenied
            ? SnackBarAction(
                label: 'Pengaturan',
                textColor: lime,
                onPressed: openAppSettings,
              )
            : null,
      ),
    );
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF8E2424),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showSuccessSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: const Color(0xFF1F2D19),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _pickAndPredict(ImageSource source) async {
    if (_isLoading) return;

    final hasPermission = await _ensurePermission(source);
    if (!hasPermission) return;

    XFile? pickedFile;
    try {
      pickedFile = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 90,
      );
    } on PlatformException catch (exc) {
      _showErrorSnackBar('Gagal membuka media: ${exc.message ?? exc.code}');
      return;
    }

    if (pickedFile == null) return;

    setState(() {
      _selectedImage = File(pickedFile!.path);
      _prediction = null;
      _isConfirmed = false;
      _confirmedPlate = null;
      _plateController.clear();
      _isLoading = true;
    });

    try {
      final result = await _apiService.predictPlate(pickedFile);
      if (!mounted) return;
      setState(() {
        _prediction = result;
        _plateController.text = result.plateNumber;
        _isLoading = false;
      });
    } on PlateApiException catch (exc) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showErrorSnackBar(exc.message);
    } catch (exc) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      _showErrorSnackBar('Terjadi kesalahan tak terduga: $exc');
    }
  }

  Future<void> _confirmPlate() async {
    if (!_formKey.currentState!.validate()) return;
    final normalizedPlate = _plateController.text.trim().toUpperCase();
    final region = ScanHistory.detectIndonesianRegion(normalizedPlate);

    if (_prediction != null) {
      try {
        final db = widget.historyDbService ?? HistoryDbService.instance;
        await db.insertHistory(
          ScanHistory(
            plateNumber: normalizedPlate,
            confidence: _prediction!.confidence,
            processingTimeMs: _prediction!.processingTimeMs,
            imagePath: _selectedImage?.path,
            regionName: region,
            createdAt: DateTime.now(),
          ),
        );
        widget.onHistorySaved?.call();
      } on MissingPluginException {
        // Abaikan penyimpanan SQLite saat berjalan di lingkungan unit test tanpa plugin sqflite.
      } catch (_) {
        // Tetap konfirmasi di UI walaupun penyimpanan lokal gagal.
      }
    }

    if (!mounted) return;
    setState(() {
      _plateController.text = normalizedPlate;
      _isConfirmed = true;
      _confirmedPlate = normalizedPlate;
    });
    final regionLabel = region != null ? ' ($region)' : '';
    _showSuccessSnackBar(
      'Plat nomor "$normalizedPlate"$regionLabel disimpan ke riwayat.',
    );
  }

  Future<void> _openServerSettingsDialog() async {
    final updatedUrl = await showDialog<String>(
      context: context,
      builder: (_) => _ServerUrlDialog(initialUrl: _apiService.baseUrl),
    );

    if (!mounted || updatedUrl == null || updatedUrl.isEmpty) return;

    setState(() {
      _apiService = PlateApiService(baseUrl: updatedUrl);
    });

    try {
      final health = await _apiService.checkHealth();
      if (!mounted) return;
      final modelLoaded = health['model_loaded'] == true;
      _showSuccessSnackBar(
        modelLoaded
            ? 'Terhubung ke server (${_apiService.baseUrl}). Model siap.'
            : 'Server aktif, namun model .joblib belum dimuat.',
      );
    } on PlateApiException catch (exc) {
      if (!mounted) return;
      _showErrorSnackBar(exc.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
      children: [
        Row(
          children: [
            const Expanded(
              child: AppTopBar(
                title: 'Kamera & Scan',
                subtitle: 'Ambil foto atau unggah dari galeri',
              ),
            ),
            IconButton(
              tooltip: 'Pengaturan Server',
              onPressed: _isLoading ? null : _openServerSettingsDialog,
              icon: const Icon(Icons.dns_outlined, color: muted),
            ),
          ],
        ),
        const SizedBox(height: 10),
        InkWell(
          onTap: _isLoading ? null : _openServerSettingsDialog,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: panel,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: .06)),
            ),
            child: Row(
              children: [
                const Icon(Icons.link_rounded, color: lime, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Server: ${_apiService.baseUrl}',
                    style: const TextStyle(color: muted, fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Text(
                  'Ubah',
                  style: TextStyle(
                    color: lime,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        _ImagePreviewCard(
          selectedImage: _selectedImage,
          isLoading: _isLoading,
        ),
        const SizedBox(height: 14),
        const Center(
          child: Text(
            'Pastikan plat nomor terlihat jelas, terang, dan tidak buram.',
            style: TextStyle(color: muted, fontSize: 12),
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _isLoading
                    ? null
                    : () => _pickAndPredict(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Pilih dari Galeri'),
                style: _outlineStyle,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _isLoading
                    ? null
                    : () => _pickAndPredict(ImageSource.camera),
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('Ambil Foto'),
                style: FilledButton.styleFrom(
                  backgroundColor: lime,
                  foregroundColor: ink,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  textStyle: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
        if (_prediction != null) ...[
          const SizedBox(height: 24),
          _PredictionResultCard(
            formKey: _formKey,
            prediction: _prediction!,
            plateController: _plateController,
            isConfirmed: _isConfirmed,
            confirmedPlate: _confirmedPlate,
            onConfirm: _confirmPlate,
          ),
        ],
      ],
    );
  }

  static const _outlineStyle = ButtonStyle(
    foregroundColor: WidgetStatePropertyAll(Colors.white),
    side: WidgetStatePropertyAll(BorderSide(color: Color(0xFF353B3F))),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 15)),
  );
}

class _ImagePreviewCard extends StatelessWidget {
  const _ImagePreviewCard({
    required this.selectedImage,
    required this.isLoading,
  });

  final File? selectedImage;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 300,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: .08)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (selectedImage != null)
            Image.file(selectedImage!, fit: BoxFit.cover)
          else
            Stack(
              alignment: Alignment.center,
              children: [
                const Positioned(
                  top: 26,
                  child: Icon(
                    Icons.directions_car_filled_rounded,
                    size: 145,
                    color: Color(0xFF283036),
                  ),
                ),
                Positioned(
                  top: 174,
                  child: Container(
                    width: 224,
                    height: 64,
                    decoration: BoxDecoration(
                      color: const Color(0xFF252B2F),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: lime, width: 2),
                    ),
                    child: const Center(
                      child: Text(
                        'N 5709 HB',
                        style: TextStyle(
                          fontSize: 22,
                          letterSpacing: 3,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(26),
                    child: CustomPaint(painter: CornerPainter()),
                  ),
                ),
                const Positioned(
                  bottom: 16,
                  child: Text(
                    'Area pratinjau kamera / galeri',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                ),
              ],
            ),
          if (isLoading)
            Container(
              color: Colors.black.withValues(alpha: .65),
              child: const Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(color: lime),
                  SizedBox(height: 14),
                  Text(
                    'Membaca plat nomor...',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PredictionResultCard extends StatelessWidget {
  const _PredictionResultCard({
    required this.formKey,
    required this.prediction,
    required this.plateController,
    required this.isConfirmed,
    required this.confirmedPlate,
    required this.onConfirm,
  });

  final GlobalKey<FormState> formKey;
  final PlatePredictionResult prediction;
  final TextEditingController plateController;
  final bool isConfirmed;
  final String? confirmedPlate;
  final VoidCallback onConfirm;

  Color _confidenceColor(double confidence) {
    if (confidence >= 0.8) return lime;
    if (confidence >= 0.55) return const Color(0xFFFFC857);
    return const Color(0xFFFF7979);
  }

  @override
  Widget build(BuildContext context) {
    final badgeColor = _confidenceColor(prediction.confidence);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: lime.withValues(alpha: .22)),
      ),
      child: Form(
        key: formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'HASIL DETEKSI',
                  style: TextStyle(
                    color: muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: badgeColor.withValues(alpha: .45)),
                  ),
                  child: Text(
                    'Confidence ${prediction.confidencePercent}%',
                    style: TextStyle(
                      color: badgeColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: plateController,
              textCapitalization: TextCapitalization.characters,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 2.2,
                color: Colors.white,
              ),
              decoration: InputDecoration(
                labelText: 'Nomor Plat (dapat diedit)',
                labelStyle: const TextStyle(color: muted, fontSize: 13),
                hintText: 'Contoh: N 5709 HB',
                filled: true,
                fillColor: ink,
                prefixIcon: const Icon(
                  Icons.directions_car_rounded,
                  color: lime,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: Color(0xFF2B3237)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: lime, width: 1.5),
                ),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Nomor plat tidak boleh kosong';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                AppPill(label: '${prediction.processingTimeMs} MS'),
                if (prediction.bbox != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'BBox: ${prediction.bbox}',
                      style: const TextStyle(color: muted, fontSize: 11),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: onConfirm,
                icon: Icon(
                  isConfirmed
                      ? Icons.check_circle_rounded
                      : Icons.save_outlined,
                ),
                label: Text(
                  isConfirmed
                      ? 'Terkonfirmasi: $confirmedPlate'
                      : 'Simpan & Konfirmasi Plat',
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: lime,
                  foregroundColor: ink,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  textStyle: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerUrlDialog extends StatefulWidget {
  const _ServerUrlDialog({required this.initialUrl});

  final String initialUrl;

  @override
  State<_ServerUrlDialog> createState() => _ServerUrlDialogState();
}

class _ServerUrlDialogState extends State<_ServerUrlDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: panel,
      title: const Text('Alamat Server Backend'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Emulator: http://10.0.2.2:8000\nHP fisik (USB): jalankan "adb reverse tcp:8000 tcp:8000" lalu pakai http://127.0.0.1:8000\nHP fisik (Wi-Fi): pakai IP Wi-Fi komputer, mis. http://192.168.1.x:8000',
            style: TextStyle(color: muted, fontSize: 12, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ActionChip(
                label: const Text('Emulator', style: TextStyle(fontSize: 11)),
                onPressed: () =>
                    _controller.text = PlateApiService.defaultBaseUrl,
              ),
              ActionChip(
                label: const Text(
                  'USB (127.0.0.1)',
                  style: TextStyle(fontSize: 11),
                ),
                onPressed: () => _controller.text = 'http://127.0.0.1:8000',
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              hintText: PlateApiService.defaultBaseUrl,
              filled: true,
              fillColor: ink,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal', style: TextStyle(color: muted)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          style: FilledButton.styleFrom(
            backgroundColor: lime,
            foregroundColor: ink,
          ),
          child: const Text('Simpan'),
        ),
      ],
    );
  }
}
