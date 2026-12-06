import 'package:flutter/material.dart';
import 'package:moonfin_design/moonfin_design.dart';

import '../../data/models/aggregated_item.dart';
import '../../data/services/play_history_service.dart';

const _mois = [
  'janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin',
  'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.',
];

String _jour(DateTime d) => '${d.day} ${_mois[d.month - 1]} ${d.year}';

/// « Vu le 5 déc. 2026 » ou « Vu 2 fois : 5 déc. 2026 · 12 mars 2025 ».
class WatchDatesLine extends StatefulWidget {
  final AggregatedItem? item;
  final TextAlign? textAlign;

  const WatchDatesLine({super.key, required this.item, this.textAlign});

  @override
  State<WatchDatesLine> createState() => _WatchDatesLineState();
}

class _WatchDatesLineState extends State<WatchDatesLine> {
  @override
  void initState() {
    super.initState();
    PlayHistoryService.instance.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    if (item == null || (item.type != 'Movie' && item.type != 'Episode')) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: PlayHistoryService.instance,
      builder: (context, _) {
        var dates = PlayHistoryService.instance.viewDates(item.id);
        if (dates.isEmpty) {
          final last = item.lastPlayedDate;
          if (!item.isPlayed || last == null) return const SizedBox.shrink();
          dates = [last.toLocal()];
        }
        final text = dates.length == 1
            ? 'Vu le ${_jour(dates.first)}'
            : 'Vu ${dates.length} fois : ${dates.map(_jour).join(' · ')}';
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            text,
            textAlign: widget.textAlign,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: AppColorScheme.onBackground.withValues(alpha: 0.7),
              fontSize: 13,
            ),
          ),
        );
      },
    );
  }
}
