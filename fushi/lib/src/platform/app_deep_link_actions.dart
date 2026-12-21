import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fushi/src/anki/source_review_navigation.dart';
import 'package:fushi/src/media/collections/book_continue.dart'
    show mergeMangaChapterReadRecency;
import 'package:fushi/src/media/media_item.dart';
import 'package:fushi/src/media/media_source.dart';
import 'package:fushi/src/media/privacy/media_visibility.dart';
import 'package:fushi/src/media/sources/manga_fushi_source.dart';
import 'package:fushi/src/media/sources/reader_fushi_source.dart';
import 'package:fushi/src/media/video/stremio/stremio_last_video.dart';
import 'package:fushi/src/models/app_model.dart';
import 'package:fushi/src/models/subtab_domain.dart';
import 'package:fushi/src/pages/implementations/dashboard_continue_logic.dart';
import 'package:fushi/src/pages/implementations/home_video_page.dart'
    show openLocalVideoBook;
import 'package:fushi/src/platform/app_deep_link.dart';
import 'package:fushi_core/fushi_core.dart';
import 'package:fushi_engine/media/video/video_book_repository.dart';
import 'package:fushi_engine/stats/stat_facts.dart';
import 'package:material_ui/material_ui.dart';

/// Guards the brief async gap between `_resolveLastVideo` and `Navigator.push`
/// for local videos so rapid double-triggers do not push duplicate players.
String? _launchingLocalVideoUid;

/// Winner selector for `video/last` comparing local and Stremio timestamps.
enum LastVideoWinner { local, stremio, none }

/// Pure comparator picking the more recently watched video source.
LastVideoWinner pickLastVideoCandidate({
  required int? localRecentMs,
  required int? stremioUpdatedMs,
}) {
  if (localRecentMs == null && stremioUpdatedMs == null) {
    return LastVideoWinner.none;
  }
  if (localRecentMs == null) return LastVideoWinner.stremio;
  if (stremioUpdatedMs == null) return LastVideoWinner.local;
  return stremioUpdatedMs > localRecentMs
      ? LastVideoWinner.stremio
      : LastVideoWinner.local;
}

/// Resolves the target for `reader/last`, `manga/last`, or `video/last`.
Future<ResolvedResumeTarget?> resolveAppDeepLinkResume(
  WidgetRef ref,
  AppModel appModel,
  AppDeepLinkResumeKind kind,
) async {
  return switch (kind) {
    AppDeepLinkResumeKind.book => _resolveLastBookOrManga(
      ref,
      appModel,
      mangaOnly: false,
    ),
    AppDeepLinkResumeKind.manga => _resolveLastBookOrManga(
      ref,
      appModel,
      mangaOnly: true,
    ),
    AppDeepLinkResumeKind.video => _resolveLastVideo(appModel),
  };
}

/// Pure selector for `reader/last` and `manga/last` over direct DB snapshots.
@visibleForTesting
MediaItem? pickLastBookOrMangaItem({
  required List<MediaItem> books,
  required Map<String, int> lastReadByUid,
  required Map<String, String> uidByKey,
  required Set<String> completed,
  required MediaVisibility lockVisibility,
  required bool mangaOnly,
}) {
  MediaItem? best;
  int bestScore = -1;
  bool bestInProgress = false;

  for (final MediaItem item in books) {
    final bool isManga =
        item.mediaSourceIdentifier == MangaFushiSource.kUniqueKey;
    if (isManga != mangaOnly) continue;

    final String? srtUid = ReaderFushiSource.parseSrtBookUid(
      item.mediaIdentifier,
    );
    if (srtUid != null && lockVisibility.hidesSrtBook(srtUid)) continue;
    final String? bookKey = ReaderFushiSource.parseBookKey(
      item.mediaIdentifier,
    );
    if (bookKey != null && lockVisibility.hidesBook(bookKey)) continue;

    final String lookupKey = bookKey ?? item.mediaIdentifier;
    final int lastRead = lastReadByUid[uidByKey[lookupKey] ?? lookupKey] ?? 0;
    final bool inProgress = isDashboardContinueBook(item, completed);
    if (lastRead <= 0 && !inProgress) continue;

    final bool better =
        best == null ||
        lastRead > bestScore ||
        (lastRead == bestScore && inProgress && !bestInProgress);
    if (better) {
      best = item;
      bestScore = lastRead;
      bestInProgress = inProgress;
    }
  }
  return best;
}

Future<ResolvedResumeTarget?> _resolveLastBookOrManga(
  WidgetRef ref,
  AppModel appModel, {
  required bool mangaOnly,
}) async {
  // Query Drift directly instead of StreamProvider-backed FutureProviders so
  // cold starts outside the Books/Manga tab never hang (BUG-5332).
  final FushiDatabase db = appModel.database;
  final List<MediaItem> books = await ReaderFushiSource.instance.getBooksFromDb(
    appModel: appModel,
  );
  final List<ReaderPositionRow> positionRows = await db.getAllReaderPositions();
  final Map<String, Map<String, MangaChapterStateRow>> chapterStates = await db
      .getAllMangaChapterStatesByBook();
  final Map<String, int> lastReadByUid = mergeMangaChapterReadRecency(
    readerPositionUpdatedAt: <String, int>{
      for (final ReaderPositionRow r in positionRows) r.bookUid: r.updatedAt,
    },
    chapterStates: <({String bookUid, int? readAt})>[
      for (final Map<String, MangaChapterStateRow> book in chapterStates.values)
        for (final MangaChapterStateRow s in book.values)
          (bookUid: s.bookUid, readAt: s.readAt),
    ],
  );
  final List<EpubBookMeta> metas = await db.getEpubBookMetas();
  final Map<String, String> uidByKey = <String, String>{
    for (final EpubBookMeta r in metas)
      if (r.uid.isNotEmpty) r.bookKey: r.uid,
  };
  final Set<String> completed = await db.getCompletedEpubBookKeys();
  final MediaVisibility lockVisibility = await MediaVisibility.load(db);

  final MediaItem? best = pickLastBookOrMangaItem(
    books: books,
    lastReadByUid: lastReadByUid,
    uidByKey: uidByKey,
    completed: completed,
    lockVisibility: lockVisibility,
    mangaOnly: mangaOnly,
  );

  if (best == null) return null;
  final MediaItem target = best;
  final bool alreadyOpen =
      appModel.isMediaOpen &&
      appModel.currentMediaItem?.mediaIdentifier == target.mediaIdentifier;

  return ResolvedResumeTarget(
    isAlreadyOpen: alreadyOpen,
    open: () => appModel.openMedia(
      ref: ref,
      mediaSource: target.getMediaSource(appModel: appModel),
      item: target,
    ),
  );
}

Future<ResolvedResumeTarget?> _resolveLastVideo(AppModel appModel) async {
  final FushiDatabase db = appModel.database;
  final VideoBookRepository repo = VideoBookRepository(db);
  final MediaVisibility lockVisibility = await MediaVisibility.load(db);

  // Local video candidate (fast DB query).
  final List<VideoBookRow> videos = await repo.listForShelf();
  final StatFacts facts = await loadStatFacts(db, activityLimit: 0);
  final Map<String, int> watchAt = <String, int>{};
  for (final StatFact w in facts.dailyVideos) {
    if (w.mediaKey.isEmpty) continue;
    if (w.lastActiveMs > (watchAt[w.mediaKey] ?? 0)) {
      watchAt[w.mediaKey] = w.lastActiveMs;
    }
  }

  VideoBookRow? bestLocal;
  int bestLocalRecentMs = -1;
  bool bestLocalInProgress = false;
  for (final VideoBookRow v in videos) {
    if (lockVisibility.hidesVideo(v.bookUid)) continue;
    final int activeMs = watchAt[v.bookUid] ?? 0;
    final bool inProgress = v.lastPositionMs > 0 && v.completedAt == null;
    if (!inProgress && activeMs <= 0) continue;
    final int recentMs = activeMs > 0 ? activeMs : (v.importedAt ?? 0);
    final bool better =
        bestLocal == null ||
        (inProgress && !bestLocalInProgress) ||
        (inProgress == bestLocalInProgress && recentMs > bestLocalRecentMs);
    if (better) {
      bestLocal = v;
      bestLocalRecentMs = recentMs;
      bestLocalInProgress = inProgress;
    }
  }

  // Stremio candidate (initializes session with timeout; may sync when signed in).
  final StremioLastVideoCandidate? stremio =
      await loadLastStremioVideoCandidate(appModel);

  final LastVideoWinner winner = pickLastVideoCandidate(
    localRecentMs: bestLocal == null ? null : bestLocalRecentMs,
    stremioUpdatedMs: stremio?.updatedAtMs,
  );

  final ExternalMediaNavigation nav = ExternalMediaNavigation.instance;
  switch (winner) {
    case LastVideoWinner.none:
      return null;
    case LastVideoWinner.stremio:
      final StremioLastVideoCandidate target = stremio!;
      return ResolvedResumeTarget(
        isAlreadyOpen:
            target.isDetailOpen ||
            nav.activeRemoteVideoId == target.playerVideoId,
        fallbackSubtabToken: kSubtabGroupStremio,
        prepareForeground: target.prepareForeground,
        open: () async {
          final BuildContext? context = appModel.navigatorKey.currentContext;
          if (context == null || !context.mounted) return;
          await target.open(context, appModel);
        },
      );
    case LastVideoWinner.local:
      final VideoBookRow target = bestLocal!;
      return ResolvedResumeTarget(
        isAlreadyOpen:
            nav.activeVideoUid == target.bookUid ||
            _launchingLocalVideoUid == target.bookUid,
        open: () async {
          final BuildContext? context = appModel.navigatorKey.currentContext;
          if (context == null || !context.mounted) return;
          _launchingLocalVideoUid = target.bookUid;
          try {
            final Map<String, ({int collectionId, int sortIndex})> membership =
                await db.getLocalPrimaryCollectionMembership();
            if (!context.mounted) return;
            await openLocalVideoBook(
              context: context,
              repo: repo,
              bookUid: target.bookUid,
              playlistCollectionId:
                  membership[MediaKind.video.compositeKey(target.bookUid)]
                      ?.collectionId,
            );
          } finally {
            if (_launchingLocalVideoUid == target.bookUid) {
              _launchingLocalVideoUid = null;
            }
          }
        },
      );
  }
}
