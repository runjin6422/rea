import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/favorite_folder.dart';
import '../models/nas_server.dart';
import '../models/user_account.dart';
import '../models/watch_history.dart';
import 'auth_service.dart';
import 'database_service.dart';
import 'nas/local_stream_proxy.dart';
import 'secure_credential_service.dart';
import 'thumbnail_service.dart';

class AppState extends ChangeNotifier {
  final DatabaseService db;
  final SecureCredentialService credentials;
  final AuthService auth;
  final ThumbnailService thumbnails;
  final LocalStreamProxy streamProxy;

  bool _initialized = false;
  bool _hasRegisteredAccount = false;
  bool _guestMode = false;
  UserAccount? _currentUser;

  List<NasServer> _servers = [];
  List<WatchHistoryItem> _history = [];
  Map<String, WatchHistoryItem> _historyIndex = {};
  List<FavoriteFolder> _favoriteFolders = [];
  Set<String> _favoriteFolderIds = {};

  // Playback & subtitle style settings
  double _subtitleFontSize = 36.0;
  int _subtitleColorValue = 0xFFFFFFFF;
  double _subtitleBgOpacity = 0.55;
  double _subtitleBottomPadding = 28.0;
  bool _autoResume = true;
  bool _autoPlayNext = true;
  bool _hardwareDecoding = true;
  bool _autoLoadSubtitles = true;
  double _defaultPlaybackSpeed = 1.0;
  bool _browserGridView = false;

  AppState({
    DatabaseService? db,
    SecureCredentialService? credentials,
    AuthService? auth,
    ThumbnailService? thumbnails,
    LocalStreamProxy? streamProxy,
  })  : db = db ?? DatabaseService(),
        credentials = credentials ?? SecureCredentialService(),
        thumbnails = thumbnails ?? ThumbnailService(),
        streamProxy = streamProxy ?? LocalStreamProxy(),
        auth = auth ?? AuthService(credentials ?? SecureCredentialService());

  bool get isInitialized => _initialized;
  bool get hasRegisteredAccount => _hasRegisteredAccount;
  bool get isAuthenticated => _currentUser != null || _guestMode;
  bool get isGuestMode => _guestMode;
  UserAccount? get currentUser => _currentUser;

  List<NasServer> get servers => List.unmodifiable(_servers);
  List<WatchHistoryItem> get history => List.unmodifiable(_history);
  List<WatchHistoryItem> get continueWatching =>
      _history.where((h) => !h.isCompleted && h.positionMs > 5000).toList();
  List<FavoriteFolder> get favoriteFolders =>
      List.unmodifiable(_favoriteFolders);

  double get subtitleFontSize => _subtitleFontSize;
  int get subtitleColorValue => _subtitleColorValue;
  double get subtitleBgOpacity => _subtitleBgOpacity;
  double get subtitleBottomPadding => _subtitleBottomPadding;
  bool get autoResume => _autoResume;
  bool get autoPlayNext => _autoPlayNext;
  bool get hardwareDecoding => _hardwareDecoding;
  bool get autoLoadSubtitles => _autoLoadSubtitles;
  double get defaultPlaybackSpeed => _defaultPlaybackSpeed;
  bool get browserGridView => _browserGridView;

  WatchHistoryItem? getHistoryFor(String serverId, String filePath) {
    return _historyIndex[WatchHistoryItem.buildId(serverId, filePath)];
  }

  bool isFolderPinned(String serverId, String folderPath) {
    return _favoriteFolderIds.contains(
      FavoriteFolder.buildId(serverId, folderPath),
    );
  }

  Future<void> initialize() async {
    if (_initialized) return;
    await _loadSettings();
    try {
      _hasRegisteredAccount = await auth.hasAnyAccount();
      _currentUser = await auth.restoreSession();
    } catch (_) {
      _hasRegisteredAccount = false;
      _currentUser = null;
    }
    await refreshAll();
    _initialized = true;
    notifyListeners();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _subtitleFontSize = prefs.getDouble('subtitle_font_size') ?? 36.0;
      _subtitleColorValue = prefs.getInt('subtitle_color_value') ?? 0xFFFFFFFF;
      _subtitleBgOpacity = prefs.getDouble('subtitle_bg_opacity') ?? 0.55;
      _subtitleBottomPadding =
          prefs.getDouble('subtitle_bottom_padding') ?? 28.0;
      _autoResume = prefs.getBool('auto_resume') ?? true;
      _autoPlayNext = prefs.getBool('auto_play_next') ?? true;
      _hardwareDecoding = prefs.getBool('hardware_decoding') ?? true;
      _autoLoadSubtitles = prefs.getBool('auto_load_subtitles') ?? true;
      _defaultPlaybackSpeed = prefs.getDouble('default_playback_speed') ?? 1.0;
      _browserGridView = prefs.getBool('browser_grid_view') ?? false;
    } catch (_) {}
  }

  Future<void> refreshAll() async {
    try {
      _servers = await db.getServers();
      _history = await db.getWatchHistory();
      _favoriteFolders = await db.getFavoriteFolders();
      _rebuildIndexes();
    } catch (_) {}
    notifyListeners();
  }

  void _rebuildIndexes() {
    _historyIndex = {for (final item in _history) item.id: item};
    _favoriteFolderIds = {for (final f in _favoriteFolders) f.id};
  }

  // --- Auth ---

  Future<AuthResult> register({
    required String username,
    required String displayName,
    required String password,
  }) async {
    final result = await auth.register(
      username: username,
      displayName: displayName,
      password: password,
    );
    if (result.success) {
      _currentUser = result.account;
      _hasRegisteredAccount = true;
      _guestMode = false;
      notifyListeners();
    }
    return result;
  }

  Future<AuthResult> login({
    required String username,
    required String password,
  }) async {
    final result = await auth.login(username: username, password: password);
    if (result.success) {
      _currentUser = result.account;
      _guestMode = false;
      notifyListeners();
    }
    return result;
  }

  void enterGuestMode() {
    _guestMode = true;
    _currentUser = null;
    notifyListeners();
  }

  Future<void> logout() async {
    await auth.logout();
    _currentUser = null;
    _guestMode = false;
    notifyListeners();
  }

  // --- Servers ---

  static String generateId() {
    final r = Random.secure();
    const chars = 'abcdef0123456789';
    return List.generate(16, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> saveServer(
    NasServer server,
    NasCredentials serverCredentials,
  ) async {
    await db.upsertServer(server);
    await credentials.saveServerCredentials(server.id, serverCredentials);
    _servers = await db.getServers();
    notifyListeners();
  }

  Future<void> deleteServer(String serverId) async {
    await db.deleteServer(serverId);
    await credentials.deleteServerCredentials(serverId);
    _servers = await db.getServers();
    _favoriteFolders = await db.getFavoriteFolders();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> togglePreferExternal(NasServer server, bool preferExternal) async {
    final updated = server.copyWith(preferExternal: preferExternal);
    await db.upsertServer(updated);
    _servers = await db.getServers();
    notifyListeners();
  }

  Future<void> markServerConnected(String serverId) async {
    await db.touchServerConnected(serverId);
    _servers = await db.getServers();
    notifyListeners();
  }

  Future<NasCredentials> getServerCredentials(String serverId) {
    return credentials.getServerCredentials(serverId);
  }

  // --- Favorite Folders ---

  Future<bool> togglePinFolder({
    required NasServer server,
    required String folderPath,
    required String folderName,
  }) async {
    final id = FavoriteFolder.buildId(server.id, folderPath);
    if (_favoriteFolderIds.contains(id)) {
      await db.deleteFavoriteFolder(id);
      _favoriteFolders = await db.getFavoriteFolders();
      _rebuildIndexes();
      notifyListeners();
      return false;
    } else {
      final fav = FavoriteFolder(
        id: id,
        serverId: server.id,
        serverName: server.name,
        folderPath: folderPath,
        folderName: folderName,
        createdAt: DateTime.now(),
      );
      await db.upsertFavoriteFolder(fav);
      _favoriteFolders = await db.getFavoriteFolders();
      _rebuildIndexes();
      notifyListeners();
      return true;
    }
  }

  Future<void> removeFavoriteFolder(String id) async {
    await db.deleteFavoriteFolder(id);
    _favoriteFolders = await db.getFavoriteFolders();
    _rebuildIndexes();
    notifyListeners();
  }

  // --- Watch History ---

  Future<void> saveWatchProgress(WatchHistoryItem item) async {
    await db.upsertHistory(item);
    _history = await db.getWatchHistory();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> removeHistoryItem(String id) async {
    await db.deleteHistoryItem(id);
    _history = await db.getWatchHistory();
    _rebuildIndexes();
    notifyListeners();
  }

  Future<void> clearWatchHistory() async {
    await db.clearHistory();
    _history = [];
    _rebuildIndexes();
    notifyListeners();
  }

  // --- Settings ---

  Future<void> updateSettings({
    double? subtitleFontSize,
    int? subtitleColorValue,
    double? subtitleBgOpacity,
    double? subtitleBottomPadding,
    bool? autoResume,
    bool? autoPlayNext,
    bool? hardwareDecoding,
    bool? autoLoadSubtitles,
    double? defaultPlaybackSpeed,
    bool? browserGridView,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (subtitleFontSize != null) {
      _subtitleFontSize = subtitleFontSize;
      await prefs.setDouble('subtitle_font_size', subtitleFontSize);
    }
    if (subtitleColorValue != null) {
      _subtitleColorValue = subtitleColorValue;
      await prefs.setInt('subtitle_color_value', subtitleColorValue);
    }
    if (subtitleBgOpacity != null) {
      _subtitleBgOpacity = subtitleBgOpacity;
      await prefs.setDouble('subtitle_bg_opacity', subtitleBgOpacity);
    }
    if (subtitleBottomPadding != null) {
      _subtitleBottomPadding = subtitleBottomPadding;
      await prefs.setDouble('subtitle_bottom_padding', subtitleBottomPadding);
    }
    if (autoResume != null) {
      _autoResume = autoResume;
      await prefs.setBool('auto_resume', autoResume);
    }
    if (autoPlayNext != null) {
      _autoPlayNext = autoPlayNext;
      await prefs.setBool('auto_play_next', autoPlayNext);
    }
    if (hardwareDecoding != null) {
      _hardwareDecoding = hardwareDecoding;
      await prefs.setBool('hardware_decoding', hardwareDecoding);
    }
    if (autoLoadSubtitles != null) {
      _autoLoadSubtitles = autoLoadSubtitles;
      await prefs.setBool('auto_load_subtitles', autoLoadSubtitles);
    }
    if (defaultPlaybackSpeed != null) {
      _defaultPlaybackSpeed = defaultPlaybackSpeed;
      await prefs.setDouble('default_playback_speed', defaultPlaybackSpeed);
    }
    if (browserGridView != null) {
      _browserGridView = browserGridView;
      await prefs.setBool('browser_grid_view', browserGridView);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    streamProxy.stop();
    db.close();
    super.dispose();
  }
}
