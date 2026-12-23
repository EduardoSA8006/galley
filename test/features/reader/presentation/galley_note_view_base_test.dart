// O que o `GalleyNoteView` faz além do texto da nota: largura, troca sem
// piscar, toque, livro trocado, duas vistas e nota em outro arquivo.
// Fixa o comportamento que a base comum (`fragment/`) tem de manter. A vista
// é montada sem o leitor em volta; o fragmento vem pelo próprio pedido dela.
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/note/galley_note_view.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reading/domain/notes.dart'
    show NoteDetection;
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';

const Key _placeholder = Key('placeholder');

/// Um livro aberto e a vista da nota sozinha na tela.
final class _Bare {
  _Bare(this.tester, this.h, this.notes);

  final WidgetTester tester;
  final ControllerHarness h;
  final NotesBook notes;

  static Future<_Bare> open(
    WidgetTester tester,
    Future<NotesBook> Function() make,
  ) async {
    final notes = (await tester.runAsync(make))!;
    final h = ControllerHarness()..settler = tester.pump;
    await h.openReady(notes.book);
    await h.drain();
    return _Bare(tester, h, notes);
  }

  /// A nota chamada por [id] em `cap1.xhtml`; [target] é o capítulo dela.
  ReaderNote note(String id, {int target = 0}) {
    final call = notes.byId('cap1.xhtml', id);
    return ReaderNote(
      id: '0:$call',
      referenceStart: DocumentPosition(0, call, 0),
      referenceEnd: DocumentPosition(0, call + 1, 0),
      target: DocumentPosition(target, 0, 0),
      anchorRect: Rect.zero,
      detection: NoteDetection.semantic,
    );
  }

  GalleyNoteView view(ReaderNote note, {Key? key}) => GalleyNoteView(
    key: key,
    controller: h.controller,
    note: note,
    placeholder: const SizedBox(key: _placeholder, height: 7),
  );

  /// Monta [child] no canto da tela, sem deixar o trabalho correr.
  Future<void> pump(Widget child) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(alignment: Alignment.topLeft, child: child),
    ),
  );

  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  Future<void> show(Widget child) async {
    await pump(child);
    await settle();
  }

  List<PageSnapshot> strips([Finder? of]) => [
    for (final p in tester.widgetList<GalleyPage>(
      of == null
          ? find.byType(GalleyPage)
          : find.descendant(of: of, matching: find.byType(GalleyPage)),
    ))
      p.snapshot!,
  ];

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// A nota em outro arquivo, com um link só de imagem, um externo e um para
/// o próprio arquivo dela.
Future<NotesBook> _otherFile() => notesBook(
  {
    'cap1.xhtml':
        '<p>O barco<a epub:type="noteref" href="notas.xhtml#n1" id="r1">1</a> '
        'partiu.</p>',
    'notas.xhtml':
        '<h1>Notas</h1>'
        '<aside epub:type="footnote" id="n1"><p>Ver '
        '<a href="#fim" id="l1">o fim</a>, <a href="http://mapa.example/">'
        '<img src="mapa.xhtml.png" alt="mapa do porto"/></a> e mais nada.</p></aside>'
        '<h2 id="fim">Fim</h2><p>Texto.</p>',
    'mapa.xhtml': '<p>Mapa.</p>',
  },
  asFallback: {'mapa.xhtml'},
);

void main() {
  testWidgets('largura sem limite: a da página do livro', (tester) async {
    final r = await _Bare.open(tester, notesMultiBlock);
    await r.show(UnconstrainedBox(child: r.view(r.note('r1'))));
    final page = r.h.engine.shownLayoutConfig!.pageWidth;
    expect(page, greaterThan(0));
    expect(tester.getSize(find.byType(GalleyNoteView)).width, page);
    await r.close();
  });

  testWidgets('largura nova: o conteúdo antigo fica até o novo ficar pronto', (
    tester,
  ) async {
    final r = await _Bare.open(tester, notesMultiBlock);
    final view = r.view(r.note('r1'));
    await r.show(SizedBox(width: 300, child: view));
    final before = r.strips();
    expect(before, isNotEmpty);

    await r.pump(SizedBox(width: 120, child: view));
    expect(find.byKey(_placeholder), findsNothing);
    expect(r.strips().first, same(before.first));

    await r.settle();
    expect([for (final s in r.strips()) s.pageSize.width], everyElement(120));
    expect(r.h.source.noteCalls, hasLength(1), reason: 'o mesmo fragmento');
    await r.close();
  });

  testWidgets('altura da tela muda: a nota é pedida de novo e não pisca', (
    tester,
  ) async {
    final r = await _Bare.open(tester, notesMultiBlock);
    await r.show(SizedBox(width: 300, child: r.view(r.note('r1'))));
    final before = r.strips();
    r.h.controller.engineAttach(448, 400);
    var frames = 0;
    while (identical(r.strips().first, before.first)) {
      expect(++frames, lessThan(500));
      await tester.pump();
      await r.h.driver.pump();
      expect(find.byKey(_placeholder), findsNothing);
    }
    await r.settle();
    expect(r.h.source.noteCalls, hasLength(2));
    expect(r.strips(), hasLength(before.length));
    await r.close();
  });

  testWidgets('tema novo: o conteúdo antigo fica até o novo ficar pronto; a '
      'paleta vem pela época do fragmento', (tester) async {
    final r = await _Bare.open(tester, _otherFile);
    final note = r.note('r1', target: 1);
    await r.show(SizedBox(width: 300, child: r.view(note)));
    final before = r.strips().single;
    final epoch = readerNoteKitOf(r.h.controller)!.session
        .noteFragmentOf(note)!
        .input
        .styleEpoch;
    r.h.controller.preferences = const ReaderPreferences(
      theme: Preference(
        ReaderTheme(background: 0xFF101010, text: 0xFFEEEEEE, link: 0xFF88AAFF),
      ),
    );
    var frames = 0;
    while (identical(r.strips().single, before)) {
      expect(find.byKey(_placeholder), findsNothing);
      expect(++frames, lessThan(500));
      await tester.pump();
      await r.h.driver.pump();
    }
    expect(frames, greaterThan(0));
    expect(r.strips().single.content, same(before.content));
    expect(r.h.source.colorsCalls, contains((1, epoch)));
    await r.close();
  });

  testWidgets('o toque fora de link é da vista; no link, a interação sai '
      'antes do evento', (tester) async {
    final r = await _Bare.open(tester, _otherFile);
    var outer = 0;
    await r.show(
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => outer++,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 50),
          child: SizedBox(width: 300, child: r.view(r.note('r1', target: 1))),
        ),
      ),
    );
    final box = tester.getRect(find.byType(GalleyNoteView));
    r.h.events.clear();
    await tester.tapAt(box.bottomRight - const Offset(2, 2));
    await r.settle();
    expect(outer, 0, reason: 'consumido pela vista');
    expect(r.h.events, isEmpty);
    await tester.tapAt(box.bottomLeft + const Offset(10, 20));
    expect(outer, 1, reason: 'controle: fora da vista, o app recebe');

    final strip = r.strips().single;
    final link = r.notes.byId('notas.xhtml', 'l1');
    final rect = pageGeometryOf(strip.content)
        .rectsFor(
          DocumentPosition(0, link, 0),
          DocumentPosition(0, link + 2, 0),
        )
        .first;
    await tester.tapAt(
      tester.getTopLeft(find.byType(GalleyPage)) + rect.center,
    );
    await r.settle();
    expect(outer, 1);
    expect(r.h.events, [
      const ReaderInteraction(kind: InteractionKind.tap),
      isA<InternalLinkTapped>()
          .having((e) => e.fromNote, 'fromNote', isTrue)
          .having((e) => e.target.spineIndex, 'capítulo', 1)
          .having(
            (e) => e.target.node,
            'nó',
            r.notes.byId('notas.xhtml', 'fim'),
          ),
    ]);
    await r.close();
  });

  testWidgets('nota em outro arquivo: links e páginas são do capítulo do '
      'fragmento, não do `target` que o app guardou', (tester) async {
    final semantics = tester.ensureSemantics();
    final r = await _Bare.open(tester, _otherFile);
    // `target: 0` de propósito: quem manda é o fragmento.
    await r.show(SizedBox(width: 300, child: r.view(r.note('r1'))));
    expect(r.strips().single.key.spine, 1);

    final image = find.semantics.byLabel('mapa do porto');
    final data = image.evaluate().single.getSemanticsData();
    expect(data.linkUrl, Uri.parse('http://mapa.example/'));
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    r.h.events.clear();
    tester.semantics.tap(image);
    await r.settle();
    expect(r.h.events, [
      const ReaderInteraction(kind: InteractionKind.accessibility),
      isA<ExternalLinkTapped>().having((e) => e.fromNote, 'fromNote', isTrue),
    ]);
    await r.close();
    semantics.dispose();
  });

  testWidgets('outro livro no mesmo controller: larga a nota do antigo', (
    tester,
  ) async {
    final r = await _Bare.open(tester, notesMultiBlock);
    await r.show(SizedBox(width: 300, child: r.view(r.note('r1'))));
    expect(r.strips(), isNotEmpty);
    final other = (await tester.runAsync(
      () => notesBook({'cap1.xhtml': '<p>Sem notas.</p>'}),
    ))!;
    await r.h.openReady(other.book);
    await r.settle();
    expect(find.byKey(_placeholder), findsOneWidget);
    expect(find.byType(GalleyPage), findsNothing);
    expect(tester.takeException(), isNull);
    await r.close();
  });

  testWidgets('duas vistas da mesma nota: fechar uma não apaga a outra', (
    tester,
  ) async {
    final r = await _Bare.open(tester, notesMultiBlock);
    final note = r.note('r1');
    const a = Key('a');
    const b = Key('b');
    Widget both({required bool second}) => Column(
      children: [
        SizedBox(width: 300, child: r.view(note, key: a)),
        if (second) SizedBox(width: 200, child: r.view(note, key: b)),
      ],
    );
    await r.show(both(second: true));
    expect(r.strips(find.byKey(a)), isNotEmpty);
    expect(r.strips(find.byKey(b)), isNotEmpty);

    await r.pump(both(second: false));
    expect(r.strips(find.byKey(a)), isNotEmpty);
    await r.settle();
    expect(r.strips(find.byKey(a)), isNotEmpty);
    expect(find.byKey(_placeholder), findsNothing);
    expect(tester.takeException(), isNull);
    await r.close();
  });
}
