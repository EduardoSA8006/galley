// `GalleyNoteView` (SP7 7a, Task 16): o fragmento da nota na largura dada,
// dimensionado pelo conteúdo, pintado com o `GalleyPage` no tema atual;
// links dentro da nota com `fromNote: true`; semântica com o texto da nota
// no idioma do livro; a época do fragmento liberada ao sair da árvore ou
// trocar de nota; `placeholder` até o fragmento ficar pronto ou com o
// controller descartado.
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/notes.dart'
    show NoteDetection, subtreeEnd, textContentOf;
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';
import '../../../support/reader_fixture.dart';

const double _w = 448;
const double _h = 624;
const double _noteWidth = 300;
const Key _placeholder = Key('placeholder');

/// O leitor aberto e, por cima, a nota mostrada (ou nenhuma).
final class _Rig {
  _Rig(this.tester, this.h, this.shown, this.viewController, this.book);
  final WidgetTester tester;
  final ControllerHarness h;
  final ValueNotifier<ReaderNote?> shown;

  /// O controller da vista da nota (o do leitor, salvo troca no teste).
  final ValueNotifier<GalleyController> viewController;

  /// O livro aberto.
  final EpubBook book;

  GalleyController get c => h.controller;

  DocumentTree tree(int spine) =>
      readerPaginatorOf(h.controller)!.treeOf(spine)!;

  int byId(int spine, String id) => tree(spine).elementById(id)!;

  Offset linkCenter(int spine, String id) {
    final a = byId(spine, id);
    final rects = c.rectsFor(
      DocumentPosition(spine, a, 0),
      DocumentPosition(spine, subtreeEnd(tree(spine), a), 0),
    );
    expect(rects, isNotEmpty, reason: 'o link está na tela');
    return rects.reduce((x, y) => x.expandToInclude(y)).center;
  }

  List<T> events<T>() => h.events.whereType<T>().toList();

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  /// Toca a chamada [id] e devolve a nota do `NoteTapped`.
  Future<ReaderNote> tapNote(String id) async {
    final before = events<NoteTapped>().length;
    await tester.tapAt(linkCenter(0, id));
    await settle();
    final notes = events<NoteTapped>();
    expect(notes, hasLength(before + 1));
    return notes.last.note;
  }

  /// Mostra [note] e espera o conteúdo.
  Future<void> show(ReaderNote? note) async {
    shown.value = note;
    await settle();
  }

  Finder get view => find.byType(GalleyNoteView);

  RenderBox get box => tester.renderObject<RenderBox>(view);

  /// O nó de semântica da nota (o rótulo com o texto dela).
  SemanticsNode get node => tester.getSemantics(
    find
        .descendant(
          of: view,
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.attributedLabel != null,
          ),
        )
        .first,
  );

  /// As faixas pintadas na nota.
  List<PageSnapshot> get strips => [
    for (final p in tester.widgetList<GalleyPage>(
      find.descendant(of: view, matching: find.byType(GalleyPage)),
    ))
      p.snapshot!,
  ];

  /// As páginas pintadas do leitor.
  List<PageSnapshot> get pages => [
    for (final p in tester.widgetList<GalleyPage>(
      find.descendant(
        of: find.byType(GalleyReader),
        matching: find.byType(GalleyPage),
      ),
    ))
      p.snapshot!,
  ];

  Future<void> close() async {
    shown.value = null;
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<_Rig> _open(
  WidgetTester tester,
  Future<EpubBook> Function() make, {
  bool raw = false,
  ReaderPreferences preferences = ReaderPreferences.none,
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final book = (await tester.runAsync(make))!;
  final h = ControllerHarness(raw: raw, preferences: preferences)
    ..settler = tester.pump;
  final shown = ValueNotifier<ReaderNote?>(null);
  final viewController = ValueNotifier<GalleyController>(h.controller);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: _w,
            height: _h,
            child: GalleyReader(controller: h.controller),
          ),
          Positioned(
            left: 0,
            top: 300,
            width: _noteWidth,
            child: ListenableBuilder(
              listenable: Listenable.merge([shown, viewController]),
              builder: (context, _) => shown.value == null
                  ? const SizedBox.shrink()
                  : GalleyNoteView(
                      controller: viewController.value,
                      note: shown.value!,
                      placeholder: const SizedBox(key: _placeholder, height: 7),
                    ),
            ),
          ),
        ],
      ),
    ),
  );
  await h.openReady(book);
  final r = _Rig(tester, h, shown, viewController, book);
  await r.settle();
  expect(h.state.status, isA<ReaderReady>());
  return r;
}

/// O `EpubBook` de um livro de notas.
Future<EpubBook> Function() _book(Future<NotesBook> Function() make) =>
    () async => (await make()).book;

/// Nota (a) com uma chamada para a nota (b) dentro dela e um link comum
/// para a seção do capítulo.
Future<EpubBook> _nestedNotes() async => (await notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> corria.</p>'
      '<aside epub:type="footnote" id="n1"><p>Ver '
      '<a epub:type="noteref" href="#n2" id="r2">2</a> e a '
      '<a href="#s2" id="sec">seção dois</a>.</p></aside>'
      '<aside epub:type="footnote" id="n2"><p>A segunda nota.</p></aside>'
      '<h2 id="s2">Seção dois</h2><p>Texto.</p>',
})).book;

/// A nota de [readerBook] escondida pela folha da editora.
Future<EpubBook> _publisherHidden() => readerBook(
  chapters: 1,
  css: 'aside { display: none }',
  body: (_) =>
      '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
      '<aside epub:type="footnote" id="n1"><p>1. O rio foi desviado '
      'no século XIX. <a href="#r1">Voltar</a></p></aside>',
);

/// Notas numeradas por contador no CSS: `#n1` e `#n2` fora do fluxo (têm
/// chamada) e `#n3`, sem chamada, na página.
Future<EpubBook> _counterNotes() => readerBook(
  chapters: 1,
  css:
      'aside{counter-increment:nota} '
      'aside p::before{content:"[" counter(nota) "] "}',
  body: (_) =>
      '<p>O rio<a epub:type="noteref" href="#n1" id="r1">x</a> e o '
      'mar<a epub:type="noteref" href="#n2" id="r2">y</a>.</p>'
      '<aside epub:type="footnote" id="n1"><p>Sobre o rio.</p></aside>'
      '<aside epub:type="footnote" id="n2"><p>Sobre o mar.</p></aside>'
      '<aside epub:type="footnote" id="n3"><p>Sem chamada.</p></aside>',
);

/// O texto dos parágrafos pintados em [strips], na ordem.
List<String> _paintedText(List<PageSnapshot> strips) => [
  for (final s in strips)
    for (final item in s.content.items.whereType<TextLinesItem>())
      s.content.paragraphs[item.paragraph].spec.text,
];

/// Soma das alturas das linhas pintadas em [strips].
double _lineHeights(List<PageSnapshot> strips) {
  var sum = 0.0;
  for (final s in strips) {
    final page = s.content;
    for (final item in page.items.whereType<TextLinesItem>()) {
      final p = page.paragraphs[item.paragraph];
      for (var i = 0; i < item.lineCount; i++) {
        sum += p.lineAt(item.firstLine + i).height;
      }
    }
  }
  return sum;
}

void main() {
  testWidgets('largura das restrições; altura do conteúdo = soma das '
      'linhas; rótulo com o texto da nota no idioma do livro', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    await r.show(note);

    expect(find.byKey(_placeholder), findsNothing);
    final size = r.box.size;
    expect(size.width, _noteWidth);
    expect(size.height, greaterThan(0));
    expect(size.height, closeTo(_lineHeights(r.strips), 0.01));
    expect(r.strips, isNotEmpty);
    for (final s in r.strips) {
      expect(s.pageSize.width, _noteWidth);
    }

    final node = r.node;
    expect(node.label, 'O rio foi desviado no século XIX.');
    final attributes = node.attributedLabel.attributes;
    expect(attributes, hasLength(1));
    expect(
      (attributes.single as LocaleStringAttribute).locale.languageCode,
      'pt',
    );
    await r.close();
    semantics.dispose();
  });

  testWidgets('nota (e): o link externo dentro dela → ExternalLinkTapped('
      'fromNote: true); o Galley não salta', (tester) async {
    final r = await _open(tester, _book(notesRichContent));
    final note = await r.tapNote('r1');
    await r.show(note);
    final page = r.h.state.page;
    final link = _linkInNote(r, 'x');
    await tester.tapAt(link);
    await r.settle();
    final tapped = r.events<ExternalLinkTapped>().single;
    expect(tapped.uri, Uri.parse('http://x'));
    expect(tapped.fromNote, isTrue);
    expect(r.h.state.page, page);
    await r.close();
  });

  testWidgets('link interno dentro da nota → InternalLinkTapped(fromNote: '
      'true); chamada dentro da nota → NoteTapped(fromNote: true)', (
    tester,
  ) async {
    final r = await _open(tester, _nestedNotes);
    final note = await r.tapNote('r1');
    await r.show(note);

    await tester.tapAt(_linkInNote(r, 'seção dois'));
    await r.settle();
    final link = r.events<InternalLinkTapped>().single;
    expect(link.target, DocumentPosition(0, r.byId(0, 's2'), 0));
    expect(link.fromNote, isTrue);

    await tester.tapAt(_linkInNote(r, '2'));
    await r.settle();
    final nested = r.events<NoteTapped>().last;
    expect(nested.fromNote, isTrue);
    expect(nested.note.target, DocumentPosition(0, r.byId(0, 'n2'), 0));
    expect(r.events<NoteTapped>().first.fromNote, isFalse);
    await r.close();
  });

  testWidgets('semântica: os links da nota são filhos com a ação de toque '
      '(fromNote: true)', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = await _open(tester, _nestedNotes);
    final note = await r.tapNote('r1');
    await r.show(note);
    final section = find.descendant(
      of: r.view,
      matching: find.bySemanticsLabel('seção dois'),
    );
    expect(section, findsOneWidget);
    expect(
      tester.getSemantics(section),
      matchesSemantics(
        label: 'seção dois',
        isLink: true,
        hasTapAction: true,
        textDirection: TextDirection.ltr,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('seção dois'));
    await r.settle();
    expect(r.events<InternalLinkTapped>().single.fromNote, isTrue);
    await r.close();
    semantics.dispose();
  });

  testWidgets('nota escondida pela editora (aside { display: none }) abre '
      'com o texto completo', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = await _open(tester, _publisherHidden);
    final note = await r.tapNote('r1');
    await r.show(note);
    expect(r.box.size.height, greaterThan(0));
    expect(r.node.label, 'O rio foi desviado no século XIX.');
    await r.close();
    semantics.dispose();
  });

  testWidgets('sair da árvore libera a época do fragmento no worker', (
    tester,
  ) async {
    final r = await _open(tester, _book(notesSemanticAside), raw: true);
    final source = r.h.inners.last;
    final before = source.liveEpochs;
    final note = await r.tapNote('r1');
    expect(source.liveEpochs, before + 1);
    await r.show(note);
    expect(r.strips, isNotEmpty);
    await r.show(null);
    expect(source.liveEpochs, before);
    expect(r.h.engine.session!.noteFragmentOf(note), isNull);
    await r.close();
  });

  testWidgets('trocar de nota libera a anterior e mostra a nova', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final r = await _open(tester, _book(notesSemanticAside), raw: true);
    final source = r.h.inners.last;
    final before = source.liveEpochs;
    final first = await r.tapNote('r1');
    final second = await r.tapNote('r2');
    expect(source.liveEpochs, before + 2);
    await r.show(first);
    await r.show(second);
    final session = r.h.engine.session!;
    expect(session.noteFragmentOf(first), isNull);
    expect(session.noteFragmentOf(second), isNotNull);
    expect(source.liveEpochs, before + 1);
    expect(r.node.label, 'O mar era longe.');
    await r.close();
    semantics.dispose();
  });

  testWidgets('fragmento fora do cache: placeholder até o worker responder; '
      'dispose do controller antes → placeholder, sem exceção', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    r.h.engine.session!.releaseNote(note);
    final hold = r.h.source.holdNote = Completer<void>();
    await r.show(note);
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(r.h.source.noteCalls, hasLength(2), reason: 'pediu de novo');

    r.h.controller.dispose();
    await tester.pump();
    hold.complete();
    await r.settle();
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(tester.takeException(), isNull);
    _shownOff(r);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('fragmento fora do cache e o worker falha: placeholder, um '
      'pedido só (sem laço de novas tentativas)', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    r.h.engine.session!.releaseNote(note);
    r.h.source.noteError = StateError('caiu');
    await r.show(note);
    await r.settle();
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(r.h.source.noteCalls, hasLength(2));
    expect(tester.takeException(), isNull);
    await r.close();
  });

  testWidgets('troca de controller: a nota antiga é liberada no '
      'controller antigo, não no novo (mesmo livro nos dois)', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    await r.show(note);
    expect(r.strips, isNotEmpty);

    // Um segundo controller com o mesmo livro e o fragmento da mesma nota.
    final b = ControllerHarness()..settler = tester.pump;
    await b.openReady(r.book);
    await b.drain();
    final other = readerNoteKitOf(b.controller)!.session;
    var loaded = false;
    unawaited(other.loadNote(note).then((_) => loaded = true));
    await b.until(() => loaded);
    expect(other.noteFragmentOf(note), isNotNull);

    r.viewController.value = b.controller;
    await r.settle();
    await b.drain();
    await tester.pump();
    expect(
      r.h.engine.session!.noteFragmentOf(note),
      isNull,
      reason: 'liberada no controller antigo',
    );
    expect(
      other.noteFragmentOf(note),
      isNotNull,
      reason: 'a do controller novo é a que a vista mostra agora',
    );
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.takeException(), isNull);
    r.viewController.value = r.h.controller;
    await r.close();
    b.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('loadNote em andamento quando a nota troca: o fragmento que '
      'chega é liberado', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final first = await r.tapNote('r1');
    final second = await r.tapNote('r2');
    final session = r.h.engine.session!..releaseNote(first);
    final hold = r.h.source.holdNote = Completer<void>();
    await r.show(first);
    expect(find.byKey(_placeholder), findsOneWidget);
    await r.show(second);
    hold.complete();
    r.h.source.holdNote = null;
    await r.settle();
    expect(session.noteFragmentOf(first), isNull, reason: 'liberado');
    expect(session.noteFragmentOf(second), isNotNull);
    expect(r.node.label, 'O mar era longe.');
    await r.close();
  });

  testWidgets('controller já descartado: placeholder, sem erro', (
    tester,
  ) async {
    final c = GalleyController()..dispose();
    const a = DocumentPosition(0, 0, 0);
    const note = ReaderNote(
      id: '0:1',
      referenceStart: a,
      referenceEnd: a,
      target: a,
      anchorRect: Rect.zero,
      detection: NoteDetection.semantic,
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GalleyNoteView(
          controller: c,
          note: note,
          placeholder: const SizedBox(key: _placeholder),
        ),
      ),
    );
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dispose do controller com a nota na tela → placeholder', (
    tester,
  ) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    await r.show(note);
    expect(r.strips, isNotEmpty);
    r.h.controller.dispose();
    await r.settle();
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(tester.takeException(), isNull);
    _shownOff(r);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('troca de tema: a nota repinta no tema novo (fundo e texto '
      'da paleta nova)', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    await r.show(note);
    final before = r.strips.single;
    expect(before.paintContext!.fallbackBackground, 0xFFFFFFFF);
    r.h.controller.preferences = const ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
      ),
    );
    await r.settle();
    final after = r.strips.single;
    expect(identical(after, before), isFalse);
    expect(after.paintContext!.fallbackBackground, 0xFF101010);
    expect(after.paintContext!.fallbackText, 0xFFEEEEEE);
    expect(identical(after.content, before.content), isTrue, reason: 'só cor');
    await r.close();
  });

  testWidgets('nota numerada por contador: o número do livro, também depois '
      'de trocar tema e fonte', (tester) async {
    final r = await _open(tester, _counterNotes);
    expect(_paintedText(r.pages), contains('[3] Sem chamada.'));
    final note = await r.tapNote('r2');
    await r.show(note);
    expect(_paintedText(r.strips), ['[2] Sobre o mar.']);
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.5),
      theme: Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
      ),
    );
    await r.settle();
    await r.settle();
    expect(_paintedText(r.strips), ['[2] Sobre o mar.']);
    await r.close();
  });

  testWidgets('troca de métrica (tamanho da fonte): o fragmento é pedido de '
      'novo e a nota repagina', (tester) async {
    final r = await _open(tester, _book(notesSemanticAside));
    final note = await r.tapNote('r1');
    await r.show(note);
    final height = r.box.size.height;
    r.h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(2),
    );
    await r.settle();
    await r.settle();
    expect(r.box.size.height, greaterThan(height));
    expect(r.h.engine.session!.noteFragmentOf(note), isNotNull);
    await r.close();
  });
}

void _shownOff(_Rig r) => r.shown.value = null;

/// O centro do link com o texto [label] dentro da nota (pela semântica não:
/// pela geometria das faixas pintadas).
Offset _linkInNote(_Rig r, String label) {
  // A primeira faixa (as margens de fora da nota ficam acima da vista).
  final origin = r.tester.getTopLeft(
    find.descendant(of: r.view, matching: find.byType(GalleyPage)).first,
  );
  var top = 0.0;
  for (final s in r.strips) {
    final geometry = pageGeometryOf(s.content);
    final tree = r.tree(0);
    for (var n = 0; n < tree.nodeCount; n++) {
      if (tree.kindOf(n) != NodeKind.element || tree.localNameOf(n) != 'a') {
        continue;
      }
      if (textContentOf(tree, n) != label) continue;
      final rects = geometry.rectsFor(
        DocumentPosition(0, n, 0),
        DocumentPosition(0, subtreeEnd(tree, n), 0),
      );
      if (rects.isEmpty) continue;
      return origin +
          Offset(0, top) +
          rects.reduce((a, b) => a.expandToInclude(b)).center;
    }
    top += s.pageSize.height;
  }
  fail('link "$label" não está na nota');
}
