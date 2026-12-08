import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/scan_history.dart';

class HistoryDbService {
  HistoryDbService();

  static final HistoryDbService instance = HistoryDbService();

  static const String _dbName = 'platewise_history.db';
  static const String _tableName = 'scan_history';

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbPath = await getDatabasesPath();
    final fullPath = p.join(dbPath, _dbName);
    _db = await openDatabase(
      fullPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $_tableName (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            plate_number TEXT NOT NULL,
            confidence REAL NOT NULL,
            processing_time_ms INTEGER NOT NULL,
            image_path TEXT,
            region_name TEXT,
            created_at TEXT NOT NULL
          )
        ''');
      },
    );
    return _db!;
  }

  Future<int> insertHistory(ScanHistory item) async {
    final db = await database;
    return db.insert(
      _tableName,
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<ScanHistory>> getAllHistory() async {
    final db = await database;
    final rows = await db.query(_tableName, orderBy: 'created_at DESC, id DESC');
    return rows.map(ScanHistory.fromMap).toList(growable: false);
  }

  Future<int> deleteHistory(int id) async {
    final db = await database;
    return db.delete(_tableName, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> clearHistory() async {
    final db = await database;
    return db.delete(_tableName);
  }
}
