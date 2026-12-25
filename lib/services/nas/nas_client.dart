import 'dart:typed_data';

import '../../models/nas_file.dart';

/// Unified interface for browsing and streaming files from SMB, WebDAV, and SFTP NAS servers.
abstract class NasClient {
  Future<void> connect();

  Future<List<NasFile>> listDirectory(String path);

  Future<int> getFileSize(String path);

  /// Opens a byte stream for [path].
  /// [start] is inclusive (0-based), [end] is exclusive (like Dart's File.openRead).
  Future<Stream<List<int>>> openReadStream(
    String path, {
    int? start,
    int? end,
  });

  /// Reads up to [maxBytes] of a small file (such as subtitles) into memory.
  Future<Uint8List> readBytes(
    String path, {
    int maxBytes = 10 * 1024 * 1024,
  }) async {
    final stream = await openReadStream(path, start: 0, end: maxBytes);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      builder.add(chunk);
      if (builder.length >= maxBytes) break;
    }
    return builder.takeBytes();
  }

  Future<void> close();
}

class NasConnectionException implements Exception {
  final String message;
  final Object? cause;

  const NasConnectionException(this.message, [this.cause]);

  @override
  String toString() => message;
}
