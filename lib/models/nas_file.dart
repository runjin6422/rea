import 'package:path/path.dart' as p;

enum NasMediaType {
  directory,
  video,
  subtitle,
  audio,
  other,
}

class NasFile {
  final String name;
  final String path;
  final bool isDirectory;
  final int size;
  final DateTime? modifiedAt;

  const NasFile({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size = 0,
    this.modifiedAt,
  });

  static const Set<String> videoExtensions = {
    '.mp4',
    '.mkv',
    '.avi',
    '.mov',
    '.wmv',
    '.flv',
    '.webm',
    '.m4v',
    '.ts',
    '.m2ts',
    '.mts',
    '.mpg',
    '.mpeg',
    '.vob',
    '.ogv',
    '.3gp',
    '.asf',
    '.rmvb',
    '.divx',
    '.hevc',
    '.iso',
  };

  static const Set<String> subtitleExtensions = {
    '.srt',
    '.smi',
    '.sami',
    '.ass',
    '.ssa',
    '.vtt',
    '.sub',
  };

  static const Set<String> audioExtensions = {
    '.mp3',
    '.flac',
    '.aac',
    '.wav',
    '.m4a',
    '.ogg',
    '.opus',
    '.wma',
  };

  String get extension =>
      isDirectory ? '' : p.extension(name).toLowerCase();

  String get baseNameWithoutExtension =>
      isDirectory ? name : p.basenameWithoutExtension(name);

  NasMediaType get mediaType {
    if (isDirectory) return NasMediaType.directory;
    final ext = extension;
    if (videoExtensions.contains(ext)) return NasMediaType.video;
    if (subtitleExtensions.contains(ext)) return NasMediaType.subtitle;
    if (audioExtensions.contains(ext)) return NasMediaType.audio;
    return NasMediaType.other;
  }

  bool get isVideo => mediaType == NasMediaType.video;
  bool get isSubtitle => mediaType == NasMediaType.subtitle;

  String get codecBadge {
    if (isDirectory) return 'FOLDER';
    final ext = extension.replaceFirst('.', '').toUpperCase();
    return ext.isEmpty ? 'FILE' : ext;
  }

  String get formattedSize {
    if (isDirectory) return '폴더';
    if (size <= 0) return '-';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double value = size.toDouble();
    int idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024;
      idx++;
    }
    final decimals = idx >= 2 ? 1 : 0;
    return '${value.toStringAsFixed(decimals)} ${units[idx]}';
  }
}
