import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../models/nas_file.dart';
import '../models/nas_server.dart';
import '../services/app_state.dart';
import '../services/nas/nas_client.dart';
import '../services/nas/nas_client_factory.dart';
import '../services/subtitle_service.dart';
import '../theme/app_theme.dart';
import 'player_screen.dart';

enum _SortOption {
  nameAsc('이름순'),
  dateDesc('최신순'),
  sizeDesc('용량순');

  final String label;
  const _SortOption(this.label);
}

class BrowserScreen extends StatefulWidget {
  final AppState appState;
  final NasServer server;
  final String? initialPath;

  const BrowserScreen({
    super.key,
    required this.appState,
    required this.server,
    this.initialPath,
  });

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  NasClient? _client;
  bool _usedExternal = false;
  bool _loading = true;
  String? _error;

  late final List<String> _pathStack;
  List<NasFile> _rawEntries = [];
  String _searchQuery = '';
  bool _videosOnly = false;
  _SortOption _sort = _SortOption.nameAsc;
  bool _showSearch = false;
  final _searchCtrl = TextEditingController();

  String get _currentPath => _pathStack.last;

  @override
  void initState() {
    super.initState();
    _pathStack = _buildInitialStack(widget.initialPath);
    _connectAndLoad();
  }

  List<String> _buildInitialStack(String? target) {
    if (target == null || target.trim().isEmpty || target.trim() == '/') {
      return ['/'];
    }
    final cleaned = target.trim().replaceAll('\\', '/');
    final parts = cleaned.split('/').where((s) => s.isNotEmpty).toList();
    final stack = <String>['/'];
    var acc = '';
    for (final part in parts) {
      acc = '$acc/$part';
      stack.add(acc);
    }
    return stack;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _client?.close();
    super.dispose();
  }

  Future<void> _connectAndLoad() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final creds =
          await widget.appState.getServerCredentials(widget.server.id);
      final attempt =
          await NasClientFactory.connectWithFailover(widget.server, creds);
      _client = attempt.client;
      _usedExternal = attempt.usedExternalEndpoint;
      await widget.appState.markServerConnected(widget.server.id);
      await _loadDirectory(_currentPath);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _loadDirectory(String path) async {
    if (_client == null) {
      await _connectAndLoad();
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await _client!.listDirectory(path);
      if (!mounted) return;
      setState(() {
        _rawEntries = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  List<NasFile> get _filteredEntries {
    final q = _searchQuery.trim().toLowerCase();
    final list = _rawEntries.where((f) {
      if (_videosOnly && !f.isDirectory && !f.isVideo) return false;
      if (q.isNotEmpty && !f.name.toLowerCase().contains(q)) return false;
      return true;
    }).toList();

    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      switch (_sort) {
        case _SortOption.nameAsc:
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case _SortOption.dateDesc:
          final ad = a.modifiedAt?.millisecondsSinceEpoch ?? 0;
          final bd = b.modifiedAt?.millisecondsSinceEpoch ?? 0;
          return bd.compareTo(ad);
        case _SortOption.sizeDesc:
          return b.size.compareTo(a.size);
      }
    });
    return list;
  }

  void _openDirectory(NasFile folder) {
    setState(() {
      _pathStack.add(folder.path);
      _searchQuery = '';
      _searchCtrl.clear();
    });
    _loadDirectory(folder.path);
  }

  Future<bool> _navigateUp() async {
    if (_pathStack.length <= 1) return true;
    setState(() {
      _pathStack.removeLast();
      _searchQuery = '';
      _searchCtrl.clear();
    });
    await _loadDirectory(_currentPath);
    return false;
  }

  Future<void> _togglePinPath(String folderPath, String folderName) async {
    final pinned = await widget.appState.togglePinFolder(
      server: widget.server,
      folderPath: folderPath,
      folderName: folderName,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pinned
              ? '"$folderName" 폴더를 홈 즐겨찾기에 고정했습니다.'
              : '"$folderName" 폴더 고정을 해제했습니다.',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openVideo(NasFile videoFile) {
    final folderVideos = _filteredEntries.where((f) => f.isVideo).toList();
    final matchedSubs =
        SubtitleService.findMatchingSubtitles(videoFile, _rawEntries);

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          appState: widget.appState,
          server: widget.server,
          file: videoFile,
          existingClient: _client,
          folderVideos: folderVideos,
          folderSubtitles: matchedSubs,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _pathStack.length <= 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _pathStack.length > 1) {
          _navigateUp();
        }
      },
      child: ListenableBuilder(
        listenable: widget.appState,
        builder: (context, _) {
          final entries = _filteredEntries;
          final videoCount = _rawEntries.where((f) => f.isVideo).length;
          final isGrid = widget.appState.browserGridView;
          final isCurrentPinned =
              widget.appState.isFolderPinned(widget.server.id, _currentPath);
          final currentFolderName = _currentPath == '/'
              ? widget.server.name
              : p.posix.basename(_currentPath);

          return Scaffold(
            appBar: AppBar(
              title: _showSearch
                  ? TextField(
                      controller: _searchCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: '파일 또는 폴더 검색...',
                        border: InputBorder.none,
                        filled: false,
                      ),
                      onChanged: (v) => setState(() => _searchQuery = v),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.server.name),
                        Text(
                          '${widget.server.protocol.label} · ${_usedExternal ? '외부 접속' : '내부 LAN'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
              actions: [
                IconButton(
                  tooltip: isCurrentPinned ? '현재 폴더 고정 해제' : '현재 폴더 홈에 고정',
                  onPressed: () =>
                      _togglePinPath(_currentPath, currentFolderName),
                  icon: Icon(
                    isCurrentPinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    color: isCurrentPinned ? AppTheme.accentAmber : null,
                  ),
                ),
                IconButton(
                  tooltip: isGrid ? '리스트 보기' : '그리드 보기',
                  onPressed: () => widget.appState
                      .updateSettings(browserGridView: !isGrid),
                  icon: Icon(
                    isGrid
                        ? Icons.view_list_rounded
                        : Icons.grid_view_rounded,
                  ),
                ),
                IconButton(
                  tooltip: '검색',
                  onPressed: () {
                    setState(() {
                      _showSearch = !_showSearch;
                      if (!_showSearch) {
                        _searchQuery = '';
                        _searchCtrl.clear();
                      }
                    });
                  },
                  icon: Icon(
                    _showSearch ? Icons.close_rounded : Icons.search_rounded,
                  ),
                ),
                PopupMenuButton<_SortOption>(
                  tooltip: '정렬',
                  icon: const Icon(Icons.sort_rounded),
                  onSelected: (opt) => setState(() => _sort = opt),
                  itemBuilder: (context) => _SortOption.values
                      .map(
                        (opt) => PopupMenuItem(
                          value: opt,
                          child: Row(
                            children: [
                              Icon(
                                _sort == opt
                                    ? Icons.check_rounded
                                    : Icons.circle_outlined,
                                size: 18,
                                color: _sort == opt
                                    ? AppTheme.accent
                                    : Colors.transparent,
                              ),
                              const SizedBox(width: 8),
                              Text(opt.label),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
            body: Column(
              children: [
                // Breadcrumb + filter bar
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: const BoxDecoration(
                    color: AppTheme.surface,
                    border: Border(bottom: BorderSide(color: AppTheme.border)),
                  ),
                  child: Row(
                    children: [
                      if (_pathStack.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            onTap: _navigateUp,
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: AppTheme.surfaceElevated,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 18,
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Text(
                          _currentPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 13,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: Text('동영상만 ($videoCount)'),
                        selected: _videosOnly,
                        onSelected: (v) => setState(() => _videosOnly = v),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: _loading
                      ? const Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CircularProgressIndicator(color: AppTheme.accent),
                              SizedBox(height: 14),
                              Text(
                                'NAS 폴더를 불러오는 중...',
                                style: TextStyle(color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        )
                      : _error != null
                          ? _ErrorView(
                              message: _error!,
                              onRetry: _connectAndLoad,
                            )
                          : entries.isEmpty
                              ? const Center(
                                  child: Text(
                                    '표시할 파일이 없습니다.',
                                    style: TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                )
                              : RefreshIndicator(
                                  onRefresh: () => _loadDirectory(_currentPath),
                                  child: isGrid
                                      ? GridView.builder(
                                          padding: const EdgeInsets.all(14),
                                          gridDelegate:
                                              const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisSpacing: 12,
                                            crossAxisSpacing: 12,
                                            childAspectRatio: 0.92,
                                          ),
                                          itemCount: entries.length,
                                          itemBuilder: (context, index) {
                                            final file = entries[index];
                                            final history = file.isVideo
                                                ? widget.appState.getHistoryFor(
                                                    widget.server.id,
                                                    file.path,
                                                  )
                                                : null;
                                            final subCount = file.isVideo
                                                ? SubtitleService
                                                    .findMatchingSubtitles(
                                                      file,
                                                      _rawEntries,
                                                    )
                                                    .length
                                                : 0;
                                            final pinned = file.isDirectory &&
                                                widget.appState.isFolderPinned(
                                                  widget.server.id,
                                                  file.path,
                                                );

                                            return _FileGridCard(
                                              file: file,
                                              subtitleCount: subCount,
                                              progress: history?.progress ?? 0,
                                              thumbnailPath:
                                                  history?.thumbnailPath,
                                              isPinned: pinned,
                                              onTogglePin: file.isDirectory
                                                  ? () => _togglePinPath(
                                                        file.path,
                                                        file.name,
                                                      )
                                                  : null,
                                              onTap: () => _handleEntryTap(file),
                                            );
                                          },
                                        )
                                      : ListView.separated(
                                          padding: const EdgeInsets.all(14),
                                          itemCount: entries.length,
                                          separatorBuilder: (_, _) =>
                                              const SizedBox(height: 8),
                                          itemBuilder: (context, index) {
                                            final file = entries[index];
                                            final history = file.isVideo
                                                ? widget.appState.getHistoryFor(
                                                    widget.server.id,
                                                    file.path,
                                                  )
                                                : null;
                                            final subCount = file.isVideo
                                                ? SubtitleService
                                                    .findMatchingSubtitles(
                                                      file,
                                                      _rawEntries,
                                                    )
                                                    .length
                                                : 0;
                                            final pinned = file.isDirectory &&
                                                widget.appState.isFolderPinned(
                                                  widget.server.id,
                                                  file.path,
                                                );

                                            return _FileTile(
                                              file: file,
                                              subtitleCount: subCount,
                                              progress: history?.progress ?? 0,
                                              resumeLabel: (history != null &&
                                                      !history.isCompleted &&
                                                      history.positionMs > 5000)
                                                  ? '${history.formattedPosition} / ${history.formattedDuration}'
                                                  : null,
                                              thumbnailPath:
                                                  history?.thumbnailPath,
                                              isPinned: pinned,
                                              onTogglePin: file.isDirectory
                                                  ? () => _togglePinPath(
                                                        file.path,
                                                        file.name,
                                                      )
                                                  : null,
                                              onTap: () => _handleEntryTap(file),
                                            );
                                          },
                                        ),
                                ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _handleEntryTap(NasFile file) {
    if (file.isDirectory) {
      _openDirectory(file);
    } else if (file.isVideo) {
      _openVideo(file);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${file.name} (${file.codecBadge})')),
      );
    }
  }
}

class _FileGridCard extends StatelessWidget {
  final NasFile file;
  final int subtitleCount;
  final double progress;
  final String? thumbnailPath;
  final bool isPinned;
  final VoidCallback? onTogglePin;
  final VoidCallback onTap;

  const _FileGridCard({
    required this.file,
    required this.subtitleCount,
    required this.progress,
    required this.thumbnailPath,
    required this.isPinned,
    this.onTogglePin,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasThumb =
        thumbnailPath != null && File(thumbnailPath!).existsSync();

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasThumb)
                    Image.file(File(thumbnailPath!), fit: BoxFit.cover)
                  else
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: file.isDirectory
                              ? [
                                  AppTheme.accentAmber.withValues(alpha: 0.22),
                                  AppTheme.surfaceElevated,
                                ]
                              : file.isVideo
                                  ? [
                                      const Color(0xFF1E293B),
                                      const Color(0xFF0F172A),
                                    ]
                                  : [
                                      AppTheme.surfaceElevated,
                                      AppTheme.surface,
                                    ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        file.isDirectory
                            ? Icons.folder_rounded
                            : file.isVideo
                                ? Icons.play_circle_fill_rounded
                                : file.isSubtitle
                                    ? Icons.subtitles_outlined
                                    : Icons.insert_drive_file_outlined,
                        size: 42,
                        color: file.isDirectory
                            ? AppTheme.accentAmber
                            : file.isVideo
                                ? AppTheme.accent
                                : AppTheme.textSecondary,
                      ),
                    ),
                  if (!file.isDirectory)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          file.codecBadge,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (subtitleCount > 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.success.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '자막 $subtitleCount',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF052E16),
                          ),
                        ),
                      ),
                    ),
                  if (file.isDirectory && onTogglePin != null)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: onTogglePin,
                        icon: Icon(
                          isPinned
                              ? Icons.push_pin_rounded
                              : Icons.push_pin_outlined,
                          size: 18,
                          color: isPinned
                              ? AppTheme.accentAmber
                              : AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  if (progress > 0 && file.isVideo)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3.5,
                        backgroundColor: Colors.black54,
                        color: AppTheme.accent,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    file.formattedSize,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  final NasFile file;
  final int subtitleCount;
  final double progress;
  final String? resumeLabel;
  final String? thumbnailPath;
  final bool isPinned;
  final VoidCallback? onTogglePin;
  final VoidCallback onTap;

  const _FileTile({
    required this.file,
    required this.subtitleCount,
    required this.progress,
    required this.resumeLabel,
    required this.thumbnailPath,
    required this.isPinned,
    this.onTogglePin,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final hasThumb =
        thumbnailPath != null && File(thumbnailPath!).existsSync();
    final dateLabel = file.modifiedAt != null
        ? DateFormat('yyyy.MM.dd').format(file.modifiedAt!)
        : null;

    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: file.isVideo ? 86 : 48,
                  height: file.isVideo ? 54 : 48,
                  child: hasThumb
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.file(File(thumbnailPath!), fit: BoxFit.cover),
                            Positioned(
                              bottom: 4,
                              right: 4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  file.codecBadge,
                                  style: const TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        )
                      : Container(
                          color: file.isDirectory
                              ? AppTheme.accentAmber.withValues(alpha: 0.14)
                              : file.isVideo
                                  ? AppTheme.accent.withValues(alpha: 0.14)
                                  : AppTheme.surfaceElevated,
                          alignment: Alignment.center,
                          child: file.isDirectory
                              ? const Icon(
                                  Icons.folder_rounded,
                                  color: AppTheme.accentAmber,
                                  size: 26,
                                )
                              : file.isVideo
                                  ? Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.play_circle_fill_rounded,
                                          color: AppTheme.accent,
                                          size: 22,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          file.codecBadge,
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.accent,
                                          ),
                                        ),
                                      ],
                                    )
                                  : Icon(
                                      file.isSubtitle
                                          ? Icons.subtitles_outlined
                                          : Icons.insert_drive_file_outlined,
                                      color: AppTheme.textSecondary,
                                      size: 22,
                                    ),
                        ),
                ),
              ),
              const SizedBox(width: 12),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          file.formattedSize,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        if (dateLabel != null)
                          Text(
                            dateLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        if (subtitleCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.success.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '자막 $subtitleCount',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.success,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (progress > 0 && file.isVideo) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 3.5,
                                backgroundColor: AppTheme.border,
                                color: AppTheme.accent,
                              ),
                            ),
                          ),
                          if (resumeLabel != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              resumeLabel!,
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (file.isDirectory && onTogglePin != null)
                IconButton(
                  tooltip: isPinned ? '즐겨찾기 해제' : '홈에 고정',
                  onPressed: onTogglePin,
                  icon: Icon(
                    isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                    size: 18,
                    color: isPinned
                        ? AppTheme.accentAmber
                        : AppTheme.textSecondary,
                  ),
                ),
              Icon(
                file.isDirectory
                    ? Icons.chevron_right_rounded
                    : Icons.play_arrow_rounded,
                color: AppTheme.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 48,
              color: AppTheme.danger,
            ),
            const SizedBox(height: 14),
            const Text(
              'NAS 연결 또는 폴더 조회에 실패했습니다',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('다시 연결'),
            ),
          ],
        ),
      ),
    );
  }
}
