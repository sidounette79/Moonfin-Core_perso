import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/util/episode_playability.dart';

void main() {
  final now = DateTime.utc(2027, 1, 2, 13);

  // Cauchemar en cuisine S17E01, en ligne sur M6+ une semaine avant la
  // diffusion : Emby l'avait, la fiche disait « Aucun épisode chargé ».
  test('une avant-première présente sur le disque est lisible', () {
    expect(
      isEligibleNextEpisodeCandidateRaw({
        'Type': 'Episode',
        'PremiereDate': '2027-01-05T23:00:00.0000000Z',
        'RunTimeTicks': 54422190000,
      }, now: now),
      isTrue,
    );
  });

  test('un épisode futur annoncé sans fichier reste écarté', () {
    const date = '2027-01-05T23:00:00.0000000Z';
    for (final raw in <Map<String, dynamic>>[
      {'PremiereDate': date},
      {'PremiereDate': date, 'MediaSources': []},
      {
        'PremiereDate': date,
        'RunTimeTicks': 54422190000,
        'LocationType': 'Virtual',
      },
    ]) {
      expect(isEligibleNextEpisodeCandidateRaw(raw, now: now), isFalse);
    }
  });

  test('un épisode déjà diffusé est lisible', () {
    expect(
      isEligibleNextEpisodeCandidateRaw({
        'PremiereDate': '2026-12-01T20:00:00.0000000Z',
      }, now: now),
      isTrue,
    );
  });
}
