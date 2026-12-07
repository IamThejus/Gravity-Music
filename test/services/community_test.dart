import 'package:flutter_test/flutter_test.dart';
import 'package:saragama/services/cloud/community_service.dart';
import 'package:saragama/services/recommendation_service.dart';

RecommendedTrack _t(String id) => RecommendedTrack(
      videoId: id,
      title: 'T$id',
      artist: 'A$id',
      thumbnail: '',
      duration: '3:00',
    );

List<String> _ids(List<RecommendedTrack> tracks) =>
    tracks.map((t) => t.videoId).toList();

void main() {
  group('blendCommunity', () {
    final radio = [for (var i = 0; i < 10; i++) _t('r$i')];

    test('no community picks → the radio list, untouched', () {
      expect(identical(blendCommunity(radio, const []), radio), isTrue);
    });

    test('inserts a pick at every 4th position, radio order kept', () {
      final out = blendCommunity(radio, [_t('c0'), _t('c1')]);
      expect(_ids(out), [
        'r0', 'r1', 'r2', 'c0', //
        'r3', 'r4', 'r5', 'c1', //
        'r6', 'r7', 'r8', 'r9',
      ]);
    });

    test('skips picks already in the radio list, and duplicates', () {
      final out = blendCommunity(radio, [_t('r5'), _t('c0'), _t('c0')]);
      expect(_ids(out).where((id) => id.startsWith('c')), ['c0']);
      expect(_ids(out).where((id) => id == 'r5'), hasLength(1));
    });

    test('caps the number of picks', () {
      final picks = [for (var i = 0; i < 20; i++) _t('c$i')];
      final out = blendCommunity(radio, picks, max: 3);
      expect(out, hasLength(13));
    });

    test('short radio → leftover picks are appended', () {
      final out = blendCommunity([_t('r0')], [_t('c0'), _t('c1')]);
      expect(_ids(out), ['r0', 'c0', 'c1']);
    });

    test('empty radio → the picks on their own', () {
      expect(_ids(blendCommunity(const [], [_t('c0')])), ['c0']);
    });
  });

  group('CommunityService.parseTracks', () {
    test('reads rows and drops ones without an id or of the wrong shape', () {
      final out = CommunityService.parseTracks([
        {
          'video_id': 'abc',
          'title': 'Song',
          'artist': 'Artist',
          'thumbnail': null,
          'duration': '3:21',
        },
        {'video_id': '', 'title': 'no id'},
        {'title': 'missing id'},
        'not a map',
      ]);
      expect(out, hasLength(1));
      expect(out.single.videoId, 'abc');
      expect(out.single.title, 'Song');
      expect(out.single.artist, 'Artist');
      expect(out.single.duration, '3:21');
    });

    test('tolerates a non-list payload', () {
      expect(CommunityService.parseTracks(null), isEmpty);
      expect(CommunityService.parseTracks({'video_id': 'x'}), isEmpty);
    });
  });

  group('CommunityHome.fromJson', () {
    test('parses popular songs and the related index', () {
      final home = CommunityHome.fromJson({
        'popular': [
          {'video_id': 'p1', 'title': 'One'},
          {'video_id': 'p2', 'title': 'Two'},
        ],
        'related_ids': ['a', 'b', '', 7, 'a'],
      });
      expect(_ids(home.popular), ['p1', 'p2']);
      expect(home.relatedIds, {'a', 'b'});
    });

    test('missing fields → empty, not a crash', () {
      final home = CommunityHome.fromJson(const {});
      expect(home.popular, isEmpty);
      expect(home.relatedIds, isEmpty);
    });
  });
}
