// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart'
    show ChapterInput;
import 'package:galley/src/features/reader/data/isolate_chapter_source.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/presentation/anchors/anchor_resolver.dart';
import 'package:galley/src/features/reading/data/fold_table_data.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/quote_match.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/reading/domain/text_anchor.dart';
import 'package:galley/src/features/reading/domain/text_search.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley_benchmark/src/corpus/epub_writer.dart';
import 'package:galley_benchmark/src/suites/document_suites.dart'
    show kSyntheticProse;
import 'package:galley_benchmark/src/suites/layout_suites.dart'
    show largeStyledChapter;

/// Custos da re-ancoragem em lote (issue #18, Task 8), reproduzíveis:
///
/// `dart compile exe tool/anchor_costs.dart -o /tmp/anchor_costs`
/// `/tmp/anchor_costs [--repeats n] [--only <caso>]`
///
/// Imprime, com medianas de [--repeats] execuções:
/// - `domain`: o `matchQuotes` de 500 citações de 80 unidades num capítulo
///   de 16 KiB a 1 MiB (normalizados prontos), por tipo de citação;
/// - `e2e`: `resolveAnchorsWith` sobre o `IsolateChapterSource` real
///   (worker em isolate) em lotes com e sem dica: o maior trecho síncrono
///   do orquestrador no raiz (montagem das consultas, `matchQuotes` do
///   supervisor, `pickResolution` e emissão), o maior atraso do laço de
///   eventos do raiz (sonda de `Timer` de 1 ms: tudo o que roda no raiz,
///   inclusive a cópia do `SendPort`), o tempo total, o tempo de worker
///   por `QuoteRequest` e a latência de um pedido `target` de capítulo
///   (virar página para capítulo não montado) feito durante o lote, contra
///   a mesma latência sem lote.
///
/// `--only <caso>` roda só o caso `e2e` de nome `<caso>` (ex.:
/// `nohint-5000x300`), sem o `domain`.
Future<void> main(List<String> args) async {
  var repeats = 5;
  String? only;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--repeats' && i + 1 < args.length) {
      repeats = int.parse(args[++i]);
    }
    if (args[i] == '--only' && i + 1 < args.length) only = args[++i];
  }
  if (only == null) _domain(repeats);
  for (final c in _cases) {
    if (only != null && c.name != only) continue;
    await _e2e(c, repeats);
  }
  exit(0);
}

// ------------------------------------------------------------- domínio

void _domain(int repeats) {
  for (final kib in [16, 64, 256, 1024]) {
    final chapter = largeStyledChapter(kib * 1024);
    final tree = chapter.document.tree;
    final rt = buildReadingText(
      0,
      tree,
      chapter.styled,
      linkPass(tree, path: chapter.matched.path),
    );
    final text = rt.text;
    final normalized = [
      for (final f in [false, true])
        normalizeForQuote(text, kFoldTable, foldCase: f, foldDiacritics: f),
    ];
    for (final kind in ['context', 'bare', 'missing', 'mix']) {
      final queries = _queries(text, 500, kind);
      final times = <int>[];
      for (var r = 0; r < repeats; r++) {
        final w = Stopwatch()..start();
        matchQuotes(
          rt,
          (folded) => normalized[folded ? 1 : 0],
          queries,
          table: kFoldTable,
        );
        times.add(w.elapsedMicroseconds);
      }
      stdout.writeln(
        'domain xhtml=${kib}KiB text=${text.length} kind=$kind queries=500 '
        'ms=${_ms(_median(times))}',
      );
    }
  }
}

List<QuoteQuery> _queries(String text, int n, String kind) {
  const exact = 80;
  final span = text.length - exact - 2 * kAnchorContext;
  return [
    for (var i = 0; i < n; i++)
      () {
        final k = switch (kind) {
          'mix' => i % 10 == 9 ? 'missing' : (i.isEven ? 'context' : 'bare'),
          _ => kind,
        };
        if (k == 'missing') {
          return QuoteQuery(
            TextQuote('zqxw inexistente $i '.padRight(exact, 'zqxw')),
          );
        }
        final at = kAnchorContext + (i * 7919) % span;
        final e = text.substring(at, at + exact);
        return QuoteQuery(
          k == 'context'
              ? TextQuote(
                  e,
                  prefix: text.substring(at - kAnchorContext, at),
                  suffix: text.substring(
                    at + exact,
                    at + exact + kAnchorContext,
                  ),
                )
              : TextQuote(e),
        );
      }(),
  ];
}

// ------------------------------------------------------------- ponta a ponta

typedef _Case = ({
  String name,
  int chapters,
  int chapterBytes,
  int anchors,
  bool hint,
  bool positions,
});

const List<_Case> _cases = [
  (
    name: 'hint-positions-500',
    chapters: 30,
    chapterBytes: 64 * 1024,
    anchors: 500,
    hint: true,
    positions: true,
  ),
  (
    name: 'hint-quote-500',
    chapters: 30,
    chapterBytes: 64 * 1024,
    anchors: 500,
    hint: true,
    positions: false,
  ),
  (
    name: 'nohint-500x300',
    chapters: 300,
    chapterBytes: 8 * 1024,
    anchors: 500,
    hint: false,
    positions: false,
  ),
  (
    name: 'nohint-5000x300',
    chapters: 300,
    chapterBytes: 8 * 1024,
    anchors: 5000,
    hint: false,
    positions: false,
  ),
];

Future<void> _e2e(_Case c, int repeats) async {
  final book = await EpubBook.fromBytes(_book(c.chapters, c.chapterBytes));
  final hrefs = [for (final i in book.spine.items) i.item.path];
  final runs = <Map<String, num>>[];
  for (var r = 0; r < repeats; r++) {
    final source = await IsolateChapterSource.spawn(
      book,
      preferences: ReaderPreferences.none,
      environment: const StyleEnvironment(pageWidth: 500, pageHeight: 800),
    );
    try {
      final anchors = await _anchors(source, c);
      // Virar a página para um capítulo: `chapter` (prioridade `target`),
      // que o worker monta; do fim do livro para trás, dando a volta.
      var nextTurn = c.chapters - 1;
      Future<int> turn() async {
        final spine = nextTurn;
        nextTurn = (nextTurn - 1) % c.chapters;
        final w = Stopwatch()..start();
        await source.chapter(spine);
        return w.elapsedMicroseconds;
      }

      final idle = [for (var i = 0; i < 3; i++) await turn()];
      runs.add(
        await _measure(source, hrefs, anchors, turn)
          ..['turnIdleMs'] = _median(idle) / 1000,
      );
    } finally {
      await source.dispose();
    }
  }
  final keys = runs.first.keys.toList();
  final line = StringBuffer('e2e case=${c.name} repeats=$repeats');
  for (final k in keys) {
    final v = _medianNum([for (final r in runs) r[k]!]);
    line.write(' $k=${v is int ? v : (v as double).toStringAsFixed(2)}');
  }
  stdout.writeln(line);
}

Future<List<TextAnchor>> _anchors(ChapterSource source, _Case c) async {
  const exact = 80;
  final texts = <int, ReadingText>{};
  final out = <TextAnchor>[];
  for (var i = 0; i < c.anchors; i++) {
    final spine = (i * 7) % (c.chapters - 8); // os últimos 8 ficam frescos
    if (i % 10 == 9) {
      out.add(
        TextAnchor.fromQuote(
          TextQuote('zqxw inexistente $i '.padRight(exact, 'zqxw')),
          spineIndex: c.hint ? spine : null,
          progression: c.hint ? 0.5 : null,
        ),
      );
      continue;
    }
    final t = texts[spine] ??= (await source.reading(spine)).text;
    final span = t.text.length - exact - 2;
    final at = 1 + (i * 7919) % span;
    final q = anchorQuote(t, at, at + exact);
    final progression = at / t.text.length;
    out.add(
      c.positions
          ? TextAnchor(
              start: t.positionAt(at),
              end: t.endPositionAt(at + exact),
              quote: q,
              progression: progression,
            )
          : TextAnchor.fromQuote(
              q,
              spineIndex: c.hint ? spine : null,
              progression: c.hint ? progression : null,
            ),
    );
  }
  return out;
}

Future<Map<String, num>> _measure(
  ChapterSource inner,
  List<String> hrefs,
  List<TextAnchor> anchors,
  Future<int> Function() turn,
) async {
  final timed = _TimedSource(inner);
  final clock = Stopwatch()..start();
  // Sonda do laço de eventos: o maior intervalo entre dois disparos de um
  // `Timer` de 1 ms é o maior trecho em que o raiz ficou ocupado.
  var lastTick = clock.elapsedMicroseconds;
  var maxGap = 0;
  final probe = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = clock.elapsedMicroseconds;
    if (now - lastTick > maxGap) maxGap = now - lastTick;
    lastTick = now;
  });
  final done = Completer<void>();
  var results = 0;
  final listenWatch = Stopwatch()..start();
  resolveAnchorsWith(
    source: timed,
    spineHrefs: hrefs,
    anchors: anchors,
    closed: Completer<void>().future,
  ).listen((_) => results++, onDone: done.complete);
  final listenUs = listenWatch.elapsedMicroseconds;
  // Viradas de página durante o lote: a primeira logo depois da
  // assinatura, as outras a cada 100 ms até o lote acabar.
  final turns = <int>[];
  var batchDone = false;
  final turning = () async {
    while (!batchDone) {
      turns.add(await turn());
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }();
  await done.future;
  final totalUs = clock.elapsedMicroseconds;
  batchDone = true;
  probe.cancel();
  await turning;
  if (results != anchors.length) {
    throw StateError('esperados ${anchors.length}, vieram $results');
  }
  final arrivalGaps = <int>[
    for (var i = 1; i < timed.arrivals.length; i++)
      timed.arrivals[i] - timed.arrivals[i - 1],
  ];
  final slices = [listenUs, ...timed.slices];
  return {
    'listenMs': listenUs / 1000,
    'maxSliceMs': slices.reduce((a, b) => a > b ? a : b) / 1000,
    'sumSlicesMs': slices.fold(0, (a, b) => a + b) / 1000,
    'maxSupervisorCallMs': timed.calls.reduce((a, b) => a > b ? a : b) / 1000,
    'maxLoopLagMs': maxGap / 1000,
    'totalMs': totalUs / 1000,
    'requests': timed.requests,
    'maxPerRequestMs': arrivalGaps.isEmpty
        ? 0
        : arrivalGaps.reduce((a, b) => a > b ? a : b) / 1000,
    'medPerRequestMs': arrivalGaps.isEmpty ? 0 : _median(arrivalGaps) / 1000,
    'turnsDuring': turns.length,
    'turnMaxMs': turns.isEmpty
        ? 0
        : turns.reduce((a, b) => a > b ? a : b) / 1000,
    'turnMedMs': turns.isEmpty ? 0 : _median(turns) / 1000,
  };
}

/// Repassa o `matchQuotes` a [inner] e mede, com `Stopwatch`, cada trecho
/// síncrono do orquestrador: o controlador síncrono entrega cada resultado
/// (e o fim) dentro do `add`/`close`, então o tempo deles é o do ouvinte
/// do `resolveAnchorsWith` (e, no fim de etapa, a montagem da próxima).
final class _TimedSource implements ChapterSource {
  _TimedSource(this.inner);

  final ChapterSource inner;
  final Stopwatch _clock = Stopwatch()..start();
  final List<int> slices = [];
  final List<int> calls = [];
  final List<int> arrivals = [];
  int requests = 0;

  @override
  Stream<ChapterQuoteResult> matchQuotes(Map<int, List<QuoteQuery>> bySpine) {
    requests += bySpine.length;
    final w = Stopwatch()..start();
    final stream = inner.matchQuotes(bySpine);
    calls.add(w.elapsedMicroseconds);
    StreamSubscription<ChapterQuoteResult>? sub;
    late final StreamController<ChapterQuoteResult> out;
    out = StreamController<ChapterQuoteResult>(
      sync: true,
      onListen: () {
        sub = stream.listen(
          (r) {
            arrivals.add(_clock.elapsedMicroseconds);
            final s = Stopwatch()..start();
            out.add(r);
            slices.add(s.elapsedMicroseconds);
          },
          onError: out.addError,
          onDone: () {
            final s = Stopwatch()..start();
            unawaited(out.close());
            slices.add(s.elapsedMicroseconds);
          },
        );
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  @override
  Future<ChapterInput> chapter(
    int spine, {
    ChapterPriority priority = ChapterPriority.target,
  }) => inner.chapter(spine, priority: priority);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

// ------------------------------------------------------------- livro

/// Texto corrido de [units] unidades, com um marcador numérico por frase
/// (as citações não se repetem todas).
String _plainText(int units, int seed) {
  final b = StringBuffer();
  var i = 0;
  while (b.length < units) {
    b
      ..write(kSyntheticProse[(i + seed) % kSyntheticProse.length])
      ..write(' Marco $seed-$i. ');
    i++;
  }
  return b.toString().substring(0, units);
}

Uint8List _book(int chapters, int chapterBytes) {
  final out = BytesBuilder(copy: false);
  final zip = ZipWriter(out.add)
    ..addBytes('mimetype', ascii.encode('application/epub+zip'), deflate: false)
    ..addBytes(
      'META-INF/container.xml',
      utf8.encode(containerXml('OEBPS/content.opf')),
    )
    ..addBytes(
      'OEBPS/content.opf',
      utf8.encode(
        buildOpf(
          version: '3.0',
          title: 'Âncoras',
          identifier: 'urn:galley:anchors',
          language: 'pt-BR',
          items: [
            const OpfItem(
              'nav',
              'nav.xhtml',
              'application/xhtml+xml',
              properties: 'nav',
            ),
            for (var i = 0; i < chapters; i++)
              OpfItem('c$i', 'ch$i.xhtml', 'application/xhtml+xml'),
          ],
          spineIds: [for (var i = 0; i < chapters; i++) 'c$i'],
        ),
      ),
    )
    ..addBytes(
      'OEBPS/nav.xhtml',
      utf8.encode(
        buildNavXhtml(
          language: 'pt-BR',
          title: 'Sumário',
          entries: [
            for (var i = 0; i < chapters; i++) ('ch$i.xhtml', 'Capítulo $i'),
          ],
        ),
      ),
    );
  for (var i = 0; i < chapters; i++) {
    final b = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml" lang="pt-BR">'
      '<head><title>c$i</title></head><body>',
    );
    var p = 0;
    while (b.length < chapterBytes) {
      b.write('<p>${_plainText(600, i * 1000 + p++)}</p>');
    }
    b.write('</body></html>');
    zip.addBytes('OEBPS/ch$i.xhtml', utf8.encode(b.toString()));
  }
  zip.finish();
  return out.takeBytes();
}

// ------------------------------------------------------------- números

int _median(List<int> xs) => (List.of(xs)..sort())[xs.length ~/ 2];

num _medianNum(List<num> xs) => (List.of(xs)..sort())[xs.length ~/ 2];

String _ms(int us) => (us / 1000).toStringAsFixed(2);
