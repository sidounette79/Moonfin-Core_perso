import 'language_matching.dart';

bool isCommentaryAudioStream(Map<String, dynamic> stream) {
  if (stream['IsCommentary'] == true) return true;
  final titleParts = [
    stream['DisplayTitle'] as String?,
    stream['Title'] as String?,
    stream['Name'] as String?,
  ].whereType<String>().map((s) => s.toLowerCase()).join(' ');
  return RegExp(
    r'\b(commentary|director\s*commentary|commentaries|directors\s*commentary)\b',
  ).hasMatch(titleParts);
}

bool isAudioDescriptionAudioStream(Map<String, dynamic> stream) {
  if (stream['IsAudioDescription'] == true) return true;
  final titleParts = [
    stream['DisplayTitle'] as String?,
    stream['Title'] as String?,
    stream['Name'] as String?,
  ].whereType<String>().map((s) => s.toLowerCase()).join(' ');
  return RegExp(
    r'\b(audio\s+description|descriptive\s+audio|visual\s+description|descriptive|description|ad)\b',
  ).hasMatch(titleParts);
}

bool matchLang(String? streamLanguage, String target) {
  final targetClean = target.trim();
  if (targetClean.isEmpty || targetClean.toLowerCase() == 'auto') return false;
  final targetNormalized = normalizeLanguage(targetClean);
  final targetIso3 = toIso3Language(targetNormalized);
  return languageMatchesPreferred(streamLanguage, targetNormalized, targetIso3);
}

int? computeEffectiveAudioIndex({
  required List<Map<String, dynamic>> audioStreams,
  required String preferredAudioLanguage,
  required String fallbackAudioLanguage,
  required bool preferDefaultAudioTrack,
  required bool preferAudioDescription,
  int? explicitAudioIndex,
  int? lastExplicitAudioIndex,
  String? lastExplicitAudioTitle,
  bool avoidTrueHd = false,
}) {
  final streams = audioStreams.where((s) => s['Type'] == 'Audio').toList();
  if (streams.isEmpty) return null;

  // 1. Explicit selection check
  if (explicitAudioIndex != null) {
    final hasExplicit = streams.any((s) => s['Index'] == explicitAudioIndex);
    if (hasExplicit) return explicitAudioIndex;
  }

  // 2. Filter commentary tracks
  final nonCommentary = streams.where((s) => !isCommentaryAudioStream(s)).toList();
  var candidates = nonCommentary.isNotEmpty ? nonCommentary : streams;

  // 3. Filter audio description tracks if not preferred
  if (!preferAudioDescription) {
    final nonAd = candidates.where((s) => !isAudioDescriptionAudioStream(s)).toList();
    if (nonAd.isNotEmpty) {
      candidates = nonAd;
    }
  }

  // Only automatic picks go through here. A track the viewer chose is
  // returned as is by the steps above and below.
  int? pick(List<Map<String, dynamic>> group) {
    final ranked = _rankAudioCandidates(
      group,
      preferDefaultAudioTrack,
      preferAudioDescription,
    );
    final chosen = avoidTrueHd
        ? _bitstreamTwinOfTrueHd(ranked, candidates) ?? ranked
        : ranked;
    return chosen['Index'] as int?;
  }

  // 4. Prefer Default Audio Track
  if (preferDefaultAudioTrack) {
    final defaultTracks = candidates.where((s) => s['IsDefault'] == true).toList();
    if (defaultTracks.isNotEmpty) {
      return pick(defaultTracks);
    }
  }

  final normTitle = lastExplicitAudioTitle?.trim().toLowerCase();

  // 5. Match preferred language
  final preferredMatches = candidates.where((s) => matchLang(s['Language'], preferredAudioLanguage)).toList();
  if (preferredMatches.isNotEmpty) {
    // 5a. Prefer exact same track index.
    if (lastExplicitAudioIndex != null) {
      final m = preferredMatches.firstWhere(
        (s) => s['Index'] == lastExplicitAudioIndex,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    // 5b. Prefer same track name (handles position shifts).
    if (normTitle != null && normTitle.isNotEmpty) {
      final m = preferredMatches.firstWhere(
        (s) => _trackTitle(s)?.trim().toLowerCase() == normTitle,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    return pick(preferredMatches);
  }

  // 6. Match fallback language
  final fallbackMatches = candidates.where((s) => matchLang(s['Language'], fallbackAudioLanguage)).toList();
  if (fallbackMatches.isNotEmpty) {
    // 6a. Prefer exact same track index.
    if (lastExplicitAudioIndex != null) {
      final m = fallbackMatches.firstWhere(
        (s) => s['Index'] == lastExplicitAudioIndex,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    // 6b. Prefer same track name.
    if (normTitle != null && normTitle.isNotEmpty) {
      final m = fallbackMatches.firstWhere(
        (s) => _trackTitle(s)?.trim().toLowerCase() == normTitle,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    return pick(fallbackMatches);
  }

  // 7. Match English fallback
  final englishMatches = candidates.where((s) => matchLang(s['Language'], 'eng')).toList();
  if (englishMatches.isNotEmpty) {
    // 7a. Prefer exact same track index.
    if (lastExplicitAudioIndex != null) {
      final m = englishMatches.firstWhere(
        (s) => s['Index'] == lastExplicitAudioIndex,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    // 7b. Prefer same track name.
    if (normTitle != null && normTitle.isNotEmpty) {
      final m = englishMatches.firstWhere(
        (s) => _trackTitle(s)?.trim().toLowerCase() == normTitle,
        orElse: () => const <String, dynamic>{},
      );
      if (m.isNotEmpty) return m['Index'] as int?;
    }
    return pick(englishMatches);
  }

  // 8. Fall back to default track or first candidate
  return pick(candidates);
}

const _trueHdCodecs = {'truehd', 'mlp'};
const _dolbyBitstreamCodecs = {'eac3', 'ac3'};

/// The Dolby Digital track that says the same thing as a TrueHD one, for a
/// device that can't bitstream TrueHD. 02.01, Sid : « la musique c'est bon,
/// mais pas les voix » - le Google TV Streamer décode le TrueHD 7.1 et
/// l'envoie en PCM 8 canaux, et la barre de son perd le canal central ; la
/// piste AC3 du même film passe telle quelle et tout s'entend.
///
/// Null when [chosen] isn't TrueHD or when nothing equivalent exists, in which
/// case the device profile gets the server to convert the sound instead. A
/// stereo track or the other French dub (VFF/VFQ) isn't equivalent.
Map<String, dynamic>? _bitstreamTwinOfTrueHd(
  Map<String, dynamic> chosen,
  List<Map<String, dynamic>> candidates,
) {
  if (!_trueHdCodecs.contains(_codecOf(chosen))) return null;
  final language = toIso3Language(
    normalizeLanguage(chosen['Language']?.toString()),
  );
  final chosenChannels = chosen['Channels'] as int? ?? 0;
  final minChannels = chosenChannels > 6 ? 6 : chosenChannels;
  final twins = candidates
      .where(
        (s) =>
            _dolbyBitstreamCodecs.contains(_codecOf(s)) &&
            toIso3Language(normalizeLanguage(s['Language']?.toString())) ==
                language &&
            (s['Channels'] as int? ?? 0) >= minChannels &&
            _isQuebecDub(s) == _isQuebecDub(chosen) &&
            isAudioDescriptionAudioStream(s) ==
                isAudioDescriptionAudioStream(chosen),
      )
      .toList();
  if (twins.isEmpty) return null;
  return _rankAudioCandidates(twins, false, false);
}

String _codecOf(Map<String, dynamic> stream) =>
    stream['Codec']?.toString().toLowerCase() ?? '';

bool _isQuebecDub(Map<String, dynamic> stream) => RegExp(
  r'vfq|qu[ée]b|canad|fr-ca',
  caseSensitive: false,
).hasMatch(
  '${stream['Title']} ${stream['DisplayTitle']} ${stream['Language']}',
);

String? _trackTitle(Map<String, dynamic> stream) {
  final t = stream['Title']?.toString();
  if (t != null && t.isNotEmpty) return t;
  return stream['DisplayTitle']?.toString();
}

Map<String, dynamic> _rankAudioCandidates(
  List<Map<String, dynamic>> candidates,
  bool preferDefaultAudioTrack,
  bool preferAudioDescription,
) {
  if (candidates.length <= 1) return candidates.first;
  final list = List<Map<String, dynamic>>.from(candidates);
  list.sort((a, b) {
    if (preferAudioDescription) {
      final aAd = isAudioDescriptionAudioStream(a);
      final bAd = isAudioDescriptionAudioStream(b);
      if (aAd != bAd) {
        return aAd ? -1 : 1;
      }
    }
    if (preferDefaultAudioTrack) {
      final aDefault = a['IsDefault'] == true;
      final bDefault = b['IsDefault'] == true;
      if (aDefault != bDefault) {
        return aDefault ? -1 : 1;
      }
    }
    // Prefer higher channel count (surround sound)
    final aChannels = a['Channels'] as int? ?? 0;
    final bChannels = b['Channels'] as int? ?? 0;
    if (aChannels != bChannels) {
      return bChannels.compareTo(aChannels);
    }
    // If not preferDefaultAudioTrack, check IsDefault here as a tie-breaker
    if (!preferDefaultAudioTrack) {
      final aDefault = a['IsDefault'] == true;
      final bDefault = b['IsDefault'] == true;
      if (aDefault != bDefault) {
        return aDefault ? -1 : 1;
      }
    }
    // Tie-breaker: original index
    final aIdx = a['Index'] as int? ?? 0;
    final bIdx = b['Index'] as int? ?? 0;
    return aIdx.compareTo(bIdx);
  });
  return list.first;
}
