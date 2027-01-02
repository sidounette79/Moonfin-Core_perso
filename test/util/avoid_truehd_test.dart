import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/playback/audio_capability_profile.dart';
import 'package:moonfin/playback/device_profile_builder.dart';
import 'package:moonfin/preference/preference_constants.dart';
import 'package:moonfin/preference/user_preferences.dart';
import 'package:moonfin/util/audio_track_logic.dart';

Map<String, dynamic> _track(
  int index,
  String codec,
  int channels,
  String language, {
  bool isDefault = false,
  String? title,
}) => {
  'Type': 'Audio',
  'Index': index,
  'Codec': codec,
  'Channels': channels,
  'Language': language,
  'IsDefault': isDefault,
  'Title': ?title,
};

// « En eaux très troubles », the film that lost its voices.
final _meg = [
  _track(1, 'truehd', 8, 'fre', isDefault: true, title: 'French Atmos 7.1'),
  _track(2, 'ac3', 6, 'fre', title: 'French AC3 5.1'),
  _track(3, 'truehd', 8, 'eng', title: 'English Atmos 7.1'),
  _track(4, 'ac3', 6, 'eng', title: 'English AC3 5.1'),
];

int? _pick(
  List<Map<String, dynamic>> streams, {
  bool avoidTrueHd = true,
  String language = 'fre',
  bool preferDefault = false,
  int? explicitIndex,
  int? lastExplicitIndex,
}) => computeEffectiveAudioIndex(
  audioStreams: streams,
  preferredAudioLanguage: language,
  fallbackAudioLanguage: '',
  preferDefaultAudioTrack: preferDefault,
  preferAudioDescription: false,
  explicitAudioIndex: explicitIndex,
  lastExplicitAudioIndex: lastExplicitIndex,
  avoidTrueHd: avoidTrueHd,
);

// What the Google TV Streamer reports behind the sound bar.
AudioCapabilityProfile _streamer({
  bool trueHd = false,
  String route = 'hdmi',
}) => AudioCapabilityProfile.fromMap({
  'canPassthroughAc3': true,
  'canPassthroughEac3': true,
  'canPassthroughDts': true,
  'canPassthroughTrueHd': trueHd,
  'maxPcmChannels': 8,
  'activeRouteType': route,
});

void main() {
  group('track picked when TrueHD has to be avoided', () {
    test('takes the Dolby Digital track of the same language', () {
      expect(_pick(_meg), 2);
      expect(_pick(_meg, language: 'eng'), 4);
      expect(_pick(_meg, language: 'auto', preferDefault: true), 2);
    });

    test('keeps the 7.1 track on a device that can bitstream it', () {
      expect(_pick(_meg, avoidTrueHd: false), 1);
    });

    test('never overrides a track the viewer chose', () {
      expect(_pick(_meg, explicitIndex: 1), 1);
      expect(_pick(_meg, lastExplicitIndex: 1), 1);
    });

    test('does not trade the sound for another language, a stereo track or '
        'the Quebec dub', () {
      expect(
        _pick([
          _track(1, 'truehd', 8, 'fre', title: 'VFF Atmos'),
          _track(2, 'ac3', 6, 'eng'),
          _track(3, 'ac3', 2, 'fre', title: 'VFF stéréo'),
          _track(4, 'ac3', 6, 'fre', title: 'VFQ 5.1'),
        ]),
        1,
      );
    });
  });

  group('shouldAvoidTrueHd', () {
    const dolby = {PassthroughCodec.ac3, PassthroughCodec.eac3};

    test('only where AC3 goes out untouched and TrueHD does not', () {
      bool avoid(AudioCapabilityProfile p, Set<PassthroughCodec> c) =>
          UserPreferences.shouldAvoidTrueHd(profile: p, passthroughCodecs: c);

      expect(avoid(_streamer(), dolby), isTrue);
      expect(
        avoid(_streamer(trueHd: true), {...dolby, PassthroughCodec.trueHd}),
        isFalse,
      );
      expect(avoid(_streamer(route: 'bluetooth'), dolby), isFalse);
      expect(avoid(_streamer(route: 'speaker'), dolby), isFalse);
      expect(avoid(_streamer(), const {}), isFalse);
      expect(
        avoid(const AudioCapabilityProfile.optimistic(), const {}),
        isFalse,
      );
    });
  });

  test('without a twin track the server is asked for AC3, not AAC 7.1', () {
    final profile = DeviceProfileBuilder.build(
      audioCapabilityProfile: _streamer(),
      ac3PassthroughEnabled: true,
      eac3PassthroughEnabled: true,
      universalAudioDecode: true,
      playerDecodesTrueHd: false,
      audioFallbackCodec: AudioFallbackCodec.ac3,
    );

    final transcoding = (profile['TranscodingProfiles'] as List)
        .cast<Map<String, dynamic>>()
        .where((p) => p['Type'] == 'Video');
    expect(transcoding, isNotEmpty);
    for (final p in transcoding) {
      expect((p['AudioCodec'] as String).split(',').first, 'ac3');
    }
    final direct = (profile['DirectPlayProfiles'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((p) => p['Type'] == 'Video');
    expect(
      (direct['AudioCodec'] as String).split(','),
      allOf(contains('ac3'), isNot(contains('truehd'))),
    );
  });
}
