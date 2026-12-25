import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/favorite_folder.dart';
import '../models/nas_server.dart';
import '../models/watch_history.dart';

class DatabaseService {
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, 'rea_player.db');
    _db = await openDatabase(
      dbPath,
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE nas_servers (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            protocol TEXT NOT NULL,
            host TEXT NOT NULL,
            port INTEGER NOT NULL,
            external_host TEXT,
            external_port INTEGER,
            prefer_external INTEGER NOT NULL DEFAULT 0,
            username TEXT NOT NULL DEFAULT '',
            domain TEXT NOT NULL DEFAULT '',
            base_path TEXT NOT NULL DEFAULT '/',
            use_https INTEGER NOT NULL DEFAULT 0,
            allow_self_signed INTEGER NOT NULL DEFAULT 1,
            created_at INTEGER NOT NULL,
            last_connected_at INTEGER
          )
        ''');

        await db.execute('''
          CREATE TABLE watch_history (
            id TEXT PRIMARY KEY,
            server_id TEXT NOT NULL,
            server_name TEXT NOT NULL,
            file_path TEXT NOT NULL,
            file_name TEXT NOT NULL,
            position_ms INTEGER NOT NULL DEFAULT 0,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            file_size INTEGER NOT NULL DEFAULT 0,
            thumbnail_path TEXT,
            last_watched_at INTEGER NOT NULL
          )
        ''');

        await _createFavoriteFoldersTable(db);

        await db.execute(
          'CREATE INDEX idx_watch_history_recent ON watch_history(last_watched_at DESC)',
        );
        await db.execute(
          'CREATE INDEX idx_watch_history_server ON watch_history(server_id)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await _createFavoriteFoldersTable(db);
        }
      },
    );
    return _db!;
  }

  Future<void> _createFavoriteFoldersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS favorite_folders (
        id TEXT PRIMARY KEY,
        server_id TEXT NOT NULL,
        server_name TEXT NOT NULL,
        folder_path TEXT NOT NULL,
        folder_name TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');
  }

  // --- NAS Servers ---

  Future<List<NasServer>> getServers() async {
    final db = await database;
    final rows = await db.query(
      'nas_servers',
      orderBy: 'last_connected_at DESC, created_at DESC',
    );
    return rows.map(NasServer.fromMap).toList();
  }

  Future<void> upsertServer(NasServer server) async {
    final db = await database;
    await db.insert(
      'nas_servers',
      server.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteServer(String serverId) async {
    final db = await database;
    await db.delete('nas_servers', where: 'id = ?', whereArgs: [serverId]);
    await db.delete(
      'favorite_folders',
      where: 'server_id = ?',
      whereArgs: [serverId],
    );
  }

  Future<void> touchServerConnected(String serverId) async {
    final db = await database;
    await db.update(
      'nas_servers',
      {'last_connected_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [serverId],
    );
  }

  // --- Favorite Folders ---

  Future<List<FavoriteFolder>> getFavoriteFolders() async {
    final db = await database;
    final rows = await db.query(
      'favorite_folders',
      orderBy: 'created_at DESC',
    );
    return rows.map(FavoriteFolder.fromMap).toList();
  }

  Future<void> upsertFavoriteFolder(FavoriteFolder folder) async {
    final db = await database;
    await db.insert(
      'favorite_folders',
      folder.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteFavoriteFolder(String id) async {
    final db = await database;
    await db.delete('favorite_folders', where: 'id = ?', whereArgs: [id]);
  }

  // --- Watch History ---

  Future<List<WatchHistoryItem>> getWatchHistory({int limit = 100}) async {
    final db = await database;
    final rows = await db.query(
      'watch_history',
      orderBy: 'last_watched_at DESC',
      limit: limit,
    );
    return rows.map(WatchHistoryItem.fromMap).toList();
  }

  Future<WatchHistoryItem?> getHistoryItem(
    String serverId,
    String filePath,
  ) async {
    final db = await database;
    final id = WatchHistoryItem.buildId(serverId, filePath);
    final rows = await db.query(
      'watch_history',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return WatchHistoryItem.fromMap(rows.first);
  }

  Future<void> upsertHistory(WatchHistoryItem item) async {
    final db = await database;
    await db.insert(
      'watch_history',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteHistoryItem(String id) async {
    final db = await database;
    await db.delete('watch_history', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearHistory() async {
    final db = await database;
    await db.delete('watch_history');
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}
