import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

GalleySearch startSearch(
  GalleyController controller,
  String query,
  List<SearchHit> hits,
  void Function(Object error) showError,
) {
  // #docregion start
  final search = controller.search(
    query,
    options: const SearchOptions(maxResults: 200, highlightAll: true),
  );
  search.results.listen(hits.add, onError: showError);
  // #enddocregion start
  return search;
}

// #docregion hit
Widget hitTile(SearchHit hit) {
  final excerpt = hit.excerpt;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(hit.chapter.tocEntry?.label ?? ''),
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: excerpt.substring(0, hit.matchStart)),
            TextSpan(
              text: excerpt.substring(hit.matchStart, hit.matchEnd),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: excerpt.substring(hit.matchEnd)),
          ],
        ),
      ),
    ],
  );
}
// #enddocregion hit

// #docregion progress
Widget progressLine(GalleySearch search) {
  return ValueListenableBuilder<SearchProgress>(
    valueListenable: search.progress,
    builder: (context, progress, _) => Text(
      '${progress.chaptersDone}/${progress.chaptersTotal} · ${progress.found}',
    ),
  );
}
// #enddocregion progress

Future<void> summarize(
  GalleySearch search,
  void Function(int total, bool truncated) report,
) async {
  // #docregion done
  final SearchSummary summary;
  try {
    summary = await search.done;
  } on GalleyException {
    return;
  }
  report(summary.total, summary.truncated);
  // #enddocregion done
}

Future<void> showHit(GalleyController controller, SearchHit hit) async {
  // #docregion show
  await controller.showSearchHit(hit, alignment: 1 / 3);
  // #enddocregion show
}

void closeSearch(GalleyController controller, GalleySearch search) {
  // #docregion close
  search.cancel();
  controller.clearSearchHighlight();
  // #enddocregion close
}
