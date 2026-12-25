import 'package:material_ui/material_ui.dart';

import '../models/nas_server.dart';
import '../services/app_state.dart';
import '../theme/app_theme.dart';
import 'add_server_sheet.dart';
import 'browser_screen.dart';

class ServersScreen extends StatelessWidget {
  final AppState appState;

  const ServersScreen({super.key, required this.appState});

  Future<void> _openEditor(BuildContext context, [NasServer? existing]) async {
    await showModalBottomSheet<NasServer>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AddServerSheet(appState: appState, existing: existing),
    );
  }

  Future<void> _confirmDelete(BuildContext context, NasServer server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('NAS 서버 삭제'),
        content: Text('"${server.name}" 서버와 저장된 비밀번호를 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await appState.deleteServer(server.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final servers = appState.servers;

    return Scaffold(
      appBar: AppBar(
        title: const Text('NAS 서버 관리'),
        actions: [
          IconButton(
            tooltip: 'NAS 서버 추가',
            onPressed: () => _openEditor(context),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(context),
        backgroundColor: AppTheme.accent,
        foregroundColor: const Color(0xFF06101B),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'NAS 추가',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: servers.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.dns_outlined,
                      size: 52,
                      color: AppTheme.textSecondary,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      '등록된 NAS가 없습니다',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'SMB, WebDAV(HTTP/HTTPS), SFTP 프로토콜로\n로컬 및 외부 NAS를 등록해 보세요.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      onPressed: () => _openEditor(context),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('NAS 서버 추가'),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              itemCount: servers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final server = servers[index];
                final protoColor = AppTheme.protocolColor(server.protocol);

                return Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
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
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: protoColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  server.protocol.label,
                                  style: TextStyle(
                                    color: protoColor,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  server.name,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              PopupMenuButton<String>(
                                onSelected: (action) {
                                  if (action == 'edit') {
                                    _openEditor(context, server);
                                  } else if (action == 'delete') {
                                    _confirmDelete(context, server);
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('편집'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      '삭제',
                                      style: TextStyle(color: AppTheme.danger),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '내부: ${server.host}:${server.port} · 경로: ${server.basePath}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          if (server.hasExternalEndpoint) ...[
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '외부: ${server.externalHost}:${server.externalPort ?? server.port}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.accent,
                                    ),
                                  ),
                                ),
                                ChoiceChip(
                                  label: Text(
                                    server.preferExternal ? '외부 우선' : 'LAN 우선',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  selected: server.preferExternal,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (v) => appState
                                      .togglePreferExternal(server, v),
                                ),
                              ],
                            ),
                          ],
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
