import 'package:flutter_test/flutter_test.dart';
import 'package:rea_player/main.dart';
import 'package:rea_player/models/favorite_folder.dart';
import 'package:rea_player/models/nas_server.dart';
import 'package:rea_player/models/watch_history.dart';
import 'package:rea_player/services/app_state.dart';
import 'package:rea_player/services/auth_service.dart';
import 'package:rea_player/services/database_service.dart';
import 'package:rea_player/services/secure_credential_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSecureStorage extends SecureCredentialService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readRaw(String key) async => _store[key];

  @override
  Future<void> writeRaw(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> deleteRaw(String key) async {
    _store.remove(key);
  }

  @override
  Future<void> saveServerCredentials(
    String serverId,
    NasCredentials credentials,
  ) async {}

  @override
  Future<NasCredentials> getServerCredentials(String serverId) async =>
      const NasCredentials();

  @override
  Future<void> deleteServerCredentials(String serverId) async {}
}

class _FakeDatabaseService extends DatabaseService {
  final List<NasServer> _servers = [];
  final List<WatchHistoryItem> _history = [];
  final List<FavoriteFolder> _favorites = [];

  @override
  Future<List<NasServer>> getServers() async => List.of(_servers);

  @override
  Future<void> upsertServer(NasServer server) async {
    _servers.removeWhere((s) => s.id == server.id);
    _servers.add(server);
  }

  @override
  Future<void> deleteServer(String serverId) async {
    _servers.removeWhere((s) => s.id == serverId);
    _favorites.removeWhere((f) => f.serverId == serverId);
  }

  @override
  Future<List<FavoriteFolder>> getFavoriteFolders() async =>
      List.of(_favorites);

  @override
  Future<void> upsertFavoriteFolder(FavoriteFolder folder) async {
    _favorites.removeWhere((f) => f.id == folder.id);
    _favorites.insert(0, folder);
  }

  @override
  Future<void> deleteFavoriteFolder(String id) async {
    _favorites.removeWhere((f) => f.id == id);
  }

  @override
  Future<List<WatchHistoryItem>> getWatchHistory({int limit = 100}) async =>
      List.of(_history);

  @override
  Future<void> upsertHistory(WatchHistoryItem item) async {
    _history.removeWhere((h) => h.id == item.id);
    _history.insert(0, item);
  }

  @override
  Future<void> deleteHistoryItem(String id) async {
    _history.removeWhere((h) => h.id == id);
  }

  @override
  Future<void> clearHistory() async => _history.clear();

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('REA Player shows AuthScreen and enters MainShell as guest',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeSecure = _FakeSecureStorage();
    final appState = AppState(
      db: _FakeDatabaseService(),
      credentials: fakeSecure,
      auth: AuthService(fakeSecure),
    );

    await tester.pumpWidget(ReaPlayerApp(appState: appState));
    await tester.pumpAndSettle();

    expect(find.text('REA Player'), findsOneWidget);
    final guestBtn = find.text('로그인 없이 바로 시작하기 (게스트)');
    expect(guestBtn, findsOneWidget);

    await tester.ensureVisible(guestBtn);
    await tester.pumpAndSettle();
    await tester.tap(guestBtn);
    await tester.pumpAndSettle();

    expect(find.text('내 NAS 서버'), findsOneWidget);
    expect(find.text('NAS 서버'), findsOneWidget);
    expect(find.text('시청 기록'), findsOneWidget);
    expect(find.text('설정'), findsOneWidget);

    // Switch to NAS 서버 tab
    await tester.tap(find.text('NAS 서버'));
    await tester.pumpAndSettle();
    expect(find.text('NAS 서버 관리'), findsOneWidget);

    // Switch to 설정 tab and verify new subtitle/gesture sections
    await tester.tap(find.text('설정'));
    await tester.pumpAndSettle();
    expect(find.text('자동 다음 화 재생'), findsOneWidget);

    appState.dispose();
  });

  testWidgets('Pinned favorite folders render on HomeScreen and toggle cleanly',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeSecure = _FakeSecureStorage();
    final appState = AppState(
      db: _FakeDatabaseService(),
      credentials: fakeSecure,
      auth: AuthService(fakeSecure),
    );

    final server = NasServer(
      id: 'nas1',
      name: '거실 시놀로지',
      protocol: NasProtocol.smb,
      host: '192.168.0.10',
      port: 445,
      createdAt: DateTime(2026, 1, 1),
    );
    await appState.initialize();
    appState.enterGuestMode();
    await appState.saveServer(server, const NasCredentials());

    final pinned = await appState.togglePinFolder(
      server: server,
      folderPath: '/Movies/4K',
      folderName: '4K 영화',
    );
    expect(pinned, isTrue);
    expect(appState.isFolderPinned('nas1', '/Movies/4K'), isTrue);

    await tester.pumpWidget(ReaPlayerApp(appState: appState));
    await tester.pumpAndSettle();

    expect(find.text('고정된 NAS 폴더'), findsOneWidget);
    expect(find.text('4K 영화'), findsOneWidget);

    // Subtitle & grid view settings update cleanly
    await appState.updateSettings(
      subtitleColorValue: 0xFFFDE047,
      subtitleBgOpacity: 0.7,
      subtitleBottomPadding: 48.0,
      autoPlayNext: false,
      browserGridView: true,
    );
    expect(appState.subtitleColorValue, 0xFFFDE047);
    expect(appState.subtitleBgOpacity, 0.7);
    expect(appState.subtitleBottomPadding, 48.0);
    expect(appState.autoPlayNext, isFalse);
    expect(appState.browserGridView, isTrue);

    final unpinned = await appState.togglePinFolder(
      server: server,
      folderPath: '/Movies/4K',
      folderName: '4K 영화',
    );
    expect(unpinned, isFalse);
    expect(appState.isFolderPinned('nas1', '/Movies/4K'), isFalse);

    appState.dispose();
  });

  testWidgets('AuthService registers and logs in a local account',
      (WidgetTester tester) async {
    final fakeSecure = _FakeSecureStorage();
    final auth = AuthService(fakeSecure);

    final reg = await auth.register(
      username: 'nasuser',
      displayName: '우리집',
      password: 'secret123',
    );
    expect(reg.success, isTrue);
    expect(reg.account?.displayName, '우리집');

    await auth.logout();
    expect(await auth.restoreSession(), isNull);

    final badLogin = await auth.login(username: 'nasuser', password: 'wrong');
    expect(badLogin.success, isFalse);

    final goodLogin =
        await auth.login(username: 'nasuser', password: 'secret123');
    expect(goodLogin.success, isTrue);
    expect((await auth.restoreSession())?.username, 'nasuser');
  });
}
