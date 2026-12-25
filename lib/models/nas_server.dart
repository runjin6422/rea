import 'dart:convert';

enum NasProtocol {
  smb,
  webdav,
  sftp;

  String get label => switch (this) {
        NasProtocol.smb => 'SMB',
        NasProtocol.webdav => 'WebDAV',
        NasProtocol.sftp => 'SFTP',
      };

  int defaultPort({bool useHttps = false}) => switch (this) {
        NasProtocol.smb => 445,
        NasProtocol.webdav => useHttps ? 5006 : 5005,
        NasProtocol.sftp => 22,
      };

  static NasProtocol fromString(String value) {
    return NasProtocol.values.firstWhere(
      (e) => e.name == value.toLowerCase(),
      orElse: () => NasProtocol.webdav,
    );
  }
}

class NasCredentials {
  final String password;
  final String? privateKey;

  const NasCredentials({
    this.password = '',
    this.privateKey,
  });

  Map<String, dynamic> toJson() => {
        'password': password,
        'privateKey': privateKey,
      };

  factory NasCredentials.fromJson(Map<String, dynamic> json) => NasCredentials(
        password: (json['password'] as String?) ?? '',
        privateKey: json['privateKey'] as String?,
      );
}

class NasServer {
  final String id;
  final String name;
  final NasProtocol protocol;
  final String host;
  final int port;
  final String? externalHost;
  final int? externalPort;
  final bool preferExternal;
  final String username;
  final String domain;
  final String basePath;
  final bool useHttps;
  final bool allowSelfSignedCert;
  final DateTime createdAt;
  final DateTime? lastConnectedAt;

  const NasServer({
    required this.id,
    required this.name,
    required this.protocol,
    required this.host,
    required this.port,
    this.externalHost,
    this.externalPort,
    this.preferExternal = false,
    this.username = '',
    this.domain = '',
    this.basePath = '/',
    this.useHttps = false,
    this.allowSelfSignedCert = true,
    required this.createdAt,
    this.lastConnectedAt,
  });

  bool get hasExternalEndpoint =>
      externalHost != null && externalHost!.trim().isNotEmpty;

  String get activeHost =>
      (preferExternal && hasExternalEndpoint) ? externalHost!.trim() : host.trim();

  int get activePort =>
      (preferExternal && hasExternalEndpoint) ? (externalPort ?? port) : port;

  String get endpointSummary {
    final scheme = protocol == NasProtocol.webdav
        ? (useHttps ? 'https' : 'http')
        : protocol.name;
    return '$scheme://$activeHost:$activePort';
  }

  NasServer copyWith({
    String? id,
    String? name,
    NasProtocol? protocol,
    String? host,
    int? port,
    String? externalHost,
    int? externalPort,
    bool? preferExternal,
    String? username,
    String? domain,
    String? basePath,
    bool? useHttps,
    bool? allowSelfSignedCert,
    DateTime? createdAt,
    DateTime? lastConnectedAt,
  }) {
    return NasServer(
      id: id ?? this.id,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      host: host ?? this.host,
      port: port ?? this.port,
      externalHost: externalHost ?? this.externalHost,
      externalPort: externalPort ?? this.externalPort,
      preferExternal: preferExternal ?? this.preferExternal,
      username: username ?? this.username,
      domain: domain ?? this.domain,
      basePath: basePath ?? this.basePath,
      useHttps: useHttps ?? this.useHttps,
      allowSelfSignedCert: allowSelfSignedCert ?? this.allowSelfSignedCert,
      createdAt: createdAt ?? this.createdAt,
      lastConnectedAt: lastConnectedAt ?? this.lastConnectedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'protocol': protocol.name,
        'host': host,
        'port': port,
        'external_host': externalHost,
        'external_port': externalPort,
        'prefer_external': preferExternal ? 1 : 0,
        'username': username,
        'domain': domain,
        'base_path': basePath,
        'use_https': useHttps ? 1 : 0,
        'allow_self_signed': allowSelfSignedCert ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
        'last_connected_at': lastConnectedAt?.millisecondsSinceEpoch,
      };

  factory NasServer.fromMap(Map<String, dynamic> map) => NasServer(
        id: map['id'] as String,
        name: map['name'] as String,
        protocol: NasProtocol.fromString(map['protocol'] as String),
        host: map['host'] as String,
        port: (map['port'] as num).toInt(),
        externalHost: map['external_host'] as String?,
        externalPort: (map['external_port'] as num?)?.toInt(),
        preferExternal: (map['prefer_external'] as int? ?? 0) == 1,
        username: (map['username'] as String?) ?? '',
        domain: (map['domain'] as String?) ?? '',
        basePath: (map['base_path'] as String?) ?? '/',
        useHttps: (map['use_https'] as int? ?? 0) == 1,
        allowSelfSignedCert: (map['allow_self_signed'] as int? ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as num).toInt(),
        ),
        lastConnectedAt: map['last_connected_at'] != null
            ? DateTime.fromMillisecondsSinceEpoch(
                (map['last_connected_at'] as num).toInt(),
              )
            : null,
      );

  String toJson() => jsonEncode(toMap());
}
