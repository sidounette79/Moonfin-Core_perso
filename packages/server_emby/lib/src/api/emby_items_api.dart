import 'package:dio/dio.dart';
import 'package:server_core/server_core.dart';

class EmbyItemsApi implements ItemsApi {
  final Dio _dio;
  final String Function() _getUserId;

  EmbyItemsApi(this._dio, this._getUserId);

  /// Field names with no Emby equivalent, dropped here rather than at every
  /// call site because a name Emby has never heard of turns down the whole
  /// request. ItemCounts is a Jellyfin name, and the counts it asks for
  /// already come back on Emby's items by name results.
  static const _unknownToEmbyFields = <String>{'ItemCounts'};

  static String? _knownFields(String? fields) {
    if (fields == null) return null;
    if (!_unknownToEmbyFields.any(fields.contains)) return fields;
    final kept = fields
        .split(',')
        .map((field) => field.trim())
        .where(
          (field) => field.isNotEmpty && !_unknownToEmbyFields.contains(field),
        )
        .join(',');
    return kept.isEmpty ? null : kept;
  }

  bool _shouldRetryCollectionFallback(int statusCode) {
    return statusCode == 400 ||
        statusCode == 404 ||
        statusCode == 405 ||
        statusCode == 415 ||
        statusCode == 422;
  }

  @override
  Future<Map<String, dynamic>> getItems({
    bool? serverWide,
    String? parentId,
    List<String>? ids,
    List<String>? includeItemTypes,
    List<String>? excludeItemTypes,
    String? sortBy,
    String? sortOrder,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? searchTerm,
    String? fields,
    List<String>? personIds,
    List<String>? artistIds,
    List<String>? filters,
    List<String>? seriesStatus,
    String? nameStartsWith,
    String? nameLessThan,
    List<String>? genreIds,
    List<String>? genres,
    bool? isFavorite,
    bool? collapseBoxSetItems,
    bool? enableTotalRecordCount,
    String? enableImageTypes,
    int? imageTypeLimit,
    List<String>? tags,
    List<String>? studios,
    DateTime? minPremiereDate,
    String? maxOfficialRating,
    bool? hasParentalRating,
    String? anyProviderIdEquals,
    List<String>? officialRatings,
    List<int>? years,
    List<String>? videoTypes,
    List<String>? audioLanguages,
    List<String>? subtitleLanguages,
    bool? hasSubtitles,
    bool? hasTrailer,
    bool? hasSpecialFeature,
    bool? hasThemeSong,
    bool? hasThemeVideo,
    bool? isHd,
    bool? is4K,
    bool? is3D,
  }) async {
    final queryParams = {
      'ParentId': ?parentId,
      if (ids != null) 'Ids': ids.join(','),
      if (includeItemTypes != null)
        'IncludeItemTypes': includeItemTypes.join(','),
      if (excludeItemTypes != null)
        'ExcludeItemTypes': excludeItemTypes.join(','),
      'SortBy': ?sortBy,
      'SortOrder': ?sortOrder,
      'StartIndex': ?startIndex,
      'Limit': ?limit,
      'Recursive': ?recursive,
      'SearchTerm': ?searchTerm,
      'Fields': ?_knownFields(fields),
      if (personIds != null) 'PersonIds': personIds.join(','),
      if (artistIds != null) 'ArtistIds': artistIds.join(','),
      if (filters != null) 'Filters': filters.join(','),
      if (seriesStatus != null) 'SeriesStatus': seriesStatus.join(','),
      'NameStartsWith': ?nameStartsWith,
      'NameLessThan': ?nameLessThan,
      if (genreIds != null) 'GenreIds': genreIds.join(','),
      // Genres, ratings and tags are pipe delimited so a value holding a comma
      // still arrives whole.
      if (genres != null && genres.isNotEmpty) 'Genres': genres.join('|'),
      if (officialRatings != null && officialRatings.isNotEmpty)
        'OfficialRatings': officialRatings.join('|'),
      if (years != null && years.isNotEmpty) 'Years': years.join(','),
      if (videoTypes != null && videoTypes.isNotEmpty)
        'VideoTypes': videoTypes.join(','),
      if (audioLanguages != null && audioLanguages.isNotEmpty)
        'AudioLanguages': audioLanguages.join(','),
      if (subtitleLanguages != null && subtitleLanguages.isNotEmpty)
        'SubtitleLanguages': subtitleLanguages.join(','),
      'HasSubtitles': ?hasSubtitles,
      'HasTrailer': ?hasTrailer,
      'HasSpecialFeature': ?hasSpecialFeature,
      'HasThemeSong': ?hasThemeSong,
      'HasThemeVideo': ?hasThemeVideo,
      'IsHD': ?isHd,
      'Is4K': ?is4K,
      'Is3D': ?is3D,
      'IsFavorite': ?isFavorite,
      'CollapseBoxSetItems': ?collapseBoxSetItems,
      'EnableTotalRecordCount': ?enableTotalRecordCount,
      'EnableImageTypes': ?enableImageTypes,
      'ImageTypeLimit': ?imageTypeLimit,
      if (tags != null && tags.isNotEmpty) 'Tags': tags.join('|'),
      if (studios != null && studios.isNotEmpty) 'Studios': studios.join('|'),
      if (minPremiereDate != null)
        'MinPremiereDate': minPremiereDate.toUtc().toIso8601String(),
      'MaxOfficialRating': ?maxOfficialRating,
      'HasParentalRating': ?hasParentalRating,
      'AnyProviderIdEquals': ?anyProviderIdEquals,
    };
    final String path;
    if (serverWide == true) {
      path = '/Items';
    } else {
      final userId = _getUserId();
      path = '/Users/$userId/Items';
    }
    final response = await _dio.get(
      path,
      queryParameters: queryParams,
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<QueryFilterValues> getQueryFilters({
    String? parentId,
    List<String>? includeItemTypes,
  }) => readQueryFilters(
    _dio,
    userId: _getUserId(),
    parentId: parentId,
    includeItemTypes: includeItemTypes,
  );

  @override
  Future<Map<String, dynamic>> getPersons({
    required String searchTerm,
    int? limit,
    String? fields,
    String? enableImageTypes,
  }) async {
    final response = await _dio.get(
      '/Persons',
      queryParameters: {
        'UserId': _getUserId(),
        'SearchTerm': searchTerm,
        'Limit': ?limit,
        'Fields': ?_knownFields(fields),
        'EnableImageTypes': ?enableImageTypes,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getItem(
    String itemId, {
    String? mediaSourceId,
    String? fields,
  }) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Users/$userId/Items/$itemId',
      queryParameters: {
        'mediaSourceId': ?mediaSourceId,
        'Fields': ?_knownFields(fields),
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<List<Map<String, dynamic>>> getAncestors(String itemId) async {
    try {
      final response = await _dio.get('/Items/$itemId/Ancestors');
      return ((response.data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<Map<String, dynamic>> getSimilarItems(
    String itemId, {
    int? limit,
    String? bypass,
  }) async {
    final params = <String, dynamic>{
      'Limit': ?limit,
      'bypass': ?bypass,
    };
    final response = await _dio.get(
      '/Items/$itemId/Similar',
      queryParameters: params,
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getNextUp({
    String? seriesId,
    String? parentId,
    int? startIndex,
    int? limit,
    String? fields,
    bool? enableResumable,
    // Emby has no cutoff parameter on this endpoint, so it is accepted and
    // ignored.
    DateTime? nextUpDateCutoff,
    String? enableImageTypes,
    int? imageTypeLimit,
  }) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Shows/NextUp',
      queryParameters: {
        'UserId': userId,
        'SeriesId': ?seriesId,
        'ParentId': ?parentId,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Fields': ?_knownFields(fields),
        'EnableResumable': ?enableResumable,
        'EnableImageTypes': ?enableImageTypes,
        'ImageTypeLimit': ?imageTypeLimit,
      },
    );
    final raw = response.data as Map<String, dynamic>;
    final items = raw['Items'] as List? ?? const [];
    if (items.isNotEmpty || seriesId != null) {
      return raw;
    }
    // Emby 4.10 answers an unscoped Next Up with an empty list however much
    // history the user has, while the same query scoped to a series returns
    // the right episode. Ask per series instead, newest play first, so the row
    // has the contents the server would have given if the wide query worked.
    return _nextUpPerSeries(
      startIndex: startIndex,
      limit: limit,
      fields: fields,
      enableImageTypes: enableImageTypes,
      imageTypeLimit: imageTypeLimit,
      empty: raw,
    );
  }

  /// How many recently played series the per series sweep asks about, and how
  /// many of those it has in flight at once so a small server isn't hit with
  /// the lot in one go.
  static const _nextUpSeriesSweepLimit = 25;
  static const _nextUpSweepConcurrency = 5;

  Future<Map<String, dynamic>> _nextUpPerSeries({
    required int? startIndex,
    required int? limit,
    required String? fields,
    required String? enableImageTypes,
    required int? imageTypeLimit,
    required Map<String, dynamic> empty,
  }) async {
    try {
      final played = await getItems(
        includeItemTypes: const ['Episode'],
        filters: const ['IsPlayed'],
        recursive: true,
        sortBy: 'DatePlayed',
        sortOrder: 'Descending',
        limit: 100,
        fields: 'SeriesId',
      );

      // A set keeps the order it was filled in, so this stays newest play
      // first while dropping the repeats a binged series produces.
      final seriesIds = <String>{};

      // Series begun but not finished come first. The 100 newest plays alone
      // miss them whenever another series was binged since (or when plays
      // carry no date), and those are the ones the row exists for.
      try {
        final series = await getItems(
          includeItemTypes: const ['Series'],
          recursive: true,
          sortBy: 'DatePlayed',
          sortOrder: 'Descending',
          limit: 2000,
          fields: 'RecursiveItemCount',
        );
        for (final item in series['Items'] as List? ?? const []) {
          if (item is! Map) continue;
          final unplayed = (item['UserData'] as Map?)?['UnplayedItemCount'];
          final total = item['RecursiveItemCount'];
          final id = item['Id']?.toString();
          if (id == null || unplayed is! int || total is! int) continue;
          if (unplayed > 0 && unplayed < total) seriesIds.add(id);
        }
      } catch (_) {}
      for (final item in played['Items'] as List? ?? const []) {
        if (item is! Map) continue;
        final id = item['SeriesId']?.toString();
        if (id == null || id.isEmpty) continue;
        seriesIds.add(id);
        if (seriesIds.length >= _nextUpSeriesSweepLimit * 2) break;
      }
      if (seriesIds.isEmpty) return empty;

      final ordered = seriesIds.toList();
      final episodes = <Object?>[];
      for (var i = 0; i < ordered.length; i += _nextUpSweepConcurrency) {
        final batch = ordered.skip(i).take(_nextUpSweepConcurrency);
        episodes.addAll(
          await Future.wait(
            batch.map(
              (id) => _firstNextUpForSeries(
                id,
                fields: fields,
                enableImageTypes: enableImageTypes,
                imageTypeLimit: imageTypeLimit,
              ),
            ),
          ),
        );
      }

      final merged = episodes.nonNulls.toList();
      final from = (startIndex ?? 0).clamp(0, merged.length);
      final to = limit == null
          ? merged.length
          : (from + limit).clamp(from, merged.length);

      return {
        ...empty,
        'Items': merged.sublist(from, to),
        'TotalRecordCount': merged.length,
      };
    } catch (_) {
      // The sweep is a best effort on top of an answer we already have, so
      // anything it throws leaves that answer alone rather than failing the
      // row outright.
      return empty;
    }
  }

  Future<Object?> _firstNextUpForSeries(
    String seriesId, {
    required String? fields,
    required String? enableImageTypes,
    required int? imageTypeLimit,
  }) async {
    final response = await _dio.get(
      '/Shows/NextUp',
      queryParameters: {
        'UserId': _getUserId(),
        'SeriesId': seriesId,
        'Limit': 1,
        'Fields': ?_knownFields(fields),
        'EnableImageTypes': ?enableImageTypes,
        'ImageTypeLimit': ?imageTypeLimit,
      },
    );
    final data = response.data as Map<String, dynamic>;
    final items = data['Items'] as List? ?? const [];
    return items.isEmpty ? null : items.first;
  }

  @override
  Future<Map<String, dynamic>> getResumeItems({
    String? parentId,
    List<String>? includeItemTypes,
    String? mediaTypes,
    int? startIndex,
    int? limit,
    String? fields,
    String? enableImageTypes,
    int? imageTypeLimit,
  }) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Users/$userId/Items/Resume',
      queryParameters: {
        'ParentId': ?parentId,
        if (includeItemTypes != null)
          'IncludeItemTypes': includeItemTypes.join(','),
        'MediaTypes': ?mediaTypes,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Fields': ?_knownFields(fields),
        'EnableImageTypes': ?enableImageTypes,
        'ImageTypeLimit': ?imageTypeLimit,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getLatestItems({
    String? parentId,
    List<String>? includeItemTypes,
    int? limit,
    String? fields,
    String? enableImageTypes,
    int? imageTypeLimit,
  }) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Users/$userId/Items/Latest',
      queryParameters: {
        'ParentId': ?parentId,
        if (includeItemTypes != null)
          'IncludeItemTypes': includeItemTypes.join(','),
        'Limit': ?limit,
        'Fields': ?_knownFields(fields),
        'EnableImageTypes': ?enableImageTypes,
        'ImageTypeLimit': ?imageTypeLimit,
      },
    );

    // /Items/Latest returns a bare array, so normalize it into the
    // same shape as /Items so all callers stay unchanged.
    final list = response.data as List;
    return {
      'Items': list,
      'TotalRecordCount': list.length,
    };
  }

  @override
  Future<Map<String, dynamic>> getRecentlyReleasedItems({
    String? parentId,
    List<String>? includeItemTypes,
    int? limit,
    String? fields,
    String? enableImageTypes,
    int? imageTypeLimit,
    bool recursive = false,
  }) async {
    final response = await _dio.get(
      '/Items',
      queryParameters: {
        'ParentId': ?parentId,
        if (recursive) 'Recursive': true,
        if (includeItemTypes != null)
          'IncludeItemTypes': includeItemTypes.join(','),
        'Limit': ?limit,
        'Fields': ?_knownFields(fields),
        'EnableImageTypes': ?enableImageTypes,
        'ImageTypeLimit': ?imageTypeLimit,
        'SortBy' : 'PremiereDate',
        'SortOrder' : 'Descending',
        'MaxPremiereDate': DateTime.now().toUtc().toIso8601String(),
      },
    );

    // /Items/Latest returns a bare array, so normalize it into the
    // same shape as /Items so all callers stay unchanged.
    final data = response.data;
    if (data is List) {
      return {'Items': data, 'TotalRecordCount': data.length};
    }
    return data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getSeasons(
    String seriesId, {
    String? fields,
  }) async {
    final response = await _dio.get(
      '/Shows/$seriesId/Seasons',
      queryParameters: {
        'Fields': ?_knownFields(fields),
        'UserId': _getUserId(),
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getEpisodes(
    String seriesId, {
    String? seasonId,
    String? fields,
  }) async {
    // 27.09, Sid: "badge vu absent" (visually confirmed against the real
    // Emby app on the exact same season) - traced to here: /Shows/{Id}/
    // Episodes only attaches per-user UserData (Played, PlayedPercentage,
    // etc.) when a UserId is supplied, unlike every other call in this file
    // (getThemeMedia, getPlaylists, getArtists...) which already does. Every
    // episode was silently coming back with no UserData at all, so
    // AggregatedItem.isPlayed defaulted to false regardless of the real
    // watched state - same root cause across every detail layout (modern,
    // nouveau, minimalist, spotlight), since they all share this one call.
    final response = await _dio.get(
      '/Shows/$seriesId/Episodes',
      queryParameters: {
        'UserId': _getUserId(),
        'SeasonId': ?seasonId,
        'Fields': ?_knownFields(fields),
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getThemeMedia(
    String itemId, {
    bool inheritFromParent = true,
  }) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Items/$itemId/ThemeMedia',
      queryParameters: {
        'UserId': userId,
        'InheritFromParent': inheritFromParent,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getPlaylists() async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Users/$userId/Items',
      queryParameters: {
        'IncludeItemTypes': 'Playlist',
        'Recursive': true,
        'SortBy': 'SortName',
        'SortOrder': 'Ascending',
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getArtists({
    String? parentId,
    String? userId,
    String? sortBy,
    String? sortOrder,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? fields,
    String? nameStartsWith,
    String? nameLessThan,
    bool? isFavorite,
  }) async {
    final response = await _dio.get(
      '/Artists',
      queryParameters: {
        'ParentId': ?parentId,
        'UserId': ?userId,
        'SortBy': ?sortBy,
        'SortOrder': ?sortOrder,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Recursive': ?recursive,
        'Fields': ?_knownFields(fields),
        'NameStartsWith': ?nameStartsWith,
        'NameLessThan': ?nameLessThan,
        'IsFavorite': ?isFavorite,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getAlbumArtists({
    String? parentId,
    String? userId,
    String? sortBy,
    String? sortOrder,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? fields,
    String? nameStartsWith,
    String? nameLessThan,
    bool? isFavorite,
  }) async {
    final response = await _dio.get(
      '/Artists/AlbumArtists',
      queryParameters: {
        'ParentId': ?parentId,
        'UserId': ?userId,
        'SortBy': ?sortBy,
        'SortOrder': ?sortOrder,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Recursive': ?recursive,
        'Fields': ?_knownFields(fields),
        'NameStartsWith': ?nameStartsWith,
        'NameLessThan': ?nameLessThan,
        'IsFavorite': ?isFavorite,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getPlaylistItems(
    String playlistId, {
    int? startIndex,
    int? limit,
  }) async {
    final response = await _dio.get(
      '/Playlists/$playlistId/Items',
      queryParameters: {
        'Fields':
            'BasicSyncInfo,PrimaryImageAspectRatio,RunTimeTicks,Artists,AlbumArtist,IndexNumber,MediaType,PlaylistItemId,BackdropImageTags,ParentBackdropImageTags,ParentBackdropItemId,SeriesName,ParentIndexNumber,Genres,Chapters,Overview,UserData,MediaStreams',
        'EnableImageTypes': 'Primary,Backdrop,Logo,Thumb',
        'ImageTypeLimit': 1,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> createPlaylist({
    required String name,
    List<String>? itemIds,
  }) async {
    final response = await _dio.post(
      '/Playlists',
      data: {'Name': name, 'Ids': ?itemIds},
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> createCollection({
    required String name,
    List<String>? itemIds,
  }) async {
    final hasItems = itemIds != null && itemIds.isNotEmpty;
    final ids = hasItems ? itemIds.join(',') : null;
    final queryParameters = <String, dynamic>{
      'name': name,
      'Name': name,
      'ids': ?ids,
      'Ids': ?ids,
    };

    Response<dynamic> response;
    try {
      response = await _dio.post(
        '/Collections',
        queryParameters: queryParameters,
      );
    } on DioException catch (error) {
      final statusCode = error.response?.statusCode ?? 0;
      if (!_shouldRetryCollectionFallback(statusCode)) {
        rethrow;
      }

      response = await _dio.post(
        '/Collections',
        queryParameters: queryParameters,
        data: {
          'Name': name,
          if (hasItems) 'Ids': itemIds,
        },
      );
    }

    final data = response.data;
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is Map) {
      return data.cast<String, dynamic>();
    }
    return <String, dynamic>{};
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> itemIds) async {
    await _dio.post(
      '/Playlists/$playlistId/Items',
      queryParameters: {'Ids': itemIds.join(',')},
    );
  }

  @override
  Future<void> addToCollection(String collectionId, List<String> itemIds) async {
    final ids = itemIds.join(',');
    final path = '/Collections/$collectionId/Items';

    Future<void> send({
      String? queryKey,
      bool includeBody = false,
    }) async {
      await _dio.post(
        path,
        queryParameters: queryKey == null ? null : {queryKey: ids},
        data: includeBody
            ? {
                'Ids': itemIds,
                'ids': ids,
              }
            : null,
      );
    }

    for (final queryKey in const ['Ids', 'ids']) {
      try {
        await send(queryKey: queryKey);
        return;
      } on DioException catch (error) {
        final statusCode = error.response?.statusCode ?? 0;
        if (!_shouldRetryCollectionFallback(statusCode)) {
          rethrow;
        }
      }
    }

    await send(includeBody: true);
  }

  @override
  Future<void> removeFromCollection(
    String collectionId,
    List<String> itemIds,
  ) async {
    await _dio.delete(
      '/Collections/$collectionId/Items',
      queryParameters: {'Ids': itemIds.join(',')},
    );
  }

  @override
  Future<void> removeFromPlaylist(
    String playlistId,
    List<String> entryIds,
  ) async {
    await _dio.delete(
      '/Playlists/$playlistId/Items',
      queryParameters: {'EntryIds': entryIds.join(',')},
    );
  }

  @override
  Future<void> movePlaylistItem(
    String playlistId,
    String playlistItemId,
    int newIndex,
  ) async {
    await _dio.post(
      '/Playlists/$playlistId/Items/$playlistItemId/Move/$newIndex',
    );
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {
    await _dio.post('/Playlists/$playlistId', data: {'Name': name});
  }

  @override
  Future<void> deleteItem(String itemId) async {
    await _dio.delete('/Items/$itemId');
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    await deleteItem(playlistId);
  }

  @override
  Future<Map<String, dynamic>> getGenres({
    String? parentId,
    String? userId,
    String? sortBy,
    String? sortOrder,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? fields,
    List<String>? includeItemTypes,
  }) async {
    final response = await _dio.get(
      '/Genres',
      queryParameters: {
        'ParentId': ?parentId,
        // Defaulted rather than left to callers. Without a user the server
        // answers across every library, including ones this account can't see.
        'UserId': userId ?? _getUserId(),
        'SortBy': ?sortBy,
        'SortOrder': ?sortOrder,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Recursive': ?recursive,
        'Fields': ?_knownFields(fields),
        if (includeItemTypes != null && includeItemTypes.isNotEmpty)
          'IncludeItemTypes': includeItemTypes.join(','),
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getStudios({
    String? parentId,
    String? userId,
    String? sortBy,
    String? sortOrder,
    int? startIndex,
    int? limit,
    bool? recursive,
    String? fields,
    List<String>? includeItemTypes,
  }) async {
    final response = await _dio.get(
      '/Studios',
      queryParameters: {
        'ParentId': ?parentId,
        'UserId': ?userId,
        'SortBy': ?sortBy,
        'SortOrder': ?sortOrder,
        'StartIndex': ?startIndex,
        'Limit': ?limit,
        'Recursive': ?recursive,
        'Fields': ?_knownFields(fields),
        if (includeItemTypes != null && includeItemTypes.isNotEmpty)
          'IncludeItemTypes': includeItemTypes.join(','),
      },
    );
    return response.data as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> getLyrics(String itemId) async {
    return const {'Lyrics': []};
  }

  List<Map<String, dynamic>> _parseItemListResponse(dynamic data) {
    if (data is List) return data.cast<Map<String, dynamic>>();
    if (data is Map<String, dynamic>) {
      final items = data['Items'] as List?;
      if (items == null) return const [];
      return items
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList(growable: false);
    }
    return const [];
  }

  @override
  Future<List<Map<String, dynamic>>> getLocalTrailers(String itemId) async {
    final userId = _getUserId();
    final response = await _dio.get(
      '/Users/$userId/Items/$itemId/LocalTrailers',
    );
    return _parseItemListResponse(response.data);
  }

  @override
  Future<List<Map<String, dynamic>>> getIntros(String itemId) async {
    final userId = _getUserId();
    final response = await _dio.get('/Users/$userId/Items/$itemId/Intros');
    return _parseItemListResponse(response.data);
  }

  @override
  Future<List<Map<String, dynamic>>> getSpecialFeatures(String itemId) async {
    try {
      final response = await _dio.get('/Items/$itemId/SpecialFeatures');
      final data = response.data;
      if (data is List) {
        return data.cast<Map<String, dynamic>>();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<Map<String, dynamic>>> getMediaSegments(String itemId) async {
    // 02.10, Sid: "on peut aussi envisager de dissocier ça d'emby et de
    // l'injecter direct dans Moon" - one night proved Emby's native
    // Chapters field isn't a safe place to keep these: its own scheduled
    // tasks (Refresh Recently Aired Episodes, Detect Episode Intros) can
    // silently clear or regenerate it, with no concept of "managed"
    // chapters, and LockedFields doesn't protect it either (tested live).
    // The ChapterWriter plugin now also keeps its own private JSON store
    // nothing else on the server has any reason to touch - try that
    // first. Still falls back to the chapter-based parse below for
    // anything only EVER written by something OTHER than this tool
    // (Emby's own native intro detection, TheIntroDB, EmbyCredits), since
    // none of those know about this store.
    try {
      final response = await _dio.get(
        '/ChapterWriter/GetSegments',
        queryParameters: {'ItemId': itemId},
      );
      final stored = response.data;
      if (stored is Map && stored.isNotEmpty) {
        // Credits/Recap/Preview without a stored end run "to the end of
        // the item" by convention (same as the chapter-based parse
        // below) - that needs the item's actual runtime, fetched only
        // when something here is actually missing an end.
        final needsRuntime = stored.values.any(
          (v) => v is Map && v['EndTicks'] == null,
        );
        int? runtimeTicks;
        if (needsRuntime) {
          try {
            final item = await getItem(itemId, fields: 'RunTimeTicks');
            runtimeTicks = (item['RunTimeTicks'] as num?)?.toInt();
          } catch (_) {
            // Fall through with runtimeTicks left null - entries missing
            // an end just get skipped below rather than guessed at.
          }
        }
        final fromStore = _parseStoredSegments(itemId, stored, runtimeTicks);
        if (fromStore.isNotEmpty) return fromStore;
      }
    } catch (_) {
      // Route missing (plugin not installed/outdated) or any other
      // failure - fall through to the chapter-based parse below rather
      // than surface an error for what's meant to be a transparent
      // upgrade.
    }

    return _getMediaSegmentsFromChapters(itemId);
  }

  /// Builds the app's segment shape from the ChapterWriter plugin's own
  /// independent store (see getMediaSegments's own note on why this is
  /// now preferred over native Chapters). Preview/Credits/Recap still
  /// fall back to "the end of the item" when no explicit EndTicks was
  /// stored, same convention the chapter-based parse already used.
  List<Map<String, dynamic>> _parseStoredSegments(
    String itemId,
    Map stored,
    int? runtimeTicks,
  ) {
    final segments = <Map<String, dynamic>>[];
    const typeMap = {
      'Intro': 'Intro',
      'Credits': 'Outro',
      'Recap': 'Recap',
      'Preview': 'Preview',
    };
    for (final entry in stored.entries) {
      final storedType = entry.key as String?;
      final appType = typeMap[storedType];
      if (appType == null) continue;
      final value = entry.value;
      if (value is! Map) continue;
      final start = (value['StartTicks'] as num?)?.toInt();
      // Missing end runs to the item's own end, same convention the
      // chapter-based parse uses for Credits/Recap/Preview. A model that
      // genuinely has no real end to fall back to (runtimeTicks fetch
      // failed) is skipped rather than rendered as a bogus EndTicks=0
      // segment (see media_segment.dart's own `?? 0` default - exactly
      // the zero-length-segment bug this guards against).
      final end = (value['EndTicks'] as num?)?.toInt() ?? runtimeTicks;
      if (start == null || end == null || end <= start) continue;
      segments.add({
        'Id': 'emby-$storedType-$itemId',
        'ItemId': itemId,
        'Type': appType,
        'StartTicks': start,
        'EndTicks': end,
      });
    }
    return segments;
  }

  Future<List<Map<String, dynamic>>> _getMediaSegmentsFromChapters(
    String itemId,
  ) async {
    // Emby has no MediaSegments API. It marks intros and credits as chapter
    // markers on the item instead, so pull the chapters and translate the
    // markers into the same segment shape the app already understands.
    final Map<String, dynamic> item;
    try {
      item = await getItem(itemId, fields: 'Chapters');
    } catch (_) {
      return const [];
    }

    final chapters = (item['Chapters'] as List?) ?? const [];
    if (chapters.isEmpty) return const [];

    final chapterStarts = <int>[];
    int? introStart;
    int? introEnd;
    int? creditsStart;
    // 01.10, Sid: Emby's own MarkerType enum is a fixed, compiled-in set
    // (Chapter/IntroStart/IntroEnd/CreditsStart - confirmed against the real
    // server's swagger.json, MediaBrowser.Model.Entities.MarkerType) with no
    // Recap or Preview value a plugin could ever add. Recap/preview markers
    // are instead recognized by chapter NAME (a free-text field, unlike
    // MarkerType). This is an app-side convention, not an Emby standard:
    // only Moonfin understands it, any other Emby client just sees an
    // ordinary chapter with that title.
    //
    // 01.10 (same day, later): confirmed live against Sid's own library that
    // TheIntroDB (already installed, already scanning) writes these same two
    // names, but as a PREFIX, not an exact match - "Recap" and "Recap End"
    // on their own, or suffixed "Recap (TheIntroDB) [TheIntroDB:<id>]" /
    // "Recap End (TheIntroDB) [...]" depending on when a given episode was
    // scanned. An exact-match check here would silently miss every episode
    // using the suffixed form. Matching by prefix instead means every recap
    // TheIntroDB has already found becomes usable immediately, no need to
    // wait on a Moonfin-side tool to write them. Also prefer an explicit
    // "...End" chapter's own tick over the inferred next-chapter boundary
    // when TheIntroDB already supplied one.
    int? recapStart;
    int? recapEndMarker;
    int? previewStart;
    int? previewEndMarker;
    for (final raw in chapters) {
      if (raw is! Map) continue;
      final ticks = (raw['StartPositionTicks'] as num?)?.toInt();
      if (ticks == null) continue;
      chapterStarts.add(ticks);
      switch (_markerType(raw['MarkerType'])) {
        case 'introstart':
          introStart ??= ticks;
        case 'introend':
          introEnd ??= ticks;
        case 'creditsstart':
          creditsStart ??= ticks;
      }
      final name = (raw['Name'] as String?)?.trim().toLowerCase() ?? '';
      if (name.startsWith('recap end')) {
        recapEndMarker ??= ticks;
      } else if (name.startsWith('recap')) {
        recapStart ??= ticks;
      } else if (name.startsWith('preview end')) {
        previewEndMarker ??= ticks;
      } else if (name.startsWith('preview')) {
        previewStart ??= ticks;
      }
    }

    // The chapter that comes right after a start-only marker is where that
    // segment handed over to whatever follows, so it stands in for a
    // missing end marker - same reasoning for intro, recap and preview
    // alike. One with nothing after it stays unbounded rather than
    // guessing a length.
    //
    // 02.10, Sid's real repro: an episode (Faites entrer l'accusé
    // S04E10-13) whose only other chapters are Credits/Preview right near
    // the very end, with no Intro chapter at all (its native coverage got
    // wiped - see the Emby chapter-wipe incident memory). "Next chapter
    // after Recap's start" then resolved to Credits, nearly 2 hours
    // later, so the inferred Recap segment spanned almost the whole
    // episode - auto-skipping that on open is exactly "plays nothing and
    // jumps straight to the end", confirmed against her real server data.
    // A genuine recap (or intro) is always short; a "next chapter" more
    // than 5 minutes away is never a real boundary for either, so this
    // caps the inference instead of trusting it unconditionally. Preview's
    // own call site already falls back further to `?? runtime` when this
    // returns null, so capping here only ever makes its guess safer too.
    const maxInferredSpanTicks = 5 * 60 * 10000000; // 5 minutes, Emby ticks
    int? nextChapterAfter(int start) {
      int? next;
      for (final ticks in chapterStarts) {
        if (ticks > start && (next == null || ticks < next)) next = ticks;
      }
      if (next != null && next - start > maxInferredSpanTicks) return null;
      return next;
    }

    if (introStart != null && introEnd == null) {
      introEnd = nextChapterAfter(introStart);
    }
    final recapEnd = recapStart == null
        ? null
        : (recapEndMarker ?? nextChapterAfter(recapStart));

    final segments = <Map<String, dynamic>>[];
    if (introStart != null && introEnd != null && introEnd > introStart) {
      segments.add({
        'Id': 'emby-intro-$itemId',
        'ItemId': itemId,
        'Type': 'Intro',
        'StartTicks': introStart,
        'EndTicks': introEnd,
      });
    }
    if (recapStart != null && recapEnd != null && recapEnd > recapStart) {
      segments.add({
        'Id': 'emby-recap-$itemId',
        'ItemId': itemId,
        'Type': 'Recap',
        'StartTicks': recapStart,
        'EndTicks': recapEnd,
      });
    }

    // Credits and previews have no natural end marker in this scheme, so
    // each runs to either the next chapter (if the episode has one after
    // it, e.g. a preview followed by a studio bumper chapter) or the end of
    // the item.
    final runtime = (item['RunTimeTicks'] as num?)?.toInt();
    if (creditsStart != null && runtime != null && runtime > creditsStart) {
      segments.add({
        'Id': 'emby-credits-$itemId',
        'ItemId': itemId,
        'Type': 'Outro',
        'StartTicks': creditsStart,
        'EndTicks': runtime,
      });
    }
    if (previewStart != null) {
      final previewEnd =
          previewEndMarker ?? nextChapterAfter(previewStart) ?? runtime;
      if (previewEnd != null && previewEnd > previewStart) {
        segments.add({
          'Id': 'emby-preview-$itemId',
          'ItemId': itemId,
          'Type': 'Preview',
          'StartTicks': previewStart,
          'EndTicks': previewEnd,
        });
      }
    }

    return segments;
  }

  // Declaration order matters, since a marker sent as a number is read as an
  // index into this.
  static const _markerTypes = [
    'chapter',
    'introstart',
    'introend',
    'creditsstart',
  ];

  /// The chapter marker in lower case, or null for one worth nothing here.
  /// Markers arrive as their enum name, but a server is free to send the
  /// ordinal instead and then no name ever matches, so both are read.
  static String? _markerType(Object? raw) {
    if (raw == null) return null;
    if (raw is num) {
      final index = raw.toInt();
      return index >= 0 && index < _markerTypes.length
          ? _markerTypes[index]
          : null;
    }
    final name = raw.toString().trim().toLowerCase();
    return _markerTypes.contains(name) ? name : null;
  }

  @override
  Future<List<Map<String, dynamic>>> searchRemoteSubtitles(
    String itemId, {
    required String language,
    bool? isPerfectMatch,
  }) async {
    final response = await _dio.get(
      '/Items/$itemId/RemoteSearch/Subtitles/$language',
      queryParameters: {'IsPerfectMatch': ?isPerfectMatch},
    );
    return ((response.data as List?) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList(growable: false);
  }

  @override
  Future<void> downloadRemoteSubtitle(String itemId, String subtitleId) async {
    await _dio.post('/Items/$itemId/RemoteSearch/Subtitles/$subtitleId');
  }
}
