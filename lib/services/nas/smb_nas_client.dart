import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:smb_connect/smb_connect.dart';

import '../../models/nas_file.dart';
import 'nas_client.dart';

class SmbNasClient extends NasClient {
  final String host;
  final String username;
  final String password;
  final String domain;
  final String basePath;

  SmbConnect? _smb;

  SmbNasClient({
    required this.host,
    required this.username,
    required this.password,
    this.domain = '',
    this.basePath = '/',
  });

  Future<SmbConnect> _ensureConnected() async {
    if (_smb != null) return _smb!;
    await connect();
    return _smb!;
  }

  String _normalizePath(String path) {
    var p = path.trim().replaceAll('\\', '/');
    if (p.isEmpty) return '/';
    if (!p.startsWith('/')) p = '/$p';
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  @override
  Future<void> connect() async {
    await close();
    try {
      _smb = await SmbConnect.connectAuth(
        host: host,
        domain: domain,
        username: username,
        password: password,
      );
    } catch (e) {
      await close();
      throw NasConnectionException('SMB 서버 연결 실패: $e', e);
    }
  }

  @override
  Future<List<NasFile>> listDirectory(String path) async {
    final smb = await _ensureConnected();
    final target = _normalizePath(
      (path.isEmpty || path == '/') ? basePath : path,
    );

    try {
      if (target == '/') {
        final shares = await smb.listShares();
        return shares
            .where((s) => !s.name.endsWith(r'$') && s.name.isNotEmpty)
            .map(
              (s) => NasFile(
                name: s.name,
                path: '/${s.name}',
                isDirectory: true,
                size: 0,
              ),
            )
            .toList();
      }

      final folder = await smb.file(target);
      final entries = await smb.listFiles(folder);
      final results = <NasFile>[];
      for (final entry in entries) {
        if (entry.name.isEmpty ||
            entry.name.startsWith('.') ||
            entry.name == '@eaDir' ||
            entry.name == '#recycle') {
          continue;
        }
        results.add(
          NasFile(
            name: entry.name,
            path: _normalizePath(entry.path),
            isDirectory: entry.isDirectory(),
            size: entry.size,
            modifiedAt: entry.lastModified > 0
                ? DateTime.fromMillisecondsSinceEpoch(entry.lastModified)
                : null,
          ),
        );
      }
      return results;
    } catch (e) {
      throw NasConnectionException('SMB 폴더 조회 오류: $e', e);
    }
  }

  @override
  Future<int> getFileSize(String path) async {
    final smb = await _ensureConnected();
    final file = await smb.file(_normalizePath(path));
    return file.size;
  }

  @override
  Future<Stream<List<int>>> openReadStream(
    String path, {
    int? start,
    int? end,
  }) async {
    final smb = await _ensureConnected();
    final file = await smb.file(_normalizePath(path));
    final raf = await smb.open(file, mode: FileMode.read);

    final totalSize = file.size;
    final rangeStart = (start ?? 0).clamp(0, totalSize);
    final rangeEnd = (end ?? totalSize).clamp(rangeStart, totalSize);

    var cancelled = false;
    final controller = StreamController<List<int>>();

    controller.onListen = () async {
      try {
        await raf.setPosition(rangeStart);
        var cursor = rangeStart;
        const chunkSize = 65535;
        while (cursor < rangeEnd && !cancelled) {
          final toRead = min(chunkSize, rangeEnd - cursor);
          final data = await raf.read(toRead);
          if (data.isEmpty) break;
          if (!cancelled && !controller.isClosed) {
            controller.add(data);
          }
          cursor += data.length;
        }
        if (!controller.isClosed) {
          await controller.close();
        }
      } catch (e, st) {
        if (!cancelled && !controller.isClosed) {
          controller.addError(e, st);
          await controller.close();
        }
      } finally {
        try {
          await raf.close();
        } catch (_) {}
      }
    };

    controller.onCancel = () async {
      cancelled = true;
      try {
        await raf.close();
      } catch (_) {}
    };

    return controller.stream;
  }

  @override
  Future<void> close() async {
    try {
      await _smb?.close();
    } catch (_) {}
    _smb = null;
  }
}
