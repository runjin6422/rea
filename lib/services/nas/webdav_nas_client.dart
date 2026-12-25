import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import '../../models/nas_file.dart';
import 'nas_client.dart';

class WebDavNasClient extends NasClient {
  final String host;
  final int port;
  final bool useHttps;
  final bool allowSelfSignedCert;
  final String username;
  final String password;
  final String basePath;

  HttpClient? _client;

  WebDavNasClient({
    required this.host,
    required this.port,
    required this.useHttps,
    required this.allowSelfSignedCert,
    required this.username,
    required this.password,
    this.basePath = '/',
  });

  HttpClient _ensureClient() {
    if (_client != null) return _client!;
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    if (allowSelfSignedCert) {
      client.badCertificateCallback = (cert, host, port) => true;
    }
    _client = client;
    return client;
  }

  String _authHeader() {
    final token = base64Encode(utf8.encode('$username:$password'));
    return 'Basic $token';
  }

  Uri _buildUri(String remotePath, {bool isDirectory = false}) {
    final normalizedBase = _normalizePath(basePath);
    final normalizedTarget = _normalizePath(remotePath);

    String combined;
    if (normalizedTarget == '/' || normalizedTarget.isEmpty) {
      combined = normalizedBase;
    } else if (normalizedBase != '/' &&
        (normalizedTarget == normalizedBase ||
            normalizedTarget.startsWith('$normalizedBase/'))) {
      combined = normalizedTarget;
    } else if (normalizedBase == '/') {
      combined = normalizedTarget;
    } else {
      combined = '$normalizedBase$normalizedTarget';
    }

    if (isDirectory && !combined.endsWith('/')) {
      combined = '$combined/';
    }

    final segments = combined
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');

    final encodedPath =
        '/$segments${isDirectory && segments.isNotEmpty ? '/' : ''}';

    return Uri(
      scheme: useHttps ? 'https' : 'http',
      host: host,
      port: port,
      path: encodedPath,
    );
  }

  static String _normalizePath(String raw) {
    var p = raw.trim().replaceAll('\\', '/');
    if (p.isEmpty) return '/';
    if (!p.startsWith('/')) p = '/$p';
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  @override
  Future<void> connect() async {
    _ensureClient();
    // Validate connectivity and credentials via a lightweight Depth: 0 PROPFIND.
    final uri = _buildUri('/', isDirectory: true);
    try {
      final req = await _ensureClient().openUrl('PROPFIND', uri);
      req.headers.set('Depth', '0');
      if (username.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, _authHeader());
      }
      final res = await req.close();
      await res.drain<void>();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const NasConnectionException('WebDAV 인증에 실패했습니다. 아이디/비밀번호를 확인해 주세요.');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw NasConnectionException(
          'WebDAV 서버 응답 오류 (HTTP ${res.statusCode})',
        );
      }
    } on NasConnectionException {
      rethrow;
    } catch (e) {
      throw NasConnectionException('WebDAV 서버에 연결할 수 없습니다: $e', e);
    }
  }

  @override
  Future<List<NasFile>> listDirectory(String path) async {
    final uri = _buildUri(path, isDirectory: true);
    try {
      final req = await _ensureClient().openUrl('PROPFIND', uri);
      req.headers.set('Depth', '1');
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/xml; charset=utf-8');
      if (username.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, _authHeader());
      }
      req.write(
        '<?xml version="1.0" encoding="utf-8"?>'
        '<D:propfind xmlns:D="DAV:"><D:prop>'
        '<D:resourcetype/><D:getcontentlength/><D:getlastmodified/><D:displayname/>'
        '</D:prop></D:propfind>',
      );
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const NasConnectionException('WebDAV 접근 권한이 없습니다.');
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw NasConnectionException('폴더 목록 조회 실패 (HTTP ${res.statusCode})');
      }

      return parsePropfindXml(body, requestPath: uri.path);
    } on NasConnectionException {
      rethrow;
    } catch (e) {
      throw NasConnectionException('WebDAV 폴더 조회 오류: $e', e);
    }
  }

  /// Parses WebDAV PROPFIND XML responses independently of namespace prefix (`D:`, `d:`, etc.).
  static List<NasFile> parsePropfindXml(
    String xmlBody, {
    required String requestPath,
  }) {
    final document = XmlDocument.parse(xmlBody);
    final normalizedReq = _normalizePath(Uri.decodeFull(requestPath));
    final items = <NasFile>[];

    final responses = document.descendants
        .whereType<XmlElement>()
        .where((e) => e.name.local.toLowerCase() == 'response');

    for (final response in responses) {
      final hrefElem = response.childElements
          .where((e) => e.name.local.toLowerCase() == 'href')
          .firstOrNull;
      if (hrefElem == null) continue;

      final rawHref = hrefElem.innerText.trim();
      String decodedPath;
      try {
        final parsed = Uri.parse(rawHref);
        decodedPath = _normalizePath(Uri.decodeFull(parsed.path));
      } catch (_) {
        decodedPath = _normalizePath(rawHref);
      }

      // Skip the directory itself.
      if (decodedPath == normalizedReq) continue;

      final propElem = response.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local.toLowerCase() == 'prop')
          .firstOrNull;

      bool isDir = rawHref.endsWith('/');
      int size = 0;
      DateTime? modifiedAt;

      if (propElem != null) {
        final resourceType = propElem.childElements
            .where((e) => e.name.local.toLowerCase() == 'resourcetype')
            .firstOrNull;
        if (resourceType != null) {
          final hasCollection = resourceType.childElements.any(
            (e) => e.name.local.toLowerCase() == 'collection',
          );
          if (hasCollection) isDir = true;
        }

        final lengthElem = propElem.childElements
            .where((e) => e.name.local.toLowerCase() == 'getcontentlength')
            .firstOrNull;
        if (lengthElem != null) {
          size = int.tryParse(lengthElem.innerText.trim()) ?? 0;
        }

        final modElem = propElem.childElements
            .where((e) => e.name.local.toLowerCase() == 'getlastmodified')
            .firstOrNull;
        if (modElem != null) {
          try {
            modifiedAt = HttpDate.parse(modElem.innerText.trim());
          } catch (_) {
            modifiedAt = DateTime.tryParse(modElem.innerText.trim());
          }
        }
      }

      final segments =
          decodedPath.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty) continue;
      final name = segments.last;
      if (name.startsWith('.') || name == '@eaDir') continue;

      items.add(
        NasFile(
          name: name,
          path: decodedPath,
          isDirectory: isDir,
          size: size,
          modifiedAt: modifiedAt,
        ),
      );
    }

    return items;
  }

  @override
  Future<int> getFileSize(String path) async {
    final uri = _buildUri(path);
    final req = await _ensureClient().headUrl(uri);
    if (username.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader());
    }
    final res = await req.close();
    await res.drain<void>();
    if (res.contentLength > 0) return res.contentLength;
    final headerLen = res.headers.value(HttpHeaders.contentLengthHeader);
    return int.tryParse(headerLen ?? '') ?? 0;
  }

  @override
  Future<Stream<List<int>>> openReadStream(
    String path, {
    int? start,
    int? end,
  }) async {
    final uri = _buildUri(path);
    final req = await _ensureClient().getUrl(uri);
    if (username.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader());
    }
    if (start != null || end != null) {
      final rangeStart = start ?? 0;
      if (end != null && end > rangeStart) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$rangeStart-${end - 1}');
      } else {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$rangeStart-');
      }
    }
    final res = await req.close();
    if (res.statusCode != 200 && res.statusCode != 206) {
      await res.drain<void>();
      throw NasConnectionException('파일 스트리밍 오류 (HTTP ${res.statusCode})');
    }
    return res;
  }

  @override
  Future<void> close() async {
    _client?.close(force: true);
    _client = null;
  }
}
