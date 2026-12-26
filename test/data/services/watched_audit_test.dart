import 'package:flutter_test/flutter_test.dart';
import 'package:moonfin/data/services/watched_audit.dart';

Map<String, dynamic> _item(
  String path, {
  int? episode,
  int? percent,
  String? date,
}) => {
  'Id': path,
  'Name': path.split('/').last,
  'Path': path,
  'Size': 1000,
  if (episode != null) ...{
    'SeriesId': 's',
    'SeriesName': 'Série',
    'ParentIndexNumber': 1,
    'IndexNumber': episode,
  },
  'UserData': {'LastPlayedDate': ?date, 'PlayedPercentage': ?percent},
};

Map<String, dynamic> _items(List<Map<String, dynamic>> items) => {
  'Items': items,
};

void main() {
  final libraries = WatchedLibrary.parse([
    {
      'Name': 'MAMAN FILMS',
      'Guid': 'm',
      'SubFolders': [
        {'Id': '1', 'Path': '/data/films'},
        {'Id': '2', 'Path': '/data/partage'},
      ],
    },
    {
      'Name': 'XA OLD',
      'Guid': 'x',
      'SubFolders': [
        {'Id': '3', 'Path': '/data/partage'},
      ],
    },
  ]);
  final users = WatchedUser.parse([
    {
      'Id': 'xa',
      'Name': 'XA',
      'Policy': {'EnableAllFolders': true},
    },
    {
      'Id': 'maman',
      'Name': 'MAMISA',
      'Policy': {
        'EnabledFolders': ['m'],
        'ExcludedSubFolders': ['m_2'],
      },
    },
    {
      'Id': 'parti',
      'Name': 'Ancien',
      'Policy': {'IsDisabled': true, 'EnableAllFolders': true},
    },
  ]);

  WatchedAudit build(
    Map<String, List<Map<String, dynamic>>> played, [
    Map<String, List<Map<String, dynamic>>> resumable = const {},
  ]) => WatchedAudit.build(
    users: users,
    libraries: libraries,
    played: {for (final e in played.entries) e.key: _items(e.value)},
    resumable: {for (final e in resumable.entries) e.key: _items(e.value)},
  );

  test('un dossier voisin au nom proche n\'est pas dans la bibliothèque', () {
    expect(librariesForPaths(libraries, ['/data/films/a.mkv']), hasLength(1));
    expect(librariesForPaths(libraries, ['/data/films2/a.mkv']), isEmpty);
    expect(librariesForPaths(libraries, ['/data/partage/a.mkv']), hasLength(2));
    expect(libraries.map((l) => l.isArchive), [false, true]);
  });

  test('pas encore vu : seulement les comptes actifs qui ont accès', () {
    final audit = build({
      'xa': [_item('/data/films/a.mkv'), _item('/data/partage/b.mkv')],
    });
    expect(audit.users.map((u) => u.name), ['MAMISA', 'XA']);
    expect(audit.files[0].notSeenBy.map((u) => u.name), ['MAMISA']);
    expect(audit.files[1].notSeenBy, isEmpty);
  });

  test('arrêté au générique compte comme vu, arrêté au milieu non', () {
    final audit = build(
      {
        'xa': [_item('/data/films/a.mkv')],
      },
      {
        'maman': [
          _item('/data/films/a.mkv', percent: 40),
          _item('/data/films/b.mkv', percent: 97),
        ],
      },
    );
    expect(audit.files, hasLength(2));
    WatchedFile file(String name) =>
        audit.files.firstWhere((f) => f.path.endsWith(name));
    expect(file('a.mkv').started.values, [40]);
    expect(file('b.mkv').views.single.percent, 97);
  });

  test('marquage groupé reconnu au nombre du même jour', () {
    final audit = build({
      'xa': [
        for (var i = 1; i <= watchedBulkThreshold; i++)
          _item('/data/films/$i.mkv', date: '2026-04-16T10:00:00Z'),
        _item('/data/films/seul.mkv', date: '2026-12-25T10:00:00Z'),
      ],
    });
    expect(
      audit.files.where((f) => f.views.single.bulk),
      hasLength(watchedBulkThreshold),
    );
    expect(audit.files.last.views.single.bulk, isFalse);
  });

  test('nouveau : seulement après le contrôle de cette personne', () {
    final file = build({
      'maman': [_item('/data/films/a.mkv', date: '2026-12-26T10:00:00Z')],
    }).files.single;
    expect(isNewSinceReview(file, const {}), isFalse);
    expect(
      isNewSinceReview(file, {'maman': DateTime.utc(2026, 12, 20)}),
      isTrue,
    );
    expect(
      isNewSinceReview(file, {'maman': DateTime.utc(2026, 12, 27)}),
      isFalse,
    );
    expect(isNewSinceReview(file, {'xa': DateTime.utc(2026, 12, 20)}), isFalse);
  });

  test('avancement d\'une saison', () {
    final audit = build({
      'xa': [
        for (final n in [1, 27, 28, 29])
          _item(
            '/data/partage/$n.mkv',
            episode: n,
            date: '2026-12-${'$n'.padLeft(2, '0')}T20:00:00Z',
          ),
      ],
      'maman': [_item('/data/partage/28.mkv', episode: 28)],
    });
    final progress = seasonProgress(audit.users, audit.files);
    expect(progress.map((p) => p.user.name), ['MAMISA', 'XA']);
    expect(episodeRanges(progress.last.seen), 'E1, E27–E29');
    expect(progress.last.last.episodeLabel, 'E29');
    expect(episodeRanges(seenByAllFollowers(audit.files)), 'E28');
  });

  test('tailles lisibles', () {
    expect(formatWatchedSize(700 * 1024 * 1024), '700 Mo');
    expect(formatWatchedSize(1536 * 1024 * 1024), '1,5 Go');
    expect(formatWatchedSize(203 * 1024 * 1024 * 1024), '203 Go');
  });
}
