import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:xml/xml.dart';

import '../../models/nas_file.dart';
import 'nas_client.dart';

class _DigestChallenge {
  final String realm;
  final String nonce;
  final String? opaque;
  final String? qop;
  final String algorithm;

  const _DigestChallenge({
    required this.realm,
    required this.nonce,
    this.opaque,
    this.qop,
    this.algorithm = 'MD5',
  });

  static _DigestChallenge? parse(String header) {
    final trimmed = header.trim();
    if (!trimmed.toLowerCase().startsWith('digest ')) return null;
    final params = <String, String>{};
    final pattern = RegExp(r'([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|([^,\s]+))');
    for (final m in pattern.allMatches(trimmed.substring(7))) {
      final key = m.group(1)!.toLowerCase();
      final val = m.group(2) ?? m.group(3) ?? '';
      params[key] = val;
    }
    final realm = params['realm'];
    final nonce = params['nonce'];
    if (realm == null || nonce == null) return null;
    return _DigestChallenge(
      realm: realm,
      nonce: nonce,
      opaque: params['opaque'],
      qop: params['qop'],
      algorithm: (params['algorithm'] ?? 'MD5').toUpperCase(),
    );
  }
}

class WebDavNasClient extends NasClient {
  static const String _propfindBody =
      '<?xml version="1.0" encoding="utf-8"?>'
      '<D:propfind xmlns:D="DAV:"><D:prop>'
      '<D:resourcetype/><D:getcontentlength/><D:getlastmodified/><D:displayname/>'
      '</D:prop></D:propfind>';

  final String host;
  final int port;
  final bool useHttps;
  final bool allowSelfSignedCert;
  final String username;
  final String password;
  final String basePath;

  HttpClient? _client;
  _DigestChallenge? _digestChallenge;
  int _nonceCount = 0;
  final Random _random = Random.secure();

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

  String _basicAuthHeader() {
    final token = base64Encode(utf8.encode('$username:$password'));
    return 'Basic $token';
  }

  String _hash(String input, String algorithm) {
    final bytes = utf8.encode(input);
    if (algorithm.startsWith('SHA-256')) {
      return sha256.convert(bytes).toString();
    }
    return md5.convert(bytes).toString();
  }

  String _buildDigestHeader({
    required _DigestChallenge challenge,
    required String method,
    required String requestUri,
  }) {
    _nonceCount += 1;
    final nc = _nonceCount.toRadixString(16).padLeft(8, '0');
    final cnonceBytes = List<int>.generate(8, (_) => _random.nextInt(256));
    final cnonce =
        cnonceBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

    final alg = challenge.algorithm;
    final ha1 = _hash('$username:${challenge.realm}:$password', alg);
    final ha2 = _hash('$method:$requestUri', alg);

    final qopOptions = challenge.qop
        ?.split(',')
        .map((e) => e.trim().toLowerCase())
        .toList();
    final useAuthQop = qopOptions != null && qopOptions.contains('auth');

    final response = useAuthQop
        ? _hash('$ha1:${challenge.nonce}:$nc:$cnonce:auth:$ha2', alg)
        : _hash('$ha1:${challenge.nonce}:$ha2', alg);

    final parts = <String>[
      'username="$username"',
      'realm="${challenge.realm}"',
      'nonce="${challenge.nonce}"',
      'uri="$requestUri"',
      'response="$response"',
      if (challenge.opaque != null) 'opaque="${challenge.opaque}"',
      if (alg != 'MD5') 'algorithm=$alg',
      if (useAuthQop) 'qop=auth',
      if (useAuthQop) 'nc=$nc',
      if (useAuthQop) 'cnonce="$cnonce"',
    ];
    return 'Digest ${parts.join(', ')}';
  }

  String? _authHeaderFor(String method, Uri uri) {
    if (username.isEmpty) return null;
    if (_digestChallenge != null) {
      final reqUri = uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
      return _buildDigestHeader(
        challenge: _digestChallenge!,
        method: method,
        requestUri: reqUri,
      );
    }
    return _basicAuthHeader();
  }

  /// Builds a properly single-encoded WebDAV URI (handles Korean characters & spaces).
  Uri buildUri(String remotePath, {bool isDirectory = false}) {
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

    final rawSegments =
        combined.split('/').where((s) => s.isNotEmpty).toList();
    final pathSegments = <String>[
      ...rawSegments,
      if (isDirectory && rawSegments.isNotEmpty) '',
    ];

    return Uri(
      scheme: useHttps ? 'https' : 'http',
      host: host,
      port: port,
      pathSegments: pathSegments.isEmpty ? const [''] : pathSegments,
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

  /// Sends a WebDAV HTTP request with automatic HTTP Digest Auth negotiation and redirect handling.
  Future<HttpClientResponse> _sendRequest({
    required String method,
    required Uri uri,
    Map<String, String> headers = const {},
    String? body,
    int maxRedirects = 3,
  }) async {
    var currentUri = uri;
    var triedDigestRetry = false;

    for (var attempt = 0; attempt <= maxRedirects + 1; attempt++) {
      final req = await _ensureClient().openUrl(method, currentUri);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'REAPlayer/1.1');

      for (final entry in headers.entries) {
        req.headers.set(entry.key, entry.value);
      }

      final auth = _authHeaderFor(method, currentUri);
      if (auth != null) {
        req.headers.set(HttpHeaders.authorizationHeader, auth);
      }

      if (body != null) {
        final bodyBytes = utf8.encode(body);
        req.headers.contentLength = bodyBytes.length;
        req.add(bodyBytes);
      }

      final res = await req.close();

      // Handle HTTP Digest Auth challenge on 401
      if (res.statusCode == 401 && !triedDigestRetry && username.isNotEmpty) {
        final wwwAuthValues = res.headers[HttpHeaders.wwwAuthenticateHeader];
        _DigestChallenge? parsed;
        if (wwwAuthValues != null) {
          for (final h in wwwAuthValues) {
            parsed = _DigestChallenge.parse(h);
            if (parsed != null) break;
          }
        }
        if (parsed != null) {
          await res.drain<void>();
          _digestChallenge = parsed;
          _nonceCount = 0;
          triedDigestRetry = true;
          continue;
        }
      }

      // Handle redirects (301/302/303/307/308)
      if (res.statusCode == 301 ||
          res.statusCode == 302 ||
          res.statusCode == 303 ||
          res.statusCode == 307 ||
          res.statusCode == 308) {
        final location = res.headers.value(HttpHeaders.locationHeader);
        if (location != null && location.isNotEmpty && attempt < maxRedirects) {
          await res.drain<void>();
          currentUri = currentUri.resolve(location);
          continue;
        }
      }

      return res;
    }

    throw const NasConnectionException('리다이렉트 횟수를 초과했습니다.');
  }

  NasConnectionException _formatHttpError(
    int statusCode,
    HttpClientResponse res,
  ) {
    if (statusCode == 401) {
      final wwwAuth =
          res.headers.value(HttpHeaders.wwwAuthenticateHeader) ?? '';
      final schemeHint =
          wwwAuth.isNotEmpty ? ' [${wwwAuth.split(' ').first}]' : '';
      return NasConnectionException(
        'WebDAV 인증 실패 (HTTP 401$schemeHint).\n'
        '아이디/비밀번호 오타, 2단계 인증(OTP) 적용 여부, 또는 시놀로지 IP 자동 차단 목록을 확인해 주세요.',
      );
    }
    if (statusCode == 403) {
      return const NasConnectionException(
        'WebDAV 접근 거부 (HTTP 403).\n'
        '시놀로지 제어판 → 사용자 → 응용 프로그램에서 WebDAV Server 허용과 공유 폴더 읽기 권한, 또는 IP 자동 차단을 확인해 주세요.',
      );
    }
    if (statusCode == 404) {
      return const NasConnectionException(
        '경로를 찾을 수 없습니다 (HTTP 404).\n시작 폴더 경로를 확인해 주세요.',
      );
    }
    if (statusCode == 405) {
      return const NasConnectionException(
        'WebDAV 요청이 허용되지 않는 포트/경로입니다 (HTTP 405).\n'
        '관리자 웹페이지 포트가 아닌 WebDAV 전용 포트(예: 5006, 15006)인지 확인해 주세요.',
      );
    }
    return NasConnectionException('WebDAV 서버 응답 오류 (HTTP $statusCode)');
  }

  @override
  Future<void> connect() async {
    _ensureClient();
    final uri = buildUri('/', isDirectory: true);
    try {
      final res = await _sendRequest(
        method: 'PROPFIND',
        uri: uri,
        headers: const {
          'Depth': '0',
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: _propfindBody,
      );
      await res.drain<void>();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _formatHttpError(res.statusCode, res);
      }
    } on NasConnectionException {
      rethrow;
    } catch (e) {
      throw NasConnectionException('WebDAV 서버에 연결할 수 없습니다: $e', e);
    }
  }

  @override
  Future<List<NasFile>> listDirectory(String path) async {
    final uri = buildUri(path, isDirectory: true);
    try {
      final res = await _sendRequest(
        method: 'PROPFIND',
        uri: uri,
        headers: const {
          'Depth': '1',
          HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
        },
        body: _propfindBody,
      );
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _formatHttpError(res.statusCode, res);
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
    final uri = buildUri(path);
    final res = await _sendRequest(method: 'HEAD', uri: uri);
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
    final uri = buildUri(path);
    final headers = <String, String>{};
    if (start != null || end != null) {
      final rangeStart = start ?? 0;
      if (end != null && end > rangeStart) {
        headers[HttpHeaders.rangeHeader] = 'bytes=$rangeStart-${end - 1}';
      } else {
        headers[HttpHeaders.rangeHeader] = 'bytes=$rangeStart-';
      }
    }
    final res = await _sendRequest(method: 'GET', uri: uri, headers: headers);
    if (res.statusCode != 200 && res.statusCode != 206) {
      await res.drain<void>();
      throw _formatHttpError(res.statusCode, res);
    }
    return res;
  }

  @override
  Future<void> close() async {
    _client?.close(force: true);
    _client = null;
  }
}
