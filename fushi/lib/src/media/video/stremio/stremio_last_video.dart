/// Encapsulates "resume last Stremio video" inside `lib/src/media/video/stremio/`
/// so `StremioSessionHub` and `package:fushi_stremio` never leak outside this
/// directory (enforced by `test/build/ios_store_compliance_guard_test.dart`).
library;

import 'dart:async';

import 'package:fushi/src/media/video/stremio/stremio_dev_page.dart'
    show openStremioCore;
import 'package:fushi/src/media/video/stremio/stremio_gate.dart';
import 'package:fushi/src/media/video/stremio/stremio_media_detail_page.dart';
import 'package:fushi/src/media/video/stremio/stremio_session_hub.dart';
import 'package:fushi/src/media/video/stremio/stremio_video_client.dart'
    show stremioPlayerVideoId;
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/utils/adaptive/adaptive_widgets.dart'
    show adaptivePageRoute;
import 'package:fushi_stremio/fushi_stremio.dart';
import 'package:material_ui/material_ui.dart';

/// Resume metadata for the most recently watched Stremio library entry.
final class StremioLastVideoCandidate {
  const StremioLastVideoCandidate({
    required this.updatedAtMs,
    required this.playerVideoId,
    required this.isDetailOpen,
    required this.prepareForeground,
    required this.open,
  });

  final int updatedAtMs;

  /// Matches `VideoFushiPage._effectiveRemoteInfo?.id` for exact idempotency.
  final String playerVideoId;

  /// True when a `StremioMediaDetailPage` for [playerVideoId] is already open.
  final bool isDetailOpen;

  /// Acquires a balanced foreground route guard on `StremioSessionHub` so the
  /// browse tab does not start/cancel shelves while transitioning to the title.
  final VoidCallback Function() prepareForeground;

  /// Opens the title detail page configured to resume immediately.
  final Future<void> Function(BuildContext context, AppModel appModel) open;
}

/// Looks up the most recently watched Stremio library entry after ensuring
/// the session is initialized. When signed in, `ensureInitialized` restores
/// vault state and syncs addons/library over the network within [initTimeout].
///
/// Returns `null` when gated off (iOS or `FUSHI_STREMIO` unset), when the core
/// cannot initialize in time, or when there is no resumable library entry.
Future<StremioLastVideoCandidate?> loadLastStremioVideoCandidate(
  AppModel appModel, {
  Duration initTimeout = const Duration(seconds: 8),
}) async {
  if (!isStremioSourcesAvailable) return null;
  final StremioSessionHub hub = StremioSessionHub.instance;
  if (!hub.initialized) {
    try {
      await hub
          .ensureInitialized(appModel, openStremioCore)
          .timeout(initTimeout);
    } on Object {
      return null;
    }
  }
  final StremioClient? client = hub.client;
  if (!hub.initialized || client == null) return null;

  LibraryEntry? best;
  for (final LibraryEntry entry in client.library) {
    if (!entry.continueWatching && entry.positionMs <= 0) continue;
    if (best == null || entry.updatedAtMs > best.updatedAtMs) {
      best = entry;
    }
  }
  if (best == null) return null;
  final LibraryEntry target = best;
  final String? videoId = target.videoId;
  final String playerId = videoId != null && videoId.isNotEmpty
      ? stremioPlayerVideoId(target.item.type, videoId)
      : stremioPlayerVideoId(target.item.type, target.item.id);

  return StremioLastVideoCandidate(
    updatedAtMs: target.updatedAtMs,
    playerVideoId: playerId,
    isDetailOpen: hub.isDetailOpenFor(playerId),
    prepareForeground: () {
      hub.beginForegroundRoute();
      bool ended = false;
      return () {
        if (ended) return;
        ended = true;
        hub.endForegroundRoute();
      };
    },
    open: (BuildContext context, AppModel model) async {
      if (!context.mounted) return;
      final VoidCallback clearDetail = hub.registerActiveDetailVideo(playerId);
      try {
        await Navigator.of(context).push<void>(
          adaptivePageRoute<void>(
            context: context,
            builder: (BuildContext ctx) => StremioMediaDetailPage(
              client: client,
              item: target.item,
              appModel: model,
              initialVideo: videoId == null || videoId.isEmpty
                  ? null
                  : StremioVideo(id: videoId, title: ''),
              openPickerOnLoad: true,
              sourceMemory: hub.sourceMemory,
              prefs: hub.prefs,
              autoPickEnabled: hub.prefs?.autoPickLastProvider ?? false,
              onPlaybackEnded: () =>
                  hub.syncIfAutoSyncDue(forceAfterPlayback: true),
            ),
          ),
        );
      } finally {
        clearDetail();
      }
    },
  );
}
