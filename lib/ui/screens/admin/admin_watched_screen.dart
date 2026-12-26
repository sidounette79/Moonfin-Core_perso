import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../../data/services/watched_audit.dart';
import '../../../data/services/watched_audit_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../util/platform_detection.dart';
import '../../navigation/destinations.dart';
import '../../util/error_message.dart';

enum _Kind { all, movies, series }

enum _Sort { recent, size, name }

/// Un film, ou une série avec ses épisodes vus dans une bibliothèque.
class _Title {
  final String key;
  final String name;
  final bool isSeries;
  final List<WatchedFile> files;
  int size = 0;
  int newCount = 0;
  DateTime? last;

  _Title(this.key, this.name, this.isSeries) : files = [];
}

class _LibraryGroup {
  final WatchedLibrary library;
  final List<_Title> titles;
  final int size;
  final int newCount;
  const _LibraryGroup(this.library, this.titles, this.size, this.newCount);
}

/// Qui a vu quoi, bibliothèque par bibliothèque, sans changer de compte.
class AdminWatchedScreen extends StatefulWidget {
  const AdminWatchedScreen({super.key});

  @override
  State<AdminWatchedScreen> createState() => _AdminWatchedScreenState();
}

class _AdminWatchedScreenState extends State<AdminWatchedScreen> {
  final _service = WatchedAuditService.instance;
  final _client = GetIt.instance<MediaServerClient>();

  String? _userId;
  _Kind _kind = _Kind.all;
  _Sort _sort = _Sort.recent;
  bool _onlyNew = false;

  /// Lignes dont l'état déplié est l'inverse de celui par défaut.
  final Set<String> _toggled = {};

  /// Dates de contrôle d'avant le dernier appui, pour le bouton Annuler.
  Map<String, DateTime?>? _undo;
  bool _saving = false;

  Object? _groupsKey;
  List<_LibraryGroup> _groups = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_service.refresh(_client));
  }

  bool _isOpen(String key, {bool byDefault = false}) =>
      byDefault != _toggled.contains(key);

  void _toggle(String key) => setState(() {
    if (!_toggled.remove(key)) _toggled.add(key);
  });

  void _changeFilter(VoidCallback change) => setState(() {
    change();
    _toggled.clear();
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColorScheme.background,
      appBar: AppBar(
        title: const Text('Qui a vu quoi'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser',
            onPressed: () => _service.refresh(_client, force: true),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _service,
          builder: (context, _) => _buildBody(context),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final audit = _service.audit;
    final error = _service.error;
    if (audit == null) {
      if (error == null) {
        return const Center(child: CircularProgressIndicator());
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(describeError(error, AppLocalizations.of(context))),
            const SizedBox(height: 16),
            FilledButton.tonal(
              autofocus: true,
              onPressed: () => _service.refresh(_client, force: true),
              child: const Text('Réessayer'),
            ),
          ],
        ),
      );
    }

    final user = audit.users.where((u) => u.id == _userId).firstOrNull;
    final groups = _groupsFor(audit, user);
    final rows = <WidgetBuilder>[
      (_) => _buildFilters(audit, user),
      (_) => _buildReviewCard(audit, user),
      if (_service.failedUsers.isNotEmpty)
        (_) => _note(
          'Emby n\'a pas voulu donner les lectures de : '
          '${_service.failedUsers.join(', ')}.',
          color: AppColorScheme.statusError,
        ),
      if (error != null)
        (_) => _note(
          'Actualisation impossible, voici les données de '
          '${_hour(_service.loadedAt!)}.',
          color: AppColorScheme.statusError,
        ),
      if (groups.isEmpty)
        (_) => _note(
          _onlyNew
              ? 'Rien de nouveau depuis le dernier contrôle.'
              : 'Rien de vu avec ces filtres.',
        ),
    ];
    for (var i = 0; i < groups.length; i++) {
      final group = groups[i];
      if (group.library.isArchive &&
          (i == 0 || !groups[i - 1].library.isArchive)) {
        rows.add((_) => _sectionTitle('Archives'));
      }
      _addLibrary(rows, audit, user, group);
    }

    return RefreshIndicator(
      onRefresh: () => _service.refresh(_client, force: true),
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          MediaQuery.paddingOf(context).bottom + 32,
        ),
        itemCount: rows.length,
        itemBuilder: (context, index) => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: SizedBox(
              width: double.infinity,
              child: rows[index](context),
            ),
          ),
        ),
      ),
    );
  }

  // ---- Données affichées -------------------------------------------------

  List<_LibraryGroup> _groupsFor(WatchedAudit audit, WatchedUser? user) {
    final reviewed = _service.reviewed;
    final key = (audit, reviewed, _userId, _kind, _sort, _onlyNew);
    if (key == _groupsKey) return _groups;
    _groupsKey = key;

    final perLibrary = <WatchedLibrary, Map<String, _Title>>{};
    for (final file in audit.files) {
      if (_kind == _Kind.movies && file.isEpisode) continue;
      if (_kind == _Kind.series && !file.isEpisode) continue;
      if (user != null && file.viewOf(user) == null) continue;
      final isNew = isNewSinceReview(file, reviewed, user);
      if (_onlyNew && !isNew) continue;
      final last = file.lastDate(user);
      for (final library in file.libraries) {
        final titleKey = file.isEpisode ? _seriesKey(file) : file.id;
        final title = (perLibrary[library] ??= {}).putIfAbsent(
          titleKey,
          () => _Title(
            '${library.guid}|$titleKey',
            file.isEpisode ? file.seriesName ?? file.name : file.name,
            file.isEpisode,
          ),
        );
        title.files.add(file);
        title.size += file.size;
        if (isNew) title.newCount++;
        if (last != null && (title.last?.isBefore(last) ?? true)) {
          title.last = last;
        }
      }
    }

    int byName(_Title a, _Title b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    int compare(_Title a, _Title b) {
      final order = switch (_sort) {
        _Sort.name => 0,
        _Sort.size => b.size.compareTo(a.size),
        _Sort.recent => switch ((a.last, b.last)) {
          (final da?, final db?) => db.compareTo(da),
          (null, null) => 0,
          (null, _) => 1,
          (_, null) => -1,
        },
      };
      return order != 0 ? order : byName(a, b);
    }

    _groups = [
      for (final e in perLibrary.entries)
        _LibraryGroup(
          e.key,
          e.value.values.toList()..sort(compare),
          e.value.values.fold(0, (sum, t) => sum + t.size),
          e.value.values.fold(0, (sum, t) => sum + t.newCount),
        ),
    ];
    _groups.sort((a, b) {
      if (a.library.isArchive != b.library.isArchive) {
        return a.library.isArchive ? 1 : -1;
      }
      return a.library.name.toLowerCase().compareTo(
        b.library.name.toLowerCase(),
      );
    });
    return _groups;
  }

  String _seriesKey(WatchedFile file) => file.seriesId ?? file.seriesName ?? '';

  void _addLibrary(
    List<WidgetBuilder> rows,
    WatchedAudit audit,
    WatchedUser? user,
    _LibraryGroup group,
  ) {
    final key = 'lib|${group.library.guid}';
    final open = _isOpen(
      key,
      byDefault: _onlyNew || (user != null && group.titles.length <= 30),
    );
    final movies = group.titles.where((t) => !t.isSeries).length;
    final series = group.titles.length - movies;
    final episodes = group.titles
        .where((t) => t.isSeries)
        .fold(0, (sum, t) => sum + t.files.length);
    rows.add(
      (_) => _Tile(
        key: ValueKey(key),
        open: open,
        title: group.library.name,
        titleSize: 17,
        trailing: formatWatchedSize(group.size),
        newCount: group.newCount,
        lines: [
          _Line(
            [
              if (movies > 0) _count(movies, 'film vu', 'films vus'),
              if (series > 0)
                '${_count(series, 'série', 'séries')} '
                    '(${_count(episodes, 'épisode vu', 'épisodes vus')})',
            ].join(' · '),
          ),
        ],
        onTap: () => _toggle(key),
      ),
    );
    if (!open) return;
    for (final title in group.titles) {
      if (title.isSeries) {
        _addSeries(rows, audit, user, group.library, title);
      } else {
        rows.add((_) => _buildMovie(title, group.library, user));
      }
    }
  }

  Widget _buildMovie(_Title title, WatchedLibrary library, WatchedUser? user) {
    final file = title.files.first;
    final others = [
      for (final l in file.libraries)
        if (l != library) l.name,
    ];
    final notSeen = [
      for (final u in file.notSeenBy)
        if (u.id != _client.userId && !file.started.containsKey(u)) u.name,
    ];
    return _Tile(
      key: ValueKey(title.key),
      level: 1,
      title: file.year == null ? file.name : '${file.name} (${file.year})',
      trailing: formatWatchedSize(file.size),
      newCount: title.newCount,
      newLabel: 'Nouveau',
      lines: [
        _Line('Vu par ${file.views.map(_viewText).join(', ')}'),
        if (file.started.isNotEmpty) _Line('En cours : ${_startedText(file)}'),
        if (notSeen.isNotEmpty)
          _Line('Pas encore vu par ${notSeen.join(', ')}', dim: true),
        if (others.isNotEmpty)
          _Line('Aussi dans ${others.join(', ')}', dim: true),
      ],
      onTap: () => context.push(Destinations.item(file.id)),
    );
  }

  void _addSeries(
    List<WidgetBuilder> rows,
    WatchedAudit audit,
    WatchedUser? user,
    WatchedLibrary library,
    _Title title,
  ) {
    final open = _isOpen(title.key);
    final newest = title.files.reduce((a, b) {
      final da = a.lastDate(user), db = b.lastDate(user);
      if (da == null || db == null) return da == null ? b : a;
      if (da != db) return da.isAfter(db) ? a : b;
      return compareEpisodes(a, b) >= 0 ? a : b;
    });
    final newestDate = newest.lastDate(user);
    final newestBy = newestDate == null
        ? null
        : newest.views.firstWhere((v) => v.date == newestDate);
    rows.add(
      (_) => _Tile(
        key: ValueKey(title.key),
        level: 1,
        open: open,
        title: title.name,
        trailing: formatWatchedSize(title.size),
        newCount: title.newCount,
        lines: [
          _Line(_count(title.files.length, 'épisode vu', 'épisodes vus')),
          if (newestBy != null)
            _Line(
              'Dernier vu : ${_seasonPrefix(newest)}${newest.episodeLabel} '
              'par ${_viewText(newestBy)}',
            ),
        ],
        onTap: () => _toggle(title.key),
      ),
    );
    if (!open) return;

    final seriesId = title.files.first.seriesId;
    if (seriesId != null) {
      rows.add(
        (_) => _Tile(
          key: ValueKey('${title.key}|fiche'),
          level: 2,
          icon: Icons.open_in_new,
          title: 'Ouvrir la fiche de la série',
          onTap: () => context.push(Destinations.item(seriesId)),
        ),
      );
    }

    // L'avancement de chaque personne se lit sur toute la saison, même quand
    // l'écran est filtré sur une seule.
    final seriesKey = _seriesKey(title.files.first);
    final all = audit.files.where(
      (f) =>
          f.isEpisode &&
          _seriesKey(f) == seriesKey &&
          f.libraries.contains(library),
    );
    final allBySeason = <int?, List<WatchedFile>>{};
    for (final file in all) {
      (allBySeason[file.season] ??= []).add(file);
    }
    final shownBySeason = <int?, List<WatchedFile>>{};
    for (final file in title.files) {
      (shownBySeason[file.season] ??= []).add(file);
    }
    final seasons = shownBySeason.keys.toList()
      ..sort((a, b) => (b ?? -1).compareTo(a ?? -1));
    for (final season in seasons) {
      _addSeason(
        rows,
        audit,
        user,
        '${title.key}|S$season',
        shownBySeason[season]!..sort((a, b) => compareEpisodes(b, a)),
        allBySeason[season]!,
      );
    }
  }

  void _addSeason(
    List<WidgetBuilder> rows,
    WatchedAudit audit,
    WatchedUser? user,
    String key,
    List<WatchedFile> shown,
    List<WatchedFile> all,
  ) {
    final open = _isOpen(key);
    final first = shown.first;
    final progress = seasonProgress(audit.users, all);
    final byAll = seenByAllFollowers(all);
    rows.add(
      (_) => _Tile(
        key: ValueKey(key),
        level: 2,
        open: open,
        title: first.season == null
            ? first.seasonName ?? 'Sans saison'
            : first.season == 0
            ? 'Épisodes spéciaux'
            : 'Saison ${first.season}',
        trailing: formatWatchedSize(totalSize(shown)),
        newCount: shown
            .where((f) => isNewSinceReview(f, _service.reviewed, user))
            .length,
        lines: [
          for (final p in progress)
            _Line(
              '${p.user.name} : ${episodeRanges(p.seen)} · dernier '
              '${p.last.episodeLabel}${_dateText(p.last.viewOf(p.user)!)}',
              dim: user != null && user.id != p.user.id,
            ),
          if (byAll.isNotEmpty)
            _Line(
              'Vus par toutes les personnes qui suivent : '
              '${episodeRanges(byAll)} · ${formatWatchedSize(totalSize(byAll))}',
              color: AppColorScheme.statusAvailable,
            ),
        ],
        onTap: () => _toggle(key),
      ),
    );
    if (!open) return;
    for (final file in shown) {
      final isNew = isNewSinceReview(file, _service.reviewed, user);
      rows.add(
        (_) => _Tile(
          key: ValueKey('$key|${file.id}'),
          level: 3,
          title: file.episode == null
              ? file.name
              : '${file.episodeLabel} · ${file.name}',
          trailing: formatWatchedSize(file.size),
          newCount: isNew ? 1 : 0,
          newLabel: 'Nouveau',
          lines: [
            _Line('Vu par ${file.views.map(_viewText).join(', ')}'),
            if (file.started.isNotEmpty)
              _Line('En cours : ${_startedText(file)}'),
          ],
          onTap: () => context.push(Destinations.item(file.id)),
        ),
      );
    }
  }

  // ---- Textes ------------------------------------------------------------

  String _count(int n, String one, String many) => '$n ${n > 1 ? many : one}';

  String _seasonPrefix(WatchedFile file) =>
      file.season == null || file.episode == null ? '' : 'S${file.season} ';

  String _dateText(WatchedView view) {
    final date = view.date;
    return [
      if (date != null) ' le ${formatWatchedDate(date)}',
      if (view.bulk) ' (marqué en lot)',
      if (view.percent != null) ' (${view.percent} %)',
    ].join();
  }

  String _viewText(WatchedView view) => '${view.user.name}${_dateText(view)}';

  String _startedText(WatchedFile file) => [
    for (final e in file.started.entries) '${e.key.name} (${e.value} %)',
  ].join(', ');

  String _hour(DateTime d) =>
      '${d.hour}h${d.minute.toString().padLeft(2, '0')}';

  // ---- En-tête -----------------------------------------------------------

  Widget _buildFilters(WatchedAudit audit, WatchedUser? user) {
    final files = [
      for (final file in audit.files)
        if (user == null || file.viewOf(user) != null) file,
    ];
    final active = files.where((f) => f.libraries.any((l) => !l.isArchive));
    final isTv = PlatformDetection.isTV;
    int newFor(WatchedUser? u) => audit.files
        .where((f) => isNewSinceReview(f, _service.reviewed, u))
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${_count(files.length, 'fichier vu', 'fichiers vus')} · '
          '${formatWatchedSize(totalSize(files))}, dont '
          '${formatWatchedSize(totalSize(active))} hors archives',
          style: TextStyle(
            fontSize: 14,
            color: AppColorScheme.onBackground.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _Pill(
              label: 'Tout le monde',
              badge: newFor(null),
              selected: user == null,
              autofocus: isTv,
              onTap: () => _changeFilter(() => _userId = null),
            ),
            for (final u in audit.users)
              _Pill(
                label: u.name,
                badge: newFor(u),
                selected: user?.id == u.id,
                onTap: () => _changeFilter(() => _userId = u.id),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (kind, label) in const [
              (_Kind.all, 'Films et séries'),
              (_Kind.movies, 'Films'),
              (_Kind.series, 'Séries'),
            ])
              _Pill(
                label: label,
                selected: _kind == kind,
                onTap: () => _changeFilter(() => _kind = kind),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (sort, label) in const [
              (_Sort.recent, 'Vus récemment'),
              (_Sort.size, 'Plus gros'),
              (_Sort.name, 'De A à Z'),
            ])
              _Pill(
                label: label,
                icon: Icons.sort,
                selected: _sort == sort,
                onTap: () => setState(() => _sort = sort),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildReviewCard(WatchedAudit audit, WatchedUser? user) {
    final reviewed = _service.reviewed;
    final targets = user == null ? audit.users : [user];
    final done = targets.where((u) => reviewed.containsKey(u.id)).toList();
    final String text;
    if (done.isEmpty) {
      text =
          '${user == null ? 'Rien n\'a' : '${user.name} : rien n\'a'} encore '
          'été contrôlé. Marque comme contrôlé quand tu as fait le tour : la '
          'prochaine fois, ce qui a été vu depuis sera signalé « Nouveau ».';
    } else if (user != null) {
      final date = reviewed[user.id]!;
      final count = audit.files
          .where((f) => isNewSinceReview(f, reviewed, user))
          .length;
      text =
          '${user.name} : contrôlé le ${formatWatchedDate(date)} à '
          '${_hour(date)}. ${count == 0 ? 'Rien de nouveau' : _count(count, 'nouveau', 'nouveaux')} '
          'depuis.';
    } else {
      final parts = [
        for (final u in done)
          if (audit.files.where((f) => isNewSinceReview(f, reviewed, u)).length
              case final n when n > 0)
            '${u.name} $n',
      ];
      text = parts.isEmpty
          ? 'Rien de nouveau depuis ton dernier contrôle.'
          : 'Nouveaux depuis ton dernier contrôle : ${parts.join(', ')}.';
    }
    return Container(
      margin: const EdgeInsets.only(top: 16, bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColorScheme.accent.withValues(alpha: 0.10),
        borderRadius: AppRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              height: 1.35,
              color: AppColorScheme.onBackground,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _Pill(
                label: user == null
                    ? 'Tout marquer comme contrôlé'
                    : 'Marquer ${user.name} comme contrôlé',
                icon: Icons.done_all,
                onTap: _saving
                    ? null
                    : () => _saveReview(
                        {for (final u in targets) u.id: _service.loadedAt},
                        undo: {for (final u in targets) u.id: reviewed[u.id]},
                      ),
              ),
              if (_undo case final undo?)
                _Pill(
                  label: 'Annuler',
                  icon: Icons.undo,
                  onTap: _saving ? null : () => _saveReview(undo),
                ),
              if (done.isNotEmpty || _onlyNew)
                _Pill(
                  label: 'Seulement les nouveaux',
                  icon: Icons.fiber_new,
                  selected: _onlyNew,
                  onTap: () => _changeFilter(() => _onlyNew = !_onlyNew),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _saveReview(
    Map<String, DateTime?> dates, {
    Map<String, DateTime?>? undo,
  }) async {
    setState(() => _saving = true);
    try {
      await _service.setReviewed(_client, dates);
      _undo = undo;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Emby n\'a pas enregistré la date de contrôle.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 4),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: AppColorScheme.accent,
      ),
    ),
  );

  Widget _note(String text, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 14,
        color: color ?? AppColorScheme.onBackground.withValues(alpha: 0.7),
      ),
    ),
  );
}

class _Line {
  final String text;
  final bool dim;
  final Color? color;
  const _Line(this.text, {this.dim = false, this.color});
}

/// Ligne sélectionnable au doigt comme à la télécommande.
class _Tile extends StatefulWidget {
  final int level;

  /// null : la ligne ne se déplie pas.
  final bool? open;
  final IconData? icon;
  final String title;
  final double titleSize;
  final String? trailing;
  final int newCount;
  final String? newLabel;
  final List<_Line> lines;
  final VoidCallback onTap;

  const _Tile({
    super.key,
    this.level = 0,
    this.open,
    this.icon,
    required this.title,
    this.titleSize = 15,
    this.trailing,
    this.newCount = 0,
    this.newLabel,
    this.lines = const [],
    required this.onTap,
  });

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final onBackground = AppColorScheme.onBackground;
    final radius = AppRadius.circular(12);
    final open = widget.open;
    final icon =
        widget.icon ??
        (open == null ? null : (open ? Icons.expand_less : Icons.expand_more));
    return Padding(
      padding: EdgeInsets.only(left: widget.level * 12.0, top: 6),
      child: Material(
        color: onBackground.withValues(alpha: widget.level == 0 ? 0.08 : 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            width: 2,
            color: _focused ? AppColorScheme.accent : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (value) => setState(() => _focused = value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: widget.titleSize,
                          fontWeight: FontWeight.w600,
                          color: onBackground,
                        ),
                      ),
                      for (final line in widget.lines)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            line.text,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              color:
                                  line.color ??
                                  onBackground.withValues(
                                    alpha: line.dim ? 0.55 : 0.78,
                                  ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (widget.trailing != null)
                      Text(
                        widget.trailing!,
                        style: TextStyle(
                          fontSize: 13,
                          color: onBackground.withValues(alpha: 0.78),
                        ),
                      ),
                    if (widget.newCount > 0) ...[
                      const SizedBox(height: 4),
                      _NewBadge(
                        widget.newLabel ??
                            '${widget.newCount} '
                                '${widget.newCount > 1 ? 'nouveaux' : 'nouveau'}',
                      ),
                    ],
                  ],
                ),
                if (icon != null) ...[
                  const SizedBox(width: 8),
                  Icon(
                    icon,
                    size: 20,
                    color: onBackground.withValues(alpha: 0.7),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NewBadge extends StatelessWidget {
  final String text;
  const _NewBadge(this.text);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: AppColorScheme.accent,
      borderRadius: AppRadius.circular(10),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: AppColorScheme.onAccent,
      ),
    ),
  );
}

class _Pill extends StatefulWidget {
  final String label;
  final IconData? icon;
  final int badge;
  final bool selected;
  final bool autofocus;
  final VoidCallback? onTap;

  const _Pill({
    required this.label,
    this.icon,
    this.badge = 0,
    this.selected = false,
    this.autofocus = false,
    required this.onTap,
  });

  @override
  State<_Pill> createState() => _PillState();
}

class _PillState extends State<_Pill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final foreground = widget.selected
        ? AppColorScheme.onAccent
        : AppColorScheme.onBackground;
    return Material(
      color: widget.selected
          ? AppColorScheme.accent
          : AppColorScheme.onBackground.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.circular(20),
        side: BorderSide(
          width: 2,
          color: _focused ? AppColorScheme.onBackground : Colors.transparent,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        autofocus: widget.autofocus,
        onTap: widget.onTap,
        onFocusChange: (value) => setState(() => _focused = value),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 16, color: foreground),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: foreground,
                  ),
                ),
              ),
              if (widget.badge > 0) ...[
                const SizedBox(width: 6),
                _NewBadge('${widget.badge}'),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
