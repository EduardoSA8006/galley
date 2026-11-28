// Fuzz do revisor da Task 11, tamanho curto (2 sementes × 10 documentos) e
// ferramentas de depuração. Gerador, invariantes e laço:
// `test/support/review_fuzz.dart`; o tamanho da revisão (4 × 150) roda no
// job `heavy` (`fragmentation_review_fuzz_heavy_s*_test.dart`).
//
// Modos (variáveis de ambiente): SEEDS/ROUNDS/SEED0 (tamanho), FUZZ_DIR
// (grava os casos e o resumo), DUMP=<caso> (despeja as páginas),
// CASE=<caso> PRED=<regex> (reduz o caso).
// Os modos DUMP e CASE imprimem o despejo e o caso reduzido. Fora do pacote
// publicado (`.pubignore`).
// ignore_for_file: avoid_print
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/domain/block_layout.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';
import 'package:galley/src/features/layout/domain/inline_paragraph.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/layout_fixture.dart';
import '../../../support/review_fuzz.dart';

void dumpMain() {
  final raw = File(Platform.environment['DUMP']!).readAsStringSync();
  final nl = raw.indexOf('\n');
  final header = raw.substring(0, nl);
  final w = double.parse(RegExp(r'w=([\d.]+)').firstMatch(header)![1]!);
  final h = double.parse(RegExp(r'h=([\d.]+)').firstMatch(header)![1]!);
  final hyph = header.contains('hyph=true');
  final src = raw
      .substring(nl + 1)
      .split('\n')
      .first
      .replaceAll('<!--§-->', '');
  final c = chapter(src, css: reviewFuzzCss);
  final sink = CollectingDiagnosticSink();
  final flow = FlowLayouter(
    c.boxes(),
    c.document,
    c.styled,
    LayoutContext(
      measurer: FakeTextMeasurer(),
      fonts: const FontContext(),
      imageSizes: reviewFuzzSizes,
      viewportWidth: 448,
      viewportHeight: 624,
      sink: sink,
      chunkChars: 700,
      bookLanguage: hyph ? 'en' : null,
      hyphenation: hyph
          ? HyphenationContext(HyphenationCatalog.forLanguage)
          : null,
    ),
    spineIndex: 0,
    contentWidth: w,
    fragmentainerHeight: h,
  );
  final tree = c.document.tree;
  var i = 0;
  for (;;) {
    final st = flow.step();
    if (st is FlowPage) {
      final pg = st.page;
      print('=== página ${i++} start=${pg.start}');
      for (final it in pg.items) {
        if (it is TextLinesItem) {
          final m = pg.paragraphs[it.paragraph];
          final a = m.lineAt(it.firstLine);
          final b = m.lineAt(it.firstLine + it.lineCount - 1);
          print(
            '  text lines ${it.firstLine}+${it.lineCount} y ${it.dy + a.top}..${it.dy + b.top + b.height}',
          );
        } else if (it is ImageItem) {
          print('  img ${it.path} ${it.rect}');
        } else if (it is BoxDecorationItem) {
          print('  deco ${it.rect}');
        } else {
          print('  $it');
        }
      }
      for (final ps in pg.positions) {
        final k = tree.kindOf(ps.node);
        final txt = k == NodeKind.text
            ? tree.textOf(ps.node).substring(ps.start, ps.end)
            : tree.localNameOf(ps.node);
        print(
          '  pos n${ps.node} ${ps.start}..${ps.end} ${ps.rect} "${txt.length > 30 ? txt.substring(0, 30) : txt}"',
        );
      }
    }
    if (st is FlowEnd) break;
  }
  for (final d in sink.diagnostics) {
    print('diag ${d.code} ${d.message}');
  }
}

void main() {
  if (Platform.environment['DUMP'] != null) {
    test('dump', dumpMain);
    return;
  }
  if (Platform.environment['CASE'] != null) {
    test('reduz', reduceMain, timeout: const Timeout(Duration(minutes: 30)));
    return;
  }
  final env = Platform.environment;
  test(
    'fuzz do revisor da Task 11: hard = 0',
    () => reviewFuzz(
      seed0: int.parse(env['SEED0'] ?? '100'),
      seeds: int.parse(env['SEEDS'] ?? '2'),
      rounds: int.parse(env['ROUNDS'] ?? '10'),
    ),
    timeout: const Timeout(Duration(minutes: 10)),
  );
  // O tamanho da revisão (4 sementes × 150) está nos arquivos
  // `fragmentation_review_fuzz_heavy_s*_test.dart` (job `heavy` do CI).
}

List<String> _all(ReviewResult r) => [...r.problems, ...r.soft];

void reduceMain() {
  final file = Platform.environment['CASE']!;
  final pred = RegExp(Platform.environment['PRED']!);
  final raw = File(file).readAsStringSync();
  final nl = raw.indexOf('\n');
  final header = raw.substring(0, nl);
  final w = double.parse(RegExp(r'w=([\d.]+)').firstMatch(header)![1]!);
  final h = double.parse(RegExp(r'h=([\d.]+)').firstMatch(header)![1]!);
  final hyph = header.contains('hyph=true');
  var pieces = raw
      .substring(nl + 1)
      .split('<!--§-->')
      .where((s) => s.isNotEmpty)
      .toList();
  bool bad(List<String> ps) =>
      _all(reviewCheck(ps.join(), w, h, hyph)).any(pred.hasMatch);
  if (!bad(pieces)) {
    print('não reproduz');
    return;
  }
  var n = 2;
  while (pieces.length >= 2) {
    final size = (pieces.length / n).ceil();
    var reduced = false;
    for (var i = 0; i < pieces.length; i += size) {
      final cand = [
        ...pieces.sublist(0, i),
        ...pieces.sublist(math.min(pieces.length, i + size)),
      ];
      if (cand.isNotEmpty && bad(cand)) {
        pieces = cand;
        n = math.max(n - 1, 2);
        reduced = true;
        break;
      }
    }
    if (!reduced) {
      if (n >= pieces.length) break;
      n = math.min(pieces.length, n * 2);
    }
  }
  final r = reviewCheck(pieces.join(), w, h, hyph);
  final out =
      '<!-- $header -->\n${pieces.join('<!--§-->')}\n<!-- ${_all(r).where(pred.hasMatch).take(4).join(' ;; ')} -->\n';
  File('$file.min').writeAsStringSync(out);
  print(out.length > 3000 ? '${out.substring(0, 3000)}...' : out);
}
