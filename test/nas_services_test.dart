import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rea_player/models/nas_file.dart';
import 'package:rea_player/models/nas_server.dart';
import 'package:rea_player/models/watch_history.dart';
import 'package:rea_player/services/nas/local_stream_proxy.dart';
import 'package:rea_player/services/nas/nas_client.dart';
import 'package:rea_player/services/nas/webdav_nas_client.dart';

class _InMemoryNasClient extends NasClient {
  final Map<String, Uint8List> files;
  _InMemoryNasClient(this.files);

  @override
  Future<void> connect() async {}

  @override
  Future<List<NasFile>> listDirectory(String path) async => [];

  @override
  Future<int> getFileSize(String path) async => files[path]?.length ?? 0;

  @override
  Future<Stream<List<int>>> openReadStream(
    String path, {
    int? start,
    int? end,
  }) async {
    final data = files[path]!;
    final s = start ?? 0;
    final e = end ?? data.length;
    return Stream<List<int>>.value(data.sublist(s, e));
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('WebDavNasClient XML parser', () {
    test('parses directories and video files while skipping current folder', () {
      const xml = '''
<?xml version="1.0" encoding="utf-8"?>
<D:multistatus xmlns:D="DAV:">
  <D:response>
    <D:href>/webdav/Movies/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/webdav/Movies/SciFi/</D:href>
    <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
  </D:response>
  <D:response>
    <D:href>/webdav/Movies/Sample%204K.mkv</D:href>
    <D:propstat>
      <D:prop>
        <D:resourcetype/>
        <D:getcontentlength>1073741824</D:getcontentlength>
      </D:prop>
    </D:propstat>
  </D:response>
</D:multistatus>
''';

      final files = WebDavNasClient.parsePropfindXml(
        xml,
        requestPath: '/webdav/Movies/',
      );
      expect(files.length, 2);
      expect(files[0].name, 'SciFi');
      expect(files[0].isDirectory, isTrue);
      expect(files[1].name, 'Sample 4K.mkv');
      expect(files[1].isVideo, isTrue);
      expect(files[1].size, 1073741824);
    });

    test('buildUri single-encodes Korean paths and spaces without double-encoding', () {
      final client = WebDavNasClient(
        host: 'nas.example.com',
        port: 15006,
        useHttps: true,
        allowSelfSignedCert: true,
        username: 'jin',
        password: 'pw',
      );
      final uri = client.buildUri('/영화 모음/인셉션 4K.mkv');
      expect(uri.toString(), isNot(contains('%25')));
      expect(Uri.decodeFull(uri.path), '/영화 모음/인셉션 4K.mkv');
    });

    test('negotiates HTTP Digest Auth automatically on 401 challenge', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var sawDigestHeader = false;
      server.listen((req) async {
        final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
        if (!auth.startsWith('Digest ')) {
          req.response.statusCode = HttpStatus.unauthorized;
          req.response.headers.set(
            HttpHeaders.wwwAuthenticateHeader,
            'Digest realm="SynologyWebDAV", nonce="abc123nonce", qop="auth"',
          );
          await req.response.close();
          return;
        }
        sawDigestHeader = auth.contains('username="jin.6422"') &&
            auth.contains('realm="SynologyWebDAV"') &&
            auth.contains('nonce="abc123nonce"');
        req.response.statusCode = 207;
        req.response.write('<D:multistatus xmlns:D="DAV:"/>');
        await req.response.close();
      });

      final client = WebDavNasClient(
        host: '127.0.0.1',
        port: server.port,
        useHttps: false,
        allowSelfSignedCert: true,
        username: 'jin.6422',
        password: 'mypassword',
      );

      try {
        await client.connect();
        expect(sawDigestHeader, isTrue);
      } finally {
        await client.close();
        await server.close(force: true);
      }
    });
  });

  group('LocalStreamProxy', () {
    test('serves HEAD, full GET, and HTTP 206 byte range requests', () async {
      final payload = Uint8List.fromList(List.generate(1024, (i) => i % 256));
      final client = _InMemoryNasClient({'/Movies/test.mkv': payload});
      final proxy = LocalStreamProxy();

      try {
        final uri = await proxy.registerFile(
          client: client,
          remotePath: '/Movies/test.mkv',
          fileName: 'test.mkv',
        );

        final httpClient = HttpClient();

        // 1. HEAD
        final headReq = await httpClient.headUrl(uri);
        final headRes = await headReq.close();
        await headRes.drain<void>();
        expect(headRes.statusCode, HttpStatus.ok);
        expect(headRes.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
        expect(headRes.contentLength, 1024);

        // 2. Partial Range GET (bytes=100-199 -> 100 bytes)
        final rangeReq = await httpClient.getUrl(uri);
        rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
        final rangeRes = await rangeReq.close();
        final rangeBytes = await rangeRes.fold<List<int>>(
          [],
          (acc, chunk) => acc..addAll(chunk),
        );
        expect(rangeRes.statusCode, HttpStatus.partialContent);
        expect(
          rangeRes.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 100-199/1024',
        );
        expect(rangeBytes.length, 100);
        expect(rangeBytes, equals(payload.sublist(100, 200)));

        // 3. Invalid range -> 416
        final badReq = await httpClient.getUrl(uri);
        badReq.headers.set(HttpHeaders.rangeHeader, 'bytes=5000-6000');
        final badRes = await badReq.close();
        await badRes.drain<void>();
        expect(badRes.statusCode, HttpStatus.requestedRangeNotSatisfiable);

        httpClient.close(force: true);
      } finally {
        await proxy.stop();
      }
    });
  });

  group('Models', () {
    test('NasServer switches active host/port for external mode', () {
      final server = NasServer(
        id: 's1',
        name: 'Home NAS',
        protocol: NasProtocol.webdav,
        host: '192.168.0.10',
        port: 5005,
        externalHost: 'home.synology.me',
        externalPort: 5006,
        preferExternal: true,
        useHttps: true,
        createdAt: DateTime(2026, 1, 1),
      );
      expect(server.activeHost, 'home.synology.me');
      expect(server.activePort, 5006);
      expect(server.endpointSummary, 'https://home.synology.me:5006');
    });

    test('WatchHistoryItem formats progress and completion accurately', () {
      final item = WatchHistoryItem(
        id: 's1::/a.mkv',
        serverId: 's1',
        serverName: 'NAS',
        filePath: '/a.mkv',
        fileName: 'a.mkv',
        positionMs: 3665000, // 1:01:05
        durationMs: 7200000, // 2:00:00
        lastWatchedAt: DateTime.now(),
      );
      expect(item.formattedPosition, '1:01:05');
      expect(item.formattedDuration, '2:00:00');
      expect(item.progress, closeTo(0.509, 0.002));
      expect(item.isCompleted, isFalse);
    });
  });
}
