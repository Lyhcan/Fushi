import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/video/video_swipe_lookup_tokens.dart';

void main() {
  group('buildSwipeLookupTokens — English & space-delimited scripts', () {
    test('skips spaces and punctuation cleanly while keeping contractions', () {
      const String sentence = "Wait, don't go! He's at home... 'hello'?";
      final List<SwipeLookupToken> tokens = buildSwipeLookupTokens(
        sentence,
        dictMatchedUnits: (_) => 0,
      );
      expect(tokens.map((SwipeLookupToken t) => t.text).toList(), <String>[
        'Wait',
        "don't",
        'go',
        "He's",
        'at',
        'home',
        'hello',
      ]);
      // Ensure curly apostrophe U+2019 is preserved inside contractions too.
      final List<SwipeLookupToken> curly = buildSwipeLookupTokens(
        'I\u2019ll be at o\u2019clock.',
        dictMatchedUnits: (_) => 0,
      );
      expect(curly.map((SwipeLookupToken t) => t.text).toList(), <String>[
        'I\u2019ll',
        'be',
        'at',
        'o\u2019clock',
      ]);
    });

    test(
      'hyphenated compounds stay whole iff dictionary matches the compound',
      () {
        const String sentence = 'A pineapple-less pie!';
        // Without dictionary compound match: split cleanly and skip '-'.
        final List<SwipeLookupToken> split = buildSwipeLookupTokens(
          sentence,
          dictMatchedUnits: (_) => 0,
        );
        expect(split.map((SwipeLookupToken t) => t.text).toList(), <String>[
          'A',
          'pineapple',
          'less',
          'pie',
        ]);

        // With dictionary match covering "pineapple-less": keep as 1 token.
        final List<SwipeLookupToken> merged = buildSwipeLookupTokens(
          sentence,
          dictMatchedUnits: (String probe) =>
              probe.startsWith('pineapple-less') ? 'pineapple-less'.length : 0,
        );
        expect(merged.map((SwipeLookupToken t) => t.text).toList(), <String>[
          'A',
          'pineapple-less',
          'pie',
        ]);
      },
    );

    test('numbers and alphanumeric tokens stay intact', () {
      final List<SwipeLookupToken> tokens = buildSwipeLookupTokens(
        'Cost: 1,000 or 3.14 at 12:30 (24/7) in the 90s.',
        dictMatchedUnits: (_) => 0,
      );
      expect(tokens.map((SwipeLookupToken t) => t.text).toList(), <String>[
        'Cost',
        '1,000',
        'or',
        '3.14',
        'at',
        '12:30',
        '24/7',
        'in',
        'the',
        '90s',
      ]);
    });

    test('empty and punctuation-only sentences return empty list', () {
      expect(buildSwipeLookupTokens(''), isEmpty);
      expect(buildSwipeLookupTokens('   ...!? ♪♫ 「」'), isEmpty);
      expect(hasSwipeLookupableText('   ...!? ♪♫'), isFalse);
      expect(hasSwipeLookupableText("don't"), isTrue);
    });
  });

  group('buildSwipeLookupTokens — CJK & mixed sentences', () {
    test('delegates CJK runs to sweep tokenizer and drops punctuation', () {
      const String sentence = '「私は学生です！」';
      final List<SwipeLookupToken> tokens = buildSwipeLookupTokens(
        sentence,
        cjkTokenize: (String run) => run == '私は学生です'
            ? const <String>['私', 'は', '学生', 'です']
            : <String>[run],
        dictMatchedUnits: (_) => 0,
      );
      expect(tokens.map((SwipeLookupToken t) => t.text).toList(), <String>[
        '私',
        'は',
        '学生',
        'です',
      ]);
      // Grapheme indices match the original sentence including leading '「'.
      expect(
        tokens.map((SwipeLookupToken t) => t.graphemeStart).toList(),
        <int>[1, 2, 3, 5],
      );
    });

    test('handles mixed English + Japanese seamlessly in order', () {
      const String sentence = "Wait, これって don't worry だよ!";
      final List<SwipeLookupToken> tokens = buildSwipeLookupTokens(
        sentence,
        cjkTokenize: (String run) => switch (run) {
          'これって' => const <String>['これ', 'って'],
          'だよ' => const <String>['だ', 'よ'],
          _ => <String>[run],
        },
        dictMatchedUnits: (_) => 0,
      );
      expect(tokens.map((SwipeLookupToken t) => t.text).toList(), <String>[
        'Wait',
        'これ',
        'って',
        "don't",
        'worry',
        'だ',
        'よ',
      ]);
    });
  });
}
