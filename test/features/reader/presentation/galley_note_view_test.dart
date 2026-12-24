// `GalleyNoteView` (SP7 7a, Task 16): o fragmento da nota na largura dada,
// dimensionado pelo conteúdo, pintado com o `GalleyPage` no tema atual;
// links dentro da nota com `fromNote: true`; semântica com o texto da nota
// no idioma do livro; a época do fragmento liberada ao sair da árvore ou
// trocar de nota; `placeholder` até o fragmento ficar pronto ou com o
// controller descartado.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/link_long_press_recognizer.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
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
  Set<LongPressTarget> longPressTargets = const {},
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
                      longPressTargets: longPressTargets,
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

  group('toque longo em link:', () {
    const links = {LongPressTarget.link};

    /// Segura [p] até passar do prazo, sem soltar.
    Future<TestGesture> press(
      WidgetTester tester,
      Offset p, [
      PointerDeviceKind kind = PointerDeviceKind.touch,
    ]) async {
      final g = await tester.startGesture(p, kind: kind);
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pump();
      return g;
    }

    for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
      testWidgets('${kind.name}: interno, chamada e externo, com a caixa na '
          'vista; soltar não abre', (tester) async {
        final r = await _open(
          tester,
          () async => (await notesBook({
            'cap1.xhtml':
                '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
                '<aside epub:type="footnote" id="n1"><p>Ver '
                '<a epub:type="noteref" href="#n2">2</a>, a '
                '<a href="#s2">seção dois</a>, <a href="http://x">fora</a> e '
                '<a href="http://y">um elo comprido que passa de uma linha '
                'da nota para a outra</a>.</p></aside>'
                '<aside epub:type="footnote" id="n2"><p>Outra.</p></aside>'
                '<h2 id="s2">Seção dois</h2>',
          })).book,
          longPressTargets: links,
        );
        await r.show(await r.tapNote('r1'));
        r.h.events.clear();
        final origin = r.box.localToGlobal(Offset.zero);
        const long =
            'um elo comprido que passa de uma linha da nota para a outra';
        for (final label in ['seção dois', '2', 'fora', long]) {
          r.h.events.clear();
          final box = _linkBoxInNote(r, label);
          // Na quebra, o centro da união pode cair fora do texto.
          final p = label == long
              ? Offset(r.box.size.width / 2, box.bottom - 5)
              : box.center;
          final g = await press(
            tester,
            label == long ? Offset(origin.dx + 20, p.dy) : p,
            kind,
          );
          await r.settle();
          await g.up();
          await r.settle();
          expect(r.h.events, hasLength(2), reason: label);
          expect(
            r.h.events.first,
            const ReaderInteraction(kind: InteractionKind.tap),
          );
          final e = r.events<LinkLongPressed>().single;
          expect((e.fromNote, e.fromTable), (true, false));
          expect(e.link.text, label);
          expect(e.anchorRect.shift(origin), rectMoreOrLessEquals(box));
          expect(e.link.start.href, notesPath('cap1.xhtml'));
          switch (e.link) {
            case InternalLink(:final target):
              expect(label, 'seção dois');
              expect(target, DocumentPosition(0, r.byId(0, 's2'), 0));
            case NoteLink(:final note):
              expect(label, '2');
              expect(note.target, DocumentPosition(0, r.byId(0, 'n2'), 0));
            case ExternalLink(:final uri):
              expect(uri.host, label == 'fora' ? 'x' : 'y');
              if (label == long) expect(box.height, greaterThan(30));
          }
        }
        await r.close();
      });
    }

    testWidgets('fechar, trocar de nota ou de livro na espera: nada; sem '
        'isso, um evento', (tester) async {
      for (final (name, change) in <(String, Future<void> Function(_Rig)?)>[
        ('nada', null),
        ('fechar', (r) => r.show(null)),
        (
          'outra nota',
          (r) => r.show(
            ReaderNote(
              id: 'x',
              referenceStart: DocumentPosition(0, r.byId(0, 'r2'), 0),
              referenceEnd: DocumentPosition(0, r.byId(0, 'r2') + 2, 0),
              target: DocumentPosition(0, r.byId(0, 'n2'), 0),
              anchorRect: Rect.zero,
              detection: NoteDetection.semantic,
            ),
          ),
        ),
        (
          'outro livro',
          (r) async {
            unawaited(r.c.open(r.book));
            await r.h.untilReady();
          },
        ),
      ]) {
        final r = await _open(tester, _nestedNotes, longPressTargets: links);
        await r.show(await r.tapNote('r1'));
        final hold = r.h.source.holdNote = Completer<void>();
        await (await press(tester, _linkInNote(r, 'seção dois'))).up();
        r.h.source.holdNote = null;
        await change?.call(r);
        hold.complete();
        await r.settle();
        expect(
          r.events<LinkLongPressed>(),
          hasLength(change == null ? 1 : 0),
          reason: name,
        );
        expect(tester.takeException(), isNull);
        await r.close();
      }
    });

    /// Uma nota que é só links, um por palavra.
    Future<EpubBook> many() async => (await notesBook({
      'cap1.xhtml':
          '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
          '<aside epub:type="footnote" id="n1"><p>${[for (var i = 0; i < 80; i++) '<a href="http://h$i">elo$i</a>'].join(' ')}</p></aside>',
    })).book;

    testWidgets('a vista se move com o dedo parado: nada; parada, sai', (
      tester,
    ) async {
      for (final move in [true, false]) {
        final r = await _open(tester, many, longPressTargets: links);
        final note = await r.tapNote('r1');
        final top = ValueNotifier<double>(100);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: ValueListenableBuilder(
                valueListenable: top,
                builder: (_, y, child) =>
                    Transform.translate(offset: Offset(0, y), child: child),
                child: SizedBox(
                  width: _noteWidth,
                  child: GalleyNoteView(
                    controller: r.c,
                    note: note,
                    longPressTargets: links,
                  ),
                ),
              ),
            ),
          ),
        );
        await r.settle();
        r.h.events.clear();
        final g = await tester.startGesture(_linkInNote(r, 'elo9'));
        await tester.pump(const Duration(milliseconds: 100));
        if (move) top.value = 60;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await g.up();
        await r.settle();
        expect(r.events<LinkLongPressed>(), hasLength(move ? 0 : 1));
        await r.close();
        top.dispose();
      }
    });

    testWidgets('a letra muda com o dedo na tela e outro link fica sob ele: '
        'nada; sem mudar, sai', (tester) async {
      for (final change in [true, false]) {
        final r = await _open(tester, many, longPressTargets: links);
        await r.show(await r.tapNote('r1'));
        r.h.events.clear();
        final p = _linkInNote(r, 'elo9');
        final g = await tester.startGesture(p);
        await tester.pump(const Duration(milliseconds: 50));
        if (change) {
          r.c.preferences = const ReaderPreferences(fontSize: Preference(1.5));
          for (var i = 0; i < 20; i++) {
            await r.settle();
          }
          expect(_linkInNote(r, 'elo9'), isNot(p));
          final now = [
            for (var i = 0; i < 80; i++)
              if (_linkBoxInNote(r, 'elo$i').contains(p)) i,
          ];
          expect(now, isNot(contains(9)));
          expect(now, isNotEmpty, reason: 'controle: outro link ali');
        }
        await tester.pump(const Duration(milliseconds: 600));
        await g.up();
        await r.settle();
        expect(r.events<LinkLongPressed>(), hasLength(change ? 0 : 1));
        await r.close();
      }
    });

    testWidgets('link sem destino: nada', (tester) async {
      final r = await _open(
        tester,
        () async => (await notesBook({
          'cap1.xhtml':
              '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
              '<aside epub:type="footnote" id="n1"><p>Ver '
              '<a href="fora.xhtml">lá fora</a> e '
              '<a href="http://x">x</a>.</p></aside>',
        })).book,
        longPressTargets: links,
      );
      await r.show(await r.tapNote('r1'));
      r.h.events.clear();
      await (await press(tester, _linkInNote(r, 'lá fora'))).up();
      await r.settle();
      expect(r.events<LinkLongPressed>(), isEmpty);
      await (await press(tester, _linkInNote(r, 'x'))).up();
      await r.settle();
      expect(r.events<LinkLongPressed>(), hasLength(1));
      await r.close();
    });

    testWidgets('leitor de tela: a ação no link que leva a algum lugar', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final targets = ValueNotifier<Set<LongPressTarget>>(const {});
      addTearDown(targets.dispose);
      final r = await _open(
        tester,
        () async => (await notesBook({
          'cap1.xhtml':
              '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a>.</p>'
              '<aside epub:type="footnote" id="n1"><p>Ver '
              '<a href="fora.xhtml">lá fora</a> e '
              '<a href="http://x">o site</a>.</p></aside>',
        })).book,
      );
      final note = await r.tapNote('r1');
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: _noteWidth,
              child: ValueListenableBuilder(
                valueListenable: targets,
                builder: (_, value, _) => GalleyNoteView(
                  controller: r.c,
                  note: note,
                  longPressTargets: value,
                ),
              ),
            ),
          ),
        ),
      );
      await r.settle();
      bool held(String label) => find.semantics
          .byLabel(label)
          .evaluate()
          .single
          .getSemanticsData()
          .hasAction(SemanticsAction.longPress);
      expect((held('o site'), held('lá fora')), (false, false));
      targets.value = links;
      await r.settle();
      expect((held('o site'), held('lá fora')), (true, false));
      r.h.events.clear();
      tester.semantics.longPress(find.semantics.byLabel('o site'));
      await r.settle();
      expect(r.h.events, [
        const ReaderInteraction(kind: InteractionKind.accessibility),
        isA<LinkLongPressed>().having((e) => e.fromNote, 'nota', isTrue),
      ]);
      r.h.events.clear();
      tester.semantics.tap(find.semantics.byLabel('o site'));
      await r.settle();
      expect(r.events<ExternalLinkTapped>(), hasLength(1));
      await r.close();
      semantics.dispose();
    });

    testWidgets('desligado: nenhum reconhecedor; segurar e soltar abre, como '
        'hoje', (tester) async {
      final r = await _open(tester, _nestedNotes);
      await r.show(await r.tapNote('r1'));
      expect(
        tester
            .widgetList<RawGestureDetector>(find.byType(RawGestureDetector))
            .expand((d) => d.gestures.keys)
            .where((t) => '$t'.contains('LinkLongPressRecognizer')),
        isEmpty,
      );
      expect(
        '${LinkLongPressRecognizer<Object>}',
        contains('LinkLongPressRecognizer'),
      );
      await (await press(tester, _linkInNote(r, 'seção dois'))).up();
      await r.settle();
      expect(r.events<InternalLinkTapped>(), hasLength(1));
      expect(r.events<LinkLongPressed>(), isEmpty);
      await r.close();
    });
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
Offset _linkInNote(_Rig r, String label) => _linkBoxInNote(r, label).center;

/// A caixa do link [label] da nota, na tela.
Rect _linkBoxInNote(_Rig r, String label) {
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
      return rects
          .reduce((a, b) => a.expandToInclude(b))
          .shift(origin + Offset(0, top));
    }
    top += s.pageSize.height;
  }
  fail('link "$label" não está na nota');
}
