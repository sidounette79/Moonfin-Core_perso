/// Logique de l'écran Admin > Vus : qui a vu quoi, dans quelle bibliothèque.
///
/// 26.12, Sid : « pouvoir voir dans chaque bibliothèque ce qui a été vu et par
/// qui, sans changer de login », et « les stats d'Emby c'est assez nul, on ne
/// retrouve que les derniers ». Dart pur, sans Flutter : testable seul.
library;

/// À partir de ce pourcentage, une lecture qu'Emby n'a pas cochée « vue »
/// (arrêtée pendant le générique) compte quand même comme vue.
const watchedMinPercent = 90;

/// Au-delà de ce nombre d'éléments cochés le même jour pour une personne, ce
/// n'est pas du visionnage mais un marquage groupé.
const watchedBulkThreshold = 40;

class WatchedFolder {
  final String id;
  final String path;
  const WatchedFolder(this.id, this.path);

  bool contains(String filePath) =>
      filePath == path ||
      filePath.startsWith(path.endsWith('/') ? path : '$path/');
}

class WatchedLibrary {
  final String guid;
  final String name;
  final List<WatchedFolder> folders;
  const WatchedLibrary({
    required this.guid,
    required this.name,
    required this.folders,
  });

  /// Les bibliothèques « OLD … » sont ses archives : reléguées en bas.
  bool get isArchive => RegExp(r'\bold\b', caseSensitive: false).hasMatch(name);

  WatchedFolder? folderFor(String path) {
    for (final folder in folders) {
      if (folder.contains(path)) return folder;
    }
    return null;
  }

  static List<WatchedLibrary> parse(Object? json) => [
    for (final raw in _maps(json))
      WatchedLibrary(
        guid: _str(raw['Guid']) ?? _str(raw['Id']) ?? '',
        name: _str(raw['Name']) ?? '',
        folders: [
          for (final sub in _maps(raw['SubFolders']))
            if (_str(sub['Path']) != null)
              WatchedFolder(_str(sub['Id']) ?? '', _str(sub['Path'])!),
        ],
      ),
  ];
}

/// Bibliothèques qui contiennent au moins un des [paths], dans l'ordre reçu.
List<WatchedLibrary> librariesForPaths(
  List<WatchedLibrary> libraries,
  Iterable<String> paths,
) => [
  for (final library in libraries)
    if (paths.any((p) => library.folderFor(p) != null)) library,
];

class WatchedUser {
  final String id;
  final String name;
  final bool allFolders;
  final Set<String> enabledFolders;
  final Set<String> excludedSubFolders;
  const WatchedUser({
    required this.id,
    required this.name,
    this.allFolders = false,
    this.enabledFolders = const {},
    this.excludedSubFolders = const {},
  });

  bool canSee(WatchedLibrary library, WatchedFolder folder) =>
      (allFolders || enabledFolders.contains(library.guid)) &&
      !excludedSubFolders.contains('${library.guid}_${folder.id}');

  static List<WatchedUser> parse(Object? json) {
    final users = <WatchedUser>[];
    for (final raw in _maps(json)) {
      final id = _str(raw['Id']);
      final policy = raw['Policy'];
      if (id == null || policy is! Map || policy['IsDisabled'] == true) {
        continue;
      }
      users.add(
        WatchedUser(
          id: id,
          name: _str(raw['Name']) ?? id,
          allFolders: policy['EnableAllFolders'] == true,
          enabledFolders: _strings(policy['EnabledFolders']),
          excludedSubFolders: _strings(policy['ExcludedSubFolders']),
        ),
      );
    }
    users.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return users;
  }
}

/// Une personne a vu un fichier.
class WatchedView {
  final WatchedUser user;
  final DateTime? date;

  /// Renseigné seulement quand Emby n'a pas coché « vu » (90 à 99 %).
  final int? percent;
  bool bulk = false;

  WatchedView(this.user, this.date, {this.percent});
}

class WatchedFile {
  final String id;
  final String name;
  final String path;
  final int size;
  final int? year;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final String? seasonName;
  final int? season;
  final int? episode;
  final int? episodeEnd;
  final List<WatchedView> views = [];

  /// Lectures en cours (y compris un revisionnage) : personne → pourcentage.
  final Map<WatchedUser, int> started = {};

  /// Bibliothèques (accessibles à au moins une personne) qui montrent ce fichier.
  List<WatchedLibrary> libraries = const [];

  /// Personnes qui ont accès au fichier et ne l'ont pas encore vu.
  List<WatchedUser> notSeenBy = const [];

  WatchedFile({
    required this.id,
    required this.name,
    required this.path,
    this.size = 0,
    this.year,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.seasonName,
    this.season,
    this.episode,
    this.episodeEnd,
  });

  bool get isEpisode => seriesName != null || seriesId != null;

  WatchedView? viewOf(WatchedUser user) {
    for (final view in views) {
      if (view.user.id == user.id) return view;
    }
    return null;
  }

  /// Date du visionnage le plus récent, pour [user] ou toutes personnes.
  DateTime? lastDate([WatchedUser? user]) {
    DateTime? last;
    for (final view in views) {
      if (user != null && view.user.id != user.id) continue;
      final date = view.date;
      if (date != null && (last == null || date.isAfter(last))) last = date;
    }
    return last;
  }

  /// « E48 », « E48-E49 » pour un fichier double, sinon le titre.
  String get episodeLabel {
    final first = episode;
    if (first == null) return name;
    final last = episodeEnd;
    return last != null && last > first ? 'E$first-E$last' : 'E$first';
  }

  static WatchedFile fromJson(Map<dynamic, dynamic> raw) => WatchedFile(
    id: _str(raw['Id']) ?? '',
    name: _str(raw['Name']) ?? '',
    path: _str(raw['Path']) ?? '',
    size: _int(raw['Size']) ?? 0,
    year: _int(raw['ProductionYear']),
    seriesId: _str(raw['SeriesId']),
    seriesName: _str(raw['SeriesName']),
    seasonId: _str(raw['SeasonId']),
    seasonName: _str(raw['SeasonName']),
    season: _int(raw['ParentIndexNumber']),
    episode: _int(raw['IndexNumber']),
    episodeEnd: _int(raw['IndexNumberEnd']),
  );
}

class WatchedAudit {
  final List<WatchedUser> users;
  final List<WatchedLibrary> libraries;

  /// Fichiers vus par au moins une personne, chacun une seule fois.
  final List<WatchedFile> files;
  const WatchedAudit({
    required this.users,
    required this.libraries,
    required this.files,
  });

  /// [played] et [resumable] : réponses `/Users/{id}/Items` par personne.
  static WatchedAudit build({
    required List<WatchedUser> users,
    required List<WatchedLibrary> libraries,
    required Map<String, Object?> played,
    required Map<String, Object?> resumable,
  }) {
    final byPath = <String, WatchedFile>{};
    final startedOnly = <String, Map<WatchedUser, int>>{};

    WatchedFile? fileFor(Map<dynamic, dynamic> raw) {
      final path = _str(raw['Path']);
      if (path == null) return null;
      return byPath.putIfAbsent(path, () => WatchedFile.fromJson(raw));
    }

    for (final user in users) {
      for (final raw in _items(played[user.id])) {
        final file = fileFor(raw);
        if (file == null || file.viewOf(user) != null) continue;
        file.views.add(WatchedView(user, _playedDate(raw)));
      }
      for (final raw in _items(resumable[user.id])) {
        final path = _str(raw['Path']);
        final data = raw['UserData'];
        final percent = data is Map ? _int(data['PlayedPercentage']) : null;
        if (path == null || percent == null || percent < 1) continue;
        if (percent < watchedMinPercent) {
          (startedOnly[path] ??= {})[user] = percent;
          continue;
        }
        final file = fileFor(raw);
        if (file == null || file.viewOf(user) != null) continue;
        file.views.add(WatchedView(user, _playedDate(raw), percent: percent));
      }
    }

    final files = byPath.values.toList();
    _flagBulk(files);
    for (final file in files) {
      file.started.addAll(startedOnly[file.path] ?? const {});
      file.libraries = librariesForPaths(libraries, [file.path]);
      file.notSeenBy = [
        for (final user in users)
          if (file.viewOf(user) == null &&
              file.libraries.any(
                (l) => user.canSee(l, l.folderFor(file.path)!),
              ))
            user,
      ];
    }
    return WatchedAudit(users: users, libraries: libraries, files: files);
  }

  static void _flagBulk(List<WatchedFile> files) {
    final perDay = <String, List<WatchedView>>{};
    for (final file in files) {
      for (final view in file.views) {
        final date = view.date;
        if (date == null) continue;
        final key = '${view.user.id}|${date.year}-${date.month}-${date.day}';
        (perDay[key] ??= []).add(view);
      }
    }
    for (final views in perDay.values) {
      if (views.length < watchedBulkThreshold) continue;
      for (final view in views) {
        view.bulk = true;
      }
    }
  }
}

/// Vu depuis le dernier contrôle ? [reviewed] : id de personne → date du
/// dernier contrôle. Une personne jamais contrôlée n'a pas de « nouveau ».
bool isNewSinceReview(
  WatchedFile file,
  Map<String, DateTime> reviewed, [
  WatchedUser? user,
]) => file.views.any((view) {
  if (user != null && view.user.id != user.id) return false;
  final date = view.date;
  final last = reviewed[view.user.id];
  return date != null && last != null && date.isAfter(last);
});

int totalSize(Iterable<WatchedFile> files) =>
    files.fold(0, (sum, file) => sum + file.size);

/// Numéros d'épisodes en plages : « E1, E3–E5 », puis le compte de ceux qui
/// n'en ont pas (émissions classées par date).
String episodeRanges(Iterable<WatchedFile> files) {
  final numbers = <int>{};
  var unnumbered = 0;
  for (final file in files) {
    final first = file.episode;
    if (first == null) {
      unnumbered++;
      continue;
    }
    final last = file.episodeEnd ?? first;
    for (var n = first; n <= last || n == first; n++) {
      numbers.add(n);
    }
  }
  final sorted = numbers.toList()..sort();
  final parts = <String>[];
  for (var i = 0; i < sorted.length;) {
    var j = i;
    while (j + 1 < sorted.length && sorted[j + 1] == sorted[j] + 1) {
      j++;
    }
    parts.add(i == j ? 'E${sorted[i]}' : 'E${sorted[i]}–E${sorted[j]}');
    i = j + 1;
  }
  if (unnumbered > 0) parts.add('$unnumbered sans numéro');
  return parts.join(', ');
}

int compareEpisodes(WatchedFile a, WatchedFile b) {
  final bySeason = (a.season ?? 1 << 30).compareTo(b.season ?? 1 << 30);
  if (bySeason != 0) return bySeason;
  final byEpisode = (a.episode ?? 1 << 30).compareTo(b.episode ?? 1 << 30);
  return byEpisode != 0 ? byEpisode : a.name.compareTo(b.name);
}

/// Où en est une personne dans une saison.
class SeasonProgress {
  final WatchedUser user;
  final List<WatchedFile> seen;
  const SeasonProgress(this.user, this.seen);

  /// Le dernier regardé : date la plus récente, puis numéro le plus haut
  /// (toute une saison peut porter la même date après un marquage groupé).
  WatchedFile get last => seen.reduce((a, b) {
    final da = a.viewOf(user)?.date, db = b.viewOf(user)?.date;
    if (da != null && db != null && da != db) return da.isAfter(db) ? a : b;
    if ((da == null) != (db == null)) return da == null ? b : a;
    return compareEpisodes(a, b) >= 0 ? a : b;
  });
}

/// [files] : tous les épisodes vus d'une même saison.
List<SeasonProgress> seasonProgress(
  List<WatchedUser> users,
  List<WatchedFile> files,
) => [
  for (final user in users)
    if (files.any((f) => f.viewOf(user) != null))
      SeasonProgress(user, [
        for (final file in files)
          if (file.viewOf(user) != null) file,
      ]),
];

/// Épisodes vus par toutes les personnes qui suivent la saison : ce qui peut
/// partir sans priver personne. Vide s'il n'y a qu'une seule personne.
List<WatchedFile> seenByAllFollowers(List<WatchedFile> files) {
  final followers = <String>{
    for (final file in files) ...[
      for (final view in file.views) view.user.id,
      for (final user in file.started.keys) user.id,
    ],
  };
  if (followers.length < 2) return const [];
  return [
    for (final file in files)
      if (file.views.length == followers.length) file,
  ];
}

String formatWatchedSize(int bytes) {
  const mo = 1024 * 1024, go = mo * 1024, to = go * 1024;
  String fr(double v, int digits) =>
      v.toStringAsFixed(digits).replaceAll('.', ',');
  if (bytes >= to) return '${fr(bytes / to, 2)} To';
  if (bytes >= 10 * go) return '${fr(bytes / go, 0)} Go';
  if (bytes >= go) return '${fr(bytes / go, 1)} Go';
  return '${fr(bytes / mo, 0)} Mo';
}

String formatWatchedDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}.'
    '${d.month.toString().padLeft(2, '0')}.${d.year}';

DateTime? _playedDate(Map<dynamic, dynamic> raw) {
  final data = raw['UserData'];
  final text = data is Map ? _str(data['LastPlayedDate']) : null;
  return text == null ? null : DateTime.tryParse(text)?.toLocal();
}

Iterable<Map<dynamic, dynamic>> _items(Object? json) =>
    _maps(json is Map ? json['Items'] : json);

Iterable<Map<dynamic, dynamic>> _maps(Object? json) =>
    json is List ? json.whereType<Map<dynamic, dynamic>>() : const [];

Set<String> _strings(Object? json) =>
    json is List ? json.map((e) => e.toString()).toSet() : const {};

String? _str(Object? value) {
  final text = value?.toString();
  return text == null || text.isEmpty ? null : text;
}

int? _int(Object? value) => value is num ? value.toInt() : null;
