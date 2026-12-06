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

  /// Nombre de visions connu pour [itemId], 0 si inconnu.
  int viewCount(String? itemId) => itemId == null ? 0 : (_views[itemId]?.length ?? 0);

  /// Dates (locales, plus récente d'abord) des visions de [itemId].
  List<DateTime> viewDates(String? itemId) => itemId == null ? const [] : (_views[itemId] ?? const []);

  /// Relance le chargement avec le dernier client connu (écrans de détail).
  Future<void> ensureLoaded() async {
    final c = _lastClient;
    if (c != null) await refresh(c);
  }

  Future<void> refresh(MediaServerClient client, {bool force = false}) async {
    _lastClient = client;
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
        final when = DateTime.tryParse('${r[1]}'.replaceFirst(' ', 'T') + 'Z');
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
        for (final (when, secs) in list) {
          acc += secs;
          if (acc >= runtime * _completionRatio) {
            (map[id] ??= []).add(when.toLocal());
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
