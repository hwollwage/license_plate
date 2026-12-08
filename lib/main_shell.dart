import 'package:flutter/material.dart';

import 'screens/history_page.dart';
import 'screens/home_page.dart';
import 'screens/scanner_screen.dart';
import 'theme/app_colors.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _tab = 0;
  final ValueNotifier<int> _historyRefresh = ValueNotifier<int>(0);

  @override
  void dispose() {
    _historyRefresh.dispose();
    super.dispose();
  }

  void _startScan() => setState(() => _tab = 1);
  void _openHistory() => setState(() => _tab = 2);
  void _notifyHistorySaved() => _historyRefresh.value++;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomePage(onScan: _startScan, onHistory: _openHistory),
      ScannerScreen(onHistorySaved: _notifyHistorySaved),
      HistoryPage(
        refreshTrigger: _historyRefresh,
        onStartScan: _startScan,
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: IndexedStack(index: _tab, children: pages),
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF101315),
        indicatorColor: lime.withValues(alpha: .15),
        selectedIndex: _tab,
        onDestinationSelected: (value) => setState(() => _tab = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Beranda',
          ),
          NavigationDestination(
            icon: Icon(Icons.document_scanner_outlined),
            selectedIcon: Icon(Icons.document_scanner_rounded),
            label: 'Scan',
          ),
          NavigationDestination(
            icon: Icon(Icons.history_rounded),
            label: 'Riwayat',
          ),
        ],
      ),
    );
  }
}
