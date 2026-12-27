import 'dart:io';

import 'package:test/test.dart';

void main() {
  String read(String path) => File(path).readAsStringSync();

  test('Fix 1: _highlightAndShowPopup supports skipWebViewHighlight safely', () {
    final String lookup = read(
      'lib/src/pages/implementations/reader_fushi/lookup.part.dart',
    );
    expect(lookup, contains('bool skipWebViewHighlight = false'));
    expect(
      lookup,
      contains(
        'if (skipWebViewHighlight || highlightCount <= 0 || surface == null) return;',
      ),
    );
    final String page = read(
      'lib/src/pages/implementations/reader_fushi_page.dart',
    );
    expect(page, contains('skipWebViewHighlight: skipWebViewHighlight'));
  });

  test(
    'Fix 2: _lookupSectionIndex and SRT mining branch use cue section index',
    () {
      final String ab = read(
        'lib/src/pages/implementations/reader_fushi/audiobook.part.dart',
      );
      final int getterIdx = ab.indexOf('int get _lookupSectionIndex');
      expect(getterIdx, isNonNegative);
      final String getterBody = ab.substring(getterIdx, getterIdx + 260);
      expect(getterBody, contains('if (_lookupCue != null)'));
      expect(getterBody, isNot(contains('_lyricsMode && _lookupCue')));

      final int miningIdx = ab.indexOf(
        'List<AudioCue> _sentenceAudioMiningCues',
      );
      expect(miningIdx, isNonNegative);
      final String miningBody = ab.substring(miningIdx, miningIdx + 420);
      expect(miningBody, contains('final int chapter = _lookupSectionIndex;'));
    },
  );

  test('Fix 3: onSetSentenceContextToDraft routes cue-context EPUB lookups', () {
    final String page = read(
      'lib/src/pages/implementations/reader_fushi_page.dart',
    );
    final int fnIdx = page.indexOf(
      'Future<int> onSetSentenceContextToDraft(int prevCount, int nextCount) async {',
    );
    expect(fnIdx, isNonNegative);
    final String body = page.substring(fnIdx, fnIdx + 600);
    final int lyricsIdx = body.indexOf('if (_lyricsMode) {');
    final int cueIdx = body.indexOf(
      'if (_lookupFromCueContext && _lookupCue != null) {',
    );
    final int ctrlIdx = body.indexOf(
      'final InAppWebViewController? controller',
    );
    expect(lyricsIdx, isNonNegative);
    expect(cueIdx, greaterThan(lyricsIdx));
    expect(ctrlIdx, greaterThan(cueIdx));

    final String swipe = read(
      'lib/src/pages/implementations/reader_fushi/swipe_lookup.part.dart',
    );
    expect(swipe, contains('ctrl?.allBookCuesSnapshot'));
    expect(swipe, contains('cueContextDraftSentences('));
    expect(swipe, contains('c.globalMsOfCue(cue)'));
    expect(swipe, contains('c.globalPosition.inMilliseconds'));
    expect(swipe, contains('c.skipToCue('));
  });

  test('Fix 4: popupVerticalWriting supports forceHorizontalAnchor', () {
    final String page = read(
      'lib/src/pages/implementations/reader_fushi_page.dart',
    );
    expect(page, contains('bool forceHorizontalAnchor = false'));
    expect(page, contains('if (forceHorizontalAnchor) return false;'));
    expect(
      page,
      contains('forceHorizontalAnchor: _popupForceHorizontalAnchor'),
    );
  });

  test('Static layer gate clears across all exits', () {
    final String swipe = read(
      'lib/src/pages/implementations/reader_fushi/swipe_lookup.part.dart',
    );
    expect(swipe, contains('void _syncGestureOsdStaticLayer()'));
    expect(swipe, contains('setPopupBodyGestureOsdStaticLayer(active)'));

    expect(
      read('lib/src/pages/implementations/reader_fushi/lyrics.part.dart'),
      contains('_clearReaderSwipeLookupOverlay();'),
    );
    expect(
      read('lib/src/pages/implementations/reader_fushi/navigation.part.dart'),
      contains('_clearReaderSwipeLookupOverlay(clearJs: false);'),
    );
    final String page = read(
      'lib/src/pages/implementations/reader_fushi_page.dart',
    );
    expect(page, contains('_clearReaderSwipeLookupOverlay(clearJs: false);'));
  });
}
