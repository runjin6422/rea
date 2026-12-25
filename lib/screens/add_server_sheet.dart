import 'package:material_ui/material_ui.dart';

import '../models/nas_server.dart';
import '../services/app_state.dart';
import '../services/nas/nas_client_factory.dart';
import '../theme/app_theme.dart';

class AddServerSheet extends StatefulWidget {
  final AppState appState;
  final NasServer? existing;

  const AddServerSheet({
    super.key,
    required this.appState,
    this.existing,
  });

  @override
  State<AddServerSheet> createState() => _AddServerSheetState();
}

class _AddServerSheetState extends State<AddServerSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController();
  final _extHostCtrl = TextEditingController();
  final _extPortCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();
  final _basePathCtrl = TextEditingController();
  final _privateKeyCtrl = TextEditingController();

  NasProtocol _protocol = NasProtocol.smb;
  bool _useHttps = true;
  bool _allowSelfSigned = true;
  bool _preferExternal = false;
  bool _obscurePass = true;
  bool _showAdvanced = false;
  bool _testing = false;
  String? _testMessage;
  bool? _testSuccess;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _protocol = e.protocol;
      _nameCtrl.text = e.name;
      _hostCtrl.text = e.host;
      _portCtrl.text = e.port.toString();
      _extHostCtrl.text = e.externalHost ?? '';
      _extPortCtrl.text = e.externalPort?.toString() ?? '';
      _preferExternal = e.preferExternal;
      _userCtrl.text = e.username;
      _domainCtrl.text = e.domain;
      _basePathCtrl.text = e.basePath;
      _useHttps = e.useHttps;
      _allowSelfSigned = e.allowSelfSignedCert;
      _showAdvanced = e.hasExternalEndpoint || e.domain.isNotEmpty;
      _loadExistingCredentials(e.id);
    } else {
      _portCtrl.text = _protocol.defaultPort(useHttps: _useHttps).toString();
      _basePathCtrl.text = '/';
    }
  }

  Future<void> _loadExistingCredentials(String id) async {
    final creds = await widget.appState.getServerCredentials(id);
    if (!mounted) return;
    setState(() {
      _passCtrl.text = creds.password;
      if (creds.privateKey != null && creds.privateKey!.isNotEmpty) {
        _privateKeyCtrl.text = creds.privateKey!;
        _showAdvanced = true;
      }
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _extHostCtrl.dispose();
    _extPortCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _domainCtrl.dispose();
    _basePathCtrl.dispose();
    _privateKeyCtrl.dispose();
    super.dispose();
  }

  void _onProtocolChanged(NasProtocol next) {
    setState(() {
      _protocol = next;
      _portCtrl.text = next.defaultPort(useHttps: _useHttps).toString();
      _testMessage = null;
      _testSuccess = null;
    });
  }

  NasServer _buildServer() {
    final extHost = _extHostCtrl.text.trim();
    final extPort = int.tryParse(_extPortCtrl.text.trim());
    final port = int.tryParse(_portCtrl.text.trim()) ??
        _protocol.defaultPort(useHttps: _useHttps);

    return NasServer(
      id: widget.existing?.id ?? AppState.generateId(),
      name: _nameCtrl.text.trim().isEmpty
          ? '${_protocol.label} (${_hostCtrl.text.trim()})'
          : _nameCtrl.text.trim(),
      protocol: _protocol,
      host: _hostCtrl.text.trim(),
      port: port,
      externalHost: extHost.isEmpty ? null : extHost,
      externalPort: extPort,
      preferExternal: _preferExternal && extHost.isNotEmpty,
      username: _userCtrl.text.trim(),
      domain: _domainCtrl.text.trim(),
      basePath: _basePathCtrl.text.trim().isEmpty
          ? '/'
          : _basePathCtrl.text.trim(),
      useHttps: _useHttps,
      allowSelfSignedCert: _allowSelfSigned,
      createdAt: widget.existing?.createdAt ?? DateTime.now(),
      lastConnectedAt: widget.existing?.lastConnectedAt,
    );
  }

  NasCredentials _buildCredentials() {
    return NasCredentials(
      password: _passCtrl.text,
      privateKey: _privateKeyCtrl.text.trim().isEmpty
          ? null
          : _privateKeyCtrl.text.trim(),
    );
  }

  Future<void> _testConnection() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _testing = true;
      _testMessage = null;
      _testSuccess = null;
    });

    final server = _buildServer();
    final creds = _buildCredentials();
    try {
      final attempt = await NasClientFactory.connectWithFailover(server, creds);
      final entries = await attempt.client.listDirectory('/');
      await attempt.client.close();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSuccess = true;
        final via = attempt.usedExternalEndpoint ? '외부 주소' : '내부 LAN';
        _testMessage = '연결 성공 ($via · 항목 ${entries.length}개 확인)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testSuccess = false;
        _testMessage = '연결 실패: $e';
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final server = _buildServer();
    final creds = _buildCredentials();
    await widget.appState.saveServer(server, creds);
    if (!mounted) return;
    Navigator.of(context).pop(server);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(top: BorderSide(color: AppTheme.border)),
          ),
          child: Column(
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Row(
                  children: [
                    Text(
                      widget.existing == null ? 'NAS 서버 추가' : 'NAS 서버 편집',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: Form(
                  key: _formKey,
                  child: ListView(
                    controller: scrollController,
                    padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset + 24),
                    children: [
                      const Text(
                        '연결 프로토콜',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: NasProtocol.values.map((proto) {
                          final selected = _protocol == proto;
                          final color = AppTheme.protocolColor(proto);
                          return Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: proto == NasProtocol.sftp ? 0 : 8,
                              ),
                              child: InkWell(
                                onTap: () => _onProtocolChanged(proto),
                                borderRadius: BorderRadius.circular(12),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 160),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? color.withValues(alpha: 0.16)
                                        : AppTheme.surfaceElevated,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color:
                                          selected ? color : AppTheme.border,
                                      width: selected ? 1.5 : 1,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    proto.label,
                                    style: TextStyle(
                                      color: selected
                                          ? color
                                          : AppTheme.textSecondary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),

                      TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: '서버 별칭',
                          hintText: '예: 집 시놀로지 NAS',
                          prefixIcon: Icon(Icons.dns_outlined),
                        ),
                      ),
                      const SizedBox(height: 14),

                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextFormField(
                              controller: _hostCtrl,
                              decoration: InputDecoration(
                                labelText: '호스트 / IP 주소 *',
                                hintText: _protocol == NasProtocol.smb
                                    ? '192.168.0.10'
                                    : '192.168.0.10 또는 nas.synology.me',
                                prefixIcon: const Icon(Icons.lan_outlined),
                              ),
                              validator: (v) {
                                if (v == null || v.trim().isEmpty) {
                                  return '주소를 입력해 주세요.';
                                }
                                return null;
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            flex: 1,
                            child: TextFormField(
                              controller: _portCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: '포트',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      if (_protocol == NasProtocol.webdav) ...[
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('HTTPS 암호화 연결 (권장)'),
                          subtitle: const Text(
                            '외부 네트워크 접속 시 HTTPS 사용을 권장합니다.',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _useHttps,
                          onChanged: (v) => setState(() {
                            _useHttps = v;
                            if (_portCtrl.text == '5005' ||
                                _portCtrl.text == '5006' ||
                                _portCtrl.text == '80' ||
                                _portCtrl.text == '443') {
                              _portCtrl.text =
                                  NasProtocol.webdav.defaultPort(useHttps: v).toString();
                            }
                          }),
                        ),
                        if (_useHttps)
                          SwitchListTile.adaptive(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('자가 서명 SSL 인증서 허용'),
                            subtitle: const Text(
                              '개인 NAS 자체 인증서 오류를 우회합니다.',
                              style: TextStyle(fontSize: 12),
                            ),
                            value: _allowSelfSigned,
                            onChanged: (v) =>
                                setState(() => _allowSelfSigned = v),
                          ),
                      ],

                      TextFormField(
                        controller: _userCtrl,
                        decoration: const InputDecoration(
                          labelText: 'NAS 사용자 아이디',
                          hintText: '예: admin (익명이면 비워두기)',
                          prefixIcon: Icon(Icons.person_outline_rounded),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _passCtrl,
                        obscureText: _obscurePass,
                        decoration: InputDecoration(
                          labelText: 'NAS 비밀번호',
                          prefixIcon: const Icon(Icons.key_outlined),
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePass
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () =>
                                setState(() => _obscurePass = !_obscurePass),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextFormField(
                        controller: _basePathCtrl,
                        decoration: const InputDecoration(
                          labelText: '시작 폴더 경로',
                          hintText: '/ 또는 /video',
                          prefixIcon: Icon(Icons.folder_outlined),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // External DDNS / Advanced section
                      InkWell(
                        onTap: () =>
                            setState(() => _showAdvanced = !_showAdvanced),
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.public_rounded,
                                size: 20,
                                color: AppTheme.accent,
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                '외부 네트워크(DDNS) 및 고급 설정',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.accent,
                                ),
                              ),
                              const Spacer(),
                              Icon(
                                _showAdvanced
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                                color: AppTheme.textSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),

                      if (_showAdvanced) ...[
                        const SizedBox(height: 8),
                        const Text(
                          '집(Wi-Fi)에서는 내부 IP로, 밖(LTE/5G)에서는 외부 DDNS 주소로 자동 전환 연결됩니다.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: TextFormField(
                                controller: _extHostCtrl,
                                decoration: const InputDecoration(
                                  labelText: '외부 접속 주소 (DDNS/도메인)',
                                  hintText: 'myhome.synology.me',
                                  prefixIcon: Icon(Icons.public_outlined),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 1,
                              child: TextFormField(
                                controller: _extPortCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: '외부 포트',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('외부 주소 우선 연결'),
                          subtitle: const Text(
                            '외부망에서 빠르게 접속할 때 먼저 시도합니다.',
                            style: TextStyle(fontSize: 12),
                          ),
                          value: _preferExternal,
                          onChanged: (v) =>
                              setState(() => _preferExternal = v),
                        ),
                        if (_protocol == NasProtocol.smb) ...[
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _domainCtrl,
                            decoration: const InputDecoration(
                              labelText: 'SMB 도메인 / 작업그룹 (선택)',
                              hintText: 'WORKGROUP',
                            ),
                          ),
                        ],
                        if (_protocol == NasProtocol.sftp) ...[
                          const SizedBox(height: 8),
                          TextFormField(
                            controller: _privateKeyCtrl,
                            maxLines: 3,
                            decoration: const InputDecoration(
                              labelText: 'SSH 개인키 PEM (선택)',
                              hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                            ),
                          ),
                        ],
                      ],

                      if (_testMessage != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: (_testSuccess == true
                                    ? AppTheme.success
                                    : AppTheme.danger)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: (_testSuccess == true
                                      ? AppTheme.success
                                      : AppTheme.danger)
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _testSuccess == true
                                    ? Icons.check_circle_outline_rounded
                                    : Icons.error_outline_rounded,
                                color: _testSuccess == true
                                    ? AppTheme.success
                                    : AppTheme.danger,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _testMessage!,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: _testSuccess == true
                                        ? AppTheme.success
                                        : AppTheme.danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),

                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _testing ? null : _testConnection,
                              icon: _testing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.wifi_tethering_rounded),
                              label: const Text('연결 테스트'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: _save,
                              icon: const Icon(Icons.save_rounded),
                              label: const Text('저장하기'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
