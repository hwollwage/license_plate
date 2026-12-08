import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/scan_history.dart';
import '../services/history_db_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_widgets.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.refreshTrigger,
    this.dbService,
    this.onStartScan,
  });

  final ValueListenable<int> refreshTrigger;
  final HistoryDbService? dbService;
  final VoidCallback? onStartScan;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late final HistoryDbService _dbService;
  List<ScanHistory> _items = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _dbService = widget.dbService ?? HistoryDbService.instance;
    widget.refreshTrigger.addListener(_loadHistory);
    _loadHistory();
  }

  @override
  void dispose() {
    widget.refreshTrigger.removeListener(_loadHistory);
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final rows = await _dbService.getAllHistory();
      if (!mounted) return;
      setState(() {
        _items = rows;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _deleteItem(int id) async {
    await _dbService.deleteHistory(id);
    await _loadHistory();
  }

  Future<void> _clearAll() async {
    await _dbService.clearHistory();
    await _loadHistory();
  }

  String _formatDate(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      children: [
        Row(
          children: [
            const Expanded(
              child: AppTopBar(
                title: 'Riwayat scan',
                subtitle: 'Tersimpan lokal di SQLite',
              ),
            ),
            if (_items.isNotEmpty)
              IconButton(
                tooltip: 'Hapus semua riwayat',
                onPressed: _clearAll,
                icon: const Icon(Icons.delete_sweep_outlined, color: muted),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator(color: lime)),
          )
        else if (_items.isEmpty)
          InkWell(
            onTap: widget.onStartScan,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.all(17),
              decoration: BoxDecoration(
                color: panel,
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Row(
                children: [
                  Icon(Icons.directions_car_rounded, color: lime, size: 30),
                  SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Belum ada hasil scan',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                        SizedBox(height: 5),
                        Text(
                          'Konfirmasi hasil scan untuk menyimpannya di sini',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: muted),
                ],
              ),
            ),
          )
        else
          ..._items.map((item) {
            final hasThumb =
                item.imagePath != null &&
                item.imagePath!.isNotEmpty &&
                File(item.imagePath!).existsSync();
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: .06)),
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 56,
                        height: 56,
                        color: ink,
                        child: hasThumb
                            ? Image.file(
                                File(item.imagePath!),
                                fit: BoxFit.cover,
                              )
                            : const Icon(
                                Icons.directions_car_rounded,
                                color: lime,
                              ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                item.plateNumber,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              const SizedBox(width: 8),
                              AppPill(label: '${item.confidencePercent}%'),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            item.regionName ?? 'Wilayah Indonesia',
                            style: const TextStyle(color: muted, fontSize: 12),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_formatDate(item.createdAt)} · ${item.processingTimeMs} ms',
                            style: const TextStyle(
                              color: Color(0xFF6B747B),
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (item.id != null)
                      IconButton(
                        tooltip: 'Hapus',
                        onPressed: () => _deleteItem(item.id!),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: muted,
                          size: 20,
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}
