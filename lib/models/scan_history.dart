class ScanHistory {
  const ScanHistory({
    this.id,
    required this.plateNumber,
    required this.confidence,
    required this.processingTimeMs,
    this.imagePath,
    this.regionName,
    required this.createdAt,
  });

  factory ScanHistory.fromMap(Map<String, Object?> map) {
    return ScanHistory(
      id: map['id'] as int?,
      plateNumber: map['plate_number'] as String? ?? '',
      confidence: (map['confidence'] as num? ?? 0).toDouble(),
      processingTimeMs: map['processing_time_ms'] as int? ?? 0,
      imagePath: map['image_path'] as String?,
      regionName: map['region_name'] as String?,
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  final int? id;
  final String plateNumber;
  final double confidence;
  final int processingTimeMs;
  final String? imagePath;
  final String? regionName;
  final DateTime createdAt;

  int get confidencePercent => (confidence * 100).round();

  Map<String, Object?> toMap() {
    return {
      if (id != null) 'id': id,
      'plate_number': plateNumber,
      'confidence': confidence,
      'processing_time_ms': processingTimeMs,
      'image_path': imagePath,
      'region_name': regionName,
      'created_at': createdAt.toIso8601String(),
    };
  }

  static String? detectIndonesianRegion(String plateNumber) {
    final cleaned = plateNumber.trim().toUpperCase();
    if (cleaned.isEmpty) return null;

    final match = RegExp(r'^([A-Z]{1,2})\b').firstMatch(cleaned);
    final prefix = match?.group(1);
    if (prefix == null) return null;

    return _regionMap[prefix];
  }

  static const Map<String, String> _regionMap = {
    'A': 'Banten',
    'B': 'Jabodetabek',
    'D': 'Bandung & Sekitarnya',
    'E': 'Cirebon & Indramayu',
    'F': 'Bogor, Sukabumi, Cianjur',
    'G': 'Pekalongan & Tegal',
    'H': 'Semarang & Sekitarnya',
    'K': 'Pati & Kudus',
    'L': 'Surabaya',
    'M': 'Madura',
    'N': 'Malang, Pasuruan, Probolinggo',
    'P': 'Besuki & Banyuwangi',
    'R': 'Banyumas & Purwokerto',
    'S': 'Bojonegoro & Mojokerto',
    'T': 'Purwakarta & Karawang',
    'W': 'Sidoarjo & Gresik',
    'Z': 'Garut, Tasikmalaya, Sumedang',
    'AA': 'Kedu & Magelang',
    'AB': 'DI Yogyakarta',
    'AD': 'Solo / Surakarta',
    'AE': 'Madiun & Ngawi',
    'AG': 'Kediri & Blitar',
    'BA': 'Sumatera Barat',
    'BB': 'Sumatera Utara (Barat)',
    'BD': 'Bengkulu',
    'BE': 'Lampung',
    'BG': 'Sumatera Selatan',
    'BH': 'Jambi',
    'BK': 'Sumatera Utara (Timur)',
    'BL': 'Aceh',
    'BM': 'Riau',
    'BN': 'Bangka Belitung',
    'BP': 'Kepulauan Riau',
    'DA': 'Kalimantan Selatan',
    'DB': 'Sulawesi Utara',
    'DC': 'Sulawesi Barat',
    'DD': 'Sulawesi Selatan',
    'DE': 'Maluku',
    'DG': 'Maluku Utara',
    'DH': 'Nusa Tenggara Timur',
    'DK': 'Bali',
    'DL': 'Sangihe & Talaud',
    'DM': 'Gorontalo',
    'DN': 'Sulawesi Tengah',
    'DP': 'Sulawesi Selatan (Utara)',
    'DR': 'Lombok / NTB',
    'DT': 'Sulawesi Tenggara',
    'DW': 'Sulawesi Selatan (Timur)',
    'EA': 'Sumbawa / NTB',
    'EB': 'Flores & NTT',
    'ED': 'Sumba / NTT',
    'KB': 'Kalimantan Barat',
    'KH': 'Kalimantan Tengah',
    'KT': 'Kalimantan Timur',
    'KU': 'Kalimantan Utara',
    'PA': 'Papua',
    'PB': 'Papua Barat',
  };
}
