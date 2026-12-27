import 'package:fushi_engine/media/video/subtitle/subtitle_line_normalizer.dart';
import 'package:fushi_audio/fushi_audio_core.dart' show SubtitleMarkup;
import 'package:test/test.dart';

void main() {
  group('normalizeSubtitleLines (reflowWithDialogueBreaks)', () {
    test('collapses English artificial line wrap into single space', () {
      final NormalizedSubtitleLines result = normalizeSubtitleLines(
        'just\nJapanese',
        mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
      );
      expect(result.plainText, 'just Japanese');
      expect(result.lineBreakGraphemes, isEmpty);
      expect(subtitleMarkupForLineBreaks(result), isNull);
    });

    test(
      'avoids duplicate spaces when line already has trailing/leading space',
      () {
        final NormalizedSubtitleLines result = normalizeSubtitleLines(
          'people \n learning',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        );
        expect(result.plainText, 'people learning');
        expect(result.lineBreakGraphemes, isEmpty);
      },
    );

    test('handles blank lines and CRLF / CR / Unicode line separators', () {
      expect(
        normalizeSubtitleLines(
          'a\n\nb\r\nc\rd\u2028e\u2029f',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        ).plainText,
        'a b c d e f',
      );
      final NormalizedSubtitleLines onlyBreaks = normalizeSubtitleLines(
        '\n\r\n  \n',
        mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
      );
      expect(onlyBreaks.plainText, isEmpty);
      expect(onlyBreaks.lineBreakGraphemes, isEmpty);
    });

    test('preserves explicit dialogue speaker-change breaks', () {
      for (final String marker in <String>['-', '–', '—', '―', '>>']) {
        final NormalizedSubtitleLines result = normalizeSubtitleLines(
          '$marker A\n$marker B',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        );
        final int expectedBreak = '$marker A'.length;
        expect(result.plainText, '$marker A $marker B');
        expect(result.lineBreakGraphemes, <int>[expectedBreak]);
        final SubtitleMarkup? markup = subtitleMarkupForLineBreaks(result);
        expect(markup, isNotNull);
        expect(markup!.plainText, result.plainText);
        expect(markup.lineBreakGraphemes, <int>[expectedBreak]);
      }
    });

    test(
      'reflows continuation inside dialogue while keeping speaker break',
      () {
        final NormalizedSubtitleLines result = normalizeSubtitleLines(
          '- Hello my\nfriend\n- Hi',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        );
        expect(result.plainText, '- Hello my friend - Hi');
        expect(result.lineBreakGraphemes, <int>[17]);
      },
    );

    test('does not treat negative number or hyphenated line as dialogue', () {
      final NormalizedSubtitleLines result = normalizeSubtitleLines(
        'temperature is\n-5 degrees',
        mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
      );
      expect(result.plainText, 'temperature is -5 degrees');
      expect(result.lineBreakGraphemes, isEmpty);
    });

    test(
      'omits space between CJK/kana characters without inter-word spaces',
      () {
        expect(
          normalizeSubtitleLines(
            '日本語\nテスト',
            mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
          ).plainText,
          '日本語テスト',
        );
        expect(
          normalizeSubtitleLines(
            '「こんにちは」\n元気ですか',
            mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
          ).plainText,
          '「こんにちは」元気ですか',
        );
      },
    );

    test('keeps space on mixed CJK + Latin boundaries', () {
      expect(
        normalizeSubtitleLines(
          'Hello\n日本語',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        ).plainText,
        'Hello 日本語',
      );
      expect(
        normalizeSubtitleLines(
          '日本語\nworld',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        ).plainText,
        '日本語 world',
      );
    });

    test('keeps space between Korean Hangul words', () {
      expect(
        normalizeSubtitleLines(
          '안녕하세요\n반갑습니다',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        ).plainText,
        '안녕하세요 반갑습니다',
      );
    });

    test(
      'counts grapheme indices properly with emoji before dialogue break',
      () {
        final NormalizedSubtitleLines result = normalizeSubtitleLines(
          '👍A\n- B',
          mode: SubtitleNewlineMode.reflowWithDialogueBreaks,
        );
        expect(result.plainText, '👍A - B');
        expect(result.lineBreakGraphemes, <int>[2]);
      },
    );
  });

  group('normalizeSubtitleLines (preserveAllBreaks)', () {
    test('preserves all non-empty line breaks with SrtParser contract', () {
      final NormalizedSubtitleLines ja = normalizeSubtitleLines(
        'こんにちは\r\n世界',
        mode: SubtitleNewlineMode.preserveAllBreaks,
      );
      expect(ja.plainText, 'こんにちは 世界');
      expect(ja.lineBreakGraphemes, <int>[5]);

      final NormalizedSubtitleLines en = normalizeSubtitleLines(
        'Line 1\n\nLine 2',
        mode: SubtitleNewlineMode.preserveAllBreaks,
      );
      expect(en.plainText, 'Line 1 Line 2');
      expect(en.lineBreakGraphemes, <int>[6]);
    });

    test('single line returns empty breaks and null markup', () {
      final NormalizedSubtitleLines result = normalizeSubtitleLines(
        '  Single line  ',
        mode: SubtitleNewlineMode.preserveAllBreaks,
      );
      expect(result.plainText, 'Single line');
      expect(result.lineBreakGraphemes, isEmpty);
      expect(subtitleMarkupForLineBreaks(result), isNull);
    });
  });
}
