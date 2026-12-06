import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:server_core/server_core.dart';

/// Historique de visionnage par film/épisode, lu dans le plugin Playback
/// Reporting d'Emby. Les listes Emby ne renvoient jamais `PlayCount`, d'où
/// cette source séparée. Une « vision » = un jour où l'item a été regardé au
/// moins [_minSecondsPerView] secondes en tout (une pause reprise le soir
/// même ne compte pas deux fois).
class PlayHistoryService extends ChangeNotifier {
  PlayHistoryService._();
  static final PlayHistoryService instance = PlayHistoryService._();

  static const _minSecondsPerView = 600;
  static const _refreshEvery = Duration(minutes: 10);

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 20),
  ));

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
      final sql = "SELECT ItemId, substr(DateCreated,1,10) AS d, SUM(PlayDuration) AS s "
          "FROM PlaybackActivity WHERE UserId = '${userId.replaceAll('-', '')}' "
          "OR UserId = '$userId' GROUP BY ItemId, d HAVING SUM(PlayDuration) >= $_minSecondsPerView "
          "ORDER BY d DESC";
      final response = await _dio.post(
        '${client.baseUrl}/user_usage_stats/submit_custom_query',
        data: {'CustomQueryString': sql, 'ReplaceUserId': false},
        options: Options(headers: {
          'Authorization': buildServerAuthorizationHeader(
            scheme: 'MediaBrowser',
            deviceInfo: client.deviceInfo,
            accessToken: token,
          ),
          'Content-Type': 'application/json',
        }),
      );
      final results = (response.data is Map ? response.data['results'] : null) as List?;
      if (results == null) {
        _unavailable = true;
        _loadedFor = key;
        return;
      }
      final map = <String, List<DateTime>>{};
      for (final row in results) {
        final r = row as List;
        final id = r[0].toString();
        final day = DateTime.tryParse('${r[1]}T12:00:00Z');
        if (day == null) continue;
        (map[id] ??= []).add(day.toLocal());
      }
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
