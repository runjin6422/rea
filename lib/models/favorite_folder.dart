class FavoriteFolder {
  final String id;
  final String serverId;
  final String serverName;
  final String folderPath;
  final String folderName;
  final DateTime createdAt;

  const FavoriteFolder({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.folderPath,
    required this.folderName,
    required this.createdAt,
  });

  static String buildId(String serverId, String folderPath) =>
      '$serverId::$folderPath';

  Map<String, dynamic> toMap() => {
        'id': id,
        'server_id': serverId,
        'server_name': serverName,
        'folder_path': folderPath,
        'folder_name': folderName,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory FavoriteFolder.fromMap(Map<String, dynamic> map) => FavoriteFolder(
        id: map['id'] as String,
        serverId: map['server_id'] as String,
        serverName: map['server_name'] as String,
        folderPath: map['folder_path'] as String,
        folderName: map['folder_name'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as num).toInt(),
        ),
      );
}
