import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/reader/reader_progress_state.dart';

void main() {
  group('ReaderProgressState notifications', () {
    test(
      'skips sub-step notifications during active continuous scroll with thin edge line, flushes exact on idle',
      () {
        final ReaderProgressState state = ReaderProgressState();
        addTearDown(state.dispose);

        int notifications = 0;
        state.addListener(() => notifications++);

        // Initial load: exact notification fires.
        state.currentChars = 1000;
        state.totalChars = 100000;
        state.notifyProgressUpdated(
          notifyExact: true,
          hasVisibleProgressUi: true,
        );
        expect(notifications, 1);

        // Sub-step deltas (< 0.2% of 100,000 = < 200 chars) do not trigger rebuilds,
        // yet exact values are retained in state.
        state.currentChars = 1050;
        state.notifyProgressUpdated(
          notifyExact: false,
          hasVisibleProgressUi: true,
        );
        expect(notifications, 1);
        expect(state.currentChars, 1050);

        // Crossing >= 0.2% step fires once.
        state.currentChars = 1250;
        state.notifyProgressUpdated(
          notifyExact: false,
          hasVisibleProgressUi: true,
        );
        expect(notifications, 2);

        // Sub-step after step, then scroll stops -> flushExactIfPending fires once.
        state.currentChars = 1290;
        state.notifyProgressUpdated(
          notifyExact: false,
          hasVisibleProgressUi: true,
        );
        expect(notifications, 2);

        state.flushExactIfPending();
        expect(notifications, 3);
        state.flushExactIfPending();
        expect(notifications, 3);
      },
    );

    test(
      'suppresses notifications when progress UI is hidden and flushes when revealed',
      () {
        final ReaderProgressState state = ReaderProgressState();
        addTearDown(state.dispose);

        int notifications = 0;
        state.addListener(() => notifications++);

        state.currentChars = 500;
        state.totalChars = 10000;
        state.notifyProgressUpdated(
          notifyExact: true,
          hasVisibleProgressUi: false,
        );
        expect(notifications, 0);
        expect(state.currentChars, 500);

        state.flushExactIfPending();
        expect(notifications, 1);
      },
    );

    test(
      'always notifies on exact updates (chrome open / paginated / trailing)',
      () {
        final ReaderProgressState state = ReaderProgressState();
        addTearDown(state.dispose);

        int notifications = 0;
        state.addListener(() => notifications++);

        state.currentChars = 1000;
        state.totalChars = 100000;
        state.notifyProgressUpdated(
          notifyExact: true,
          hasVisibleProgressUi: true,
        );
        state.currentChars = 1005;
        state.notifyProgressUpdated(
          notifyExact: true,
          hasVisibleProgressUi: true,
        );
        expect(notifications, 2);
      },
    );
  });
}
