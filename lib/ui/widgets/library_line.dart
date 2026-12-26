import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';
import 'package:moonfin_design/moonfin_design.dart';
import 'package:server_core/server_core.dart';

import '../../auth/repositories/user_repository.dart';
import '../../data/models/aggregated_item.dart';
import '../../data/services/watched_audit.dart';
import '../../data/services/watched_audit_service.dart';

/// « Bibliothèque : MAMAN FILMS », visible par les administrateurs seulement.
///
/// 26.12, Sid : « entre le résumé et la ligne d'info vidéo audio sous-titres,
/// mettre une ligne avec dans quelle bibliothèque se trouve le fichier ».
class LibraryLine extends StatefulWidget {
  final AggregatedItem? item;

  const LibraryLine({super.key, required this.item});

  @override
  State<LibraryLine> createState() => _LibraryLineState();
}

class _LibraryLineState extends State<LibraryLine> {
  static const _types = {'Movie', 'Series', 'Season', 'Episode'};

  String? _itemId;
  List<String> _names = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LibraryLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item?.id != _itemId) _load();
  }

  Future<void> _load() async {
    final item = widget.item;
    _itemId = item?.id;
    _names = const [];
    if (item == null || !_types.contains(item.type)) return;
    final user = GetIt.instance<UserRepository>().currentUser;
    if (user == null || !user.isAdministrator) return;
    try {
      final client = GetIt.instance<MediaServerClient>();
      final service = WatchedAuditService.instance;
      final libraries = await service.libraries(client);
      var paths = WatchedAuditService.pathsIn(item.rawData);
      if (paths.isEmpty) paths = await service.pathsOf(client, item.id);
      if (!mounted || _itemId != item.id) return;
      setState(() {
        _names = [for (final l in librariesForPaths(libraries, paths)) l.name];
      });
    } catch (_) {
      // Hors ligne ou serveur sans cette liste : la fiche reste sans la ligne.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_names.isEmpty) return const SizedBox.shrink();
    final color = AppColorScheme.onBackground.withValues(alpha: 0.7);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(Icons.folder_outlined, size: 15, color: color),
              ),
            ),
            TextSpan(text: _names.join(' · ')),
          ],
        ),
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(color: color, fontSize: 13),
      ),
    );
  }
}
