// Fuzz do controller (SP6 §8.13; Task 25): o leitor inteiro sobre os fakes
// (controller, paginador, agendador, loja, worker em processo) recebendo
// 500 operações aleatórias por semente, intercaladas com fatias em número
// aleatório (pedidos mais rápidos que o layout): `next`, `previous`, `goTo`
// aleatório (inclusive fora do livro), `goToSpine(-1)`/`(999)`,
// preferências aleatórias (inclusive NaN), `layout` nos três modos,
// `attachViewport` com 0 × 0, NaN e tamanhos aleatórios, e `open`/`dispose`
// no meio. Nada lança, nenhum diagnóstico `error`, e no fim, com tamanho e
// preferências sãos, o leitor fica pronto com a página na tela começando em
// ou antes da posição publicada.
//
// A semente 42 roda na suíte comum; as outras três são `heavy`. Na falha, a
// semente, a operação e as últimas operações saem no log.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../support/controller_harness.dart';
import '../../support/memory_probe.dart' show pngHeader;
import '../../support/reader_fixture.dart';
import '../../support/scheduler_rig.dart' show kRigCss;

/// Operações por semente.
const int _kOperations = 500;

/// O livro do fuzz: 7 capítulos, um vazio no meio, um curto, um com
/// imagem.
Future<EpubBook> _book() => readerBook(
  chapters: 7,
  css: kRigCss,
  body: (i) => switch (i) {
    3 => '',
    4 => '<p>${wordsForLines(3)}</p>',
    5 =>
      '<p>${wordsForLines(30)}</p><p><img src="a.png" alt="a"/></p>'
          '<p>${wordsForLines(30)}</p>',
    _ => '<p>${wordsForLines(40 + i * 7)}</p>',
  },
  extra: {'OEBPS/a.png': pngHeader(300, 200)},
);

double _pick(Random r, List<double> values) => values[r.nextInt(values.length)];

/// Um tamanho qualquer, inclusive 0, NaN e infinito.
double _size(Random r) => switch (r.nextInt(8)) {
  0 => 0,
  1 => double.nan,
  2 => double.infinity,
  3 => -50,
  _ => 40 + r.nextDouble() * 1400,
};

/// Um número de preferência qualquer, inclusive NaN, infinito, 0 e
/// negativo.
double _number(Random r, double sane) => switch (r.nextInt(8)) {
  0 => double.nan,
  1 => double.infinity,
  2 => 0,
  3 => -sane,
  _ => sane * (0.5 + r.nextDouble() * 1.5),
};

Preference<T>? _maybe<T>(Random r, T Function() value) => r.nextInt(3) == 0
    ? null
    : Preference(
        value(),
        policy:
            PreferencePolicy.values[r.nextInt(PreferencePolicy.values.length)],
      );

ReaderPreferences _preferences(Random r) {
  if (r.nextInt(5) == 0) return ReaderPreferences.none;
  return ReaderPreferences(
    fontSize: _maybe(r, () => _number(r, 18)),
    lineHeight: _maybe(r, () => _number(r, 1.4)),
    paragraphSpacing: _maybe(r, () => _number(r, 8)),
    textIndent: _maybe(r, () => _number(r, 16)),
    wordSpacing: _maybe(r, () => _number(r, 2)),
    letterSpacing: _maybe(r, () => _number(r, 1)),
    hyphenation: _maybe(r, () => r.nextBool()),
    textAlign: _maybe(
      r,
      () => ReaderTextAlign.values[r.nextInt(ReaderTextAlign.values.length)],
    ),
    theme: _maybe(
      r,
      () => r.nextBool()
          ? const ReaderTheme(
              background: 0xFFFFFFF0,
              text: 0xFF111111,
              link: 0xFF0000AA,
            )
          : const ReaderTheme(
              background: 0xFF101010,
              text: 0xFFEEEEEE,
              link: 0xFF88AAFF,
            ),
    ),
  );
}

GalleyLayout _layout(Random r) => GalleyLayout(
  mode: ReadingMode.values[r.nextInt(ReadingMode.values.length)],
  margins: PageInsets.all(_pick(r, const [0, 8, 24, 60])),
  spreadGap: _pick(r, const [0, 16]),
);

DocumentPosition _position(Random r, int chapters) {
  final spine = switch (r.nextInt(6)) {
    0 => -1 - r.nextInt(3),
    1 => chapters + r.nextInt(5),
    _ => r.nextInt(chapters),
  };
  final node = r.nextInt(6) == 0 ? -r.nextInt(5) : r.nextInt(400);
  final offset = r.nextInt(6) == 0 ? -r.nextInt(5) : r.nextInt(2000);
  final href = switch (r.nextInt(4)) {
    0 => null,
    1 => 'OEBPS/outro.xhtml',
    _ => readerChapterPath(spine.clamp(0, chapters - 1)),
  };
  return DocumentPosition(spine, node, offset, href: href);
}

/// Uma rodada do fuzz com a semente [seed].
Future<void> _run(int seed) async {
  final r = Random(seed);
  final book = await _book();
  final chapters = book.spine.items.length;
  // Todas as harness (os diagnósticos de um controller descartado ainda
  // podem chegar depois do `dispose`: lidos só no fim).
  final harnesses = <ControllerHarness>[];
  final pending = <Future<void>>[];
  final errors = <Object>[];
  final log = <String>[];

  ControllerHarness fresh() {
    final h = ControllerHarness(layout: _layout(r));
    harnesses.add(h);
    return h;
  }

  var h = fresh();
  final unfinished = <String>{};
  var serial = 0;

  /// Guarda o pedido [f]: todo pedido completa (sem erro) até o fim.
  void track(Future<void> f) {
    final name =
        '#${serial++} ${log.isEmpty ? 'open inicial' : log.last} (operação ${log.length})';
    unfinished.add(name);
    pending.add(
      f
          .catchError((Object e, StackTrace s) => errors.add('$e\n$s'))
          .whenComplete(() => unfinished.remove(name)),
    );
  }

  void openBook() {
    h.controller.engineAttach(448, 624);
    track(
      h.controller.open(book, at: r.nextBool() ? null : _position(r, chapters)),
    );
  }

  openBook();
  var i = 0;
  try {
    for (i = 0; i < _kOperations; i++) {
      final op = r.nextInt(14);
      final c = h.controller;
      switch (op) {
        case 0 || 1 || 2:
          log.add('next');
          track(c.next());
        case 3 || 4:
          log.add('previous');
          track(c.previous());
        case 5:
          final p = _position(r, chapters);
          log.add('goTo($p)');
          track(c.goTo(p));
        case 6:
          final s = _pick(r, const [-1, 999, 0, 3, 6]).toInt();
          log.add('goToSpine($s)');
          track(c.goToSpine(s));
        case 7:
          final p = _preferences(r);
          log.add('preferences = $p');
          c.preferences = p;
        case 8:
          final l = _layout(r);
          log.add('layout = $l');
          c.layout = l;
        case 9:
          final w = _size(r);
          final hh = _size(r);
          final dpr = _pick(r, const [1, 2, 3, 0, double.nan]);
          log.add('attachViewport($w, $hh, $dpr)');
          readerEngineOf(c).attachViewport(w, hh, dpr);
        case 10:
          log.add('open');
          openBook();
        case 11:
          log.add('dispose + controller novo');
          c.dispose();
          h = fresh();
          openBook();
        default:
          log.add('fatias');
      }
      final slices = r.nextInt(4);
      for (var k = 0; k < slices; k++) {
        await h.settle();
        await h.driver.pump();
      }
    }

    // Fim: tamanho e preferências sãos; o leitor fica pronto.
    log.add('fim');
    final c = h.controller;
    final mode = ReadingMode.values[r.nextInt(ReadingMode.values.length)];
    c
      ..preferences = ReaderPreferences.none
      ..layout = GalleyLayout(mode: mode);
    readerEngineOf(c).attachViewport(448, 624, 1);
    await h.drain();
    await h.untilReady();
    for (var k = 0; k < 50; k++) {
      await h.drain();
      if (h.engine.session?.currentPage?.generation ==
          h.engine.session?.generation) {
        break;
      }
    }
    // Todo pedido completa (os de controllers descartados também).
    expect(unfinished, isEmpty, reason: 'pedidos que não completaram');
    await Future.wait(pending);
    expect(errors, isEmpty);
    expect(h.state.status, isA<ReaderReady>());
    final key = h.engine.session!.currentPage!;
    final paginator = readerPaginatorOf(c)!;
    expect(key.spine, inInclusiveRange(0, chapters - 1));
    final n = paginator.index.firstPageOfChapter(key.spine) + key.local;
    final position = h.state.position!;
    final why =
        '$mode: início da página $n: ${paginator.positionOf(n)}, '
        'posição publicada: $position';
    if (mode == ReadingMode.scroll) {
      // Sem a vista de rolagem para informar o topo, a posição publicada é
      // a âncora (que pode vir antes do primeiro trecho da faixa, ex.: o
      // início do capítulo): a faixa na tela é a que a contém.
      expect(
        paginator.positionOf(n) <= position || paginator.pageOf(position) == n,
        isTrue,
        reason: why,
      );
    } else {
      expect(paginator.positionOf(n) <= position, isTrue, reason: why);
    }
    await h.close();
    final bad = <Diagnostic>[
      for (final x in harnesses)
        for (final d in x.sink.diagnostics)
          if (d.severity == DiagnosticSeverity.error) d,
    ];
    expect(bad, isEmpty);
  } catch (_) {
    // ignore: avoid_print
    print(
      'controller_fuzz: semente $seed, operação $i; últimas:\n  '
      '${log.skip(max(0, log.length - 25)).join('\n  ')}',
    );
    rethrow;
  }
}

void main() {
  test(
    'fuzz do controller, semente 42 (500 operações)',
    () => _run(42),
    timeout: const Timeout(Duration(minutes: 10)),
  );
  for (final seed in const [43, 44, 45]) {
    test(
      'fuzz do controller, semente $seed (500 operações)',
      () => _run(seed),
      tags: ['heavy'],
    );
  }
}
