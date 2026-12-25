import 'package:material_ui/material_ui.dart';

import '../services/app_state.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  final AppState appState;

  const SettingsScreen({super.key, required this.appState});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const List<({String label, int value})> _subtitleColors = [
    (label: '흰색', value: 0xFFFFFFFF),
    (label: '노랑', value: 0xFFFDE047),
    (label: '시안', value: 0xFF38BDF8),
    (label: '민트', value: 0xFF4ADE80),
    (label: '핑크', value: 0xFFF472B6),
  ];

  int _thumbCacheBytes = 0;

  @override
  void initState() {
    super.initState();
    _loadCacheSize();
  }

  Future<void> _loadCacheSize() async {
    try {
      final size = await widget.appState.thumbnails.getCacheSizeBytes();
      if (mounted) setState(() => _thumbCacheBytes = size);
    } catch (_) {}
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.appState.currentUser;

    return Scaffold(
      appBar: AppBar(title: const Text('설정')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Account Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: AppTheme.accent.withValues(alpha: 0.16),
                    child: const Icon(
                      Icons.person_rounded,
                      color: AppTheme.accent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user != null ? user.displayName : '게스트 모드',
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          user != null
                              ? '@${user.username} · 보안 로그인 활성'
                              : '계정을 만들면 NAS 접속 정보를 안전하게 잠글 수 있습니다',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => widget.appState.logout(),
                    child: Text(user != null ? '로그아웃' : '로그인'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          const _SettingsSectionLabel('재생 및 디코더'),
          Card(
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  title: const Text('하드웨어 가속 디코딩'),
                  subtitle: const Text(
                    'HEVC(H.265) · 4K 재생 시 배터리와 발열을 줄입니다',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: widget.appState.hardwareDecoding,
                  onChanged: (v) =>
                      widget.appState.updateSettings(hardwareDecoding: v),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('자동 이어보기'),
                  subtitle: const Text(
                    '마지막으로 보던 위치에서 자동으로 재생을 시작합니다',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: widget.appState.autoResume,
                  onChanged: (v) =>
                      widget.appState.updateSettings(autoResume: v),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('자동 다음 화 재생'),
                  subtitle: const Text(
                    '영상 종료 시 5초 카운트다운 후 폴더 내 다음 동영상을 재생합니다',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: widget.appState.autoPlayNext,
                  onChanged: (v) =>
                      widget.appState.updateSettings(autoPlayNext: v),
                ),
                const Divider(height: 1),
                SwitchListTile.adaptive(
                  title: const Text('외부 자막 자동 로드'),
                  subtitle: const Text(
                    '같은 폴더의 SRT · SMI · ASS · VTT 자막을 자동 연결합니다',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: widget.appState.autoLoadSubtitles,
                  onChanged: (v) =>
                      widget.appState.updateSettings(autoLoadSubtitles: v),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          const _SettingsSectionLabel('기본 자막 스타일'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                      '자막 미리보기 (REA Player Subtitle)',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: (widget.appState.subtitleFontSize * 0.52)
                            .clamp(12, 24),
                        color: Color(widget.appState.subtitleColorValue),
                        fontWeight: FontWeight.w600,
                        backgroundColor: Colors.black.withValues(
                          alpha: widget.appState.subtitleBgOpacity,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      const Text('색상', style: TextStyle(fontSize: 13)),
                      const SizedBox(width: 14),
                      ..._subtitleColors.map((preset) {
                        final selected = widget.appState.subtitleColorValue ==
                            preset.value;
                        return Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: GestureDetector(
                            onTap: () => widget.appState.updateSettings(
                              subtitleColorValue: preset.value,
                            ),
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
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const SizedBox(
                        width: 68,
                        child: Text('글자 크기', style: TextStyle(fontSize: 13)),
                      ),
                      Expanded(
                        child: Slider(
                          min: 20,
                          max: 56,
                          divisions: 18,
                          value: widget.appState.subtitleFontSize,
                          onChanged: (v) => widget.appState
                              .updateSettings(subtitleFontSize: v),
                        ),
                      ),
                      Text('${widget.appState.subtitleFontSize.round()}'),
                    ],
                  ),
                  Row(
                    children: [
                      const SizedBox(
                        width: 68,
                        child: Text('배경 농도', style: TextStyle(fontSize: 13)),
                      ),
                      Expanded(
                        child: Slider(
                          min: 0.0,
                          max: 0.9,
                          divisions: 9,
                          value: widget.appState.subtitleBgOpacity,
                          onChanged: (v) => widget.appState
                              .updateSettings(subtitleBgOpacity: v),
                        ),
                      ),
                      Text(
                        '${(widget.appState.subtitleBgOpacity * 100).round()}%',
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      const SizedBox(
                        width: 68,
                        child: Text('하단 위치', style: TextStyle(fontSize: 13)),
                      ),
                      Expanded(
                        child: Slider(
                          min: 8,
                          max: 100,
                          divisions: 23,
                          value: widget.appState.subtitleBottomPadding,
                          onChanged: (v) => widget.appState
                              .updateSettings(subtitleBottomPadding: v),
                        ),
                      ),
                      Text('${widget.appState.subtitleBottomPadding.round()}'),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          const _SettingsSectionLabel('플레이어 프로 제스처 안내'),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Column(
                children: [
                  _GestureGuideRow(
                    icon: Icons.brightness_6_rounded,
                    color: AppTheme.accentAmber,
                    gesture: '화면 왼쪽 상·하 드래그',
                    action: '화면 밝기 조절',
                  ),
                  Divider(height: 16),
                  _GestureGuideRow(
                    icon: Icons.volume_up_rounded,
                    color: AppTheme.accent,
                    gesture: '화면 오른쪽 상·하 드래그',
                    action: '음량 조절',
                  ),
                  Divider(height: 16),
                  _GestureGuideRow(
                    icon: Icons.swap_horiz_rounded,
                    color: AppTheme.accent,
                    gesture: '화면 좌·우 드래그',
                    action: '정밀 타임라인 탐색',
                  ),
                  Divider(height: 16),
                  _GestureGuideRow(
                    icon: Icons.fast_forward_rounded,
                    color: AppTheme.accentAmber,
                    gesture: '화면 길게 누르기',
                    action: '누르는 동안 2.0x 배속',
                  ),
                  Divider(height: 16),
                  _GestureGuideRow(
                    icon: Icons.touch_app_rounded,
                    color: AppTheme.success,
                    gesture: '좌·우 더블탭 / 중앙 더블탭',
                    action: '±10초 이동 / 일시정지',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          const _SettingsSectionLabel('저장소 및 캐시'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('자동 생성 썸네일 캐시'),
              subtitle: Text('현재 사용량: ${_formatBytes(_thumbCacheBytes)}'),
              trailing: TextButton(
                onPressed: () async {
                  await widget.appState.thumbnails.clearCache();
                  await _loadCacheSize();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('썸네일 캐시를 비웠습니다.')),
                  );
                },
                child: const Text('비우기'),
              ),
            ),
          ),
          const SizedBox(height: 18),

          const Card(
            child: ListTile(
              leading: Icon(Icons.info_outline_rounded),
              title: Text('REA Player v1.1.0'),
              subtitle: Text(
                'Flutter + libmpv(FFmpeg) · SMB / WebDAV / SFTP Direct NAS Player',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionLabel extends StatelessWidget {
  final String text;
  const _SettingsSectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: AppTheme.textSecondary,
        ),
      ),
    );
  }
}

class _GestureGuideRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String gesture;
  final String action;

  const _GestureGuideRow({
    required this.icon,
    required this.color,
    required this.gesture,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            gesture,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
        ),
        Text(
          action,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      ],
    );
  }
}
