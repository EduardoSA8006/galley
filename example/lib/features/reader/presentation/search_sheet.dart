import 'dart:async';

import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

/// Abre a busca numa folha inferior. Tocar num resultado leva o leitor até
/// ele (`showSearchHit`) e fecha a folha, deixando o resultado destacado
/// (some no próximo toque no texto); fechar sem escolher apaga o destaque
/// (`clearSearchHighlight`).
Future<void> showSearchSheet(
  BuildContext context, {
  required GalleyController controller,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => SearchSheet(controller: controller),
);

/// Conteúdo da busca: campo, progresso e lista de resultados.
class SearchSheet extends StatefulWidget {
  /// Cria a folha.
  const SearchSheet({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  @override
  State<SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<SearchSheet> {
  final _field = TextEditingController();
  final _hits = <SearchHit>[];
  GalleySearch? _search;
  StreamSubscription<SearchHit>? _sub;
  SearchSummary? _summary;
  bool _chosen = false;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _search?.cancel();
    _field.dispose();
    // Sem escolha, o destaque (do `highlightAll`) não fica para trás.
    if (!_chosen) widget.controller.clearSearchHighlight();
    super.dispose();
  }

  void _run(String query) {
    final text = query.trim();
    unawaited(_sub?.cancel());
    setState(() {
      _hits.clear();
      _summary = null;
    });
    if (text.isEmpty) return;
    final search = _search = widget.controller.search(text);
    _sub = search.results.listen((hit) {
      if (mounted) setState(() => _hits.add(hit));
    }, onError: (Object _) {});
    unawaited(
      search.done.then<void>((summary) {
        if (mounted && identical(_search, search)) {
          setState(() => _summary = summary);
        }
      }, onError: (Object _) {}),
    );
  }

  void _choose(SearchHit hit) {
    _chosen = true;
    // A um terço da tela, com o texto de antes à vista.
    unawaited(widget.controller.showSearchHit(hit, alignment: 1 / 3));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final search = _search;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                key: const Key('search-field'),
                controller: _field,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: _run,
                decoration: InputDecoration(
                  hintText: 'Buscar no livro',
                  suffixIcon: IconButton(
                    key: const Key('search-submit'),
                    tooltip: 'Buscar',
                    icon: const Icon(Icons.search),
                    onPressed: () => _run(_field.text),
                  ),
                ),
              ),
            ),
            if (search != null)
              ValueListenableBuilder<SearchProgress>(
                valueListenable: search.progress,
                builder: (context, p, _) => _SearchStatus(
                  progress: p,
                  summary: _summary,
                  shown: _hits.length,
                ),
              ),
            Flexible(
              child: ListView.builder(
                key: const Key('search-list'),
                shrinkWrap: true,
                itemCount: _hits.length,
                itemBuilder: (context, i) => _HitTile(
                  key: Key('search-hit-$i'),
                  hit: _hits[i],
                  onTap: () => _choose(_hits[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchStatus extends StatelessWidget {
  const _SearchStatus({
    required this.progress,
    required this.summary,
    required this.shown,
  });

  final SearchProgress progress;
  final SearchSummary? summary;
  final int shown;

  @override
  Widget build(BuildContext context) {
    final done = summary != null;
    final truncated = summary?.truncated ?? progress.truncated;
    final total = progress.chaptersTotal;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!done)
            LinearProgressIndicator(
              key: const Key('search-progress'),
              value: total == 0 ? null : progress.chaptersDone / total,
            ),
          const SizedBox(height: 4),
          Text(
            done && shown == 0
                ? 'Nenhum resultado.'
                : '$shown resultado${shown == 1 ? '' : 's'}',
          ),
          if (truncated)
            const Text(
              'Há mais resultados: mostrando só os primeiros.',
              key: Key('search-truncated'),
            ),
        ],
      ),
    );
  }
}

class _HitTile extends StatelessWidget {
  const _HitTile({super.key, required this.hit, required this.onTap});

  final SearchHit hit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final excerpt = hit.excerpt;
    final start = hit.matchStart.clamp(0, excerpt.length);
    final end = hit.matchEnd.clamp(start, excerpt.length);
    final title =
        hit.chapter.tocEntry?.label ?? 'Capítulo ${hit.spineIndex + 1}';
    return ListTile(
      title: Text(title, style: Theme.of(context).textTheme.labelMedium),
      subtitle: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: excerpt.substring(0, start)),
            TextSpan(
              text: excerpt.substring(start, end),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: excerpt.substring(end)),
          ],
        ),
      ),
      onTap: onTap,
    );
  }
}
