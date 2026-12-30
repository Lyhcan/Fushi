import 'package:flutter_test/flutter_test.dart';
import '../helpers/source_guard.dart';
import 'video_fushi_page_source_corpus.dart';

/// Source guard: the subtitle jump list runs through the unified push-aside
/// sidebar (`_activeSidebarTab` -> `_unifiedSidePanel` -> `VideoPushAsideRow`),
/// never through the overlay `_VideoSidePanelKind` system (TODO-314 / BUG-256 /
/// TODO-636 / TODO-637 / BUG-1501).
void main() {
  late String src;
  setUpAll(() {
    src = readVideoFushiSource();
  });

  test(
    '字幕列表枚举已从 overlay side-panel 系统移除（subtitleList 不再是 _VideoSidePanelKind）',
    () {
      final int enumStart = src.indexOf('enum _VideoSidePanelKind {');
      expect(enumStart, greaterThan(-1), reason: '应有 _VideoSidePanelKind 枚举');
      final int enumEnd = src.indexOf('}', enumStart);
      final String enumBody = src.substring(enumStart, enumEnd);
      expect(
        enumBody.contains('subtitleList'),
        isFalse,
        reason: 'subtitleList 已改 push-aside，不应再是 overlay 面板 kind',
      );
    },
  );

  test('_toggleSubtitleJumpList 驱动 unified push-aside sidebar，不走 overlay', () {
    final String body = maskComments(
      methodBody(src, 'void _toggleSubtitleJumpList()'),
    );
    expect(
      body.contains('_openSidebarTab('),
      isTrue,
      reason: '打开字幕侧栏应经 _openSidebarTab（驱动 _activeSidebarTab push-aside）',
    );
    expect(
      body.contains('_showVideoSidePanel(_VideoSidePanelKind.subtitleList'),
      isFalse,
      reason: '不应再经 overlay side-panel 系统开字幕列表',
    );
  });

  test('侧栏与浮层互斥：开 push-aside 侧栏先关浮层，开浮层关 push-aside 侧栏', () {
    final String openBody = maskComments(
      methodBody(src, 'void _openSidebarTab('),
    );
    expect(
      openBody.contains('_hideVideoSidePanel()'),
      isTrue,
      reason: '开 push-aside 侧栏前应关掉打开的浮层',
    );
    final String showBody = maskComments(
      methodBody(src, 'void _showVideoSidePanel('),
    );
    expect(
      showBody.contains('_activeSidebarTab.value = null'),
      isTrue,
      reason: '开任何浮层都应关掉 push-aside 侧栏',
    );
  });

  test('TODO-637 non-blocking sidebar: video area has NO opaque barrier '
      '(restores picture-subtitle lookup, TODO-636)', () {
    final String body = methodBody(src, 'Widget _videoWithSubtitlePanel(');
    final String code = maskComments(body);
    final int episodeGate = code.indexOf('if (episodeVisible)');
    expect(
      episodeGate,
      greaterThan(-1),
      reason: '选集横轨 barrier 必须由 episodeVisible 门控（BUG-1501）',
    );
    expect(
      code.substring(0, episodeGate).contains('HitTestBehavior.opaque'),
      isFalse,
      reason:
          'video area must not have an opaque barrier '
          '(it would eat the picture-subtitle lookup gesture, TODO-636)',
    );
    expect(
      'HitTestBehavior.opaque'.allMatches(code).length,
      1,
      reason: '本函数只允许存在选集横轨那一个 barrier',
    );
    expect(
      code.contains("'video-episode-dismiss-barrier'"),
      isTrue,
      reason: '那唯一一个 barrier 必须就是选集横轨的点外关闭面（BUG-1501）',
    );
    expect(
      RegExp(
        r'_unifiedSidePanel\(\s*controller,\s*_activeSidebarTab\.value,\s*'
        r'(?:_webMode \? _wrapWebVideoSurface\(video\) : video|video),?\s*\)',
      ).hasMatch(code),
      isTrue,
      reason:
          'layout should delegate to _unifiedSidePanel with _activeSidebarTab',
    );
    final String unifiedPanel = maskComments(
      methodBody(src, 'Widget _unifiedSidePanel('),
    );
    expect(
      unifiedPanel.contains('HitTestBehavior.opaque'),
      isFalse,
      reason: '统一侧栏推挤行不得在画面上叠 opaque barrier（TODO-636）',
    );
  });

  test('删除了 overlay 版 _buildSubtitleListSidePanel（已无 overlay 路径）', () {
    expect(
      src.contains('Widget _buildSubtitleListSidePanel('),
      isFalse,
      reason: 'overlay 版字幕列表面板构造器应随 push-aside 改造删除',
    );
  });

  group('TODO-637 close-path parity: all close paths funnel through '
      '_closeSidebar', () {
    test('_closeSidebar 含全部三项关闭副作用（隐藏侧栏 + 唤回控制条 + 归还焦点）', () {
      final String body = maskComments(methodBody(src, 'void _closeSidebar()'));
      expect(
        body.contains('_activeSidebarTab.value = null'),
        isTrue,
        reason: '关闭应隐藏 push-aside 侧栏',
      );
      expect(
        body.contains('_pokeControlsVisible()'),
        isTrue,
        reason: '关闭应唤回控制条',
      );
      expect(
        body.contains(
          '_focusOwnership.reclaim(FocusReclaimCause.overlayClosed)',
        ),
        isTrue,
        reason: '关闭应把焦点归还视频',
      );
    });

    test(
      'VideoSidebarHost 的 onClose 与 _closeSubtitleJumpList 都经 _closeSidebar',
      () {
        expect(
          src.contains('onClose: _closeSidebar'),
          isTrue,
          reason: 'VideoSidebarHost 的 onClose 应直接复用 _closeSidebar',
        );
        final String closeSub = maskComments(
          methodBody(src, 'void _closeSubtitleJumpList()'),
        );
        expect(
          closeSub.contains('_closeSidebar()'),
          isTrue,
          reason: '_closeSubtitleJumpList 应委托给 _closeSidebar',
        );
      },
    );

    test(
      '_toggleSubtitleJumpList 的关闭分支经 _closeSubtitleJumpList / _closeSidebar',
      () {
        final String body = maskComments(
          methodBody(src, 'void _toggleSubtitleJumpList()'),
        );
        expect(
          body.contains('_closeSubtitleJumpList()') &&
              body.contains('_closeSidebar()'),
          isTrue,
          reason: 'toggle 的关闭分支应统一走单一真相源',
        );
      },
    );
  });
}
