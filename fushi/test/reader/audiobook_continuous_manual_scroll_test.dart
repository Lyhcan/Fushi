import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../helpers/node_runtime.dart';

void main() {
  final String scripts = File(
    'lib/src/reader/reader_pagination_scripts.dart',
  ).readAsStringSync();
  final String bridge = File(
    'lib/src/media/audiobook/audiobook_bridge.dart',
  ).readAsStringSync();
  final String seamless = File(
    'lib/src/reader/reader_seamless_chapters_script.dart',
  ).readAsStringSync();

  final NodeTestRuntime runtime = NodeTestRuntime.probe();

  test(
    'JS bridge & scripts cache chapter media, quiet happy-path logs, and skip '
    'highlight progress',
    () {
      expect(bridge, contains('window.__fushiGetChapterMediaNodes'));
      expect(bridge, contains('window.__fushiInvalidateMediaCache'));
      expect(bridge, contains('window.__fushiSkipHighlightProgress=true'));
      expect(
        seamless,
        contains('window.__fushiInvalidateMediaCache'),
        reason: 'seamless promotion must invalidate chapter media cache',
      );
      expect(
        scripts,
        contains('window.__fushiSentenceAudioVerboseLog === true'),
      );
      expect(scripts, contains('window.__fushiSkipHighlightProgress !== true'));
    },
  );

  test(
    'continuous manual scroll shield suppresses Follow Audio without blocking '
    'rapid consecutive cues (Extra Shield #1)',
    () async {
      if (runtime.skipReason != null) {
        markTestSkipped(runtime.skipReason!);
        return;
      }

      // Extract media cache + __fushiImageBetween from audiobook_bridge.dart.
      final int mediaStart = bridge.indexOf(
        'window.__fushiChapterMediaNodes =',
      );
      final int mediaEnd = bridge.indexOf(
        'window.__fushiRevealBlurredBetween',
        mediaStart,
      );
      expect(mediaStart, isNonNegative);
      expect(mediaEnd, greaterThan(mediaStart));
      final String mediaSnippet = bridge.substring(mediaStart, mediaEnd);

      // Extract continuous methods + scroll listener IIFEs.
      final int shellStart = scripts.indexOf(
        'static String continuousShellSource(',
      );
      final int methodsStart = scripts.indexOf(
        '_isManualScrollActive: function',
        shellStart,
      );
      final int methodsEnd = scripts.indexOf(
        'revealElement: function',
        methodsStart,
      );
      expect(methodsStart, isNonNegative);
      expect(methodsEnd, greaterThan(methodsStart));
      final String methodsSnippet = scripts.substring(methodsStart, methodsEnd);

      final int listenerStart = scripts.indexOf(
        'window.fushiReader.__selectionViewportScroll',
        shellStart,
      );
      final int iifeStart = scripts.lastIndexOf('(function()', listenerStart);
      final int iifeEnd = scripts.indexOf(
        r'$kSeamlessChaptersInstallJs',
        iifeStart,
      );
      expect(iifeStart, isNonNegative);
      expect(iifeEnd, greaterThan(iifeStart));
      final String listenersSnippet = scripts.substring(iifeStart, iifeEnd);

      final NodeHarnessResult res = await runNodeHarness(
        runtime.node!,
        'test/reader/audiobook_continuous_manual_scroll_harness.mjs',
        <String, String>{
          'mediaSnippet': mediaSnippet,
          'methodsSnippet': methodsSnippet,
          'listenersSnippet': listenersSnippet,
        },
        timeout: const Duration(seconds: 20),
      );
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      expect(
        res.stdout,
        contains('PASS continuous manual scroll + media cache'),
      );
    },
  );
}
