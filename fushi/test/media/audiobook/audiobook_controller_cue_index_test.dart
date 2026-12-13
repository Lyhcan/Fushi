import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fushi/src/media/audiobook/audiobook_controller.dart';
import 'package:fushi_audio/fushi_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AudioCue makeCue({
    required int id,
    required int startMs,
    required int endMs,
    int fileIndex = 0,
  }) => AudioCue()
    ..id = id
    ..bookKey = 'book'
    ..chapterHref = 'ch$fileIndex'
    ..sentenceIndex = id
    ..textFragmentId = 'cue-$id'
    ..text = 'Sentence $id'
    ..startMs = startMs
    ..endMs = endMs
    ..audioFileIndex = fileIndex;

  Audiobook ab() => Audiobook()
    ..bookKey = 'book'
    ..audioPaths = const <String>[]
    ..audioRoot = null
    ..alignmentFormat = 'srt'
    ..alignmentPath = '';

  File makeFile(String name) {
    final File f = File('${Directory.systemTemp.path}/$name');
    if (!f.existsSync()) f.writeAsBytesSync(const <int>[0]);
    addTearDown(() {
      if (f.existsSync()) f.deleteSync();
    });
    return f;
  }

  _FakePlatform installPlatform() {
    const MethodChannel ch = MethodChannel('com.ryanheise.audio_session');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (_) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, null);
    });
    final _FakePlatform plat = _FakePlatform();
    final JustAudioPlatform prev = JustAudioPlatform.instance;
    JustAudioPlatform.instance = plat;
    addTearDown(() => JustAudioPlatform.instance = prev);
    return plat;
  }

  test(
    'monotonic per-file index matches linear scan across forward ticks, seeks, '
    'gaps, boundaries, and chapter switches (Extra Shield #3)',
    () async {
      installPlatform();
      final AudiobookPlayerController c = AudiobookPlayerController();
      addTearDown(c.dispose);

      // Build 300 cues across 3 audio files with gaps (every 1000ms for 800ms).
      final List<AudioCue> cues = <AudioCue>[
        for (int fileIdx = 0; fileIdx < 3; fileIdx++)
          for (int i = 0; i < 100; i++)
            makeCue(
              id: fileIdx * 100 + i,
              fileIndex: fileIdx,
              startMs: 500 + i * 1000,
              endMs: 1300 + i * 1000,
            ),
      ];
      c.setAllBookCues(cues);

      // Test forward sequential sweep (O(1) fast path + gap transitions).
      for (int fileIdx = 0; fileIdx < 3; fileIdx++) {
        for (int ms = 0; ms <= 101000; ms += 250) {
          final int fast = c.debugResolveAllBookIndexForTesting(fileIdx, ms);
          final int slow = AudiobookPlayerController.debugAllBookIndexAtSlow(
            cues: cues,
            audioFileIndex: fileIdx,
            effectiveMs: ms,
          );
          expect(fast, slow, reason: 'forward file=$fileIdx ms=$ms');
        }
      }

      // Test backward seeks, boundary exact hits (startMs, endMs, endMs-1), and missing file.
      final List<int> probes = <int>[
        0,
        499,
        500,
        1299,
        1300,
        1499,
        1500,
        50499,
        50500,
        51300,
        99500,
        100299,
        100300,
        25000,
        1000,
      ];
      for (final int ms in probes) {
        for (final int fileIdx in <int>[2, 0, 1, 99]) {
          final int fast = c.debugResolveAllBookIndexForTesting(fileIdx, ms);
          final int slow = AudiobookPlayerController.debugAllBookIndexAtSlow(
            cues: cues,
            audioFileIndex: fileIdx,
            effectiveMs: ms,
          );
          expect(fast, slow, reason: 'probe file=$fileIdx ms=$ms');
        }
      }

      // Empty cue list parity.
      c.setAllBookCues(const <AudioCue>[]);
      expect(c.debugResolveAllBookIndexForTesting(0, 1000), -1);
    },
  );

  test(
    'non-monotonic or overlapping external cues safely fall back to linear parity '
    '(Extra Shield #3)',
    () async {
      installPlatform();
      final AudiobookPlayerController c = AudiobookPlayerController();
      addTearDown(c.dispose);

      // Overlapping & slightly out-of-order external cues.
      final List<AudioCue> cues = <AudioCue>[
        makeCue(id: 1, startMs: 1000, endMs: 2500, fileIndex: 0),
        makeCue(id: 2, startMs: 2000, endMs: 3500, fileIndex: 0),
        makeCue(id: 3, startMs: 1800, endMs: 2200, fileIndex: 0),
        makeCue(id: 4, startMs: 4000, endMs: 5000, fileIndex: 0),
      ];
      c.setAllBookCues(cues);

      for (int ms = 0; ms <= 5500; ms += 100) {
        final int fast = c.debugResolveAllBookIndexForTesting(0, ms);
        final int slow = AudiobookPlayerController.debugAllBookIndexAtSlow(
          cues: cues,
          audioFileIndex: 0,
          effectiveMs: ms,
        );
        expect(fast, slow, reason: 'non-monotonic ms=$ms');
      }
    },
  );

  test(
    'periodic position writes use 3s bucket while pause and flush remain immediate',
    () async {
      final _FakePlatform plat = installPlatform();
      final AudiobookPlayerController c = AudiobookPlayerController();
      addTearDown(c.dispose);

      await c.load(
        audiobook: ab(),
        audioFiles: <File>[makeFile('fushi-cue-index-write.mp3')],
        initialPositionMs: 0,
      );
      final List<int> writes = <int>[];
      c.onPositionWrite = (String uid, int ms) async => writes.add(ms);

      c.setChapterCues(<AudioCue>[
        for (int s = 0; s < 8; s++)
          makeCue(id: s, startMs: s * 1000, endMs: s * 1000 + 900),
      ]);

      await c.play();
      // Bucket-0 write may have happened on initial setChapterCues; ensure >=1 write in bucket 0.
      plat.player!.emit(100, ProcessingStateMessage.ready, playing: true);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      final int afterBucket0 = writes.length;
      expect(afterBucket0, greaterThanOrEqualTo(1));

      // Cross 1s and 2s within bucket 0 -> must NOT add periodic DB writes.
      plat.player!.emit(1000, ProcessingStateMessage.ready, playing: true);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      plat.player!.emit(2000, ProcessingStateMessage.ready, playing: true);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(
        writes.length,
        afterBucket0,
        reason: 'positions inside first 3s bucket must not write every second',
      );

      // Cross 3s -> bucket 1 -> writes once!
      plat.player!.emit(3100, ProcessingStateMessage.ready, playing: true);
      await Future<void>.delayed(const Duration(milliseconds: 180));
      expect(writes.length, afterBucket0 + 1);

      // Pause inside same 3s bucket must STILL write immediately.
      await c.pause();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(writes.length, afterBucket0 + 2);

      // flushPosition inside same 3s bucket must STILL write immediately.
      await c.flushPosition();
      expect(writes.length, afterBucket0 + 3);
    },
  );
}

class _FakePlatform extends JustAudioPlatform {
  _FakeAudioPlayerPlatform? player;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    player = _FakeAudioPlayerPlatform(request.id);
    return player!;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async {
    return DisposeAllPlayersResponse();
  }
}

class _FakeAudioPlayerPlatform extends AudioPlayerPlatform {
  _FakeAudioPlayerPlatform(super.id);

  final StreamController<PlaybackEventMessage> _events =
      StreamController<PlaybackEventMessage>.broadcast();

  void emit(
    int positionMs,
    ProcessingStateMessage state, {
    required bool playing,
  }) {
    if (_events.isClosed) return;
    _events.add(
      PlaybackEventMessage(
        processingState: state,
        updateTime: DateTime.now(),
        updatePosition: Duration(milliseconds: positionMs),
        bufferedPosition: Duration(milliseconds: positionMs),
        duration: const Duration(seconds: 100),
        icyMetadata: null,
        currentIndex: 0,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    emit(
      request.initialPosition?.inMilliseconds ?? 0,
      ProcessingStateMessage.ready,
      playing: false,
    );
    return LoadResponse(duration: const Duration(seconds: 100));
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();
  @override
  Future<PlayResponse> play(PlayRequest request) async => PlayResponse();
  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    emit(
      request.position?.inMilliseconds ?? 0,
      ProcessingStateMessage.ready,
      playing: false,
    );
    return SeekResponse();
  }

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();
  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();
  @override
  Future<SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse>
  setCanUseNetworkResourcesForLiveStreamingWhilePaused(
    SetCanUseNetworkResourcesForLiveStreamingWhilePausedRequest request,
  ) async => SetCanUseNetworkResourcesForLiveStreamingWhilePausedResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetPreferredPeakBitRateResponse> setPreferredPeakBitRate(
    SetPreferredPeakBitRateRequest request,
  ) async => SetPreferredPeakBitRateResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetWebCrossOriginResponse> setWebCrossOrigin(
    SetWebCrossOriginRequest request,
  ) async => SetWebCrossOriginResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    if (!_events.isClosed) await _events.close();
    return DisposeResponse();
  }
}
