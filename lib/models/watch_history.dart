class WatchHistoryItem {
  final String id;
  final String serverId;
  final String serverName;
  final String filePath;
  final String fileName;
  final int positionMs;
  final int durationMs;
  final int fileSize;
  final String? thumbnailPath;
  final DateTime lastWatchedAt;

  const WatchHistoryItem({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.filePath,
    required this.fileName,
    required this.positionMs,
    required this.durationMs,
    this.fileSize = 0,
    this.thumbnailPath,
    required this.lastWatchedAt,
  });

  static String buildId(String serverId, String filePath) =>
      '$serverId::$filePath';

  double get progress {
    if (durationMs <= 0) return 0.0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  bool get isCompleted => durationMs > 0 && progress >= 0.95;

  String get formattedPosition => formatDuration(Duration(milliseconds: positionMs));
  String get formattedDuration => formatDuration(Duration(milliseconds: durationMs));

  static String formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    if (totalSeconds <= 0) return '00:00';
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mStr = minutes.toString().padLeft(2, '0');
    final sStr = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mStr:$sStr';
    }
    return '$mStr:$sStr';
  }

  WatchHistoryItem copyWith({
    int? positionMs,
    int? durationMs,
    int? fileSize,
    String? thumbnailPath,
    DateTime? lastWatchedAt,
  }) {
    return WatchHistoryItem(
      id: id,
      serverId: serverId,
      serverName: serverName,
      filePath: filePath,
      fileName: fileName,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      fileSize: fileSize ?? this.fileSize,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      lastWatchedAt: lastWatchedAt ?? this.lastWatchedAt,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'server_id': serverId,
        'server_name': serverName,
        'file_path': filePath,
        'file_name': fileName,
        'position_ms': positionMs,
        'duration_ms': durationMs,
        'file_size': fileSize,
        'thumbnail_path': thumbnailPath,
        'last_watched_at': lastWatchedAt.millisecondsSinceEpoch,
      };

  factory WatchHistoryItem.fromMap(Map<String, dynamic> map) => WatchHistoryItem(
        id: map['id'] as String,
        serverId: map['server_id'] as String,
        serverName: map['server_name'] as String,
        filePath: map['file_path'] as String,
        fileName: map['file_name'] as String,
        positionMs: (map['position_ms'] as num).toInt(),
        durationMs: (map['duration_ms'] as num).toInt(),
        fileSize: (map['file_size'] as num? ?? 0).toInt(),
        thumbnailPath: map['thumbnail_path'] as String?,
        lastWatchedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['last_watched_at'] as num).toInt(),
        ),
      );
}
