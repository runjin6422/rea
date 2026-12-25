import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/nas_file.dart';
import '../models/nas_server.dart';
import '../models/watch_history.dart';
import '../services/app_state.dart';
import '../services/brightness_service.dart';
import '../services/nas/nas_client.dart';
import '../services/nas/nas_client_factory.dart';
import '../services/subtitle_service.dart';
import '../theme/app_theme.dart';

enum VideoAspectMode {
  fit('화면 맞춤'),
  cover('꽉 채우기'),
  ratio16x9('16:9'),
  ratio4x3('4:3');

  final String label;
  const VideoAspectMode(this.label);
}

enum _VerticalGestureMode { none, brightness, volume }

class PlayerScreen extends StatefulWidget {
  final AppState appState;
  final NasServer server;
  final NasFile file;
  final NasClient? existingClient;
  final List<NasFile> folderVideos;
  final List<NasFile> folderSubtitles;

  const PlayerScreen({
    super.key,
    required this.appState,
    required this.server,
    required this.file,
    this.existingClient,
    this.folderVideos = const [],
    this.folderSubtitles = const [],
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  static const List<({String label, int value})> _subtitleColors = [
    (label: '흰색', value: 0xFFFFFFFF),
    (label: '노랑', value: 0xFFFDE047),
    (label: '시안', value: 0xFF38BDF8),
    (label: '민트', value: 0xFF4ADE80),
    (label: '핑크', value: 0xFFF472B6),
  ];

  late final Player _player;
  late final VideoController _videoController;

  NasClient? _client;
  bool _ownsClient = false;

  late NasFile _currentFile;
  late List<NasFile> _playlist;
  late List<NasFile> _availableSubFiles;
  final Map<String, LoadedExternalSubtitle> _loadedExternalSubs = {};
  String? _activeExternalSubId;

  bool _initializing = true;
  String? _errorMessage;

  // Player reactive state
  bool _isPlaying = false;
  bool _isBuffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _volume = 100.0;
  double _brightness = 0.6;
  double _rate = 1.0;
  Tracks _tracks = const Tracks();
  Track _track = const Track();

  // Subtitle styling state
  double _subtitleDelaySec = 0.0;
  double _subtitleFontSize = 36.0;
  int _subtitleColorValue = 0xFFFFFFFF;
  double _subtitleBgOpacity = 0.55;
  double _subtitleBottomPadding = 28.0;

  // HUD & pro gesture state
  bool _showControls = true;
  bool _isLocked = false;
  bool _isDraggingSeek = false;
  double _dragSeekValue = 0.0;
  VideoAspectMode _aspectMode = VideoAspectMode.fit;

  // Vertical brightness/volume gesture
  _VerticalGestureMode _verticalMode = _VerticalGestureMode.none;

  // Horizontal precision scrub gesture
  bool _isHorizontalScrubbing = false;
  Duration _scrubOrigin = Duration.zero;
  Duration _scrubTarget = Duration.zero;

  // Hold-for-2x speed gesture
  bool _isHoldSpeedActive = false;
  double _rateBeforeHold = 1.0;

  // Double-tap seek visual pulse (-1 = left, +1 = right, 0 = none)
  int _doubleTapSide = 0;
  Timer? _doubleTapTimer;

  // A-B loop state
  Duration? _loopStart;
  Duration? _loopEnd;

  // Auto-play next episode countdown
  int? _nextCountdownSec;
  Timer? _nextCountdownTimer;

  String? _toastText;
  Timer? _hideControlsTimer;
  Timer? _saveProgressTimer;
  Timer? _toastTimer;

  bool _didResumeSeek = false;
  bool _didCaptureThumbnail = false;
  String? _cachedThumbnailPath;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _currentFile = widget.file;
    _playlist = widget.folderVideos.isNotEmpty
        ? List<NasFile>.from(widget.folderVideos)
        : [widget.file];
    _availableSubFiles = List<NasFile>.from(widget.folderSubtitles);

    _subtitleFontSize = widget.appState.subtitleFontSize;
    _subtitleColorValue = widget.appState.subtitleColorValue;
    _subtitleBgOpacity = widget.appState.subtitleBgOpacity;
    _subtitleBottomPadding = widget.appState.subtitleBottomPadding;
    _rate = widget.appState.defaultPlaybackSpeed;

    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    _videoController = VideoController(
      _player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: widget.appState.hardwareDecoding,
      ),
    );

    _enterFullscreen();
    _initBrightness();
    _bindPlayerStreams();
    _startPlayback();
  }

  Future<void> _initBrightness() async {
    final b = await BrightnessService.getBrightness();
    if (mounted) setState(() => _brightness = b);
  }

  Future<void> _enterFullscreen() async {
    try {
      await WakelockPlus.enable();
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
        DeviceOrientation.portraitUp,
      ]);
    } catch (_) {}
  }

  Future<void> _exitFullscreen() async {
    try {
      await BrightnessService.resetBrightness();
      await WakelockPlus.disable();
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } catch (_) {}
  }

  void _bindPlayerStreams() {
    _subs.add(_player.stream.playing.listen((playing) {
      if (!mounted) return;
      setState(() => _isPlaying = playing);
      if (!playing) {
        _persistProgress();
      }
    }));

    _subs.add(_player.stream.buffering.listen((buffering) {
      if (!mounted) return;
      setState(() => _isBuffering = buffering);
    }));

    _subs.add(_player.stream.position.listen((pos) {
      if (!mounted) return;
      if (!_isDraggingSeek && !_isHorizontalScrubbing) {
        setState(() => _position = pos);
      }

      // A-B loop enforcement
      if (_loopStart != null &&
          _loopEnd != null &&
          pos >= _loopEnd! &&
          _isPlaying) {
        unawaited(_player.seek(_loopStart!));
      }

      if (!_didCaptureThumbnail && pos.inSeconds >= 3 && _isPlaying) {
        _didCaptureThumbnail = true;
        _captureThumbnail();
      }
    }));

    _subs.add(_player.stream.duration.listen((dur) {
      if (!mounted) return;
      setState(() => _duration = dur);
      if (!_didResumeSeek && dur.inMilliseconds > 0) {
        _didResumeSeek = true;
        _maybeSeekToSavedPosition(dur);
      }
    }));

    _subs.add(_player.stream.completed.listen((completed) {
      if (!mounted || !completed) return;
      if (_loopStart != null && _loopEnd != null) {
        unawaited(_player.seek(_loopStart!));
        unawaited(_player.play());
        return;
      }
      if (_hasNext && widget.appState.autoPlayNext) {
        _startNextEpisodeCountdown();
      }
    }));

    _subs.add(_player.stream.volume.listen((vol) {
      if (!mounted) return;
      setState(() => _volume = vol);
    }));

    _subs.add(_player.stream.tracks.listen((tracks) {
      if (!mounted) return;
      setState(() => _tracks = tracks);
    }));

    _subs.add(_player.stream.track.listen((track) {
      if (!mounted) return;
      setState(() => _track = track);
    }));

    _subs.add(_player.stream.error.listen((err) {
      if (!mounted || err.isEmpty) return;
      _showToast('재생 경고: $err');
    }));

    _saveProgressTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_isPlaying) {
        _persistProgress();
      }
    });
  }

  void _startNextEpisodeCountdown() {
    _cancelNextEpisodeCountdown();
    setState(() => _nextCountdownSec = 5);
    _nextCountdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final current = _nextCountdownSec ?? 0;
      if (current <= 1) {
        timer.cancel();
        setState(() => _nextCountdownSec = null);
        _playPlaylistAt(_currentPlaylistIndex + 1);
      } else {
        setState(() => _nextCountdownSec = current - 1);
      }
    });
  }

  void _cancelNextEpisodeCountdown() {
    _nextCountdownTimer?.cancel();
    _nextCountdownTimer = null;
    if (_nextCountdownSec != null && mounted) {
      setState(() => _nextCountdownSec = null);
    }
  }

  Future<void> _startPlayback() async {
    _cancelNextEpisodeCountdown();
    setState(() {
      _initializing = true;
      _errorMessage = null;
      _didResumeSeek = false;
      _didCaptureThumbnail = false;
      _activeExternalSubId = null;
      _loopStart = null;
      _loopEnd = null;
      _loadedExternalSubs.clear();
    });

    try {
      if (_client == null) {
        if (widget.existingClient != null) {
          _client = widget.existingClient;
          _ownsClient = false;
        } else {
          final creds =
              await widget.appState.getServerCredentials(widget.server.id);
          final attempt =
              await NasClientFactory.connectWithFailover(widget.server, creds);
          _client = attempt.client;
          _ownsClient = true;
          await widget.appState.markServerConnected(widget.server.id);
        }
      }

      if (_availableSubFiles.isEmpty) {
        try {
          final parentDir = p.posix.dirname(_currentFile.path);
          final siblings = await _client!.listDirectory(parentDir);
          _availableSubFiles =
              SubtitleService.findMatchingSubtitles(_currentFile, siblings);
          if (_playlist.length <= 1) {
            final videos = siblings.where((f) => f.isVideo).toList()
              ..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              );
            if (videos.isNotEmpty) {
              _playlist = videos;
            }
          }
        } catch (_) {}
      }

      _cachedThumbnailPath = await widget.appState.thumbnails
          .getCachedThumbnailPath(widget.server.id, _currentFile.path);

      final proxyUri = await widget.appState.streamProxy.registerFile(
        client: _client!,
        remotePath: _currentFile.path,
        fileName: _currentFile.name,
        knownSize: _currentFile.size > 0 ? _currentFile.size : null,
      );

      await _player.open(Media(proxyUri.toString()), play: true);
      if (_rate != 1.0) {
        await _player.setRate(_rate);
      }

      if (widget.appState.autoLoadSubtitles && _availableSubFiles.isNotEmpty) {
        unawaited(_loadAndApplyExternalSubtitle(_availableSubFiles.first));
      }

      if (!mounted) return;
      setState(() => _initializing = false);
      _scheduleHideControls();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage = '동영상을 열 수 없습니다.\n$e';
      });
    }
  }

  Future<void> _maybeSeekToSavedPosition(Duration totalDuration) async {
    if (!widget.appState.autoResume) return;
    final saved =
        widget.appState.getHistoryFor(widget.server.id, _currentFile.path);
    if (saved == null || saved.isCompleted || saved.positionMs < 5000) return;
    if (saved.positionMs < totalDuration.inMilliseconds - 5000) {
      await _player.seek(Duration(milliseconds: saved.positionMs));
      _showToast('이어보기: ${saved.formattedPosition}부터 재생');
    }
  }

  Future<void> _captureThumbnail() async {
    if (_cachedThumbnailPath != null) return;
    try {
      final bytes = await _player.screenshot(format: 'image/jpeg');
      if (bytes != null && bytes.isNotEmpty) {
        final savedPath = await widget.appState.thumbnails.saveThumbnailBytes(
          serverId: widget.server.id,
          remotePath: _currentFile.path,
          bytes: bytes,
        );
        if (savedPath != null) {
          _cachedThumbnailPath = savedPath;
          await _persistProgress();
        }
      }
    } catch (_) {}
  }

  Future<void> _persistProgress() async {
    final posMs = _position.inMilliseconds;
    final durMs = _duration.inMilliseconds;
    if (posMs <= 0 && durMs <= 0) return;

    final item = WatchHistoryItem(
      id: WatchHistoryItem.buildId(widget.server.id, _currentFile.path),
      serverId: widget.server.id,
      serverName: widget.server.name,
      filePath: _currentFile.path,
      fileName: _currentFile.name,
      positionMs: posMs,
      durationMs: durMs,
      fileSize: _currentFile.size,
      thumbnailPath: _cachedThumbnailPath,
      lastWatchedAt: DateTime.now(),
    );
    await widget.appState.saveWatchProgress(item);
  }

  Future<void> _loadAndApplyExternalSubtitle(NasFile subFile) async {
    try {
      LoadedExternalSubtitle? loaded = _loadedExternalSubs[subFile.path];
      if (loaded == null && _client != null) {
        loaded = await SubtitleService.loadFromNas(
          client: _client!,
          subtitleFile: subFile,
        );
        _loadedExternalSubs[subFile.path] = loaded;
      }
      if (loaded == null) return;

      await _player.setSubtitleTrack(
        SubtitleTrack.data(
          loaded.content,
          title: loaded.title,
          language: loaded.language,
        ),
      );
      if (!mounted) return;
      setState(() => _activeExternalSubId = loaded!.id);
      _showToast('자막 로드됨: ${loaded.fileName}');
    } catch (e) {
      _showToast('자막 로드 실패: $e');
    }
  }

  Future<void> _applySubtitleDelay(double seconds) async {
    final clamped =
        double.parse(seconds.clamp(-10.0, 10.0).toStringAsFixed(1));
    setState(() => _subtitleDelaySec = clamped);
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('sub-delay', clamped.toStringAsFixed(2));
      }
    } catch (_) {}
    final sign = clamped >= 0 ? '+' : '';
    _showToast('자막 싱크 $sign${clamped.toStringAsFixed(1)}초');
  }

  void _cycleAbLoop() {
    if (_loopStart == null) {
      setState(() {
        _loopStart = _position;
        _loopEnd = null;
      });
      _showToast(
        '구간 반복 시작점 A 설정 (${WatchHistoryItem.formatDuration(_position)})',
      );
    } else if (_loopEnd == null) {
      if (_position <= _loopStart! + const Duration(seconds: 1)) {
        _showToast('B 지점은 A 지점보다 최소 1초 뒤에 설정해 주세요.');
        return;
      }
      setState(() => _loopEnd = _position);
      _showToast(
        'A-B 구간 반복 시작 (${WatchHistoryItem.formatDuration(_loopStart!)} ~ ${WatchHistoryItem.formatDuration(_loopEnd!)})',
      );
    } else {
      setState(() {
        _loopStart = null;
        _loopEnd = null;
      });
      _showToast('A-B 구간 반복 해제');
    }
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    if (!_isPlaying) return;
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _isPlaying && !_isDraggingSeek && !_isHorizontalScrubbing) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) {
      _scheduleHideControls();
    }
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    if (!mounted) return;
    setState(() => _toastText = message);
    _toastTimer = Timer(const Duration(milliseconds: 1700), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  Future<void> _seekRelative(int deltaSeconds, {bool showPulse = false}) async {
    final targetMs = (_position.inMilliseconds + deltaSeconds * 1000)
        .clamp(0, _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 0);
    await _player.seek(Duration(milliseconds: targetMs));
    if (showPulse) {
      _doubleTapTimer?.cancel();
      setState(() => _doubleTapSide = deltaSeconds < 0 ? -1 : 1);
      _doubleTapTimer = Timer(const Duration(milliseconds: 650), () {
        if (mounted) setState(() => _doubleTapSide = 0);
      });
    } else {
      final sign = deltaSeconds > 0 ? '+' : '';
      _showToast('$sign$deltaSeconds초');
    }
    _scheduleHideControls();
  }

  // --- Pro Gesture Handlers ---

  void _onVerticalDragStart(DragStartDetails details) {
    if (_isLocked) return;
    final width = MediaQuery.of(context).size.width;
    setState(() {
      _verticalMode = details.localPosition.dx < width * 0.5
          ? _VerticalGestureMode.brightness
          : _VerticalGestureMode.volume;
    });
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_isLocked || _verticalMode == _VerticalGestureMode.none) return;
    final height = MediaQuery.of(context).size.height;
    final ratioDelta = -details.delta.dy / (height * 0.65);

    if (_verticalMode == _VerticalGestureMode.brightness) {
      final next = (_brightness + ratioDelta).clamp(0.01, 1.0);
      setState(() => _brightness = next);
      unawaited(BrightnessService.setBrightness(next));
    } else {
      final nextVol = (_volume + ratioDelta * 100).clamp(0.0, 100.0);
      setState(() => _volume = nextVol);
      unawaited(_player.setVolume(nextVol));
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_verticalMode != _VerticalGestureMode.none) {
      setState(() => _verticalMode = _VerticalGestureMode.none);
    }
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (_isLocked || _duration.inMilliseconds <= 0) return;
    _hideControlsTimer?.cancel();
    setState(() {
      _isHorizontalScrubbing = true;
      _scrubOrigin = _position;
      _scrubTarget = _position;
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_isHorizontalScrubbing) return;
    final width = MediaQuery.of(context).size.width;
    // Full screen width drag scrubs 120 seconds (or 25% of duration if shorter).
    final maxWindowMs =
        (_duration.inMilliseconds * 0.25).clamp(30000.0, 180000.0);
    final deltaMs = (details.delta.dx / width) * maxWindowMs;
    final nextMs = (_scrubTarget.inMilliseconds + deltaMs)
        .round()
        .clamp(0, _duration.inMilliseconds);
    setState(() => _scrubTarget = Duration(milliseconds: nextMs));
  }

  Future<void> _onHorizontalDragEnd(DragEndDetails details) async {
    if (!_isHorizontalScrubbing) return;
    final target = _scrubTarget;
    setState(() {
      _isHorizontalScrubbing = false;
      _position = target;
    });
    await _player.seek(target);
    _scheduleHideControls();
  }

  Future<void> _onLongPressStart(LongPressStartDetails details) async {
    if (_isLocked || !_isPlaying) return;
    _rateBeforeHold = _rate;
    setState(() => _isHoldSpeedActive = true);
    await _player.setRate(2.0);
  }

  Future<void> _onLongPressEnd(LongPressEndDetails details) async {
    if (!_isHoldSpeedActive) return;
    setState(() => _isHoldSpeedActive = false);
    await _player.setRate(_rateBeforeHold);
  }

  int get _currentPlaylistIndex =>
      _playlist.indexWhere((f) => f.path == _currentFile.path);

  bool get _hasPrevious => _currentPlaylistIndex > 0;
  bool get _hasNext =>
      _currentPlaylistIndex >= 0 && _currentPlaylistIndex < _playlist.length - 1;

  Future<void> _playPlaylistAt(int index) async {
    if (index < 0 || index >= _playlist.length) return;
    await _persistProgress();
    final nextFile = _playlist[index];
    setState(() {
      _currentFile = nextFile;
      _availableSubFiles = [];
    });
    await _startPlayback();
  }

  BoxFit get _videoFit => switch (_aspectMode) {
        VideoAspectMode.fit => BoxFit.contain,
        VideoAspectMode.cover => BoxFit.cover,
        VideoAspectMode.ratio16x9 => BoxFit.fill,
        VideoAspectMode.ratio4x3 => BoxFit.fill,
      };

  double? get _customAspectRatio => switch (_aspectMode) {
        VideoAspectMode.ratio16x9 => 16 / 9,
        VideoAspectMode.ratio4x3 => 4 / 3,
        _ => null,
      };

  void _cycleAspectMode() {
    final modes = VideoAspectMode.values;
    final next = modes[(_aspectMode.index + 1) % modes.length];
    setState(() => _aspectMode = next);
    _showToast('화면 비율: ${next.label}');
  }

  // --- Bottom Sheets ---

  void _openPlaylistSheet() {
    _hideControlsTimer?.cancel();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollCtrl) {
            return Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppTheme.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.playlist_play_rounded,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '재생 목록 (${_playlist.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      StatefulBuilder(
                        builder: (context, setToggle) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                '자동 다음 화',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                              Switch.adaptive(
                                value: widget.appState.autoPlayNext,
                                onChanged: (v) async {
                                  await widget.appState
                                      .updateSettings(autoPlayNext: v);
                                  setToggle(() {});
                                },
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.separated(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.all(14),
                    itemCount: _playlist.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, idx) {
                      final item = _playlist[idx];
                      final isCurrent = item.path == _currentFile.path;
                      final history = widget.appState
                          .getHistoryFor(widget.server.id, item.path);

                      return Material(
                        color: isCurrent
                            ? AppTheme.accent.withValues(alpha: 0.14)
                            : AppTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        child: ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: isCurrent
                                  ? AppTheme.accent
                                  : AppTheme.border,
                            ),
                          ),
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: isCurrent
                                ? AppTheme.accent
                                : AppTheme.surface,
                            child: isCurrent
                                ? const Icon(
                                    Icons.equalizer_rounded,
                                    size: 18,
                                    color: Color(0xFF06101B),
                                  )
                                : Text(
                                    '${idx + 1}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.textSecondary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                          ),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isCurrent
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isCurrent
                                  ? AppTheme.accent
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item.codecBadge} · ${item.formattedSize}',
                                style: const TextStyle(fontSize: 11),
                              ),
                              if (history != null && history.progress > 0) ...[
                                const SizedBox(height: 4),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    value: history.progress,
                                    minHeight: 3,
                                    backgroundColor: AppTheme.border,
                                    color: AppTheme.accent,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            if (!isCurrent) {
                              _playPlaylistAt(idx);
                            }
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(_scheduleHideControls);
  }

  void _openSubtitleSheet() {
    _hideControlsTimer?.cancel();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final embeddedSubs = _tracks.subtitle
                .where((t) => t.id != 'auto' && t.id != 'no')
                .toList();

            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.82,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '자막 및 스타일 설정',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Live subtitle preview box
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 14,
                          horizontal: 12,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.border),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          '한글 자막 스타일 미리보기 (Subtitle Preview)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: (_subtitleFontSize * 0.55).clamp(13, 24),
                            color: Color(_subtitleColorValue),
                            fontWeight: FontWeight.w600,
                            backgroundColor: Colors.black
                                .withValues(alpha: _subtitleBgOpacity),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Color swatches
                      Row(
                        children: [
                          const Text('자막 색상', style: TextStyle(fontSize: 13)),
                          const SizedBox(width: 14),
                          ..._subtitleColors.map((preset) {
                            final selected =
                                _subtitleColorValue == preset.value;
                            return Padding(
                              padding: const EdgeInsets.only(right: 10),
                              child: GestureDetector(
                                onTap: () {
                                  setState(
                                    () => _subtitleColorValue = preset.value,
                                  );
                                  setSheetState(() {});
                                  widget.appState.updateSettings(
                                    subtitleColorValue: preset.value,
                                  );
                                },
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: Color(preset.value),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected
                                          ? AppTheme.accent
                                          : AppTheme.border,
                                      width: selected ? 3 : 1.2,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Font size
                      Row(
                        children: [
                          const SizedBox(
                            width: 68,
                            child:
                                Text('글자 크기', style: TextStyle(fontSize: 13)),
                          ),
                          Expanded(
                            child: Slider(
                              min: 20,
                              max: 56,
                              divisions: 18,
                              value: _subtitleFontSize,
                              onChanged: (v) {
                                setState(() => _subtitleFontSize = v);
                                setSheetState(() {});
                              },
                              onChangeEnd: (v) => widget.appState
                                  .updateSettings(subtitleFontSize: v),
                            ),
                          ),
                          SizedBox(
                            width: 38,
                            child: Text(
                              '${_subtitleFontSize.round()}',
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),

                      // Background opacity
                      Row(
                        children: [
                          const SizedBox(
                            width: 68,
                            child:
                                Text('배경 농도', style: TextStyle(fontSize: 13)),
                          ),
                          Expanded(
                            child: Slider(
                              min: 0.0,
                              max: 0.9,
                              divisions: 9,
                              value: _subtitleBgOpacity,
                              onChanged: (v) {
                                setState(() => _subtitleBgOpacity = v);
                                setSheetState(() {});
                              },
                              onChangeEnd: (v) => widget.appState
                                  .updateSettings(subtitleBgOpacity: v),
                            ),
                          ),
                          SizedBox(
                            width: 38,
                            child: Text(
                              '${(_subtitleBgOpacity * 100).round()}%',
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),

                      // Bottom position
                      Row(
                        children: [
                          const SizedBox(
                            width: 68,
                            child:
                                Text('하단 위치', style: TextStyle(fontSize: 13)),
                          ),
                          Expanded(
                            child: Slider(
                              min: 8,
                              max: 100,
                              divisions: 23,
                              value: _subtitleBottomPadding,
                              onChanged: (v) {
                                setState(() => _subtitleBottomPadding = v);
                                setSheetState(() {});
                              },
                              onChangeEnd: (v) => widget.appState
                                  .updateSettings(subtitleBottomPadding: v),
                            ),
                          ),
                          SizedBox(
                            width: 38,
                            child: Text(
                              '${_subtitleBottomPadding.round()}',
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),

                      // Sync delay
                      Row(
                        children: [
                          const Text('자막 싱크', style: TextStyle(fontSize: 13)),
                          const Spacer(),
                          IconButton.outlined(
                            onPressed: () {
                              _applySubtitleDelay(_subtitleDelaySec - 0.5);
                              setSheetState(() {});
                            },
                            icon: const Icon(Icons.remove_rounded, size: 18),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              '${_subtitleDelaySec >= 0 ? '+' : ''}${_subtitleDelaySec.toStringAsFixed(1)}s',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                          IconButton.outlined(
                            onPressed: () {
                              _applySubtitleDelay(_subtitleDelaySec + 0.5);
                              setSheetState(() {});
                            },
                            icon: const Icon(Icons.add_rounded, size: 18),
                          ),
                          if (_subtitleDelaySec != 0)
                            TextButton(
                              onPressed: () {
                                _applySubtitleDelay(0);
                                setSheetState(() {});
                              },
                              child: const Text('초기화'),
                            ),
                        ],
                      ),
                      const Divider(height: 20),

                      // Off option
                      ListTile(
                        dense: true,
                        leading: Icon(
                          _track.subtitle.id == 'no' &&
                                  _activeExternalSubId == null
                              ? Icons.check_circle_rounded
                              : Icons.subtitles_off_outlined,
                          color: _track.subtitle.id == 'no' &&
                                  _activeExternalSubId == null
                              ? AppTheme.accent
                              : AppTheme.textSecondary,
                        ),
                        title: const Text('자막 끄기'),
                        onTap: () async {
                          await _player.setSubtitleTrack(SubtitleTrack.no());
                          setState(() => _activeExternalSubId = null);
                          if (context.mounted) Navigator.pop(context);
                        },
                      ),

                      if (_availableSubFiles.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.only(top: 8, bottom: 4),
                          child: Text(
                            '외부 자막 파일 (NAS 폴더)',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        for (final subFile in _availableSubFiles)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              _activeExternalSubId == 'ext::${subFile.path}'
                                  ? Icons.check_circle_rounded
                                  : Icons.closed_caption_outlined,
                              color: _activeExternalSubId ==
                                      'ext::${subFile.path}'
                                  ? AppTheme.accent
                                  : AppTheme.textSecondary,
                            ),
                            title: Text(
                              subFile.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              subFile.codecBadge,
                              style: const TextStyle(fontSize: 11),
                            ),
                            onTap: () async {
                              Navigator.pop(context);
                              await _loadAndApplyExternalSubtitle(subFile);
                            },
                          ),
                      ],

                      if (embeddedSubs.isNotEmpty) ...[
                        const Padding(
                          padding: EdgeInsets.only(top: 8, bottom: 4),
                          child: Text(
                            '영상 내장 자막 트랙',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        for (final subTrack in embeddedSubs)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              _activeExternalSubId == null &&
                                      _track.subtitle.id == subTrack.id
                                  ? Icons.check_circle_rounded
                                  : Icons.subtitles_outlined,
                              color: _activeExternalSubId == null &&
                                      _track.subtitle.id == subTrack.id
                                  ? AppTheme.accent
                                  : AppTheme.textSecondary,
                            ),
                            title: Text(
                              subTrack.title ??
                                  subTrack.language ??
                                  '트랙 #${subTrack.id}',
                            ),
                            subtitle: Text(
                              [
                                if (subTrack.language != null)
                                  subTrack.language!,
                                if (subTrack.codec != null) subTrack.codec!,
                              ].join(' · '),
                              style: const TextStyle(fontSize: 11),
                            ),
                            onTap: () async {
                              await _player.setSubtitleTrack(subTrack);
                              setState(() => _activeExternalSubId = null);
                              if (context.mounted) Navigator.pop(context);
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(_scheduleHideControls);
  }

  void _openAudioTrackSheet() {
    _hideControlsTimer?.cancel();
    final audioTracks = _tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '오디오 트랙 선택',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                if (audioTracks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      '선택 가능한 추가 오디오 트랙이 없습니다.',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  )
                else
                  for (final track in audioTracks)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        _track.audio.id == track.id
                            ? Icons.check_circle_rounded
                            : Icons.audiotrack_rounded,
                        color: _track.audio.id == track.id
                            ? AppTheme.accent
                            : AppTheme.textSecondary,
                      ),
                      title: Text(
                        track.title ?? track.language ?? '오디오 #${track.id}',
                      ),
                      subtitle: Text(
                        [
                          if (track.language != null) track.language!,
                          if (track.codec != null) track.codec!.toUpperCase(),
                          if (track.channels != null) track.channels!,
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12),
                      ),
                      onTap: () async {
                        await _player.setAudioTrack(track);
                        if (context.mounted) Navigator.pop(context);
                        _showToast(
                          '오디오: ${track.title ?? track.language ?? track.id}',
                        );
                      },
                    ),
              ],
            ),
          ),
        );
      },
    ).whenComplete(_scheduleHideControls);
  }

  void _openSpeedSheet() {
    _hideControlsTimer?.cancel();
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '재생 속도 (화면을 길게 누르면 임시 2.0x)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: speeds.map((s) {
                    final selected = (_rate - s).abs() < 0.01;
                    return ChoiceChip(
                      label: Text('${s}x'),
                      selected: selected,
                      onSelected: (_) async {
                        await _player.setRate(s);
                        setState(() => _rate = s);
                        if (context.mounted) Navigator.pop(context);
                        _showToast('재생 속도 ${s}x');
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    ).whenComplete(_scheduleHideControls);
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _saveProgressTimer?.cancel();
    _toastTimer?.cancel();
    _doubleTapTimer?.cancel();
    _nextCountdownTimer?.cancel();
    unawaited(_persistProgress());
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    if (_ownsClient) {
      unawaited(_client?.close());
    }
    unawaited(_exitFullscreen());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = _duration.inMilliseconds.toDouble();
    final activeMs = _isDraggingSeek
        ? _dragSeekValue
        : _isHorizontalScrubbing
            ? _scrubTarget.inMilliseconds.toDouble()
            : _position.inMilliseconds
                .toDouble()
                .clamp(0.0, totalMs > 0 ? totalMs : 1.0);

    final scrubDeltaSec =
        (_scrubTarget.inMilliseconds - _scrubOrigin.inMilliseconds) ~/ 1000;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Video Surface
          Center(
            child: Video(
              controller: _videoController,
              controls: NoVideoControls,
              fit: _videoFit,
              aspectRatio: _customAspectRatio,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                visible: true,
                style: TextStyle(
                  height: 1.35,
                  fontSize: _subtitleFontSize,
                  color: Color(_subtitleColorValue),
                  fontWeight: FontWeight.w600,
                  backgroundColor:
                      Colors.black.withValues(alpha: _subtitleBgOpacity),
                  shadows: const [
                    Shadow(
                      blurRadius: 6,
                      color: Colors.black,
                      offset: Offset(1, 1),
                    ),
                  ],
                ),
                padding: EdgeInsets.fromLTRB(
                  20,
                  0,
                  20,
                  _subtitleBottomPadding,
                ),
              ),
            ),
          ),

          // Pro Gesture Layer (Tap, Double-Tap ±10s, Vertical Brightness/Volume, Horizontal Scrub, Hold 2x)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _toggleControls,
              onDoubleTapDown: _isLocked
                  ? null
                  : (details) {
                      final width = MediaQuery.of(context).size.width;
                      if (details.localPosition.dx < width * 0.35) {
                        _seekRelative(-10, showPulse: true);
                      } else if (details.localPosition.dx > width * 0.65) {
                        _seekRelative(10, showPulse: true);
                      } else {
                        _player.playOrPause();
                      }
                    },
              onVerticalDragStart: _onVerticalDragStart,
              onVerticalDragUpdate: _onVerticalDragUpdate,
              onVerticalDragEnd: _onVerticalDragEnd,
              onHorizontalDragStart: _onHorizontalDragStart,
              onHorizontalDragUpdate: _onHorizontalDragUpdate,
              onHorizontalDragEnd: _onHorizontalDragEnd,
              onLongPressStart: _onLongPressStart,
              onLongPressEnd: _onLongPressEnd,
            ),
          ),

          // Double-tap left/right ripple pulse overlay
          if (_doubleTapSide != 0)
            Align(
              alignment: _doubleTapSide < 0
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 36),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _doubleTapSide < 0
                          ? Icons.fast_rewind_rounded
                          : Icons.fast_forward_rounded,
                      color: AppTheme.accent,
                      size: 28,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _doubleTapSide < 0 ? '-10초' : '+10초',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Vertical Brightness / Volume HUD meter
          if (_verticalMode != _VerticalGestureMode.none)
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _verticalMode == _VerticalGestureMode.brightness
                          ? Icons.brightness_6_rounded
                          : (_volume <= 0.5
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded),
                      color: _verticalMode == _VerticalGestureMode.brightness
                          ? AppTheme.accentAmber
                          : AppTheme.accent,
                      size: 30,
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 120,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: _verticalMode == _VerticalGestureMode.brightness
                              ? _brightness
                              : (_volume / 100.0),
                          minHeight: 6,
                          backgroundColor: Colors.white24,
                          color: _verticalMode == _VerticalGestureMode.brightness
                              ? AppTheme.accentAmber
                              : AppTheme.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _verticalMode == _VerticalGestureMode.brightness
                          ? '밝기 ${(_brightness * 100).round()}%'
                          : '음량 ${_volume.round()}%',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Horizontal Precision Scrub Preview Overlay
          if (_isHorizontalScrubbing)
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.82),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.5),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${scrubDeltaSec >= 0 ? '+' : ''}$scrubDeltaSec초',
                      style: const TextStyle(
                        color: AppTheme.accent,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${WatchHistoryItem.formatDuration(_scrubTarget)} / ${WatchHistoryItem.formatDuration(_duration)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Hold-for-2x Speed Pill
          if (_isHoldSpeedActive)
            Positioned(
              top: 26,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.accentAmber.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.fast_forward_rounded,
                          size: 18,
                          color: Color(0xFF06101B),
                        ),
                        SizedBox(width: 6),
                        Text(
                          '2.0x 배속 재생 중',
                          style: TextStyle(
                            color: Color(0xFF06101B),
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Buffering Spinner
          if (_initializing || (_isBuffering && _errorMessage == null))
            const Center(
              child: CircularProgressIndicator(color: AppTheme.accent),
            ),

          // Error Overlay
          if (_errorMessage != null)
            Center(
              child: Container(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppTheme.surface.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: AppTheme.danger,
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.textPrimary),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('돌아가기'),
                        ),
                        const SizedBox(width: 12),
                        FilledButton(
                          onPressed: _startPlayback,
                          child: const Text('다시 시도'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          // Auto-Play Next Episode Countdown Card
          if (_nextCountdownSec != null && _hasNext)
            Positioned(
              right: 20,
              bottom: 88,
              child: SafeArea(
                child: Container(
                  width: 280,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.surface.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.accent),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '다음 동영상 $_nextCountdownSec초 후 자동 재생',
                        style: const TextStyle(
                          color: AppTheme.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _playlist[_currentPlaylistIndex + 1].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _cancelNextEpisodeCountdown,
                              child: const Text('취소'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () {
                                _cancelNextEpisodeCountdown();
                                _playPlaylistAt(_currentPlaylistIndex + 1);
                              },
                              child: const Text('지금 재생'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Toast Pill
          if (_toastText != null && !_isHoldSpeedActive)
            Positioned(
              top: 76,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.74),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Text(
                    _toastText!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),

          // Locked Unlock Button
          if (_showControls && _isLocked)
            Positioned(
              top: 24,
              left: 24,
              child: SafeArea(
                child: FilledButton.icon(
                  onPressed: () {
                    setState(() => _isLocked = false);
                    _scheduleHideControls();
                  },
                  icon: const Icon(Icons.lock_open_rounded),
                  label: const Text('잠금 해제'),
                ),
              ),
            ),

          // Full HUD Overlay
          if (_showControls && !_isLocked) ...[
            // Top bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.82),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _currentFile.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              Text(
                                '${widget.server.name} · ${_currentFile.codecBadge}',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.72),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_playlist.length > 1)
                          IconButton(
                            onPressed: _openPlaylistSheet,
                            tooltip: '재생 목록',
                            icon: const Icon(
                              Icons.playlist_play_rounded,
                              color: Colors.white,
                            ),
                          ),
                        IconButton(
                          onPressed: _openSubtitleSheet,
                          tooltip: '자막 설정',
                          icon: const Icon(
                            Icons.subtitles_rounded,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          onPressed: _openAudioTrackSheet,
                          tooltip: '오디오 트랙',
                          icon: const Icon(
                            Icons.audiotrack_rounded,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() => _isLocked = true),
                          tooltip: '화면 잠금',
                          icon: const Icon(
                            Icons.lock_outline_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Center Transport Controls
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    iconSize: 32,
                    color: _hasPrevious
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.3),
                    onPressed: _hasPrevious
                        ? () => _playPlaylistAt(_currentPlaylistIndex - 1)
                        : null,
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    iconSize: 38,
                    color: Colors.white,
                    onPressed: () => _seekRelative(-10),
                    icon: const Icon(Icons.replay_10_rounded),
                  ),
                  const SizedBox(width: 16),
                  Container(
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.94),
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      iconSize: 44,
                      color: const Color(0xFF06101B),
                      onPressed: () {
                        _player.playOrPause();
                        _scheduleHideControls();
                      },
                      icon: Icon(
                        _isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  IconButton(
                    iconSize: 38,
                    color: Colors.white,
                    onPressed: () => _seekRelative(10),
                    icon: const Icon(Icons.forward_10_rounded),
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    iconSize: 32,
                    color: _hasNext
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.3),
                    onPressed: _hasNext
                        ? () => _playPlaylistAt(_currentPlaylistIndex + 1)
                        : null,
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                ],
              ),
            ),

            // Bottom Seek & Quick Tools Bar
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.88),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Active A-B Loop indicator badge
                        if (_loopStart != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppTheme.accentAmber
                                        .withValues(alpha: 0.22),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: AppTheme.accentAmber,
                                    ),
                                  ),
                                  child: Text(
                                    _loopEnd == null
                                        ? 'A 지점: ${WatchHistoryItem.formatDuration(_loopStart!)} (B를 눌러 반복 시작)'
                                        : 'A-B 반복: ${WatchHistoryItem.formatDuration(_loopStart!)} ~ ${WatchHistoryItem.formatDuration(_loopEnd!)}',
                                    style: const TextStyle(
                                      color: AppTheme.accentAmber,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Row(
                          children: [
                            Text(
                              WatchHistoryItem.formatDuration(
                                Duration(milliseconds: activeMs.round()),
                              ),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            Expanded(
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3.5,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7,
                                  ),
                                  activeTrackColor: AppTheme.accent,
                                  inactiveTrackColor:
                                      Colors.white.withValues(alpha: 0.25),
                                  thumbColor: AppTheme.accent,
                                ),
                                child: Slider(
                                  min: 0,
                                  max: totalMs > 0 ? totalMs : 1,
                                  value: activeMs.clamp(
                                    0.0,
                                    totalMs > 0 ? totalMs : 1.0,
                                  ),
                                  onChangeStart: (v) {
                                    _hideControlsTimer?.cancel();
                                    setState(() {
                                      _isDraggingSeek = true;
                                      _dragSeekValue = v;
                                    });
                                  },
                                  onChanged: (v) {
                                    setState(() => _dragSeekValue = v);
                                  },
                                  onChangeEnd: (v) async {
                                    await _player.seek(
                                      Duration(milliseconds: v.round()),
                                    );
                                    if (!mounted) return;
                                    setState(() {
                                      _isDraggingSeek = false;
                                      _position =
                                          Duration(milliseconds: v.round());
                                    });
                                    _scheduleHideControls();
                                  },
                                ),
                              ),
                            ),
                            Text(
                              WatchHistoryItem.formatDuration(_duration),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              TextButton.icon(
                                onPressed: _openSpeedSheet,
                                icon: const Icon(
                                  Icons.speed_rounded,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                label: Text(
                                  '${_rate}x',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _cycleAspectMode,
                                icon: const Icon(
                                  Icons.aspect_ratio_rounded,
                                  size: 16,
                                  color: Colors.white70,
                                ),
                                label: Text(
                                  _aspectMode.label,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _cycleAbLoop,
                                icon: Icon(
                                  Icons.repeat_rounded,
                                  size: 16,
                                  color: _loopStart != null
                                      ? AppTheme.accentAmber
                                      : Colors.white70,
                                ),
                                label: Text(
                                  _loopStart == null
                                      ? 'A-B'
                                      : (_loopEnd == null ? 'B 설정' : 'A-B 해제'),
                                  style: TextStyle(
                                    color: _loopStart != null
                                        ? AppTheme.accentAmber
                                        : Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              if (_availableSubFiles.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(left: 8),
                                  child: ActionChip(
                                    avatar: const Icon(
                                      Icons.closed_caption_rounded,
                                      size: 14,
                                      color: AppTheme.accent,
                                    ),
                                    label: Text(
                                      '자막 ${_availableSubFiles.length}',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    onPressed: _openSubtitleSheet,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
