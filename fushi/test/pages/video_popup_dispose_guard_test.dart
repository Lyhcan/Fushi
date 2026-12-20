import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/pages/implementations/dictionary_popup_controller.dart';
import 'package:fushi/src/shortcuts/dictionary_popup_gamepad.dart';

import 'video_fushi_page_source_corpus.dart';

void main() {
  test(
    'M4-A: VideoFushiPage.dispose() calls _popup.dispose() after _popup.clear()',
    () {
      final String src = readVideoFushiSource();
      final int disposeStart = src.indexOf('void dispose() {');
      expect(disposeStart, greaterThanOrEqualTo(0));
      final int clearIdx = src.indexOf('_popup.clear();', disposeStart);
      final int popupDisposeIdx = src.indexOf(
        '_popup.dispose();',
        disposeStart,
      );
      expect(clearIdx, greaterThan(disposeStart));
      expect(
        popupDisposeIdx,
        greaterThan(clearIdx),
        reason:
            'VideoFushiPage.dispose() must dispose _popup right after clear()',
      );
    },
  );

  test(
    'M4-A: DictionaryPopupController.dispose() unregisters gamepad hooks',
    () {
      DictionaryPopupGamepadRegistry.debugClear();
      final DictionaryPopupController c = DictionaryPopupController(
        lowMemory: false,
      );
      expect(DictionaryPopupGamepadRegistry.debugDepth, 1);
      c.dispose();
      expect(DictionaryPopupGamepadRegistry.debugDepth, 0);
    },
  );
}
