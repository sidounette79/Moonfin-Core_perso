import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

import 'watched_audit.dart';

/// Charge ce que chaque compte Emby a vu (écran Admin > Vus) et retient la
/// date du dernier contrôle par personne.
///
/// Tout passe par le compte administrateur connecté. La date de contrôle est
/// rangée dans les préférences d'affichage d'Emby, donc commune au téléphone
/// et à la TV.
class WatchedAuditService extends ChangeNotifier {
  WatchedAuditService._();
  static final WatchedAuditService instance = WatchedAuditService._();

  static const _prefsId = 'carba-vus';
  static const _prefsClient = 'carbatv';
  static const _reviewPrefix = 'controle_';
  static const _refreshEvery = Duration(minutes: 5);
  static const _librariesRefreshEvery = Duration(hours: 1);
  static const _fields = 'Path,Size,UserDataLastPlayedDate,ProductionYear';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );

  WatchedAudit? _audit;
  WatchedAudit? get audit => _audit;

  DateTime? _loadedAt;
  DateTime? get loadedAt => _loadedAt;

  bool _loading = false;
  bool get loading => _loading;

  Object? _error;
  Object? get error => _error;

  /// Comptes qu'Emby a refusé de lire : à dire à l'écran plutôt que de laisser
  /// croire qu'ils n'ont rien vu.
  List<String> _failedUsers = const [];
  List<String> get failedUsers => _failedUsers;

  Map<String, DateTime> _reviewed = const {};
  Map<String, DateTime> get reviewed => _reviewed;

  String? _loadedFor;

  @visibleForTesting
  void setForTest(WatchedAudit audit, Map<String, DateTime> reviewed) {
    _audit = audit;
    _reviewed = reviewed;
    _loadedAt = DateTime.now();
    notifyListeners();
  }

  List<WatchedLibrary> _libraries = const [];
  DateTime? _librariesLoadedAt;
  String? _librariesFor;
  Future<List<WatchedLibrary>>? _librariesRequest;

  String _keyOf(MediaServerClient client) =>
      '${client.baseUrl}|${client.userId}';

  Options _options(MediaServerClient client) => Options(
    headers: {
      'Authorization': buildServerAuthorizationHeader(
        scheme: 'MediaBrowser',
        deviceInfo: client.deviceInfo,
        accessToken: client.accessToken,
      ),
    },
  );

  Future<Object?> _get(
    MediaServerClient client,
    String path, [
    Map<String, dynamic>? query,
  ]) async {
    final response = await _dio.get<Object?>(
      '${client.baseUrl}$path',
      queryParameters: query,
      options: _options(client),
    );
    return response.data;
  }

  /// Dossiers des bibliothèques, gardés en mémoire (fiches et écran Vus).
  Future<List<WatchedLibrary>> libraries(
    MediaServerClient client, {
    bool force = false,
  }) async {
    final key = _keyOf(client);
    final fresh =
        _librariesFor == key &&
        _librariesLoadedAt != null &&
        DateTime.now().difference(_librariesLoadedAt!) < _librariesRefreshEvery;
    if (fresh && !force) return _libraries;
    final pending = _librariesRequest;
    if (pending != null && _librariesFor == key) return pending;
    if (_librariesFor != key) _librariesLoadedAt = null;
    _librariesFor = key;
    final request = _get(client, '/Library/SelectableMediaFolders').then((raw) {
      _libraries = WatchedLibrary.parse(raw);
      _librariesLoadedAt = DateTime.now();
      return _libraries;
    });
    _librariesRequest = request;
    try {
      return await request;
    } finally {
      _librariesRequest = null;
    }
  }

  /// Chemins d'un élément, quand la fiche ne les a pas reçus.
  Future<List<String>> pathsOf(MediaServerClient client, String itemId) async {
    final raw = await _get(client, '/Users/${client.userId}/Items/$itemId', {
      'Fields': 'Path,MediaSources',
    });
    return raw is Map ? pathsIn(raw) : const [];
  }

  static List<String> pathsIn(Map<dynamic, dynamic> raw) {
    final sources = raw['MediaSources'];
    return {
      if (raw['Path'] is String) raw['Path'] as String,
      if (sources is List)
        for (final source in sources)
          if (source is Map && source['Path'] is String)
            source['Path'] as String,
    }.toList();
  }

  Future<void> refresh(MediaServerClient client, {bool force = false}) async {
    final token = client.accessToken;
    if (_loading || token == null || token.isEmpty) return;
    final key = _keyOf(client);
    final fresh =
        _audit != null &&
        _loadedFor == key &&
        DateTime.now().difference(_loadedAt!) < _refreshEvery;
    if (fresh && !force) return;
    _loading = true;
    _error = null;
    if (_loadedFor != key) _audit = null;
    notifyListeners();
    final startedAt = DateTime.now();
    try {
      final (libraryList, rawUsers, reviewed) = await (
        libraries(client, force: force),
        _get(client, '/Users'),
        _readReviewed(client),
      ).wait;
      final users = WatchedUser.parse(rawUsers);
      final played = <String, Object?>{};
      final resumable = <String, Object?>{};
      final failed = <String>[];
      await Future.wait([
        for (final user in users)
          () async {
            try {
              played[user.id] = await _items(client, user, {
                'IsPlayed': 'true',
              });
              resumable[user.id] = await _items(client, user, {
                'Filters': 'IsResumable',
              });
            } on DioException {
              failed.add(user.name);
            }
          }(),
      ]);
      if (users.isNotEmpty && failed.length == users.length) {
        throw StateError('Emby refuse de donner les lectures des comptes.');
      }
      _audit = WatchedAudit.build(
        users: users,
        libraries: libraryList,
        played: played,
        resumable: resumable,
      );
      _failedUsers = failed..sort();
      _reviewed = reviewed;
      _loadedFor = key;
      _loadedAt = startedAt;
    } on ParallelWaitError catch (e) {
      final errors = e.errors as (AsyncError?, AsyncError?, AsyncError?);
      _error = (errors.$1 ?? errors.$2 ?? errors.$3)?.error ?? e;
    } catch (e) {
      _error = e;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<Object?> _items(
    MediaServerClient client,
    WatchedUser user,
    Map<String, dynamic> filter,
  ) => _get(client, '/Users/${user.id}/Items', {
    'Recursive': 'true',
    'IncludeItemTypes': 'Movie,Episode',
    'Fields': _fields,
    'EnableImages': 'false',
    ...filter,
  });

  Future<Map<String, dynamic>> _readPrefs(MediaServerClient client) async {
    final raw = await _get(client, '/DisplayPreferences/$_prefsId', {
      'UserId': client.userId,
      'Client': _prefsClient,
    });
    return raw is Map ? Map<String, dynamic>.from(raw) : {};
  }

  static Map<String, DateTime> _parseReviewed(Object? customPrefs) => {
    if (customPrefs is Map)
      for (final e in customPrefs.entries)
        if (e.key.toString().startsWith(_reviewPrefix))
          e.key.toString().substring(_reviewPrefix.length): ?DateTime.tryParse(
            '${e.value}',
          )?.toLocal(),
  };

  Future<Map<String, DateTime>> _readReviewed(MediaServerClient client) async =>
      _parseReviewed((await _readPrefs(client))['CustomPrefs']);

  /// Enregistre les dates de contrôle ; une date nulle efface la marque
  /// (bouton Annuler). Les préférences sont relues juste avant l'écriture pour
  /// ne pas écraser un contrôle fait sur l'autre appareil.
  Future<void> setReviewed(
    MediaServerClient client,
    Map<String, DateTime?> dates,
  ) async {
    final prefs = await _readPrefs(client);
    final custom = <String, dynamic>{
      if (prefs['CustomPrefs'] is Map)
        for (final e in (prefs['CustomPrefs'] as Map).entries)
          e.key.toString(): e.value,
    };
    for (final e in dates.entries) {
      final date = e.value;
      if (date == null) {
        custom.remove('$_reviewPrefix${e.key}');
      } else {
        custom['$_reviewPrefix${e.key}'] = date.toUtc().toIso8601String();
      }
    }
    await _dio.post<void>(
      '${client.baseUrl}/DisplayPreferences/$_prefsId',
      queryParameters: {'UserId': client.userId, 'Client': _prefsClient},
      data: {
        ...prefs,
        'Id': _prefsId,
        'Client': _prefsClient,
        'CustomPrefs': custom,
      },
      options: _options(client),
    );
    _reviewed = _parseReviewed(custom);
    notifyListeners();
  }
}
