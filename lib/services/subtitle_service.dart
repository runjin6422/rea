import 'dart:convert';
import 'dart:typed_data';

import 'package:charset/charset.dart';
import 'package:cp949_codec/cp949_codec.dart';

import '../models/nas_file.dart';
import 'nas/nas_client.dart';

class LoadedExternalSubtitle {
  final String id;
  final String fileName;
  final String title;
  final String? language;
  final String content;

  const LoadedExternalSubtitle({
    required this.id,
    required this.fileName,
    required this.title,
    this.language,
    required this.content,
  });
}

class SubtitleService {
  /// Automatically decodes raw subtitle bytes across UTF-8 BOM, UTF-16 LE/BE,
  /// strict UTF-8, and Korean CP949 / EUC-KR fallback.
  static String decodeBytes(Uint8List bytes) {
    if (bytes.isEmpty) return '';

    // UTF-8 BOM
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }

    // UTF-16 LE BOM
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return utf16.decode(bytes);
    }

    // UTF-16 BE BOM
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return utf16.decode(bytes);
    }

    // Try strict UTF-8 first
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      // Fall back to CP949 (superset of EUC-KR) for legacy Korean .smi / .srt files
      try {
        return cp949.decode(bytes);
      } catch (_) {
        return latin1.decode(bytes, allowInvalid: true);
      }
    }
  }

  /// Finds external subtitle files in [folderFiles] that belong to [videoFile].
  static List<NasFile> findMatchingSubtitles(
    NasFile videoFile,
    List<NasFile> folderFiles,
  ) {
    final videoBase = videoFile.baseNameWithoutExtension.toLowerCase();
    final matched = <NasFile>[];

    for (final file in folderFiles) {
      if (!file.isSubtitle) continue;
      final subBase = file.baseNameWithoutExtension.toLowerCase();
      if (subBase == videoBase ||
          subBase.startsWith('$videoBase.') ||
          subBase.startsWith('${videoBase}_') ||
          subBase.startsWith('$videoBase-')) {
        matched.add(file);
      }
    }

    matched.sort((a, b) {
      final aExact = a.baseNameWithoutExtension.toLowerCase() == videoBase;
      final bExact = b.baseNameWithoutExtension.toLowerCase() == videoBase;
      if (aExact != bExact) return aExact ? -1 : 1;

      final aKo = _looksKorean(a.name);
      final bKo = _looksKorean(b.name);
      if (aKo != bKo) return aKo ? -1 : 1;

      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    return matched;
  }

  static bool _looksKorean(String name) {
    final lower = name.toLowerCase();
    return lower.contains('.ko.') ||
        lower.contains('.kor.') ||
        lower.contains('_ko.') ||
        lower.contains('한글') ||
        lower.contains('한국어');
  }

  static String? guessLanguage(String fileName) {
    final lower = fileName.toLowerCase();
    if (_looksKorean(lower)) return 'ko';
    if (lower.contains('.en.') || lower.contains('.eng.')) return 'en';
    if (lower.contains('.ja.') || lower.contains('.jpn.')) return 'ja';
    if (lower.contains('.zh.') || lower.contains('.chi.')) return 'zh';
    return null;
  }

  /// Downloads and converts an external NAS subtitle file (`.srt`, `.smi`, `.ass`, `.ssa`, `.vtt`).
  static Future<LoadedExternalSubtitle> loadFromNas({
    required NasClient client,
    required NasFile subtitleFile,
  }) async {
    final bytes = await client.readBytes(subtitleFile.path);
    final rawText = decodeBytes(bytes);
    final ext = subtitleFile.extension;

    final normalizedContent = (ext == '.smi' || ext == '.sami')
        ? convertSmiToSrt(rawText)
        : rawText;

    return LoadedExternalSubtitle(
      id: 'ext::${subtitleFile.path}',
      fileName: subtitleFile.name,
      title: subtitleFile.name,
      language: guessLanguage(subtitleFile.name),
      content: normalizedContent,
    );
  }

  /// Converts Korean/standard SAMI (`.smi`) subtitle text into standard SubRip (`.srt`).
  static String convertSmiToSrt(String smiContent) {
    final syncPattern = RegExp(
      r'<sync\s+[^>]*start\s*=\s*"?(\d+)"?[^>]*>',
      caseSensitive: false,
    );
    final matches = syncPattern.allMatches(smiContent).toList();
    if (matches.isEmpty) return smiContent;

    final rawCues = <({int startMs, String text})>[];
    for (var i = 0; i < matches.length; i++) {
      final current = matches[i];
      final startMs = int.tryParse(current.group(1) ?? '');
      if (startMs == null) continue;

      final bodyStart = current.end;
      final bodyEnd =
          (i + 1 < matches.length) ? matches[i + 1].start : smiContent.length;
      final segment = smiContent.substring(bodyStart, bodyEnd);
      final cleaned = _cleanSmiSegment(segment);
      rawCues.add((startMs: startMs, text: cleaned));
    }

    final buffer = StringBuffer();
    int index = 1;

    for (var i = 0; i < rawCues.length; i++) {
      final cue = rawCues[i];
      if (cue.text.isEmpty) continue;

      final startMs = cue.startMs;
      int endMs;
      if (i + 1 < rawCues.length && rawCues[i + 1].startMs > startMs) {
        endMs = rawCues[i + 1].startMs;
        // Clamp very long gaps if no closing empty sync was present.
        if (endMs - startMs > 12000) {
          endMs = startMs + 6000;
        }
      } else {
        endMs = startMs + 4000;
      }

      buffer.writeln(index++);
      buffer.writeln('${_formatSrtTime(startMs)} --> ${_formatSrtTime(endMs)}');
      buffer.writeln(cue.text);
      buffer.writeln();
    }

    return buffer.toString();
  }

  static String _cleanSmiSegment(String segment) {
    // Cut trailing </body> or </sami> if present.
    var text = segment.replaceAll(
      RegExp(r'</?(body|sami|html)[^>]*>', caseSensitive: false),
      '',
    );
    // Replace <br> variants with newline.
    text = text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    // Remove HTML comments and style/head blocks.
    text = text.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    // Strip remaining HTML/SAMI tags (<p>, <font>, <i>, etc.).
    text = text.replaceAll(RegExp(r'<[^>]+>'), '');
    // Decode HTML entities.
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&NBSP;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");

    text = text.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code != null ? String.fromCharCode(code) : '';
    });

    final lines = text
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();

    return lines.join('\n').trim();
  }

  static String _formatSrtTime(int totalMs) {
    final safeMs = totalMs < 0 ? 0 : totalMs;
    final hours = safeMs ~/ 3600000;
    final minutes = (safeMs % 3600000) ~/ 60000;
    final seconds = (safeMs % 60000) ~/ 1000;
    final millis = safeMs % 1000;
    return '${hours.toString().padLeft(2, '0')}:'
        '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')},'
        '${millis.toString().padLeft(3, '0')}';
  }
}
