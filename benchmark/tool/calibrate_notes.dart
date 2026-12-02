// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:galley/src/engine.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart';
import 'package:galley/src/features/reading/domain/reading_text.dart';
import 'package:galley/src/features/style/data/book_style_context.dart';
import 'package:galley/src/features/style/data/style_document.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/restyle.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';
import 'package:galley_benchmark/src/corpus/private_corpus.dart';

/// Valores testados para `kNoteMaxRefChars`.
const List<int> calibrationRefChars = [3, 4, 5];

/// Valores testados para `kNoteMaxTargetChars`.
const List<int> calibrationTargetChars = [800, 1500, 3000];

const StyleEnvironment _env = StyleEnvironment(pageWidth: 500, pageHeight: 800);

const Set<String> _headings = {'h1', 'h2', 'h3', 'h4', 'h5', 'h6'};

/// Calibração dos limiares da heurística de notas ([classifyNote]).
///
/// Positivos: chamadas internas cujo alvo é semântico (`noteref` na
/// chamada ou marca de nota no alvo), rodadas pela heurística com a
/// semântica ignorada. Negativos: links internos sem nenhuma marca
/// semântica cujo alvo é título (`h1`–`h6`) ou está num `nav`.
///
/// O relatório só tem agregados (contagens e taxas): sem títulos, caminhos,
/// ids nem trechos. Chaves: `books`, `positives`, `negatives`, `grid`
/// (regra: texto curto + alvo pequeno + sinal forte), `gridWithClass`
/// (a mesma regra em que `class` com `note` também conta como sinal),
/// `best` e `bestWithClass` (maior F1; empate, os menores limiares; só
/// existem se há positivos).
///
/// Com [proxyGold], entram também como positivos os links sem marca com
/// texto curto, sobrescrito e link de volta (gabarito de apoio para
/// corpus com poucas notas semânticas); `proxyPositives` conta quantos.
Future<Map<String, Object>> calibrate(
  List<EpubBook> books, {
  bool proxyGold = false,
}) async {
  final acc = _Accumulator();
  var counted = 0;
  for (final book in books) {
    try {
      await _scanBook(book, acc, proxyGold);
      counted++;
    } catch (_) {
      // Livro que não lê por inteiro fica de fora (só a contagem importa).
    }
  }
  return acc.report(counted);
}

final class _Cell {
  int tp = 0;
  int fp = 0;
  int tpClass = 0;
  int fpClass = 0;
}

final class _Accumulator {
  int positives = 0;
  int proxyPositives = 0;
  int negatives = 0;
  final Map<(int, int), _Cell> cells = {
    for (final r in calibrationRefChars)
      for (final t in calibrationTargetChars) (r, t): _Cell(),
  };

  void add(NoteSignals Function(int ref, int target) signals, bool positive) {
    if (positive) {
      positives++;
    } else {
      negatives++;
    }
    for (final MapEntry(key: (r, t), value: cell) in cells.entries) {
      final s = signals(r, t);
      final base = s.shortText && s.smallTarget;
      final strong = base && (s.superscript || s.backlink);
      final withClass = strong || (base && s.noteClass);
      if (strong) positive ? cell.tp++ : cell.fp++;
      if (withClass) positive ? cell.tpClass++ : cell.fpClass++;
    }
  }

  Map<String, Object> report(int books) {
    List<Map<String, Object>> grid(bool withClass) => [
      for (final MapEntry(key: (r, t), value: c) in cells.entries)
        _row(r, t, withClass ? c.tpClass : c.tp, withClass ? c.fpClass : c.fp),
    ];
    final plain = grid(false);
    final cls = grid(true);
    return {
      'books': books,
      'positives': positives,
      'negatives': negatives,
      'proxyPositives': proxyPositives,
      'grid': plain,
      'gridWithClass': cls,
      // Sem positivos não há o que calibrar: o empate escolheria os
      // menores limiares sem nenhuma evidência.
      if (positives > 0) 'best': _best(plain),
      if (positives > 0) 'bestWithClass': _best(cls),
    };
  }

  Map<String, Object> _row(int r, int t, int tp, int fp) {
    final precision = tp + fp == 0 ? 1.0 : tp / (tp + fp);
    final recall = positives == 0 ? 0.0 : tp / positives;
    final f1 = precision + recall == 0
        ? 0.0
        : 2 * precision * recall / (precision + recall);
    return {
      'maxRefChars': r,
      'maxTargetChars': t,
      'truePositives': tp,
      'falsePositives': fp,
      'precision': precision,
      'recall': recall,
      'f1': f1,
    };
  }

  /// Maior F1; o empate fica com o primeiro da grade (os menores limiares).
  Map<String, Object> _best(List<Map<String, Object>> rows) {
    var best = rows.first;
    for (final row in rows.skip(1)) {
      if ((row['f1']! as double) > (best['f1']! as double) + 1e-12) best = row;
    }
    return best;
  }
}

Future<void> _scanBook(EpubBook book, _Accumulator acc, bool proxyGold) async {
  final resources = <String, Uint8List>{
    for (final item in book.manifest.values)
      if (item.mediaType == 'text/css')
        item.path: await book.resource(item.path),
  };
  final context = BookStyleContext(
    resolve: (p) => resources[p],
    bookKey: 'calibrate',
  );
  final navTargets = <String>{};
  void collect(List<NavPoint> points) {
    for (final p in points) {
      if (p.path != null) navTargets.add('${p.path}#${p.fragment ?? ''}');
      collect(p.children);
    }
  }

  collect(book.navigation.toc);
  collect(book.navigation.pageList);
  collect(book.navigation.landmarks);

  final trees = <String, DocumentTree?>{};
  Future<DocumentTree?> treeOf(String path) async {
    if (trees.containsKey(path)) return trees[path];
    final item = book.manifestItemByPath(path);
    DocumentTree? tree;
    if (item != null && _isXhtml(item.mediaType)) {
      tree = parseDocumentBytes(
        await book.resource(item.path),
        path: item.path,
        mediaType: item.mediaType,
      ).tree;
    }
    return trees[path] = tree;
  }

  for (final spineItem in book.spine.items) {
    final path = spineItem.item.path;
    if (!_isXhtml(spineItem.item.mediaType)) continue;
    final parsed = parseDocumentBytes(
      await book.resource(path),
      path: path,
      mediaType: spineItem.item.mediaType,
    );
    final tree = parsed.tree;
    trees[path] = tree;
    final links = linkPass(tree, path: path);
    final candidates = <(LinkEntry, DocumentTree, int)>[];
    for (final entry in links.entries) {
      final id = entry.targetId;
      if (entry.kind != LinkKind.internal || id == null) continue;
      final targetTree = entry.targetPath == path
          ? tree
          : await treeOf(entry.targetPath!);
      final target = targetTree?.elementById(id) ?? -1;
      if (targetTree == null || target < 0) continue;
      final positive =
          entry.semanticRef || semanticNoteAncestor(targetTree, target) >= 0;
      if (!positive && !proxyGold && !_isTitleOrNav(targetTree, target)) {
        continue;
      }
      candidates.add((entry, targetTree, target));
    }
    if (candidates.isEmpty) continue;

    final matched = matchDocument(context, parsed, _env);
    if (matched.internalError != null) continue;
    final styled = restyle(matched, ReaderPreferences.none);

    for (final (entry, targetTree, target) in candidates) {
      final semantic =
          entry.semanticRef || semanticNoteAncestor(targetTree, target) >= 0;
      final superscript = callIsSuperscript(tree, styled, entry.element);
      final isNav = navTargets.contains(
        '${entry.targetPath}#${entry.targetId}',
      );
      NoteSignals signals(int r, int t) => noteSignals(
        callTree: tree,
        callElement: entry.element,
        callSuperscript: superscript,
        targetTree: targetTree,
        targetElement: target,
        targetIsNavTarget: isNav,
        sameDocument: entry.targetPath == path,
        maxRefChars: r,
        maxTargetChars: t,
      );
      var positive = semantic;
      if (!semantic) {
        if (_isTitleOrNav(targetTree, target)) {
          acc.add(signals, false);
          continue;
        }
        if (!proxyGold) continue;
        final s = signals(calibrationRefChars.last, 1 << 30);
        if (!(s.shortText && s.superscript && s.backlink)) continue;
        positive = true;
        acc.proxyPositives++;
      }
      acc.add(signals, positive);
    }
  }
}

bool _isXhtml(String mediaType) =>
    mediaType == 'application/xhtml+xml' || mediaType == 'text/html';

/// O alvo é um título (`h1`–`h6`, ele ou um ancestral) ou está num `nav`.
bool _isTitleOrNav(DocumentTree tree, int target) {
  var el = tree.kindOf(target) == NodeKind.element
      ? target
      : tree.parentOf(target);
  for (
    ;
    el >= 0 && tree.kindOf(el) == NodeKind.element;
    el = tree.parentOf(el)
  ) {
    if (tree.namespaceOf(el) != Namespaces.xhtml) continue;
    final name = tree.localNameOf(el);
    if (name == 'nav' || _headings.contains(name)) return true;
  }
  return false;
}

/// Texto do relatório (só agregados).
String formatReport(Map<String, Object> report) {
  final out = StringBuffer()
    ..writeln('livros: ${report['books']}')
    ..writeln('chamadas positivas: ${report['positives']}')
    ..writeln('negativos: ${report['negatives']}')
    ..writeln(
      'positivos de apoio (sobrescrito + volta): ${report['proxyPositives']}',
    );
  void table(String title, Object rows) {
    out.writeln('\n$title (maxRef maxAlvo precisao revocacao f1)');
    for (final row in rows as List) {
      final m = row as Map<String, Object>;
      final target = (m['maxTargetChars']! as int).toString().padLeft(4);
      out.writeln(
        '  ${m['maxRefChars']}  $target  ${_pct(m['precision']!)}'
        '  ${_pct(m['recall']!)}  ${_pct(m['f1']!)}',
      );
    }
  }

  table('regra forte', report['grid']!);
  table('regra forte ou class', report['gridWithClass']!);
  if (report['best'] == null) {
    out.writeln('\nsem chamadas positivas: limiares não calibrados');
  } else {
    out
      ..writeln('\nmelhor (forte): ${jsonEncode(report['best'])}')
      ..writeln(
        'melhor (forte ou class): ${jsonEncode(report['bestWithClass'])}',
      );
  }
  return out.toString();
}

String _pct(Object v) =>
    '${((v as double) * 100).toStringAsFixed(1)}%'.padLeft(6);

/// Uso: `dart run tool/calibrate_notes.dart [--public <dir>] [--proxy]`.
///
/// Sem `--public`, calibra o corpus privado (`GALLEY_PRIVATE_CORPUS`); com
/// ele (ou `GALLEY_PUBLIC_CORPUS`), os `.epub` do diretório (por exemplo o
/// cache do `wide`, `.corpus-cache/pg-wide`), sem baixar nada. `--proxy`
/// liga o gabarito de apoio. Sem corpus: stderr e exit 2.
Future<void> main(List<String> args) async {
  final proxy = args.contains('--proxy');
  final at = args.indexOf('--public');
  final publicDir = at >= 0 && at + 1 < args.length
      ? args[at + 1]
      : Platform.environment['GALLEY_PUBLIC_CORPUS'];
  final List<File> files;
  if (publicDir != null && publicDir.isNotEmpty) {
    final dir = Directory(publicDir);
    files = !dir.existsSync()
        ? const []
        : ([
            for (final e in dir.listSync(recursive: true))
              if (e is File && e.path.toLowerCase().endsWith('.epub')) e,
          ]..sort((a, b) => a.path.compareTo(b.path)));
    if (files.isEmpty) {
      stderr.writeln('corpus público ausente ou sem EPUBs: nada a calibrar.');
      exit(2);
    }
  } else {
    files = await listPrivateCorpus();
    if (files.isEmpty) {
      stderr.writeln(
        '$privateCorpusVariable ausente ou sem EPUBs: nada a calibrar.',
      );
      exit(2);
    }
  }
  var counted = 0;
  var failed = 0;
  final acc = _Accumulator();
  for (final f in files) {
    EpubBook? book;
    try {
      book = await EpubBook.open(f.path);
      await _scanBook(book, acc, proxy);
      counted++;
    } catch (_) {
      failed++;
    } finally {
      await book?.close();
    }
  }
  stdout.write(formatReport(acc.report(counted)));
  if (failed > 0) stdout.writeln('\nlivros que não abriram: $failed');
}
