import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import '../../models/nas_file.dart';
import 'nas_client.dart';

class SftpNasClient extends NasClient {
  final String host;
  final int port;
  final String username;
  final String password;
  final String? privateKey;
  final String basePath;

  SSHClient? _ssh;
  SftpClient? _sftp;

  SftpNasClient({
    required this.host,
    required this.port,
    required this.username,
    required this.password,
    this.privateKey,
    this.basePath = '/',
  });

  Future<SftpClient> _ensureSftp() async {
    if (_sftp != null && _ssh != null && !_ssh!.isClosed) {
      return _sftp!;
    }
    await connect();
    return _sftp!;
  }

  String _resolvePath(String remotePath) {
    var p = remotePath.trim();
    if (p.isEmpty || p == '/') {
      final base = basePath.trim();
      return base.isEmpty ? '/' : (base.startsWith('/') ? base : '/$base');
    }
    if (!p.startsWith('/')) p = '/$p';
    return p;
  }

  @override
  Future<void> connect() async {
    await close();
    try {
      final socket = await SSHSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 15),
      );
      List<SSHKeyPair>? identities;
      if (privateKey != null && privateKey!.trim().isNotEmpty) {
        identities = SSHKeyPair.fromPem(
          privateKey!.trim(),
          password.isEmpty ? null : password,
        );
      }

      _ssh = SSHClient(
        socket,
        username: username,
        identities: identities,
        onPasswordRequest: () => password,
      );
      await _ssh!.authenticated;
      _sftp = await _ssh!.sftp();
    } catch (e) {
      await close();
      throw NasConnectionException('SFTP 연결 실패: $e', e);
    }
  }

  @override
  Future<List<NasFile>> listDirectory(String path) async {
    final sftp = await _ensureSftp();
    final target = _resolvePath(path);
    try {
      final entries = await sftp.listdir(target);
      final files = <NasFile>[];
      for (final entry in entries) {
        final name = entry.filename;
        if (name == '.' || name == '..' || name.startsWith('.') || name == '@eaDir') {
          continue;
        }
        final fullPath = target == '/' ? '/$name' : '$target/$name';
        final attrs = entry.attr;
        final isDir = attrs.isDirectory;
        final size = attrs.size ?? 0;
        final mtime = attrs.modifyTime;
        files.add(
          NasFile(
            name: name,
            path: fullPath,
            isDirectory: isDir,
            size: size,
            modifiedAt: mtime != null
                ? DateTime.fromMillisecondsSinceEpoch(mtime * 1000)
                : null,
          ),
        );
      }
      return files;
    } catch (e) {
      throw NasConnectionException('SFTP 폴더 조회 오류: $e', e);
    }
  }

  @override
  Future<int> getFileSize(String path) async {
    final sftp = await _ensureSftp();
    final stat = await sftp.stat(_resolvePath(path));
    return stat.size ?? 0;
  }

  @override
  Future<Stream<List<int>>> openReadStream(
    String path, {
    int? start,
    int? end,
  }) async {
    final sftp = await _ensureSftp();
    final resolved = _resolvePath(path);
    final file = await sftp.open(resolved, mode: SftpFileOpenMode.read);

    final offset = start ?? 0;
    final length = (end != null && end > offset) ? (end - offset) : null;

    final controller = StreamController<List<int>>();
    StreamSubscription<Uint8List>? sub;

    controller.onListen = () {
      sub = file
          .read(offset: offset, length: length)
          .listen(
            (chunk) {
              if (!controller.isClosed) {
                controller.add(chunk);
              }
            },
            onError: (Object err, StackTrace st) async {
              if (!controller.isClosed) {
                controller.addError(err, st);
                await controller.close();
              }
              try {
                await file.close();
              } catch (_) {}
            },
            onDone: () async {
              if (!controller.isClosed) {
                await controller.close();
              }
              try {
                await file.close();
              } catch (_) {}
            },
            cancelOnError: true,
          );
    };

    controller.onCancel = () async {
      await sub?.cancel();
      try {
        await file.close();
      } catch (_) {}
    };

    return controller.stream;
  }

  @override
  Future<void> close() async {
    try {
      _sftp?.close();
    } catch (_) {}
    try {
      _ssh?.close();
    } catch (_) {}
    _sftp = null;
    _ssh = null;
  }
}
