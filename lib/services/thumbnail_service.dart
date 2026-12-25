import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ThumbnailService {
  Directory? _cacheDir;

  Future<Directory> _ensureCacheDir() async {
    if (_cacheDir != null && await _cacheDir!.exists()) {
      return _cacheDir!;
    }
    final appDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(appDir.path, 'rea_thumbnails'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    return dir;
  }

  String _fileKey(String serverId, String remotePath) {
    return sha256.convert(utf8.encode('$serverId::$remotePath')).toString();
  }

  Future<String?> getCachedThumbnailPath(
    String serverId,
    String remotePath,
  ) async {
    final dir = await _ensureCacheDir();
    final file = File(p.join(dir.path, '${_fileKey(serverId, remotePath)}.jpg'));
    if (await file.exists() && await file.length() > 0) {
      return file.path;
    }
    return null;
  }

  Future<String?> saveThumbnailBytes({
    required String serverId,
    required String remotePath,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) return null;
    final dir = await _ensureCacheDir();
    final file = File(p.join(dir.path, '${_fileKey(serverId, remotePath)}.jpg'));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<int> getCacheSizeBytes() async {
    final dir = await _ensureCacheDir();
    int total = 0;
    await for (final entity in dir.list()) {
      if (entity is File) {
        total += await entity.length();
      }
    }
    return total;
  }

  Future<void> clearCache() async {
    final dir = await _ensureCacheDir();
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }
}
