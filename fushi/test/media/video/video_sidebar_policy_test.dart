import 'package:fushi/src/media/video/video_sidebar_policy.dart';
import 'package:test/test.dart';

class _FakeTimerQueue {
  final List<_ScheduledEntry> _entries = <_ScheduledEntry>[];

  int get activeCount => _entries.where((e) => !e.cancelled && !e.fired).length;

  Duration? get latestDelay => _entries.isEmpty ? null : _entries.last.delay;

  VideoSidebarCancelTimer schedule(Duration delay, void Function() onFire) {
    final _ScheduledEntry entry = _ScheduledEntry(delay: delay, onFire: onFire);
    _entries.add(entry);
    return () => entry.cancelled = true;
  }

  void fireLatest() {
    final _ScheduledEntry entry = _entries.lastWhere(
      (e) => !e.cancelled && !e.fired,
    );
    entry.fired = true;
    entry.onFire();
  }
}

class _ScheduledEntry {
  _ScheduledEntry({required this.delay, required this.onFire});

  final Duration delay;
  final void Function() onFire;
  bool cancelled = false;
  bool fired = false;
}

void main() {
  group('VideoSidebarSide & VideoSidebarDefaultTab', () {
    test('storage parsing defaults safely to right and subtitles', () {
      expect(videoSidebarSideFromStorage(null), VideoSidebarSide.right);
      expect(videoSidebarSideFromStorage('invalid'), VideoSidebarSide.right);
      expect(videoSidebarSideFromStorage('right'), VideoSidebarSide.right);
      expect(videoSidebarSideFromStorage('left'), VideoSidebarSide.left);

      expect(
        videoSidebarDefaultTabFromStorage(null),
        VideoSidebarDefaultTab.subtitles,
      );
      expect(
        videoSidebarDefaultTabFromStorage('bogus'),
        VideoSidebarDefaultTab.subtitles,
      );
      expect(
        videoSidebarDefaultTabFromStorage('subtitles'),
        VideoSidebarDefaultTab.subtitles,
      );
      expect(
        videoSidebarDefaultTabFromStorage('last_used'),
        VideoSidebarDefaultTab.lastUsed,
      );
    });

    test(
      'normalizeVideoSidebarAutoReturnSeconds handles presets & invalid',
      () {
        expect(normalizeVideoSidebarAutoReturnSeconds(0), 0);
        expect(normalizeVideoSidebarAutoReturnSeconds(3), 3);
        expect(normalizeVideoSidebarAutoReturnSeconds(5), 5);
        expect(normalizeVideoSidebarAutoReturnSeconds(8), 8);
        expect(normalizeVideoSidebarAutoReturnSeconds(15), 15);
        expect(
          normalizeVideoSidebarAutoReturnSeconds(-10),
          kDefaultVideoSidebarAutoReturnSeconds,
        );
        expect(normalizeVideoSidebarAutoReturnSeconds(2), 3);
        expect(normalizeVideoSidebarAutoReturnSeconds(4), 5);
        expect(normalizeVideoSidebarAutoReturnSeconds(7), 8);
        expect(normalizeVideoSidebarAutoReturnSeconds(20), 15);
      },
    );

    test('resolveDefaultSidebarTabName respects lastUsed and falls back', () {
      expect(
        resolveDefaultSidebarTabName(
          mode: VideoSidebarDefaultTab.subtitles,
          lastTabName: 'comments',
          availableTabNames: const <String>['subtitles', 'comments', 'chat'],
        ),
        'subtitles',
      );
      expect(
        resolveDefaultSidebarTabName(
          mode: VideoSidebarDefaultTab.lastUsed,
          lastTabName: 'comments',
          availableTabNames: const <String>['subtitles', 'comments', 'chat'],
        ),
        'comments',
      );
      expect(
        resolveDefaultSidebarTabName(
          mode: VideoSidebarDefaultTab.lastUsed,
          lastTabName: 'chat',
          availableTabNames: const <String>['subtitles'],
        ),
        'subtitles',
      );
      expect(
        resolveDefaultSidebarTabName(
          mode: VideoSidebarDefaultTab.lastUsed,
          lastTabName: null,
          availableTabNames: const <String>[],
        ),
        'subtitles',
      );
    });
  });

  group('VideoSidebarSwipePhysics', () {
    test('outwardDelta mirrors sign cleanly for right vs left', () {
      expect(
        VideoSidebarSwipePhysics.outwardDelta(12, VideoSidebarSide.right),
        12,
      );
      expect(
        VideoSidebarSwipePhysics.outwardDelta(-12, VideoSidebarSide.right),
        -12,
      );
      expect(
        VideoSidebarSwipePhysics.outwardDelta(-12, VideoSidebarSide.left),
        12,
      );
      expect(
        VideoSidebarSwipePhysics.outwardDelta(12, VideoSidebarSide.left),
        -12,
      );
    });

    test('isInOuterSystemEdge respects minimum 16dp and larger insets', () {
      expect(
        VideoSidebarSwipePhysics.isInOuterSystemEdge(
          globalX: 990,
          screenWidth: 1000,
          side: VideoSidebarSide.right,
          outerSystemEdgeInset: 0,
        ),
        isTrue,
      );
      expect(
        VideoSidebarSwipePhysics.isInOuterSystemEdge(
          globalX: 970,
          screenWidth: 1000,
          side: VideoSidebarSide.right,
          outerSystemEdgeInset: 0,
        ),
        isFalse,
      );
      expect(
        VideoSidebarSwipePhysics.isInOuterSystemEdge(
          globalX: 970,
          screenWidth: 1000,
          side: VideoSidebarSide.right,
          outerSystemEdgeInset: 36,
        ),
        isTrue,
      );
      expect(
        VideoSidebarSwipePhysics.isInOuterSystemEdge(
          globalX: 10,
          screenWidth: 1000,
          side: VideoSidebarSide.left,
          outerSystemEdgeInset: 0,
        ),
        isTrue,
      );
      expect(
        VideoSidebarSwipePhysics.isInOuterSystemEdge(
          globalX: 40,
          screenWidth: 1000,
          side: VideoSidebarSide.left,
          outerSystemEdgeInset: 32,
        ),
        isFalse,
      );
    });

    test(
      'dismiss thresholds match distance/velocity & resize over-drag rules',
      () {
        expect(
          VideoSidebarSwipePhysics.shouldDismissByDrag(
            dismissedFraction: 0.35,
            outwardVelocityDpPerSec: 100,
          ),
          isFalse,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByDrag(
            dismissedFraction: 0.36,
            outwardVelocityDpPerSec: 0,
          ),
          isTrue,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByDrag(
            dismissedFraction: 0.08,
            outwardVelocityDpPerSec: 380,
          ),
          isTrue,
        );

        expect(
          VideoSidebarSwipePhysics.shouldDismissByResizeOverdrag(
            overdragDp: 63,
            outwardVelocityDpPerSec: 0,
            isTouch: true,
          ),
          isFalse,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByResizeOverdrag(
            overdragDp: 64,
            outwardVelocityDpPerSec: 0,
            isTouch: true,
          ),
          isTrue,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByResizeOverdrag(
            overdragDp: 80,
            outwardVelocityDpPerSec: 0,
            isTouch: false,
          ),
          isFalse,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByResizeOverdrag(
            overdragDp: 96,
            outwardVelocityDpPerSec: 0,
            isTouch: false,
          ),
          isTrue,
        );
        expect(
          VideoSidebarSwipePhysics.shouldDismissByResizeOverdrag(
            overdragDp: 10,
            outwardVelocityDpPerSec: 400,
            isTouch: false,
          ),
          isTrue,
        );
      },
    );
  });

  group('VideoSidebarAutoReturnController', () {
    const VideoSidebarAutoReturnGuards kActiveGuards =
        VideoSidebarAutoReturnGuards(
          autoScrollEnabled: true,
          autoReturnSeconds: 5,
          isPlaying: true,
        );

    test(
      'manual scroll pauses following, shows pill, and returns on timer',
      () {
        final _FakeTimerQueue queue = _FakeTimerQueue();
        int returns = 0;
        int changes = 0;
        final VideoSidebarAutoReturnController controller =
            VideoSidebarAutoReturnController(
              initialGuards: kActiveGuards,
              scheduleTimer: queue.schedule,
              onReturnToCurrent: () => returns++,
              onChanged: () => changes++,
            );
        addTearDown(controller.dispose);

        expect(controller.isFollowing, isTrue);
        expect(controller.showBackToCurrentPill, isFalse);

        controller.onManualScrollActivity();
        expect(controller.isManualPaused, isTrue);
        expect(controller.showBackToCurrentPill, isTrue);
        expect(queue.activeCount, 1);
        expect(queue.latestDelay, const Duration(seconds: 5));
        expect(changes, 1);

        queue.fireLatest();
        expect(controller.isFollowing, isTrue);
        expect(controller.showBackToCurrentPill, isFalse);
        expect(returns, 1);
      },
    );

    test('every suspension guard cancels timer and restarts cleanly', () {
      final List<VideoSidebarAutoReturnGuards> blockingStates =
          <VideoSidebarAutoReturnGuards>[
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 0,
              isPlaying: true,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: false,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              lookupOpen: true,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              searchOpen: true,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              isSubtitlesTabActive: false,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              isAllFilter: false,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              userTouchingList: true,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              rowMenuOrEditOpen: true,
            ),
            const VideoSidebarAutoReturnGuards(
              autoScrollEnabled: true,
              autoReturnSeconds: 5,
              isPlaying: true,
              gamepadBrowsing: true,
            ),
          ];

      for (final VideoSidebarAutoReturnGuards blocking in blockingStates) {
        final _FakeTimerQueue queue = _FakeTimerQueue();
        int returns = 0;
        final VideoSidebarAutoReturnController controller =
            VideoSidebarAutoReturnController(
              initialGuards: kActiveGuards,
              scheduleTimer: queue.schedule,
              onReturnToCurrent: () => returns++,
            );
        controller.onManualScrollActivity();
        expect(queue.activeCount, 1);

        controller.updateGuards(blocking);
        expect(queue.activeCount, 0);
        expect(controller.isManualPaused, isTrue);

        // Clearing the guard starts a brand-new full timer (does not fire early).
        controller.updateGuards(kActiveGuards);
        if (blocking.autoReturnSeconds == 0) {
          expect(queue.activeCount, 1);
        } else {
          expect(queue.activeCount, 1);
        }
        expect(returns, 0);

        queue.fireLatest();
        expect(returns, 1);
        controller.dispose();
      }
    });

    test(
      'autoScrollEnabled == false keeps auto-return inactive and pill hidden',
      () {
        final _FakeTimerQueue queue = _FakeTimerQueue();
        int returns = 0;
        final VideoSidebarAutoReturnController controller =
            VideoSidebarAutoReturnController(
              initialGuards: const VideoSidebarAutoReturnGuards(
                autoScrollEnabled: false,
                autoReturnSeconds: 5,
                isPlaying: true,
              ),
              scheduleTimer: queue.schedule,
              onReturnToCurrent: () => returns++,
            );
        addTearDown(controller.dispose);

        controller.onManualScrollActivity();
        expect(controller.showBackToCurrentPill, isFalse);
        expect(queue.activeCount, 0);
        expect(returns, 0);

        // Disabling auto-scroll while paused immediately hides pill and cancels timer.
        controller.updateGuards(kActiveGuards);
        controller.onManualScrollActivity();
        expect(controller.showBackToCurrentPill, isTrue);
        expect(queue.activeCount, 1);

        controller.updateGuards(
          const VideoSidebarAutoReturnGuards(
            autoScrollEnabled: false,
            autoReturnSeconds: 5,
            isPlaying: true,
          ),
        );
        expect(controller.showBackToCurrentPill, isFalse);
        expect(queue.activeCount, 0);
      },
    );

    test(
      'onUserSeekTap resumes following immediately without calling return callback',
      () {
        final _FakeTimerQueue queue = _FakeTimerQueue();
        int returns = 0;
        final VideoSidebarAutoReturnController controller =
            VideoSidebarAutoReturnController(
              initialGuards: kActiveGuards,
              scheduleTimer: queue.schedule,
              onReturnToCurrent: () => returns++,
            );
        addTearDown(controller.dispose);

        controller.onManualScrollActivity();
        expect(controller.isManualPaused, isTrue);
        expect(controller.showBackToCurrentPill, isTrue);
        expect(queue.activeCount, 1);

        controller.onUserSeekTap();
        expect(controller.isFollowing, isTrue);
        expect(controller.showBackToCurrentPill, isFalse);
        expect(queue.activeCount, 0);
        expect(returns, 0);
      },
    );

    test('returnNow hides pill, cancels timer, and invokes callback', () {
      final _FakeTimerQueue queue = _FakeTimerQueue();
      int returns = 0;
      final VideoSidebarAutoReturnController controller =
          VideoSidebarAutoReturnController(
            initialGuards: kActiveGuards,
            scheduleTimer: queue.schedule,
            onReturnToCurrent: () => returns++,
          );
      addTearDown(controller.dispose);

      controller.onManualScrollActivity();
      controller.returnNow();
      expect(controller.isFollowing, isTrue);
      expect(controller.showBackToCurrentPill, isFalse);
      expect(queue.activeCount, 0);
      expect(returns, 1);
    });
  });
}
