import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

/// Historique de visionnage par film/épisode, lu dans le plugin Playback
/// Reporting d'Emby. Les listes Emby ne renvoient jamais `PlayCount`, d'où
/// cette source séparée. Une « vision » = un visionnage terminé (temps de
/// lecture cumulé ≥ 80 % de la durée), pas un jour de lecture.
class PlayHistoryService extends ChangeNotifier {
  PlayHistoryService._();
  static final PlayHistoryService instance = PlayHistoryService._();

  static const _completionRatio = 0.8;
  static const _refreshEvery = Duration(minutes: 10);

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 20),
  ));

  final Map<String, double> _runtimeSecs = {};
  Map<String, List<DateTime>> _views = const {};
  DateTime? _loadedAt;
  String? _loadedFor;
  bool _loading = false;
  bool _unavailable = false;
  MediaServerClient? _lastClient;

  /// 08.12, Sid : « le +1 ne fonctionne pas » - Playback Reporting n'a pas la
  /// première passe (Supernatural : 1 seule vision enregistrée par épisode
  /// alors qu'elle les avait déjà tous vus). Patoune TV, lui, garde tout
  /// l'historique (imports, cycles précédents) : on prend le plus grand des
  /// deux.
  static const _patouneBase = 'https://patounetv.sidounette.ch';
  Map<String, int> _patouneCounts = const {};
  DateTime? _patouneLoadedAt;
  bool _patouneLoading = false;

  Future<void> _refreshPatoune(MediaServerClient client, {bool force = false}) async {
    final token = client.accessToken;
    if (token == null || token.isEmpty || _patouneLoading) return;
    final fresh = _patouneLoadedAt != null &&
        DateTime.now().difference(_patouneLoadedAt!) < _refreshEvery;
    if (fresh && !force) return;
    _patouneLoading = true;
    try {
      final response = await _dio.get(
        '$_patouneBase/api/widget/watch-stats',
        options: Options(headers: {
          'X-Emby-Token': token,
          if (client.userId != null) 'X-Emby-UserId': client.userId!,
        }),
      );
      final raw = (response.data is Map ? response.data['counts'] : null) as Map?;
      if (raw == null) return;
      _patouneCounts = {
        for (final e in raw.entries) e.key.toString(): (e.value as num).toInt(),
      };
      _patouneLoadedAt = DateTime.now();
      notifyListeners();
    } catch (_) {
      // Patoune TV injoignable: on reste sur ce que sait Emby.
    } finally {
      _patouneLoading = false;
    }
  }

  /// « Prochain épisode » selon Patoune TV (cycle courant, donc juste en
  /// deuxième lecture). null si Patoune ne suit pas la série ou est injoignable.
  Future<String?> patouneNextEpisodeId(MediaServerClient client, String seriesId) async {
    final token = client.accessToken;
    if (token == null || token.isEmpty) return null;
    try {
      final response = await _dio.get(
        '$_patouneBase/api/widget/next-episode',
        queryParameters: {'seriesEmbyItemId': seriesId},
        options: Options(headers: {
          'X-Emby-Token': token,
          if (client.userId != null) 'X-Emby-UserId': client.userId!,
        }),
      );
      final id = response.data is Map ? response.data['embyItemId'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } catch (_) {
      return null;
    }
  }

  /// Nombre de visions connu pour [itemId], 0 si inconnu.
  int viewCount(String? itemId) {
    if (itemId == null) return 0;
    final emby = _views[itemId]?.length ?? 0;
    final patoune = _patouneCounts[itemId] ?? 0;
    return emby > patoune ? emby : patoune;
  }

  /// Dates (locales, plus récente d'abord) des visions de [itemId].
  List<DateTime> viewDates(String? itemId) => itemId == null ? const [] : (_views[itemId] ?? const []);

  /// Relance le chargement avec le dernier client connu (écrans de détail).
  Future<void> ensureLoaded() async {
    final c = _lastClient;
    if (c != null) await refresh(c);
  }

  Future<void> refresh(MediaServerClient client, {bool force = false}) async {
    _lastClient = client;
    unawaited(_refreshPatoune(client, force: force));
    final userId = client.userId;
    final token = client.accessToken;
    if (userId == null || token == null || token.isEmpty) return;
    if (!RegExp(r'^[0-9a-fA-F-]{8,40}$').hasMatch(userId)) return;
    final key = '${client.baseUrl}|$userId';
    if (_loading) return;
    if (_unavailable && _loadedFor == key && !force) return;
    final fresh = _loadedAt != null &&
        _loadedFor == key &&
        DateTime.now().difference(_loadedAt!) < _refreshEvery;
    if (fresh && !force) return;
    _loading = true;
    try {
      final headers = {
        'Authorization': buildServerAuthorizationHeader(
          scheme: 'MediaBrowser',
          deviceInfo: client.deviceInfo,
          accessToken: token,
        ),
        'Content-Type': 'application/json',
      };
      final sql = "SELECT ItemId, DateCreated, PlayDuration FROM PlaybackActivity "
          "WHERE UserId = '${userId.replaceAll('-', '')}' OR UserId = '$userId' "
          "ORDER BY ItemId, DateCreated";
      final response = await _dio.post(
        '${client.baseUrl}/user_usage_stats/submit_custom_query',
        data: {'CustomQueryString': sql, 'ReplaceUserId': false},
        options: Options(headers: headers),
      );
      final results = (response.data is Map ? response.data['results'] : null) as List?;
      if (results == null) {
        _unavailable = true;
        _loadedFor = key;
        return;
      }
      final sessions = <String, List<(DateTime, double)>>{};
      for (final row in results) {
        final r = row as List;
        final when = DateTime.tryParse('${'${r[1]}'.replaceFirst(' ', 'T')}Z');
        final secs = double.tryParse('${r[2]}') ?? 0;
        if (when == null || secs <= 0) continue;
        (sessions[r[0].toString()] ??= []).add((when, secs));
      }

      final missing = sessions.keys.where((id) => !_runtimeSecs.containsKey(id)).toList();
      for (var i = 0; i < missing.length; i += 100) {
        final chunk = missing.sublist(i, (i + 100).clamp(0, missing.length));
        final items = await _dio.get(
          '${client.baseUrl}/Users/$userId/Items',
          queryParameters: {'Ids': chunk.join(','), 'Fields': 'RunTimeTicks', 'Recursive': 'true'},
          options: Options(headers: headers),
        );
        for (final it in (items.data['Items'] as List? ?? const [])) {
          final ticks = (it['RunTimeTicks'] as num?)?.toDouble();
          if (ticks != null && ticks > 0) _runtimeSecs[it['Id'].toString()] = ticks / 1e7;
        }
        for (final id in chunk) {
          _runtimeSecs.putIfAbsent(id, () => 0);
        }
      }

      // Une vision = le temps de lecture cumulé atteint 80 % de la durée.
      // Un film regardé en deux soirs compte une fois; la vision suivante
      // repart de zéro.
      final map = <String, List<DateTime>>{};
      sessions.forEach((id, list) {
        final runtime = _runtimeSecs[id] ?? 0;
        if (runtime <= 0) return;
        var acc = 0.0;
        for (final (at, secs) in list) {
          acc += secs;
          if (acc >= runtime * _completionRatio) {
            (map[id] ??= []).add(at.toLocal());
            acc = 0;
          }
        }
        map[id]?.sort((a, b) => b.compareTo(a));
      });
      _views = map;
      _loadedAt = DateTime.now();
      _loadedFor = key;
      _unavailable = false;
      notifyListeners();
    } catch (_) {
      // Réservé aux administrateurs: sans accès on retombe sur LastPlayedDate.
      _unavailable = true;
      _loadedFor = key;
    } finally {
      _loading = false;
    }
  }
}
