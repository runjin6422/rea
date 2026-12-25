import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../models/favorite_folder.dart';
import '../models/nas_file.dart';
import '../models/nas_server.dart';
import '../models/watch_history.dart';
import '../services/app_state.dart';
import '../theme/app_theme.dart';
import 'add_server_sheet.dart';
import 'browser_screen.dart';
import 'player_screen.dart';

class HomeScreen extends StatelessWidget {
  final AppState appState;
  final VoidCallback onNavigateServers;

  const HomeScreen({
    super.key,
    required this.appState,
    required this.onNavigateServers,
  });

  Future<void> _openAddServer(BuildContext context) async {
    await showModalBottomSheet<NasServer>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddServerSheet(appState: appState),
    );
  }

  NasServer? _findServer(String serverId) {
    for (final s in appState.servers) {
      if (s.id == serverId) return s;
    }
    return null;
  }

  void _resumeVideo(BuildContext context, WatchHistoryItem item) {
    final server = _findServer(item.serverId);
    if (server == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('해당 동영상의 NAS 서버가 삭제되었습니다.')),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          appState: appState,
          server: server,
          file: NasFile(
            name: item.fileName,
            path: item.filePath,
            isDirectory: false,
            size: item.fileSize,
          ),
        ),
      ),
    );
  }

  void _openPinnedFolder(BuildContext context, FavoriteFolder fav) {
    final server = _findServer(fav.serverId);
    if (server == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('해당 폴더의 NAS 서버가 삭제되었습니다.')),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BrowserScreen(
          appState: appState,
          server: server,
          initialPath: fav.folderPath,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final continueList = appState.continueWatching;
    final favorites = appState.favoriteFolders;
    final servers = appState.servers;
    final greeting = appState.currentUser != null
        ? '${appState.currentUser!.displayName}님'
        : '게스트 모드';

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppTheme.accent, Color(0xFF6366F1)],
                ),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Color(0xFF06101B),
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Text('REA Player'),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Chip(
              avatar: const Icon(Icons.person_outline_rounded, size: 16),
              label: Text(greeting, style: const TextStyle(fontSize: 12)),
              visualDensity: VisualDensity.compact,
              side: const BorderSide(color: AppTheme.border),
              backgroundColor: AppTheme.surface,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // Continue Watching Section (Cinema Cards)
          if (continueList.isNotEmpty) ...[
            const _SectionHeader(
              title: '이어보기',
              subtitle: '마지막 시청 위치와 썸네일로 바로 이어 재생합니다',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: continueList.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final item = continueList[index];
                  return _ContinueWatchingCard(
                    item: item,
                    onTap: () => _resumeVideo(context, item),
                  );
                },
              ),
            ),
            const SizedBox(height: 24),
          ],

          // Pinned Favorite Folders Quick-Jump Strip
          if (favorites.isNotEmpty) ...[
            const _SectionHeader(
              title: '고정된 NAS 폴더',
              subtitle: '자주 보는 영화·드라마 폴더로 바로 이동합니다',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: favorites.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final fav = favorites[index];
                  return _PinnedFolderCard(
                    folder: fav,
                    onTap: () => _openPinnedFolder(context, fav),
                    onRemove: () => appState.removeFavoriteFolder(fav.id),
                  );
                },
              ),
            ),
            const SizedBox(height: 24),
          ],

          // Quick NAS Servers Section
          Row(
            children: [
              const Expanded(
                child: _SectionHeader(
                  title: '내 NAS 서버',
                  subtitle: 'SMB · WebDAV · SFTP 원격 저장소',
                ),
              ),
              TextButton.icon(
                onPressed: () => _openAddServer(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('추가'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (servers.isEmpty)
            Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF141E30), Color(0xFF101724)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.border),
              ),
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.accent.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.storage_rounded,
                      color: AppTheme.accent,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    '연결된 NAS 서버가 없습니다',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '시놀로지, QNAP, 공유기 NAS 등 SMB·WebDAV·SFTP 주소를 등록하면 모든 동영상을 바로 스트리밍할 수 있습니다.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: () => _openAddServer(context),
                    icon: const Icon(Icons.add_link_rounded),
                    label: const Text('첫 NAS 서버 연결하기'),
                  ),
                ],
              ),
            )
          else
            Column(
              children: [
                for (final server in servers.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        leading: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: AppTheme.protocolColor(server.protocol)
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            server.protocol.label,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.protocolColor(server.protocol),
                            ),
                          ),
                        ),
                        title: Text(
                          server.name,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${server.endpointSummary}${server.hasExternalEndpoint ? ' · 외부망 자동 전환' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => BrowserScreen(
                                appState: appState,
                                server: server,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                if (servers.length > 4)
                  TextButton(
                    onPressed: onNavigateServers,
                    child: Text('전체 ${servers.length}개 서버 보기'),
                  ),
              ],
            ),

          const SizedBox(height: 20),

          // Pro Player Capabilities Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: AppTheme.accentAmber,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '내장 시네마 플레이어 & 프로 제스처',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: const [
                      _SpecChip('MKV · AVI · HEVC · AV1'),
                      _SpecChip('SRT · SMI · ASS · CP949'),
                      _SpecChip('좌측 밝기 · 우측 음량'),
                      _SpecChip('가로 탐색 · 꾹 눌러 2.0x'),
                      _SpecChip('A-B 구간 반복 · 자동 다음 화'),
                      _SpecChip('폴더 핀 고정 · 그리드 보기'),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PinnedFolderCard extends StatelessWidget {
  final FavoriteFolder folder;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _PinnedFolderCard({
    required this.folder,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 176,
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppTheme.accentAmber.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.folder_special_rounded,
                    color: AppTheme.accentAmber,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        folder.folderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        folder.serverName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: onRemove,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SectionHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      ],
    );
  }
}

class _ContinueWatchingCard extends StatelessWidget {
  final WatchHistoryItem item;
  final VoidCallback onTap;

  const _ContinueWatchingCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final hasThumb =
        item.thumbnailPath != null && File(item.thumbnailPath!).existsSync();
    final remainingMs = (item.durationMs - item.positionMs).clamp(0, item.durationMs);
    final remainingStr = remainingMs > 0
        ? '${WatchHistoryItem.formatDuration(Duration(milliseconds: remainingMs))} 남음'
        : item.formattedPosition;

    return SizedBox(
      width: 244,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 122,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasThumb)
                      Image.file(File(item.thumbnailPath!), fit: BoxFit.cover)
                    else
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFF172554), Color(0xFF0F172A)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        child: const Icon(
                          Icons.movie_outlined,
                          size: 38,
                          color: AppTheme.accent,
                        ),
                      ),
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.65),
                          ],
                        ),
                      ),
                    ),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                    Positioned(
                      right: 8,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          remainingStr,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: item.progress,
                        minHeight: 3.5,
                        backgroundColor: Colors.black54,
                        color: AppTheme.accent,
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${item.formattedPosition} / ${item.formattedDuration} · ${item.serverName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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
      ),
    );
  }
}

class _SpecChip extends StatelessWidget {
  final String text;
  const _SpecChip(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          color: AppTheme.textSecondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
