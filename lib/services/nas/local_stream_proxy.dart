import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'nas_client.dart';

class _RegisteredStream {
  final NasClient client;
  final String remotePath;
  final String fileName;
  int? cachedSize;

  _RegisteredStream({
    required this.client,
    required this.remotePath,
    required this.fileName,
    this.cachedSize,
  });
}

/// Embedded loopback HTTP server (`127.0.0.1`) that bridges SMB, SFTP, and
/// authenticated/self-signed WebDAV streams into standard HTTP/1.1 byte-range
/// URLs for libmpv (`media_kit`) with instant seeking.
class LocalStreamProxy {
  HttpServer? _server;
  final Map<String, _RegisteredStream> _registry = {};
  final Random _random = Random.secure();

  bool get isRunning => _server != null;
  int get port => _server?.port ?? 0;

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
  }

  String _generateToken() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(24, (_) => chars[_random.nextInt(chars.length)]).join();
  }

  /// Registers a remote NAS file and returns a local loopback streaming URL.
  Future<Uri> registerFile({
    required NasClient client,
    required String remotePath,
    required String fileName,
    int? knownSize,
  }) async {
    await start();
    final token = _generateToken();
    _registry[token] = _RegisteredStream(
      client: client,
      remotePath: remotePath,
      fileName: fileName,
      cachedSize: (knownSize != null && knownSize > 0) ? knownSize : null,
    );
    final encodedName = Uri.encodeComponent(fileName);
    return Uri.parse('http://127.0.0.1:${_server!.port}/stream/$token/$encodedName');
  }

  void unregisterAll() {
    _registry.clear();
  }

  Future<void> stop() async {
    _registry.clear();
    await _server?.close(force: true);
    _server = null;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.length < 2 || segments[0] != 'stream') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final token = segments[1];
    final entry = _registry[token];
    if (entry == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    try {
      final totalSize =
          entry.cachedSize ??= await entry.client.getFileSize(entry.remotePath);
      final mime = _guessMimeType(entry.fileName);

      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(HttpHeaders.contentTypeHeader, mime);

      if (request.method == 'HEAD') {
        request.response.statusCode = HttpStatus.ok;
        if (totalSize > 0) {
          request.response.headers.contentLength = totalSize;
        }
        await request.response.close();
        return;
      }

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      int start = 0;
      int endExclusive = totalSize;
      bool isPartial = false;

      if (rangeHeader != null && totalSize > 0) {
        final parsed = parseByteRange(rangeHeader, totalSize);
        if (parsed == null) {
          request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          request.response.headers
              .set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
          await request.response.close();
          return;
        }
        start = parsed.$1;
        endExclusive = parsed.$2;
        isPartial = true;
      }

      final contentLength = totalSize > 0 ? (endExclusive - start) : -1;

      if (isPartial) {
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${endExclusive - 1}/$totalSize',
        );
      } else {
        request.response.statusCode = HttpStatus.ok;
      }

      if (contentLength >= 0) {
        request.response.headers.contentLength = contentLength;
      }

      final stream = await entry.client.openReadStream(
        entry.remotePath,
        start: start,
        end: totalSize > 0 ? endExclusive : null,
      );

      StreamSubscription<List<int>>? sub;
      final done = Completer<void>();

      sub = stream.listen(
        (chunk) {
          try {
            request.response.add(chunk);
          } catch (_) {
            sub?.cancel();
            if (!done.isCompleted) done.complete();
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );

      // If libmpv cancels the socket mid-stream (e.g. rapid scrubbing), abort upstream read.
      unawaited(
        request.response.done.then(
          (_) => sub?.cancel(),
          onError: (_) => sub?.cancel(),
        ),
      );

      await done.future;
      try {
        await request.response.close();
      } catch (_) {}
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {}
    }
  }

  /// Parses an HTTP `Range: bytes=start-end` header into `(startInclusive, endExclusive)`.
  static (int, int)? parseByteRange(String header, int totalSize) {
    final trimmed = header.trim().toLowerCase();
    if (!trimmed.startsWith('bytes=')) return null;
    final spec = trimmed.substring(6).split(',').first.trim();
    final parts = spec.split('-');
    if (parts.length != 2) return null;

    final startStr = parts[0].trim();
    final endStr = parts[1].trim();

    if (startStr.isEmpty) {
      // Suffix byte range: bytes=-500
      final suffix = int.tryParse(endStr);
      if (suffix == null || suffix <= 0) return null;
      final start = max(0, totalSize - suffix);
      return (start, totalSize);
    }

    final start = int.tryParse(startStr);
    if (start == null || start < 0 || start >= totalSize) return null;

    if (endStr.isEmpty) {
      return (start, totalSize);
    }

    final endInclusive = int.tryParse(endStr);
    if (endInclusive == null || endInclusive < start) return null;
    final clampedEndExclusive = min(totalSize, endInclusive + 1);
    return (start, clampedEndExclusive);
  }

  static String _guessMimeType(String fileName) {
    switch (p.extension(fileName).toLowerCase()) {
      case '.mp4':
      case '.m4v':
        return 'video/mp4';
      case '.mkv':
        return 'video/x-matroska';
      case '.avi':
        return 'video/x-msvideo';
      case '.mov':
        return 'video/quicktime';
      case '.webm':
        return 'video/webm';
      case '.ts':
      case '.m2ts':
      case '.mts':
        return 'video/mp2t';
      case '.wmv':
        return 'video/x-ms-wmv';
      case '.flv':
        return 'video/x-flv';
      default:
        return 'application/octet-stream';
    }
  }
}
