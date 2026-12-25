import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../models/nas_file.dart';
import '../models/nas_server.dart';
import '../models/watch_history.dart';
import '../services/app_state.dart';
import '../theme/app_theme.dart';
import 'player_screen.dart';

class HistoryScreen extends StatelessWidget {
  final AppState appState;

  const HistoryScreen({super.key, required this.appState});

  void _playItem(BuildContext context, WatchHistoryItem item) {
    NasServer? server;
    for (final s in appState.servers) {
      if (s.id == item.serverId) {
        server = s;
        break;
      }
    }
    if (server == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('연결된 NAS 서버를 찾을 수 없습니다.')),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          appState: appState,
          server: server!,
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

  Future<void> _confirmClearAll(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('시청 기록 전체 삭제'),
        content: const Text('모든 이어보기 위치와 시청 기록을 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('전체 삭제'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await appState.clearWatchHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = appState.history;

    return Scaffold(
      appBar: AppBar(
        title: const Text('시청 기록'),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: '기록 전체 삭제',
              onPressed: () => _confirmClearAll(context),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: items.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 52,
                    color: AppTheme.textSecondary,
                  ),
                  SizedBox(height: 12),
                  Text(
                    '아직 시청 기록이 없습니다',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '동영상을 재생하면 썸네일과 이어보기 위치가 자동 저장됩니다.',
                    style:
                        TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = items[index];
                final hasThumb = item.thumbnailPath != null &&
                    File(item.thumbnailPath!).existsSync();
                final watchedLabel =
                    DateFormat('MM/dd HH:mm').format(item.lastWatchedAt);

                return Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _playItem(context, item),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: SizedBox(
                              width: 96,
                              height: 58,
                              child: hasThumb
                                  ? Image.file(
                                      File(item.thumbnailPath!),
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      color: AppTheme.surfaceElevated,
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.play_circle_outline_rounded,
                                        color: AppTheme.accent,
                                        size: 28,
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
                                  item.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${item.serverName} · $watchedLabel',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: LinearProgressIndicator(
                                          value: item.progress,
                                          minHeight: 3.5,
                                          backgroundColor: AppTheme.border,
                                          color: item.isCompleted
                                              ? AppTheme.success
                                              : AppTheme.accent,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      item.isCompleted
                                          ? '시청 완료'
                                          : '${item.formattedPosition}/${item.formattedDuration}',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: item.isCompleted
                                            ? AppTheme.success
                                            : AppTheme.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => appState.removeHistoryItem(item.id),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
