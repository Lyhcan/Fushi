/// Pure libmpv `track-list` JSON parsing, audio track auto-selection (avoiding
/// commentary / audio-description tracks), normalized `alang` generation, and
/// clean human-readable audio track labels.
///
/// Pure Dart (no Flutter or widget imports) so every rule is unit-testable.
library;

import 'dart:convert';

import 'package:fushi/src/media/video/stremio/stremio_subtitle_tracks.dart';

/// Parsed entry from libmpv's `track-list` JSON property (or synthesized from
/// `media_kit`'s `Tracks` state when JSON is unavailable).
final class MpvTrackInfo {
  const MpvTrackInfo({
    required this.id,
    required this.type,
    this.lang,
    this.title,
    this.codec,
    this.isDefault = false,
    this.isForced = false,
    this.isHearingImpaired = false,
    this.isVisualImpaired = false,
    this.isExternal = false,
    this.isImage = false,
    this.selected = false,
    this.channels,
    this.channelLayout,
    this.containerOrdinal,
  });

  /// String form matching `media_kit`'s `AudioTrack.id` / `SubtitleTrack.id`.
  final String id;

  /// `'audio'`, `'sub'`, or `'video'`.
  final String type;
  final String? lang;
  final String? title;
  final String? codec;
  final bool isDefault;
  final bool isForced;
  final bool isHearingImpaired;
  final bool isVisualImpaired;
  final bool isExternal;
  final bool isImage;
  final bool selected;
  final int? channels;
  final String? channelLayout;

  /// 0-based demux order among non-external tracks of the same [type].
  final int? containerOrdinal;

  bool get isGraphicSubtitle =>
      type == 'sub' && isGraphicSubtitleCodec(codec, isImage: isImage);

  bool get isTextSubtitle => type == 'sub' && !isGraphicSubtitle;

  MpvTrackInfo copyWith({int? containerOrdinal}) => MpvTrackInfo(
    id: id,
    type: type,
    lang: lang,
    title: title,
    codec: codec,
    isDefault: isDefault,
    isForced: isForced,
    isHearingImpaired: isHearingImpaired,
    isVisualImpaired: isVisualImpaired,
    isExternal: isExternal,
    isImage: isImage,
    selected: selected,
    channels: channels,
    channelLayout: channelLayout,
    containerOrdinal: containerOrdinal ?? this.containerOrdinal,
  );
}

/// True when a subtitle codec represents bitmap/image subtitles (PGS, VobSub,
/// DVB) rather than text cues.
bool isGraphicSubtitleCodec(String? codec, {bool isImage = false}) {
  if (isImage) return true;
  final String lower = (codec ?? '').trim().toLowerCase();
  if (lower.isEmpty) return false;
  return lower.contains('pgs') ||
      lower.contains('hdmv') ||
      lower.contains('dvd_subtitle') ||
      lower.contains('dvdsub') ||
      lower.contains('vobsub') ||
      lower.contains('dvb') ||
      lower.contains('bitmap') ||
      lower.contains('xsub');
}

/// Parses libmpv `track-list` JSON into strongly typed [MpvTrackInfo] entries.
/// Never throws on malformed/empty JSON.
List<MpvTrackInfo> parseMpvTrackListJson(String rawJson) {
  final String trimmed = rawJson.trim();
  if (trimmed.isEmpty) return const <MpvTrackInfo>[];
  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    return const <MpvTrackInfo>[];
  }
  if (decoded is! List) return const <MpvTrackInfo>[];
  final List<MpvTrackInfo> out = <MpvTrackInfo>[];
  final Map<String, int> containerOrdinals = <String, int>{};

  for (final Object? entry in decoded) {
    if (entry is! Map) continue;
    final String type = (entry['type'] ?? '').toString().trim().toLowerCase();
    final String id = (entry['id'] ?? '').toString().trim();
    if (type.isEmpty || id.isEmpty || id == 'auto' || id == 'no') continue;
    final bool isExternal = entry['external'] == true;
    int? ordinal;
    if (!isExternal) {
      ordinal = containerOrdinals[type] ?? 0;
      containerOrdinals[type] = ordinal + 1;
    }
    final String? lang = _nonEmptyString(entry['lang']);
    final String? title = _nonEmptyString(entry['title']);
    final String? codec = _nonEmptyString(entry['codec']);
    final int? channels = _asInt(entry['demux-channel-count']);
    final String? channelLayout = _nonEmptyString(entry['demux-channels']);
    out.add(
      MpvTrackInfo(
        id: id,
        type: type,
        lang: lang,
        title: title,
        codec: codec,
        isDefault: entry['default'] == true,
        isForced: entry['forced'] == true,
        isHearingImpaired: entry['hearing-impaired'] == true,
        isVisualImpaired: entry['visual-impaired'] == true,
        isExternal: isExternal,
        isImage: entry['image'] == true,
        selected: entry['selected'] == true,
        channels: channels,
        channelLayout: channelLayout,
        containerOrdinal: ordinal,
      ),
    );
  }
  return out;
}

/// Filters non-external subtitle tracks from [all] with guaranteed contiguous
/// 0-based `containerOrdinal` values matching libmpv's real subtitle list.
List<MpvTrackInfo> extractContainerSubtitleTracksFromMpv(
  List<MpvTrackInfo> all,
) {
  final List<MpvTrackInfo> out = <MpvTrackInfo>[];
  for (final MpvTrackInfo track in all) {
    if (track.type != 'sub' || track.isExternal) continue;
    out.add(track.copyWith(containerOrdinal: out.length));
  }
  return out;
}

/// Returns true ONLY when [raw] resolves to a known language code (never
/// `und`, `Unknown language`, empty, or garbage). Safe gate before persisting
/// a series' remembered audio language.
bool isValidRememberableAudioLanguage(String? raw) =>
    normalizeSubtitleLanguageCode(raw) != null;

/// Infers a canonical audio language from [lang] first, then [title] (covers
/// HTTP/Debrid releases where the language appears only in the track title).
String? inferAudioTrackLanguage({String? lang, String? title}) =>
    inferSubtitleLanguage(lang: lang, title: title);

/// Parses a comma/semicolon/whitespace-separated preference string into
/// canonical normalized language codes (preserving order, deduplicated).
List<String> parseAudioLanguagePreferences(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return const <String>[];
  final List<String> out = <String>[];
  for (final String token in trimmed.split(RegExp(r'[,;\n]+'))) {
    final String? norm = normalizeSubtitleLanguageCode(token);
    if (norm != null) {
      if (!out.contains(norm)) out.add(norm);
      continue;
    }
    // Also support whitespace-separated short codes like `"jpn eng"`.
    for (final String part in token.trim().split(RegExp(r'\s+'))) {
      final String? sub = normalizeSubtitleLanguageCode(part);
      if (sub != null && !out.contains(sub)) out.add(sub);
    }
  }
  return out;
}

/// Builds the ordered cascade of preferred audio languages:
/// `[seriesRememberedLang] -> Preferred audio languages -> Default content language`.
///
/// Only valid known languages enter the cascade (`und` / empty are ignored).
List<String> resolveEffectiveAudioPreferredLanguages({
  String? seriesRememberedLang,
  required String audioPreferredLanguagesPref,
  required String defaultContentLanguage,
}) {
  final List<String> out = <String>[];
  void addIfValid(String? raw) {
    final String? norm = normalizeSubtitleLanguageCode(raw);
    if (norm != null && !out.contains(norm)) out.add(norm);
  }

  // 1. Valid series-remembered audio language (if next episode lacks it, we
  //    naturally fall through to the user's global preferences below!).
  addIfValid(seriesRememberedLang);

  // 2. Explicit "Preferred audio languages" setting.
  final List<String> prefList = parseAudioLanguagePreferences(
    audioPreferredLanguagesPref,
  );
  for (final String code in prefList) {
    if (!out.contains(code)) out.add(code);
  }

  // 3. Fallback to "Default content language".
  addIfValid(defaultContentLanguage);
  return out;
}

/// ISO-639 alias expansion table for libmpv's `alang` property.
const Map<String, List<String>> _mpvAlangAliases = <String, List<String>>{
  'pt-br': <String>['pt-br', 'pob', 'pb', 'por', 'pt'],
  'pt': <String>['pt', 'por', 'pt-pt', 'pt-br', 'pob'],
  'en': <String>['en', 'eng', 'en-us', 'en-gb'],
  'ja': <String>['ja', 'jpn', 'jp'],
  'es-419': <String>['es-419', 'es-la', 'es-mx', 'lat', 'spa', 'es'],
  'es': <String>['es', 'spa', 'es-es', 'es-419'],
  'zh-hans': <String>['zh-hans', 'zh-cn', 'chs', 'zhs', 'zho', 'chi', 'zh'],
  'zh-hant': <String>[
    'zh-hant',
    'zh-tw',
    'zh-hk',
    'cht',
    'zht',
    'zho',
    'chi',
    'zh',
  ],
  'zh': <String>['zh', 'zho', 'chi', 'chs', 'cht'],
  'ko': <String>['ko', 'kor'],
  'fr': <String>['fr', 'fra', 'fre'],
  'de': <String>['de', 'deu', 'ger'],
  'it': <String>['it', 'ita'],
  'ru': <String>['ru', 'rus'],
  'ar': <String>['ar', 'ara'],
  'tr': <String>['tr', 'tur'],
  'vi': <String>['vi', 'vie'],
  'th': <String>['th', 'tha'],
  'id': <String>['id', 'ind'],
  'nl': <String>['nl', 'nld', 'dut'],
  'pl': <String>['pl', 'pol'],
  'sv': <String>['sv', 'swe'],
  'no': <String>['no', 'nor', 'nob', 'nno'],
  'da': <String>['da', 'dan'],
  'fi': <String>['fi', 'fin'],
  'he': <String>['he', 'heb'],
  'hi': <String>['hi', 'hin'],
  'uk': <String>['uk', 'ukr'],
  'cs': <String>['cs', 'ces', 'cze'],
  'el': <String>['el', 'ell', 'gre'],
  'hu': <String>['hu', 'hun'],
  'ro': <String>['ro', 'ron', 'rum'],
};

/// Builds libmpv's comma-separated `alang` string from normalized preferences.
String buildMpvAlangProperty(List<String> preferredLanguages) {
  final List<String> tokens = <String>[];
  for (final String raw in preferredLanguages) {
    final String? norm = normalizeSubtitleLanguageCode(raw);
    if (norm == null) continue;
    final List<String> expanded = _mpvAlangAliases[norm] ?? <String>[norm];
    for (final String code in expanded) {
      if (!tokens.contains(code)) tokens.add(code);
    }
  }
  return tokens.join(',');
}

/// Inspects user's raw `mpv.conf` text for explicit `aid` or `alang` overrides
/// (ignoring comments and blank lines).
({bool hasAid, bool hasAlang}) inspectMpvRawConfAudioOverrides(String rawConf) {
  bool hasAid = false;
  bool hasAlang = false;
  for (final String rawLine in const LineSplitter().convert(rawConf)) {
    final String line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final int eq = line.indexOf('=');
    final String key = (eq >= 0 ? line.substring(0, eq) : line)
        .trim()
        .toLowerCase();
    if (key == 'aid') hasAid = true;
    if (key == 'alang') hasAlang = true;
  }
  return (hasAid: hasAid, hasAlang: hasAlang);
}

final RegExp _commentaryPattern = RegExp(
  r'\b(commentary|director.?s\s*cut\s*commentary|audio\s*commentary)\b',
  caseSensitive: false,
);
final RegExp _audioDescriptionPattern = RegExp(
  r'\b(audio[\s_-]*description|descriptive|visual(?:ly)?[\s_-]*impaired|narration)\b|(^|[\s(\[\-·/_])ad($|[\s)\]\-·/_])',
  caseSensitive: false,
);
final RegExp _originalPattern = RegExp(
  r'\boriginal\b|\borig\b',
  caseSensitive: false,
);
final RegExp _atmosPattern = RegExp(r'\batmos\b', caseSensitive: false);
final RegExp _explicitChannelPattern = RegExp(
  r'\b(7\.1|5\.1|2\.1|2\.0|1\.0|stereo|mono|surround)\b',
  caseSensitive: false,
);

bool isCommentaryAudioTrack({String? title}) =>
    (title ?? '').isNotEmpty && _commentaryPattern.hasMatch(title!);

bool isAudioDescriptionTrack({String? title, bool visualImpaired = false}) =>
    visualImpaired ||
    ((title ?? '').isNotEmpty && _audioDescriptionPattern.hasMatch(title!));

/// True when a track should be penalized during automatic audio selection
/// (`Commentary`, `AD`, `Audio Description`, `Descriptive`, `Narration`).
bool isUndesirableAudioTrack({String? title, bool visualImpaired = false}) =>
    isCommentaryAudioTrack(title: title) ||
    isAudioDescriptionTrack(title: title, visualImpaired: visualImpaired);

/// True only when there are at least 2 audio tracks, a preferred [best]
/// track was matched, and it differs from [currentAid].
bool shouldSwitchAudioTrack({
  required int totalAudioTracks,
  required MpvTrackInfo? best,
  required String? currentAid,
}) => totalAudioTracks > 1 && best != null && currentAid != best.id;

/// Picks the best audio track matching [preferredLanguages] (in order),
/// strongly avoiding Commentary / AD / Audio Description tracks.
/// Returns `null` when no track matches any preferred language.
MpvTrackInfo? pickBestAudioTrack(
  List<MpvTrackInfo> audioTracks,
  List<String> preferredLanguages,
) {
  final List<MpvTrackInfo> audio = <MpvTrackInfo>[
    for (final MpvTrackInfo t in audioTracks)
      if (t.type == 'audio') t,
  ];
  if (audio.isEmpty || preferredLanguages.isEmpty) return null;

  MpvTrackInfo? best;
  int bestRank = 9999;
  int bestScore = -999999;

  for (final MpvTrackInfo track in audio) {
    final int? rank = matchPreferredSubtitleLanguageRank(
      preferredLanguages,
      lang: track.lang,
      title: track.title,
    );
    if (rank == null) continue;

    int score = 0;
    if (isUndesirableAudioTrack(
      title: track.title,
      visualImpaired: track.isVisualImpaired,
    )) {
      score -= 1000;
    }
    if (track.isDefault) score += 20;
    if ((track.title ?? '').isNotEmpty &&
        _originalPattern.hasMatch(track.title!)) {
      score += 10;
    }
    final int ch = track.channels ?? 0;
    if (ch >= 8) {
      score += 5;
    } else if (ch >= 6) {
      score += 4;
    } else if (ch >= 2) {
      score += 2;
    }

    if (rank < bestRank || (rank == bestRank && score > bestScore)) {
      best = track;
      bestRank = rank;
      bestScore = score;
    }
  }
  return best;
}

/// Formats a clean, concise audio track label (e.g., `English · 5.1`,
/// `Japanese · Original`, `Portuguese (Brazil) · Stereo`) without raw ISO
/// codes like `eng`, `jpn`, `pob`, or `und`. When language is unknown and no
/// useful title exists, emits `Audio 1` / `Audio 1 · 5.1`.
String formatAudioTrackLabel({
  String? lang,
  String? title,
  String? channelLayout,
  int? channels,
  bool isVisualImpaired = false,
  required String fallbackId,
  int? trackNumber,
  String genericTrackPrefix = 'Audio',
  String unknownLabel = 'Unknown language',
}) {
  final String? canonical = inferAudioTrackLanguage(lang: lang, title: title);
  final String langName = canonical != null
      ? subtitleLanguageDisplayName(canonical, unknownLabel: unknownLabel)
      : unknownLabel;

  final List<String> tags = <String>[];
  final String cleanTitle = (title ?? '').trim();

  if (isCommentaryAudioTrack(title: cleanTitle)) {
    tags.add('Commentary');
  } else if (isAudioDescriptionTrack(
    title: cleanTitle,
    visualImpaired: isVisualImpaired,
  )) {
    tags.add('Audio Description');
  } else if (cleanTitle.isNotEmpty && _originalPattern.hasMatch(cleanTitle)) {
    tags.add('Original');
  }

  final String? chTag = _formatChannelTag(
    channels: channels,
    channelLayout: channelLayout,
    title: cleanTitle,
  );
  if (chTag != null) tags.add(chTag);

  if (cleanTitle.isNotEmpty && _atmosPattern.hasMatch(cleanTitle)) {
    tags.add('Atmos');
  }

  if (canonical == null) {
    final String sanitizedTitle = cleanTitle
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final String lowerTitle = sanitizedTitle.toLowerCase();
    final bool isUnknownMarker =
        lowerTitle.isEmpty ||
        lowerTitle == 'und' ||
        lowerTitle == 'unk' ||
        lowerTitle == 'unknown' ||
        lowerTitle == 'unknown language' ||
        lowerTitle == unknownLabel.trim().toLowerCase() ||
        lowerTitle == 'audio' ||
        lowerTitle == 'track' ||
        (chTag != null && lowerTitle == chTag.toLowerCase()) ||
        (tags.isNotEmpty && lowerTitle == tags.join(' ').toLowerCase());
    if (!isUnknownMarker && sanitizedTitle.length <= 36) {
      return tags.isEmpty
          ? sanitizedTitle
          : '$sanitizedTitle · ${tags.join(' · ')}';
    }
    final String numLabel = (trackNumber != null && trackNumber > 0)
        ? '$trackNumber'
        : fallbackId;
    final String genericLabel = '$genericTrackPrefix $numLabel';
    return tags.isEmpty ? genericLabel : '$genericLabel · ${tags.join(' · ')}';
  }

  return tags.isEmpty ? langName : '$langName · ${tags.join(' · ')}';
}

String? _formatChannelTag({
  int? channels,
  String? channelLayout,
  required String title,
}) {
  final String layout = (channelLayout ?? '').trim().toLowerCase();
  if (layout.contains('7.1')) return '7.1';
  if (layout.contains('5.1')) return '5.1';
  if (layout.contains('2.1')) return '2.1';
  if (layout == 'stereo' || layout.contains('2.0')) return 'Stereo';
  if (layout == 'mono' || layout.contains('1.0')) return 'Mono';

  if (channels != null) {
    if (channels >= 8) return '7.1';
    if (channels >= 6) return '5.1';
    if (channels == 2) return 'Stereo';
    if (channels == 1) return 'Mono';
  }

  final RegExpMatch? match = _explicitChannelPattern.firstMatch(title);
  if (match != null) {
    final String token = match.group(1)!.toLowerCase();
    return switch (token) {
      'stereo' => 'Stereo',
      '2.0' => 'Stereo',
      'mono' => 'Mono',
      '1.0' => 'Mono',
      'surround' => 'Surround',
      _ => token,
    };
  }
  return null;
}

String? _nonEmptyString(Object? value) {
  if (value is! String) return null;
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
