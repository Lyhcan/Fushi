/// Pure subtitle normalization, fair-share quota selection, unified 2-line
/// display formatting, 4-group ordering, and auto-selection policy for Stremio
/// and container-discovered remote subtitle tracks.
///
/// Pure Dart (no Flutter or widget imports) so every rule is unit-testable.
library;

import 'dart:collection';

import 'package:fushi/src/media/video/stremio/stremio_stream_safety.dart';
import 'package:fushi_stremio/fushi_stremio.dart';

/// Maximum external subtitle tracks retained for one video.
const int kStremioMaxSubtitleTracks = 64;

/// User preference controlling whether unified Stremio / remote MKV subtitle
/// selection prefers external addon subtitles or embedded MKV tracks.
enum VideoSubtitleSourcePriority {
  externalFirst('external_first'),
  embeddedFirst('embedded_first');

  const VideoSubtitleSourcePriority(this.storageValue);

  final String storageValue;

  static VideoSubtitleSourcePriority fromStorage(String? raw) =>
      switch (raw?.trim().toLowerCase()) {
        'embedded_first' => VideoSubtitleSourcePriority.embeddedFirst,
        _ => VideoSubtitleSourcePriority.externalFirst,
      };
}

/// Returns true when the "Server cannot extract this subtitle track..." OSD
/// toast should be shown. Suppressed for Stremio and direct MKV container
/// tracks (`container:<ordinal>`) where no extraction server exists.
bool shouldShowRemotePlayerDecodedSubtitleToast({
  required bool isStremioClient,
  required bool isContainerTrack,
}) => !isStremioClient && !isContainerTrack;

/// Source key prefix for subtitle tracks discovered directly in libmpv's
/// active container demuxer (distinct from addon `embedded:<n>`).
const String kRemoteContainerSubtitlePrefix = 'container:';

/// Normalized subtitle/audio language aliases mapped to canonical BCP-47-ish
/// codes used for matching and human-readable display names.
const Map<String, String> _languageAliases = <String, String>{
  // Portuguese (Brazil) vs European/generic Portuguese
  'pb': 'pt-br',
  'pob': 'pt-br',
  'bra': 'pt-br',
  'pt-br': 'pt-br',
  'pt_br': 'pt-br',
  'ptbr': 'pt-br',
  'por-br': 'pt-br',
  'por_br': 'pt-br',
  'portuguese (brazil)': 'pt-br',
  'portuguese brazil': 'pt-br',
  'brazilian portuguese': 'pt-br',
  'português (brasil)': 'pt-br',
  'portugues (brasil)': 'pt-br',
  'portugues brasil': 'pt-br',
  'pt-br (brazil)': 'pt-br',
  'brazil': 'pt-br',
  'brasil': 'pt-br',
  'pt': 'pt',
  'por': 'pt',
  'pt-pt': 'pt',
  'pt_pt': 'pt',
  'portuguese': 'pt',
  'português': 'pt',
  'portugues': 'pt',
  'portuguese (portugal)': 'pt',
  'portuguese (europe)': 'pt',

  // English
  'en': 'en',
  'eng': 'en',
  'en-us': 'en',
  'en_us': 'en',
  'en-gb': 'en',
  'en_gb': 'en',
  'en-au': 'en',
  'en_au': 'en',
  'en-ca': 'en',
  'en_ca': 'en',
  'english': 'en',
  'english (us)': 'en',
  'english (uk)': 'en',

  // Japanese
  'ja': 'ja',
  'jp': 'ja',
  'jpn': 'ja',
  'ja-jp': 'ja',
  'ja_jp': 'ja',
  'japanese': 'ja',
  '日本語': 'ja',

  // Spanish
  'es-419': 'es-419',
  'es_419': 'es-419',
  'es-la': 'es-419',
  'es_la': 'es-419',
  'es-mx': 'es-419',
  'es_mx': 'es-419',
  'es-ar': 'es-419',
  'lat': 'es-419',
  'spa-la': 'es-419',
  'spa-419': 'es-419',
  'spanish (latin america)': 'es-419',
  'spanish (latam)': 'es-419',
  'spanish latin america': 'es-419',
  'español latino': 'es-419',
  'espanol latino': 'es-419',
  'latino': 'es-419',
  'es': 'es',
  'spa': 'es',
  'es-es': 'es',
  'es_es': 'es',
  'spanish': 'es',
  'spanish (spain)': 'es',
  'español': 'es',
  'espanol': 'es',
  'castellano': 'es',

  // Chinese (Simplified / Traditional / Generic)
  'chs': 'zh-hans',
  'zh-cn': 'zh-hans',
  'zh_cn': 'zh-hans',
  'zh-sg': 'zh-hans',
  'zh_sg': 'zh-hans',
  'zh-hans': 'zh-hans',
  'zh_hans': 'zh-hans',
  'zhs': 'zh-hans',
  'chi-cn': 'zh-hans',
  'zho-cn': 'zh-hans',
  'simplified chinese': 'zh-hans',
  'chinese (simplified)': 'zh-hans',
  'chinese simplified': 'zh-hans',
  '简体中文': 'zh-hans',
  '简中': 'zh-hans',
  'cht': 'zh-hant',
  'zht': 'zh-hant',
  'zh-tw': 'zh-hant',
  'zh_tw': 'zh-hant',
  'zh-hk': 'zh-hant',
  'zh_hk': 'zh-hant',
  'zh-mo': 'zh-hant',
  'zh_mo': 'zh-hant',
  'zh-hant': 'zh-hant',
  'zh_hant': 'zh-hant',
  'traditional chinese': 'zh-hant',
  'chinese (traditional)': 'zh-hant',
  'chinese traditional': 'zh-hant',
  '繁體中文': 'zh-hant',
  '繁体中文': 'zh-hant',
  '繁中': 'zh-hant',
  'zh': 'zh',
  'zho': 'zh',
  'chi': 'zh',
  'chinese': 'zh',
  '中文': 'zh',

  // Korean
  'ko': 'ko',
  'kor': 'ko',
  'ko-kr': 'ko',
  'ko_kr': 'ko',
  'korean': 'ko',
  '한국어': 'ko',

  // European & world languages
  'fr': 'fr',
  'fra': 'fr',
  'fre': 'fr',
  'fr-fr': 'fr',
  'fr_fr': 'fr',
  'fr-ca': 'fr',
  'fr_ca': 'fr',
  'french': 'fr',
  'français': 'fr',
  'francais': 'fr',
  'de': 'de',
  'deu': 'de',
  'ger': 'de',
  'de-de': 'de',
  'de_de': 'de',
  'german': 'de',
  'deutsch': 'de',
  'it': 'it',
  'ita': 'it',
  'it-it': 'it',
  'it_it': 'it',
  'italian': 'it',
  'italiano': 'it',
  'ru': 'ru',
  'rus': 'ru',
  'russian': 'ru',
  'ar': 'ar',
  'ara': 'ar',
  'arabic': 'ar',
  'tr': 'tr',
  'tur': 'tr',
  'turkish': 'tr',
  'vi': 'vi',
  'vie': 'vi',
  'vietnamese': 'vi',
  'th': 'th',
  'tha': 'th',
  'thai': 'th',
  'id': 'id',
  'ind': 'id',
  'indonesian': 'id',
  'nl': 'nl',
  'nld': 'nl',
  'dut': 'nl',
  'dutch': 'nl',
  'pl': 'pl',
  'pol': 'pl',
  'polish': 'pl',
  'sv': 'sv',
  'swe': 'sv',
  'swedish': 'sv',
  'no': 'no',
  'nor': 'no',
  'nob': 'no',
  'nno': 'no',
  'norwegian': 'no',
  'da': 'da',
  'dan': 'da',
  'danish': 'da',
  'fi': 'fi',
  'fin': 'fi',
  'finnish': 'fi',
  'he': 'he',
  'heb': 'he',
  'iw': 'he',
  'hebrew': 'he',
  'hi': 'hi',
  'hin': 'hi',
  'hindi': 'hi',
  'uk': 'uk',
  'ukr': 'uk',
  'ukrainian': 'uk',
  'cs': 'cs',
  'ces': 'cs',
  'cze': 'cs',
  'czech': 'cs',
  'el': 'el',
  'ell': 'el',
  'gre': 'el',
  'greek': 'el',
  'hu': 'hu',
  'hun': 'hu',
  'hungarian': 'hu',
  'ro': 'ro',
  'ron': 'ro',
  'rum': 'ro',
  'romanian': 'ro',
  'bg': 'bg',
  'bul': 'bg',
  'bulgarian': 'bg',
  'hr': 'hr',
  'hrv': 'hr',
  'croatian': 'hr',
  'sr': 'sr',
  'srp': 'sr',
  'serbian': 'sr',
  'sk': 'sk',
  'slk': 'sk',
  'slo': 'sk',
  'slovak': 'sk',
  'sl': 'sl',
  'slv': 'sl',
  'slovenian': 'sl',
  'ca': 'ca',
  'cat': 'ca',
  'catalan': 'ca',
  'fa': 'fa',
  'fas': 'fa',
  'per': 'fa',
  'persian': 'fa',
  'farsi': 'fa',
  'ms': 'ms',
  'msa': 'ms',
  'may': 'ms',
  'malay': 'ms',
  'tl': 'tl',
  'fil': 'tl',
  'tgl': 'tl',
  'filipino': 'tl',
  'tagalog': 'tl',
  'et': 'et',
  'est': 'et',
  'estonian': 'et',
  'lv': 'lv',
  'lav': 'lv',
  'latvian': 'lv',
  'lt': 'lt',
  'lit': 'lt',
  'lithuanian': 'lt',
  'is': 'is',
  'isl': 'is',
  'ice': 'is',
  'icelandic': 'is',
  'eu': 'eu',
  'eus': 'eu',
  'baq': 'eu',
  'basque': 'eu',
  'gl': 'gl',
  'glg': 'gl',
  'galician': 'gl',
  'bn': 'bn',
  'ben': 'bn',
  'bengali': 'bn',
  'ta': 'ta',
  'tam': 'ta',
  'tamil': 'ta',
  'te': 'te',
  'tel': 'te',
  'telugu': 'te',
  'ur': 'ur',
  'urd': 'ur',
  'urdu': 'ur',
  'sr-latn': 'sr',
};

const Set<String> _unknownLanguageTokens = <String>{
  '',
  'und',
  'unk',
  'unknown',
  'unknown language',
  'mul',
  'zxx',
  'none',
  'n/a',
  'na',
  '?',
  '-',
};

const Map<String, String> _canonicalDisplayNames = <String, String>{
  'pt-br': 'Portuguese (Brazil)',
  'pt': 'Portuguese',
  'en': 'English',
  'ja': 'Japanese',
  'es-419': 'Spanish (Latin America)',
  'es': 'Spanish',
  'zh-hans': 'Chinese (Simplified)',
  'zh-hant': 'Chinese (Traditional)',
  'zh': 'Chinese',
  'ko': 'Korean',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'ru': 'Russian',
  'ar': 'Arabic',
  'tr': 'Turkish',
  'vi': 'Vietnamese',
  'th': 'Thai',
  'id': 'Indonesian',
  'nl': 'Dutch',
  'pl': 'Polish',
  'sv': 'Swedish',
  'no': 'Norwegian',
  'da': 'Danish',
  'fi': 'Finnish',
  'he': 'Hebrew',
  'hi': 'Hindi',
  'uk': 'Ukrainian',
  'cs': 'Czech',
  'el': 'Greek',
  'hu': 'Hungarian',
  'ro': 'Romanian',
  'bg': 'Bulgarian',
  'hr': 'Croatian',
  'sr': 'Serbian',
  'sk': 'Slovak',
  'sl': 'Slovenian',
  'ca': 'Catalan',
  'fa': 'Persian',
  'ms': 'Malay',
  'tl': 'Filipino',
  'et': 'Estonian',
  'lv': 'Latvian',
  'lt': 'Lithuanian',
  'is': 'Icelandic',
  'eu': 'Basque',
  'gl': 'Galician',
  'bn': 'Bengali',
  'ta': 'Tamil',
  'te': 'Telugu',
  'ur': 'Urdu',
};

/// Ordered longest-first patterns for inferring a language from a free-form
/// track title (e.g., `"Portuguese (Brazil) [SDH]"`, `"Japanese (Original)"`).
final List<(RegExp, String)> _titleLanguagePatterns = <(RegExp, String)>[
  (
    RegExp(
      r'(portugu[eê]s|portuguese)[\s._\-()\[\]]*(brasil|brazil|br\b)',
      caseSensitive: false,
    ),
    'pt-br',
  ),
  (RegExp(r'\bbrazilian\b|\bpt[\s._-]*br\b', caseSensitive: false), 'pt-br'),
  (
    RegExp(
      r'(spanish|espa[ñn]ol)[\s._\-()\[\]]*(latin[\s._-]*america|latam|latino|419)',
      caseSensitive: false,
    ),
    'es-419',
  ),
  (
    RegExp(
      r'\b(traditional[\s._-]*chinese|chinese[\s._\-()]*traditional|zh[\s._-]*hant|zh[\s._-]*tw|zh[\s._-]*hk|cht)\b|繁體中文|繁体中文|繁中',
      caseSensitive: false,
    ),
    'zh-hant',
  ),
  (
    RegExp(
      r'\b(simplified[\s._-]*chinese|chinese[\s._\-()]*simplified|zh[\s._-]*hans|zh[\s._-]*cn|chs)\b|简体中文|简中',
      caseSensitive: false,
    ),
    'zh-hans',
  ),
  (RegExp(r'\b(english|eng)\b', caseSensitive: false), 'en'),
  (RegExp(r'\b(japanese|jpn)\b|日本語', caseSensitive: false), 'ja'),
  (RegExp(r'\b(portuguese|portugu[eê]s|por)\b', caseSensitive: false), 'pt'),
  (
    RegExp(r'\b(spanish|espa[ñn]ol|castellano|spa)\b', caseSensitive: false),
    'es',
  ),
  (
    RegExp(
      r'\b(chinese|mandarin|cantonese|zho|chi)\b|中文',
      caseSensitive: false,
    ),
    'zh',
  ),
  (RegExp(r'\b(korean|kor)\b|한국어', caseSensitive: false), 'ko'),
  (RegExp(r'\b(french|fran[çc]ais|fra|fre)\b', caseSensitive: false), 'fr'),
  (RegExp(r'\b(german|deutsch|deu|ger)\b', caseSensitive: false), 'de'),
  (RegExp(r'\b(italian|italiano|ita)\b', caseSensitive: false), 'it'),
  (RegExp(r'\b(russian|rus)\b', caseSensitive: false), 'ru'),
  (RegExp(r'\b(arabic|ara)\b', caseSensitive: false), 'ar'),
  (RegExp(r'\b(turkish|tur)\b', caseSensitive: false), 'tr'),
  (RegExp(r'\b(vietnamese|vie)\b', caseSensitive: false), 'vi'),
  (RegExp(r'\b(thai|tha)\b', caseSensitive: false), 'th'),
  (RegExp(r'\b(indonesian|ind)\b', caseSensitive: false), 'id'),
  (RegExp(r'\b(dutch|nld|dut)\b', caseSensitive: false), 'nl'),
  (RegExp(r'\b(polish|pol)\b', caseSensitive: false), 'pl'),
  (RegExp(r'\b(swedish|swe)\b', caseSensitive: false), 'sv'),
  (RegExp(r'\b(norwegian|nor|nob|nno)\b', caseSensitive: false), 'no'),
  (RegExp(r'\b(danish|dan)\b', caseSensitive: false), 'da'),
  (RegExp(r'\b(finnish|fin)\b', caseSensitive: false), 'fi'),
  (RegExp(r'\b(hebrew|heb)\b', caseSensitive: false), 'he'),
  (RegExp(r'\b(hindi|hin)\b', caseSensitive: false), 'hi'),
  (RegExp(r'\b(ukrainian|ukr)\b', caseSensitive: false), 'uk'),
  (RegExp(r'\b(czech|ces|cze)\b', caseSensitive: false), 'cs'),
  (RegExp(r'\b(greek|ell|gre)\b', caseSensitive: false), 'el'),
  (RegExp(r'\b(hungarian|hun)\b', caseSensitive: false), 'hu'),
  (RegExp(r'\b(romanian|ron|rum)\b', caseSensitive: false), 'ro'),
];

final RegExp _sdhPattern = RegExp(
  r'(^|[\s(\[\-·/_])(sdh|hi|cc|hearing[\s_-]*impaired|closed[\s_-]*captions?)($|[\s)\]\-·/_])',
  caseSensitive: false,
);
final RegExp _forcedPattern = RegExp(
  r'(^|[\s(\[\-·/_])(forced|for[çc]ad[ao]|signs?(\s*(&|and)\s*songs?)?)($|[\s)\]\-·/_])',
  caseSensitive: false,
);
final RegExp _officialPattern = RegExp(
  r'(^|[\s(\[\-·/_])official($|[\s)\]\-·/_])',
  caseSensitive: false,
);

/// Normalizes [raw] language tag/name into a canonical code (e.g. `pt-br`,
/// `en`, `ja`, `zh-hant`, `es-419`), or `null` when unknown (`und`, empty, etc.).
String? normalizeSubtitleLanguageCode(String? raw) {
  if (raw == null) return null;
  final String cleaned = raw
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();
  if (_unknownLanguageTokens.contains(cleaned)) return null;
  final String? exact = _languageAliases[cleaned];
  if (exact != null) return exact;
  final String hyphenated = cleaned.replaceAll('_', '-');
  final String? byHyphen = _languageAliases[hyphenated];
  if (byHyphen != null) return byHyphen;
  // Strip unknown regional subtag (e.g. `en-zz` -> `en`, `por-pt` -> `pt`)
  final int dash = hyphenated.indexOf('-');
  if (dash > 0) {
    final String base = hyphenated.substring(0, dash);
    if (_languageAliases.containsKey(base)) {
      return _languageAliases[base];
    }
  }
  // Check whether the raw string itself matches a recognizable title phrase.
  for (final (RegExp pattern, String code) in _titleLanguagePatterns) {
    if (pattern.hasMatch(cleaned)) return code;
  }
  return null;
}

/// Infers a canonical language code from [lang] first, falling back to [title]
/// when [lang] is missing or `und`.
String? inferSubtitleLanguage({String? lang, String? title}) {
  final String? fromLang = normalizeSubtitleLanguageCode(lang);
  if (fromLang != null) return fromLang;
  final String cleanTitle = (title ?? '').trim();
  if (cleanTitle.isEmpty) return null;
  for (final (RegExp pattern, String code) in _titleLanguagePatterns) {
    if (pattern.hasMatch(cleanTitle)) return code;
  }
  return null;
}

/// Full human-readable display name for a language (never emits raw ISO codes
/// like `pob`, `eng`, or `und`). Falls back to [unknownLabel].
String subtitleLanguageDisplayName(
  String? rawLang, {
  String? fallbackTitle,
  String unknownLabel = 'Unknown language',
}) {
  final String? code = inferSubtitleLanguage(
    lang: rawLang,
    title: fallbackTitle,
  );
  if (code == null) return unknownLabel;
  return _canonicalDisplayNames[code] ?? unknownLabel;
}

/// Base language code (`pt-br` -> `pt`, `zh-hant` -> `zh`, `es-419` -> `es`).
String _baseLanguageCode(String canonical) {
  final int dash = canonical.indexOf('-');
  return dash > 0 ? canonical.substring(0, dash) : canonical;
}

/// Returns the lowest matching preference index in [preferredLanguages], or
/// `null` if the track does not match any preferred language. Exact regional
/// matches (e.g. `pt-br` == `pt-br`) beat base matches (`pt` matching `pt-br`).
int? matchPreferredSubtitleLanguageRank(
  List<String> preferredLanguages, {
  String? lang,
  String? title,
}) {
  if (preferredLanguages.isEmpty) return null;
  final String? candidate = inferSubtitleLanguage(lang: lang, title: title);
  if (candidate == null) return null;
  final String candidateBase = _baseLanguageCode(candidate);

  int? baseMatch;
  for (int i = 0; i < preferredLanguages.length; i++) {
    final String? pref = normalizeSubtitleLanguageCode(preferredLanguages[i]);
    if (pref == null) continue;
    if (pref == candidate) return i;
    final String prefBase = _baseLanguageCode(pref);
    if (baseMatch == null && prefBase == candidateBase) {
      // Only treat regional variants as matching a base preference (`pt` ->
      // `pt-br`, `zh` -> `zh-hant`, `es` -> `es-419`) or matching base prefs.
      if (pref == prefBase || candidate == candidateBase) {
        baseMatch = i;
      }
    }
  }
  // If user asked for `pt-br` and only generic `pt` exists, allow fallback match
  // behind exact matches.
  return baseMatch;
}

bool isHearingImpairedSubtitle({bool flag = false, String? title}) =>
    flag || ((title ?? '').isNotEmpty && _sdhPattern.hasMatch(title!));

bool isForcedSubtitle({bool flag = false, String? title}) =>
    flag || ((title ?? '').isNotEmpty && _forcedPattern.hasMatch(title!));

bool isOfficialSubtitle({String? title}) =>
    (title ?? '').isNotEmpty && _officialPattern.hasMatch(title!);

/// Human-readable short badge for graphic (image) subtitle codecs.
String? graphicSubtitleCodecTag({String? codec, bool isText = true}) {
  final String lower = (codec ?? '').trim().toLowerCase();
  if (lower.contains('pgs')) return 'PGS';
  if (lower.contains('vobsub') ||
      lower.contains('dvd_subtitle') ||
      lower.contains('dvdsub')) {
    return 'VobSub';
  }
  if (lower.contains('dvb')) return 'DVB';
  if (!isText) return 'Image';
  return null;
}

/// Sanitizes an addon display name to one short readable line (no URLs or
/// control characters).
String cleanSubtitleAddonName(String? addonName, {String? addonId}) {
  String candidate = (addonName ?? '').trim();
  if (candidate.isEmpty) candidate = (addonId ?? '').trim();
  candidate = candidate
      .replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (candidate.isEmpty || candidate.contains('://')) return 'Addon';
  return candidate.length <= 40 ? candidate : candidate.substring(0, 40).trim();
}

/// One validated external subtitle selected by [selectStremioExternalSubtitles].
final class SelectedStremioExternalSubtitle {
  const SelectedStremioExternalSubtitle({
    required this.subtitle,
    required this.uri,
    required this.canonicalLanguage,
    required this.addonLabel,
    required this.hearingImpaired,
    required this.forced,
    required this.official,
    required this.fromInlineStream,
  });

  final StremioSubtitle subtitle;
  final Uri uri;
  final String? canonicalLanguage;
  final String addonLabel;
  final bool hearingImpaired;
  final bool forced;
  final bool official;
  final bool fromInlineStream;
}

/// Deduplicates, ranks, and caps external subtitle tracks with **fair-share
/// allocation across ALL preferred languages BEFORE applying [maxTracks]**.
List<SelectedStremioExternalSubtitle> selectStremioExternalSubtitles({
  required List<StremioSubtitle> inlineSubtitles,
  required List<StremioSubtitle> addonSubtitles,
  List<String> preferredLanguages = const <String>[],
  int maxTracks = kStremioMaxSubtitleTracks,
  Uri? Function(String url)? validateUri,
}) {
  if (maxTracks <= 0) return const <SelectedStremioExternalSubtitle>[];
  final Uri? Function(String url) parseUri =
      validateUri ?? (String url) => assessStremioSubtitleUrl(url).uri;

  final Set<String> seenUrls = <String>{};
  final List<SelectedStremioExternalSubtitle> all =
      <SelectedStremioExternalSubtitle>[];

  void ingest(List<StremioSubtitle> list, {required bool fromInline}) {
    for (final StremioSubtitle sub in list) {
      final Uri? uri = parseUri(sub.url);
      if (uri == null) continue;
      if (!seenUrls.add(uri.toString())) continue;
      final String? canonical = inferSubtitleLanguage(
        lang: sub.lang,
        title: sub.title,
      );
      all.add(
        SelectedStremioExternalSubtitle(
          subtitle: sub,
          uri: uri,
          canonicalLanguage: canonical,
          addonLabel: cleanSubtitleAddonName(
            sub.addonName,
            addonId: sub.addonId,
          ),
          hearingImpaired: isHearingImpairedSubtitle(
            flag: sub.hearingImpaired,
            title: sub.title,
          ),
          forced: isForcedSubtitle(flag: sub.forced, title: sub.title),
          official: isOfficialSubtitle(title: sub.title),
          fromInlineStream: fromInline,
        ),
      );
    }
  }

  ingest(inlineSubtitles, fromInline: true);
  ingest(addonSubtitles, fromInline: false);

  if (all.isEmpty) return const <SelectedStremioExternalSubtitle>[];

  // Canonicalize unique preferred languages in user priority order.
  final List<String> prefNorm = <String>[];
  for (final String p in preferredLanguages) {
    final String? norm = normalizeSubtitleLanguageCode(p);
    if (norm != null && !prefNorm.contains(norm)) prefNorm.add(norm);
  }

  int qualityTier(SelectedStremioExternalSubtitle s) {
    if (!s.forced && !s.hearingImpaired) return 0; // Full
    if (!s.forced && s.hearingImpaired) return 1; // SDH / HI / CC
    return 2; // Forced
  }

  // Rotate items within a language bucket by addon so one noisy addon does not
  // monopolize a language's slots.
  List<SelectedStremioExternalSubtitle> interleaveByAddon(
    List<SelectedStremioExternalSubtitle> bucket,
  ) {
    final LinkedHashMap<String, List<SelectedStremioExternalSubtitle>> byAddon =
        LinkedHashMap<String, List<SelectedStremioExternalSubtitle>>();
    for (final SelectedStremioExternalSubtitle s in bucket) {
      byAddon
          .putIfAbsent(
            s.addonLabel.toLowerCase(),
            () => <SelectedStremioExternalSubtitle>[],
          )
          .add(s);
    }
    for (final List<SelectedStremioExternalSubtitle> items in byAddon.values) {
      items.sort((
        SelectedStremioExternalSubtitle a,
        SelectedStremioExternalSubtitle b,
      ) {
        final int inlineCmp = (b.fromInlineStream ? 1 : 0).compareTo(
          a.fromInlineStream ? 1 : 0,
        );
        if (inlineCmp != 0) return inlineCmp;
        final int tierCmp = qualityTier(a).compareTo(qualityTier(b));
        if (tierCmp != 0) return tierCmp;
        return (b.official ? 1 : 0).compareTo(a.official ? 1 : 0);
      });
    }
    final List<List<SelectedStremioExternalSubtitle>> queues = byAddon.values
        .toList();
    final List<SelectedStremioExternalSubtitle> out =
        <SelectedStremioExternalSubtitle>[];
    int round = 0;
    while (true) {
      bool added = false;
      for (final List<SelectedStremioExternalSubtitle> q in queues) {
        if (round < q.length) {
          out.add(q[round]);
          added = true;
        }
      }
      if (!added) break;
      round++;
    }
    return out;
  }

  final LinkedHashMap<int, List<SelectedStremioExternalSubtitle>> prefBuckets =
      LinkedHashMap<int, List<SelectedStremioExternalSubtitle>>();
  final List<SelectedStremioExternalSubtitle> others =
      <SelectedStremioExternalSubtitle>[];

  for (final SelectedStremioExternalSubtitle s in all) {
    final int? rank = matchPreferredSubtitleLanguageRank(
      prefNorm,
      lang: s.canonicalLanguage,
      title: s.subtitle.title,
    );
    if (rank != null) {
      prefBuckets
          .putIfAbsent(rank, () => <SelectedStremioExternalSubtitle>[])
          .add(s);
    } else {
      others.add(s);
    }
  }

  final List<SelectedStremioExternalSubtitle> chosen =
      <SelectedStremioExternalSubtitle>[];
  final List<int> orderedRanks = prefBuckets.keys.toList()..sort();
  final List<List<SelectedStremioExternalSubtitle>> prefQueues =
      <List<SelectedStremioExternalSubtitle>>[
        for (final int rank in orderedRanks)
          interleaveByAddon(prefBuckets[rank]!),
      ];

  // Round-robin fair-share across EVERY preferred language BEFORE truncating.
  int round = 0;
  while (chosen.length < maxTracks) {
    bool added = false;
    for (final List<SelectedStremioExternalSubtitle> q in prefQueues) {
      if (chosen.length >= maxTracks) break;
      if (round < q.length) {
        chosen.add(q[round]);
        added = true;
      }
    }
    if (!added) break;
    round++;
  }

  if (chosen.length < maxTracks && others.isNotEmpty) {
    final List<SelectedStremioExternalSubtitle> orderedOthers =
        interleaveByAddon(others);
    for (final SelectedStremioExternalSubtitle s in orderedOthers) {
      if (chosen.length >= maxTracks) break;
      chosen.add(s);
    }
  }

  return chosen;
}

/// Unified subtitle catalog item (either an MKV container track discovered via
/// libmpv or an external subtitle track from a Stremio addon).
final class StremioSubtitleCatalogTrack {
  const StremioSubtitleCatalogTrack({
    required this.sourceKey,
    required this.isEmbeddedContainer,
    required this.isText,
    required this.ordinalOrIndex,
    this.rawLanguage,
    this.title,
    this.codec,
    this.addonName,
    this.addonId,
    this.isDefault = false,
    this.isHearingImpaired = false,
    this.isForced = false,
    this.isOfficial = false,
  });

  /// `container:<ordinal>` for MKV container tracks, `embedded:<streamIndex>`
  /// for external addon tracks.
  final String sourceKey;
  final bool isEmbeddedContainer;
  final bool isText;
  final int ordinalOrIndex;
  final String? rawLanguage;
  final String? title;
  final String? codec;
  final String? addonName;
  final String? addonId;
  final bool isDefault;
  final bool isHearingImpaired;
  final bool isForced;
  final bool isOfficial;

  String? get canonicalLanguage =>
      inferSubtitleLanguage(lang: rawLanguage, title: title);

  bool get effectiveHearingImpaired =>
      isHearingImpairedSubtitle(flag: isHearingImpaired, title: title);

  bool get effectiveForced => isForcedSubtitle(flag: isForced, title: title);

  bool get effectiveOfficial => isOfficial || isOfficialSubtitle(title: title);

  String? get graphicTag =>
      isText ? null : graphicSubtitleCodecTag(codec: codec, isText: false);
}

/// One clean 2-line display row ready for Portrait/Landscape subtitle menus.
final class StremioSubtitleDisplayRow {
  const StremioSubtitleDisplayRow({
    required this.track,
    required this.title,
    required this.subtitle,
    required this.group,
    required this.languageDisplayName,
  });

  final StremioSubtitleCatalogTrack track;

  /// Line 1 (`maxLines: 1`): readable language + concise tags (`English · SDH`).
  final String title;

  /// Line 2 (`maxLines: 1`): `Embedded` / `Embedded · Image (pause for OCR)` or
  /// sanitized addon name (`OpenSubtitles v3`).
  final String subtitle;

  /// 0/1 = preferred tracks (ordered by `VideoSubtitleSourcePriority`),
  /// 2/3 = other-language tracks (ordered by `VideoSubtitleSourcePriority`).
  final int group;

  final String languageDisplayName;
}

/// Builds deduplicated, cleanly formatted, 4-group sorted subtitle rows for
/// both Primary and Secondary menus.
List<StremioSubtitleDisplayRow> buildUnifiedSubtitleDisplayRows({
  required List<StremioSubtitleCatalogTrack> containerTracks,
  required List<StremioSubtitleCatalogTrack> externalTracks,
  required List<String> preferredLanguages,
  VideoSubtitleSourcePriority priority =
      VideoSubtitleSourcePriority.externalFirst,
  String embeddedLabel = 'Embedded',
  String embeddedImageLabel = 'Embedded · Image (pause for OCR)',
  String unknownLanguageLabel = 'Unknown language',
}) {
  final List<StremioSubtitleCatalogTrack> combined =
      <StremioSubtitleCatalogTrack>[...containerTracks, ...externalTracks];

  int trackQualityRank(StremioSubtitleCatalogTrack t) {
    final bool forced = t.effectiveForced;
    final bool sdh = t.effectiveHearingImpaired;
    if (t.isText && !forced && !sdh) return 0; // Full text
    if (t.isText && !forced && sdh) return 1; // SDH / HI / CC text
    if (t.isText && forced) return 2; // Forced text
    if (!forced) return 3; // Full graphic (PGS/VobSub/DVB)
    return 4; // Forced graphic
  }

  final List<_SortableSubtitleRow> sortable = <_SortableSubtitleRow>[];
  for (int i = 0; i < combined.length; i++) {
    final StremioSubtitleCatalogTrack track = combined[i];
    final String? canonical = track.canonicalLanguage;
    final String langName = subtitleLanguageDisplayName(
      canonical,
      fallbackTitle: track.title,
      unknownLabel: unknownLanguageLabel,
    );
    final int? prefRank = matchPreferredSubtitleLanguageRank(
      preferredLanguages,
      lang: canonical,
      title: track.title,
    );
    final int group;
    if (priority == VideoSubtitleSourcePriority.externalFirst) {
      if (!track.isEmbeddedContainer && prefRank != null) {
        group = 0;
      } else if (track.isEmbeddedContainer && prefRank != null) {
        group = 1;
      } else if (!track.isEmbeddedContainer) {
        group = 2;
      } else {
        group = 3;
      }
    } else {
      if (track.isEmbeddedContainer && prefRank != null) {
        group = 0;
      } else if (!track.isEmbeddedContainer && prefRank != null) {
        group = 1;
      } else if (track.isEmbeddedContainer) {
        group = 2;
      } else {
        group = 3;
      }
    }
    final List<String> tags = <String>[
      if (track.effectiveOfficial) 'Official',
      if (track.effectiveHearingImpaired) 'SDH',
      if (track.effectiveForced) 'Forced',
      if (track.graphicTag != null) track.graphicTag!,
    ];
    final String baseTitle = tags.isEmpty
        ? langName
        : '$langName · ${tags.join(' · ')}';
    final String subtitle = track.isEmbeddedContainer
        ? (track.isText ? embeddedLabel : embeddedImageLabel)
        : cleanSubtitleAddonName(track.addonName, addonId: track.addonId);

    sortable.add(
      _SortableSubtitleRow(
        track: track,
        group: group,
        prefRank: prefRank ?? 9999,
        qualityRank: trackQualityRank(track),
        langName: langName,
        isUnknownLang: canonical == null,
        baseTitle: baseTitle,
        subtitle: subtitle,
        originalIndex: i,
      ),
    );
  }

  sortable.sort((_SortableSubtitleRow a, _SortableSubtitleRow b) {
    final int groupCmp = a.group.compareTo(b.group);
    if (groupCmp != 0) return groupCmp;
    if (a.group == 0 || a.group == 1) {
      // Preferred groups: pref order -> (addon for external) -> quality
      final int prefCmp = a.prefRank.compareTo(b.prefRank);
      if (prefCmp != 0) return prefCmp;
      if (!a.track.isEmbeddedContainer) {
        final int addonCmp = a.subtitle.toLowerCase().compareTo(
          b.subtitle.toLowerCase(),
        );
        if (addonCmp != 0) return addonCmp;
      }
      final int qCmp = a.qualityRank.compareTo(b.qualityRank);
      if (qCmp != 0) return qCmp;
    } else {
      // Other-language groups: alphabetical (Unknown last)
      final int unkCmp = (a.isUnknownLang ? 1 : 0).compareTo(
        b.isUnknownLang ? 1 : 0,
      );
      if (unkCmp != 0) return unkCmp;
      final int langCmp = a.langName.toLowerCase().compareTo(
        b.langName.toLowerCase(),
      );
      if (langCmp != 0) return langCmp;
      if (!a.track.isEmbeddedContainer) {
        final int addonCmp = a.subtitle.toLowerCase().compareTo(
          b.subtitle.toLowerCase(),
        );
        if (addonCmp != 0) return addonCmp;
      }
      final int qCmp = a.qualityRank.compareTo(b.qualityRank);
      if (qCmp != 0) return qCmp;
    }
    return a.originalIndex.compareTo(b.originalIndex);
  });

  // Append `#1`, `#2`, ... ONLY when 2+ tracks share identical `(baseTitle, subtitle)`.
  final Map<String, int> totals = <String, int>{};
  for (final _SortableSubtitleRow row in sortable) {
    final String key = '${row.baseTitle}\u0000${row.subtitle}';
    totals[key] = (totals[key] ?? 0) + 1;
  }
  final Map<String, int> seen = <String, int>{};
  return <StremioSubtitleDisplayRow>[
    for (final _SortableSubtitleRow row in sortable)
      () {
        final String key = '${row.baseTitle}\u0000${row.subtitle}';
        final int total = totals[key] ?? 1;
        final int n = (seen[key] ?? 0) + 1;
        seen[key] = n;
        final String displayTitle = total > 1
            ? '${row.baseTitle} #$n'
            : row.baseTitle;
        return StremioSubtitleDisplayRow(
          track: row.track,
          title: displayTitle,
          subtitle: row.subtitle,
          group: row.group,
          languageDisplayName: row.langName,
        );
      }(),
  ];
}

final class _SortableSubtitleRow {
  const _SortableSubtitleRow({
    required this.track,
    required this.group,
    required this.prefRank,
    required this.qualityRank,
    required this.langName,
    required this.isUnknownLang,
    required this.baseTitle,
    required this.subtitle,
    required this.originalIndex,
  });

  final StremioSubtitleCatalogTrack track;
  final int group;
  final int prefRank;
  final int qualityRank;
  final String langName;
  final bool isUnknownLang;
  final String baseTitle;
  final String subtitle;
  final int originalIndex;
}

/// Decision returned by [pickUnifiedAutoSubtitleTrack].
final class UnifiedAutoSubtitleDecision {
  const UnifiedAutoSubtitleDecision({
    this.track,
    this.tier,
    this.waitForAddons = false,
  });

  final StremioSubtitleCatalogTrack? track;

  /// Lower number = stronger match (1..8).
  final int? tier;

  /// True when only Forced/graphic (or nothing) is available locally and
  /// addon results have not finished yet — callers MUST wait before falling
  /// back to Forced/PGS so they never steal selection from a text track.
  final bool waitForAddons;
}

/// Unified auto-selection order for Stremio / discovered remote MKV tracks.
///
/// When [priority] is [VideoSubtitleSourcePriority.externalFirst] (default):
/// 1. External addon **text** Full (preferred language) — activates immediately
///    when it arrives in `watchSubtitles` (full sidebar + Peek -1/+1).
/// *(Wait for `addonsDone` before falling back to embedded or SDH/Forced/PGS so
///   there is zero flicker and no sidebar reset!)*
/// 2. External addon **text** SDH/HI/CC (preferred language)
/// 3. Embedded MKV **text** Full (preferred language)
/// 4. Embedded MKV **text** SDH/HI/CC (preferred language)
/// 5. External addon **text** Forced (preferred language)
/// 6. Embedded MKV **text** Forced (preferred language)
/// 7. Embedded MKV graphic (`PGS`/`VobSub`/`DVB`, non-Forced before Forced)
/// 8. If NO preferred languages are configured: embedded MKV **text** default
///    full track.
///
/// When [priority] is [VideoSubtitleSourcePriority.embeddedFirst] (`#2b`):
/// 1. Embedded MKV **text** Full (preferred language)
/// 2. Embedded MKV **text** SDH/HI/CC (preferred language)
/// 3. External addon **text** Full (preferred language)
/// *(Wait for `addonsDone` before falling back to Tiers 4–7.)*
/// 4. External addon **text** SDH/HI/CC (preferred language)
/// 5. Embedded MKV **text** Forced (preferred language)
/// 6. External addon **text** Forced (preferred language)
/// 7. Embedded MKV graphic (`PGS`/`VobSub`/`DVB`, non-Forced before Forced)
/// 8. If NO preferred languages are configured: embedded MKV **text** default
///    full track.
UnifiedAutoSubtitleDecision pickUnifiedAutoSubtitleTrack({
  required List<StremioSubtitleCatalogTrack> containerTracks,
  required List<StremioSubtitleCatalogTrack> externalTracks,
  required List<String> preferredLanguages,
  required bool addonsDone,
  VideoSubtitleSourcePriority priority =
      VideoSubtitleSourcePriority.externalFirst,
  Set<String> excludedSourceKeys = const <String>{},
}) {
  final List<StremioSubtitleCatalogTrack> availableContainer =
      excludedSourceKeys.isEmpty
      ? containerTracks
      : <StremioSubtitleCatalogTrack>[
          for (final StremioSubtitleCatalogTrack t in containerTracks)
            if (!excludedSourceKeys.contains(t.sourceKey)) t,
        ];
  final List<StremioSubtitleCatalogTrack> availableExternal =
      excludedSourceKeys.isEmpty
      ? externalTracks
      : <StremioSubtitleCatalogTrack>[
          for (final StremioSubtitleCatalogTrack t in externalTracks)
            if (!excludedSourceKeys.contains(t.sourceKey)) t,
        ];

  final bool hasPrefs = preferredLanguages.any(
    (String p) => normalizeSubtitleLanguageCode(p) != null,
  );

  if (!hasPrefs) {
    for (final StremioSubtitleCatalogTrack t in availableContainer) {
      if (t.isText && t.isDefault && !t.effectiveForced) {
        return UnifiedAutoSubtitleDecision(track: t, tier: 8);
      }
    }
    return const UnifiedAutoSubtitleDecision();
  }

  StremioSubtitleCatalogTrack? bestMatching(
    List<StremioSubtitleCatalogTrack> tracks,
    bool Function(StremioSubtitleCatalogTrack t) predicate,
  ) {
    StremioSubtitleCatalogTrack? best;
    int bestRank = 9999;
    bool bestDefault = false;
    bool bestOfficial = false;
    for (final StremioSubtitleCatalogTrack t in tracks) {
      if (!predicate(t)) continue;
      final int? rank = matchPreferredSubtitleLanguageRank(
        preferredLanguages,
        lang: t.canonicalLanguage,
        title: t.title,
      );
      if (rank == null) continue;
      final bool isBetter =
          rank < bestRank ||
          (rank == bestRank && t.isDefault && !bestDefault) ||
          (rank == bestRank &&
              t.isDefault == bestDefault &&
              t.effectiveOfficial &&
              !bestOfficial);
      if (isBetter) {
        best = t;
        bestRank = rank;
        bestDefault = t.isDefault;
        bestOfficial = t.effectiveOfficial;
      }
    }
    return best;
  }

  bool isFullText(StremioSubtitleCatalogTrack t) =>
      t.isText && !t.effectiveForced && !t.effectiveHearingImpaired;
  bool isSdhText(StremioSubtitleCatalogTrack t) =>
      t.isText && !t.effectiveForced && t.effectiveHearingImpaired;
  bool isForcedText(StremioSubtitleCatalogTrack t) =>
      t.isText && t.effectiveForced;

  if (priority == VideoSubtitleSourcePriority.externalFirst) {
    // Tier 1: External addon text Full (immediately activates on arrival)
    final StremioSubtitleCatalogTrack? extFull = bestMatching(
      availableExternal,
      isFullText,
    );
    if (extFull != null) {
      return UnifiedAutoSubtitleDecision(track: extFull, tier: 1);
    }

    // Zero-flicker wait: do not enable embedded MKV before addons finish.
    if (!addonsDone) {
      return const UnifiedAutoSubtitleDecision(waitForAddons: true);
    }

    // Tier 2: External addon text SDH
    final StremioSubtitleCatalogTrack? extSdh = bestMatching(
      availableExternal,
      isSdhText,
    );
    if (extSdh != null) {
      return UnifiedAutoSubtitleDecision(track: extSdh, tier: 2);
    }

    // Tier 3: Embedded MKV text Full
    final StremioSubtitleCatalogTrack? embFull = bestMatching(
      availableContainer,
      isFullText,
    );
    if (embFull != null) {
      return UnifiedAutoSubtitleDecision(track: embFull, tier: 3);
    }

    // Tier 4: Embedded MKV text SDH
    final StremioSubtitleCatalogTrack? embSdh = bestMatching(
      availableContainer,
      isSdhText,
    );
    if (embSdh != null) {
      return UnifiedAutoSubtitleDecision(track: embSdh, tier: 4);
    }

    // Tier 5: External addon text Forced
    final StremioSubtitleCatalogTrack? extForced = bestMatching(
      availableExternal,
      isForcedText,
    );
    if (extForced != null) {
      return UnifiedAutoSubtitleDecision(track: extForced, tier: 5);
    }

    // Tier 6: Embedded MKV text Forced
    final StremioSubtitleCatalogTrack? embForced = bestMatching(
      availableContainer,
      isForcedText,
    );
    if (embForced != null) {
      return UnifiedAutoSubtitleDecision(track: embForced, tier: 6);
    }

    // Tier 7: Embedded MKV graphic (non-Forced before Forced)
    final StremioSubtitleCatalogTrack? t7Full = bestMatching(
      availableContainer,
      (StremioSubtitleCatalogTrack t) => !t.isText && !t.effectiveForced,
    );
    if (t7Full != null) {
      return UnifiedAutoSubtitleDecision(track: t7Full, tier: 7);
    }
    final StremioSubtitleCatalogTrack? t7Forced = bestMatching(
      availableContainer,
      (StremioSubtitleCatalogTrack t) => !t.isText && t.effectiveForced,
    );
    if (t7Forced != null) {
      return UnifiedAutoSubtitleDecision(track: t7Forced, tier: 7);
    }
    return const UnifiedAutoSubtitleDecision();
  }

  // Embedded-first mode (#2b exact order)
  // Tier 1: Embedded MKV text Full
  final StremioSubtitleCatalogTrack? t1 = bestMatching(
    availableContainer,
    isFullText,
  );
  if (t1 != null) return UnifiedAutoSubtitleDecision(track: t1, tier: 1);

  // Tier 2: Embedded MKV text SDH
  final StremioSubtitleCatalogTrack? t2 = bestMatching(
    availableContainer,
    isSdhText,
  );
  if (t2 != null) return UnifiedAutoSubtitleDecision(track: t2, tier: 2);

  // Tier 3: External addon text Full (immediately beats MKV Forced/PGS!)
  final StremioSubtitleCatalogTrack? t3 = bestMatching(
    availableExternal,
    isFullText,
  );
  if (t3 != null) return UnifiedAutoSubtitleDecision(track: t3, tier: 3);

  // Wait for addons to finish before picking SDH external, Forced, or graphic!
  if (!addonsDone) {
    return const UnifiedAutoSubtitleDecision(waitForAddons: true);
  }

  // Tier 4: External addon text SDH
  final StremioSubtitleCatalogTrack? t4 = bestMatching(
    availableExternal,
    isSdhText,
  );
  if (t4 != null) return UnifiedAutoSubtitleDecision(track: t4, tier: 4);

  // Tier 5: Embedded MKV text Forced
  final StremioSubtitleCatalogTrack? t5 = bestMatching(
    availableContainer,
    isForcedText,
  );
  if (t5 != null) return UnifiedAutoSubtitleDecision(track: t5, tier: 5);

  // Tier 6: External addon text Forced
  final StremioSubtitleCatalogTrack? t6 = bestMatching(
    availableExternal,
    isForcedText,
  );
  if (t6 != null) return UnifiedAutoSubtitleDecision(track: t6, tier: 6);

  // Tier 7: Embedded MKV graphic (non-Forced before Forced)
  final StremioSubtitleCatalogTrack? t7Full = bestMatching(
    availableContainer,
    (StremioSubtitleCatalogTrack t) => !t.isText && !t.effectiveForced,
  );
  if (t7Full != null) {
    return UnifiedAutoSubtitleDecision(track: t7Full, tier: 7);
  }
  final StremioSubtitleCatalogTrack? t7Forced = bestMatching(
    availableContainer,
    (StremioSubtitleCatalogTrack t) => !t.isText && t.effectiveForced,
  );
  if (t7Forced != null) {
    return UnifiedAutoSubtitleDecision(track: t7Forced, tier: 7);
  }

  return const UnifiedAutoSubtitleDecision();
}

/// Returns up to [maxAttempts] (default 3 = primary + up to 2 retries)
/// external text subtitle tracks in the same preferred language as [primary],
/// excluding [excludedSourceKeys]. Ordered Full -> SDH -> Forced, official
/// first, then list order.
List<StremioSubtitleCatalogTrack> rankExternalSubtitleRetryCandidates({
  required StremioSubtitleCatalogTrack primary,
  required List<StremioSubtitleCatalogTrack> externalTracks,
  required List<String> preferredLanguages,
  Set<String> excludedSourceKeys = const <String>{},
  int maxAttempts = 3,
}) {
  if (maxAttempts <= 0) return const <StremioSubtitleCatalogTrack>[];
  final int? targetRank = matchPreferredSubtitleLanguageRank(
    preferredLanguages,
    lang: primary.canonicalLanguage,
    title: primary.title,
  );
  final String? targetCanonical = primary.canonicalLanguage;

  int qualityRank(StremioSubtitleCatalogTrack t) {
    if (!t.effectiveForced && !t.effectiveHearingImpaired) return 0;
    if (!t.effectiveForced && t.effectiveHearingImpaired) return 1;
    return 2;
  }

  final List<StremioSubtitleCatalogTrack> out = <StremioSubtitleCatalogTrack>[];
  final Set<String> seenKeys = <String>{};
  if (!excludedSourceKeys.contains(primary.sourceKey) &&
      !primary.isEmbeddedContainer &&
      primary.isText) {
    out.add(primary);
    seenKeys.add(primary.sourceKey);
  }
  if (out.length >= maxAttempts) return out;

  final List<(StremioSubtitleCatalogTrack track, int idx)> alternates =
      <(StremioSubtitleCatalogTrack, int)>[];
  for (int i = 0; i < externalTracks.length; i++) {
    final StremioSubtitleCatalogTrack t = externalTracks[i];
    if (t.isEmbeddedContainer || !t.isText) continue;
    if (seenKeys.contains(t.sourceKey) ||
        excludedSourceKeys.contains(t.sourceKey)) {
      continue;
    }
    final bool sameLanguage = targetRank != null
        ? matchPreferredSubtitleLanguageRank(
                preferredLanguages,
                lang: t.canonicalLanguage,
                title: t.title,
              ) ==
              targetRank
        : (targetCanonical != null && t.canonicalLanguage == targetCanonical);
    if (!sameLanguage) continue;
    alternates.add((t, i));
  }

  alternates.sort((
    (StremioSubtitleCatalogTrack track, int idx) a,
    (StremioSubtitleCatalogTrack track, int idx) b,
  ) {
    final int qCmp = qualityRank(a.$1).compareTo(qualityRank(b.$1));
    if (qCmp != 0) return qCmp;
    final int offCmp = (b.$1.effectiveOfficial ? 1 : 0).compareTo(
      a.$1.effectiveOfficial ? 1 : 0,
    );
    if (offCmp != 0) return offCmp;
    final int defCmp = (b.$1.isDefault ? 1 : 0).compareTo(
      a.$1.isDefault ? 1 : 0,
    );
    if (defCmp != 0) return defCmp;
    return a.$2.compareTo(b.$2);
  });

  for (final (StremioSubtitleCatalogTrack track, _) in alternates) {
    if (out.length >= maxAttempts) break;
    out.add(track);
    seenKeys.add(track.sourceKey);
  }
  return out;
}

/// Picks the best embedded MKV container track in [preferredLanguages] as a
/// fallback when all external addon retry attempts fail.
///
/// Order: Full text -> SDH text -> Forced text -> graphic (only if
/// [addonsDone] is true).
StremioSubtitleCatalogTrack? pickBestEmbeddedContainerFallbackTrack({
  required List<StremioSubtitleCatalogTrack> containerTracks,
  required List<String> preferredLanguages,
  required bool addonsDone,
}) {
  final bool hasPrefs = preferredLanguages.any(
    (String p) => normalizeSubtitleLanguageCode(p) != null,
  );
  if (!hasPrefs) return null;

  StremioSubtitleCatalogTrack? bestMatching(
    bool Function(StremioSubtitleCatalogTrack t) predicate,
  ) {
    StremioSubtitleCatalogTrack? best;
    int bestRank = 9999;
    bool bestDefault = false;
    bool bestOfficial = false;
    for (final StremioSubtitleCatalogTrack t in containerTracks) {
      if (!predicate(t)) continue;
      final int? rank = matchPreferredSubtitleLanguageRank(
        preferredLanguages,
        lang: t.canonicalLanguage,
        title: t.title,
      );
      if (rank == null) continue;
      final bool isBetter =
          rank < bestRank ||
          (rank == bestRank && t.isDefault && !bestDefault) ||
          (rank == bestRank &&
              t.isDefault == bestDefault &&
              t.effectiveOfficial &&
              !bestOfficial);
      if (isBetter) {
        best = t;
        bestRank = rank;
        bestDefault = t.isDefault;
        bestOfficial = t.effectiveOfficial;
      }
    }
    return best;
  }

  return bestMatching(
        (StremioSubtitleCatalogTrack t) =>
            t.isText && !t.effectiveForced && !t.effectiveHearingImpaired,
      ) ??
      bestMatching(
        (StremioSubtitleCatalogTrack t) =>
            t.isText && !t.effectiveForced && t.effectiveHearingImpaired,
      ) ??
      bestMatching(
        (StremioSubtitleCatalogTrack t) => t.isText && t.effectiveForced,
      ) ??
      (addonsDone
          ? (bestMatching(
                  (StremioSubtitleCatalogTrack t) =>
                      !t.isText && !t.effectiveForced,
                ) ??
                bestMatching(
                  (StremioSubtitleCatalogTrack t) =>
                      !t.isText && t.effectiveForced,
                ))
          : null);
}
