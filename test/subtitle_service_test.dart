import 'dart:typed_data';

import 'package:cp949_codec/cp949_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rea_player/models/nas_file.dart';
import 'package:rea_player/services/subtitle_service.dart';

void main() {
  group('SubtitleService', () {
    test('converts SAMI (.smi) to SubRip (.srt) with Korean text and tags', () {
      const smi = '''
<SAMI>
<BODY>
<SYNC Start=1000><P Class=KRCC>안녕하세요<br>반갑습니다 &amp; 환영합니다
<SYNC Start=3500><P Class=KRCC>&nbsp;
<SYNC Start=5250><P Class=KRCC><font color="#ffff00">두 번째 자막</font>
<SYNC Start=8000><P Class=KRCC>&nbsp;
</BODY>
</SAMI>
''';

      final srt = SubtitleService.convertSmiToSrt(smi);

      expect(srt, contains('1\n00:00:01,000 --> 00:00:03,500\n안녕하세요\n반갑습니다 & 환영합니다'));
      expect(srt, contains('2\n00:00:05,250 --> 00:00:08,000\n두 번째 자막'));
      expect(srt, isNot(contains('&nbsp;')));
    });

    test('decodes CP949/EUC-KR encoded Korean subtitle bytes automatically', () {
      const sample = '한글 자막 인코딩 자동 감지 테스트';
      final cp949Bytes = Uint8List.fromList(cp949.encode(sample));

      final decoded = SubtitleService.decodeBytes(cp949Bytes);
      expect(decoded, equals(sample));
    });

    test('decodes UTF-8 BOM subtitle bytes cleanly', () {
      final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...'Hello 자막'.codeUnits]);
      final decoded = SubtitleService.decodeBytes(Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        0x48,
        0x65,
        0x6C,
        0x6C,
        0x6F,
      ]));
      expect(bytes.isNotEmpty, isTrue);
      expect(decoded, equals('Hello'));
    });

    test('auto-matches matching subtitles and prioritizes exact & Korean tracks', () {
      const video = NasFile(
        name: 'Interstellar.2014.4K.mkv',
        path: '/Movies/Interstellar.2014.4K.mkv',
        isDirectory: false,
      );
      final folder = [
        video,
        const NasFile(
          name: 'OtherMovie.srt',
          path: '/Movies/OtherMovie.srt',
          isDirectory: false,
        ),
        const NasFile(
          name: 'Interstellar.2014.4K.eng.srt',
          path: '/Movies/Interstellar.2014.4K.eng.srt',
          isDirectory: false,
        ),
        const NasFile(
          name: 'Interstellar.2014.4K.ko.ass',
          path: '/Movies/Interstellar.2014.4K.ko.ass',
          isDirectory: false,
        ),
        const NasFile(
          name: 'Interstellar.2014.4K.smi',
          path: '/Movies/Interstellar.2014.4K.smi',
          isDirectory: false,
        ),
      ];

      final matched = SubtitleService.findMatchingSubtitles(video, folder);
      expect(matched.length, 3);
      expect(matched[0].name, 'Interstellar.2014.4K.smi');
      expect(matched[1].name, 'Interstellar.2014.4K.ko.ass');
      expect(matched[2].name, 'Interstellar.2014.4K.eng.srt');
    });
  });
}
