// Links e notas no leitor (SP7 7a, Task 15): o toque num link interno é
// consumido na hora e decidido em segundo plano (`noteFragment`): nota →
// `NoteTapped`; link comum → `InternalLinkTapped` (o Galley não salta);
// externo → `ExternalLinkTapped` no mesmo quadro. Só o último toque emite,
// nada sai depois do `dispose`, e a época do fragmento é liberada.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/reader/presentation/galley_reader.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/reading/domain/notes.dart';

import '../../../support/controller_harness.dart';
import '../../../support/notes_fixture.dart';

const double _w = 448;
const double _h = 624;

/// O leitor aberto, com os toques que chegaram ao `onTap`.
final class _Rig {
  _Rig(this.tester, this.h, this.taps);
  final WidgetTester tester;
  final ControllerHarness h;
  final List<Offset> taps;

  GalleyController get c => h.controller;

  DocumentTree tree(int spine) =>
      readerPaginatorOf(h.controller)!.treeOf(spine)!;

  /// O elemento com [id] no capítulo [spine] (a árvore do raiz).
  int byId(int spine, String id) => tree(spine).elementById(id)!;

  /// A união das caixas do `<a>` [element] do capítulo [spine].
  Rect linkRect(int spine, int element) {
    final end = subtreeEnd(tree(spine), element);
    final rects = c.rectsFor(
      DocumentPosition(spine, element, 0),
      DocumentPosition(spine, end, 0),
    );
    expect(rects, isNotEmpty, reason: 'o link está na tela');
    return rects.reduce((a, b) => a.expandToInclude(b));
  }

  /// O centro do `<a id=[id]>` do capítulo [spine].
  Offset linkCenter(int spine, String id) =>
      linkRect(spine, byId(spine, id)).center;

  List<T> events<T>() => h.events.whereType<T>().toList();

  /// Quadros e fatias até as respostas pendentes chegarem.
  Future<void> settle() async {
    for (var i = 0; i < 4; i++) {
      await tester.pump();
      await h.drain();
    }
    await tester.pump();
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

Future<_Rig> _open(
  WidgetTester tester,
  Future<NotesBook> Function() make, {
  bool raw = false,
  bool edges = false,
}) async {
  tester.view
    ..physicalSize = const Size(_w, _h)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final notes = (await tester.runAsync(make))!;
  final taps = <Offset>[];
  final h = ControllerHarness(raw: raw)..settler = tester.pump;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: _w,
          height: _h,
          child: GalleyReader(
            controller: h.controller,
            onTap: taps.add,
            edgeTaps: edges ? const EdgeTapZones() : null,
          ),
        ),
      ),
    ),
  );
  await h.openReady(notes.book);
  final r = _Rig(tester, h, taps);
  await r.settle();
  expect(h.state.status, isA<ReaderReady>());
  return r;
}

/// Links comuns: externo, sumário interno, arquivo inteiro e alvo
/// inexistente noutro arquivo.
Future<NotesBook> _plainLinks() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Veja <a href="http://x" id="ext">o site</a> agora.</p>'
      '<p>Sumário: <a href="#s3" id="toc">Seção três</a>.</p>'
      '<p>Arquivo: <a href="notas.xhtml" id="file">as notas</a>.</p>'
      '<p>Quebrado: <a href="notas.xhtml#nada" id="nada">nada</a>.</p>'
      '<h2 id="s3">Seção três</h2><p>Texto da seção.</p>',
  'notas.xhtml': '<h1>Notas</h1><p id="n1">1. Uma nota qualquer.</p>',
});

/// Uma chamada de nota no capítulo 1 (uma página) e um capítulo 2
/// comprido: tocar a borda direita vira a página.
Future<NotesBook> _noteThenChapter() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> corria.</p>'
      '<aside epub:type="footnote" id="n1"><p>1. Uma nota.</p></aside>',
  'cap2.xhtml': '<p>${List.generate(400, (i) => 'palavra$i').join(' ')}</p>',
});

/// O padrão do Project Gutenberg: o `id` da chamada e o da nota ficam numa
/// âncora vazia logo antes do link. A nota vem depois, ou antes com
/// [noteFirst].
Future<NotesBook> _gutenberg({bool noteFirst = false}) {
  const call =
      '<p>O rio secou<a id="FNanchor_1"/><a href="#Footnote_1" '
      'class="call">[1]</a> ontem.</p>';
  const note =
      '<div class="footnote"><p><a id="Footnote_1"/><a href="#FNanchor_1" '
      'class="label">[1]</a> A nota do rio.</p></div>';
  return notesBook({
    'cap1.xhtml':
        '<h1>Capítulo 1</h1>'
        '${noteFirst ? '$note$call' : '$call<p>Outro.</p>$note'}',
  }, epub2: true);
}

/// Link para um arquivo que não está no spine.
Future<NotesBook> _outsideSpine() => notesBook({
  'cap1.xhtml':
      '<h1>Capítulo 1</h1>'
      '<p>Veja <a href="fora.xhtml#x" id="fora">lá fora</a> agora.</p>',
});

/// Imagem no spine com `fallback` para um XHTML (#34): a nota interna do
/// fallback (capítulo 0) e um link e uma entrada de sumário de outro
/// capítulo (1) para ele.
Future<NotesBook> _fallbackNotes() => notesBook(
  {
    'ilustra.xhtml':
        '<h1>Ilustração</h1>'
        '<p>O rio<a epub:type="noteref" href="#n1" id="r1">1</a> corria.</p>'
        '<h2 id="s3">Seção três</h2><p>Texto da seção.</p>'
        '<aside epub:type="footnote" id="n1"><p>1. Uma nota.</p></aside>',
    'cap2.xhtml':
        '<h1>Capítulo 2</h1>'
        '<p>Veja <a href="ilustra.xhtml#s3" id="go">a seção</a> lá.</p>',
  },
  asFallback: {'ilustra.xhtml'},
);

void main() {
  group('documento de fallback de imagem no spine (#34)', () {
    List<String> missing(_Rig r) => [
      for (final d in r.h.diagnostics(DiagnosticCodes.readingLinkTargetMissing))
        d.message,
    ];

    testWidgets('nota interna do fallback → NoteTapped, sem diagnóstico', (
      tester,
    ) async {
      final r = await _open(tester, _fallbackNotes);
      await tester.tapAt(r.linkCenter(0, 'r1'));
      await r.settle();
      final note = r.events<NoteTapped>().single.note;
      expect(note.target, DocumentPosition(0, r.byId(0, 'n1'), 0));
      expect(note.target.href, notesPath('ilustra.xhtml.png'));
      expect(missing(r), isEmpty);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('link de outro capítulo para o fallback → InternalLinkTapped '
        'no spine da imagem', (tester) async {
      final r = await _open(tester, _fallbackNotes);
      await r.h.run(
        () => r.c.goToTocEntry(
          NavPoint(label: '', path: notesPath('cap2.xhtml')),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await r.settle();
      expect(r.h.currentPage!.spine, 1);
      await tester.tapAt(r.linkCenter(1, 'go'));
      await r.settle();
      final node = await r.h.source.nodeOfId(0, 's3');
      final link = r.events<InternalLinkTapped>().single;
      expect(link.target, DocumentPosition(0, node!, 0));
      expect(link.target.href, notesPath('ilustra.xhtml.png'));
      expect(missing(r), isEmpty);
      expect(r.taps, isEmpty);
      await r.close();
    });

    testWidgets('sumário apontando para o fallback, com e sem fragmento', (
      tester,
    ) async {
      final r = await _open(tester, _fallbackNotes);
      Future<void> go(String path, [String? fragment]) => r.h.run(
        () => r.c.goToTocEntry(
          NavPoint(label: '', path: path, fragment: fragment),
        ),
      );
      // Controle positivo: o caminho do capítulo 1 leva a ele.
      await go(notesPath('cap2.xhtml'));
      expect(r.h.currentPage!.spine, 1);
      await go(notesPath('ilustra.xhtml'));
      expect(r.h.currentPage!.spine, 0);
      await go(notesPath('cap2.xhtml'));
      await go(notesPath('ilustra.xhtml'), 's3');
      expect(r.h.currentPage!.spine, 0);
      final node = await r.h.source.nodeOfId(0, 's3');
      expect(
        readerPaginatorOf(r.c)!.pageOf(DocumentPosition(0, node!, 0)),
        r.h.globalPage,
      );
      expect(missing(r), isEmpty);
      await r.close();
    });
  });

  testWidgets('(a) chamada semântica: NoteTapped depois da resposta, com '
      'o aside como alvo; o toque é consumido no quadro dele', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final call = r.byId(0, 'r1');
    final anchor = r.linkRect(0, call);
    await tester.tapAt(anchor.center);
    await tester.pump();
    expect(r.taps, isEmpty, reason: 'consumido já no quadro do toque');
    await r.settle();

    final note = r.events<NoteTapped>().single.note;
    expect(note.detection, NoteDetection.semantic);
    expect(note.target, DocumentPosition(0, r.byId(0, 'n1'), 0));
    expect(note.referenceStart, DocumentPosition(0, call, 0));
    expect(
      note.referenceEnd,
      DocumentPosition(0, subtreeEnd(r.tree(0), call), 0),
    );
    expect(note.anchorRect, anchor);
    expect(note.id, '0:$call');
    expect(r.events<NoteTapped>().single.fromNote, isFalse);
    expect(r.events<InternalLinkTapped>(), isEmpty);
    expect(r.taps, isEmpty);
    await r.close();
  });

  testWidgets('(d) EPUB 2 com a nota em notas.xhtml: heurística, alvo no '
      'outro arquivo; sobrescrito calculado no raiz', (tester) async {
    final r = await _open(tester, notesEpub2SeparateFile);
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    final note = r.events<NoteTapped>().single.note;
    expect(note.detection, NoteDetection.heuristic);
    expect(note.target.spineIndex, 1);
    expect(r.h.source.noteSuperscripts, [true]);
    expect(r.taps, isEmpty);
    await r.close();
  });

  for (final noteFirst in [false, true]) {
    testWidgets('âncora vazia antes do link (Gutenberg), nota '
        '${noteFirst ? 'antes' : 'depois'}: a chamada abre a nota e o número '
        'da nota volta ao texto', (tester) async {
      final r = await _open(tester, () => _gutenberg(noteFirst: noteFirst));
      int link(String href) => r
          .tree(0)
          .elementsNamed(Namespaces.xhtml, 'a')
          .firstWhere(
            (a) => r.tree(0).attribute(a, Namespaces.none, 'href') == href,
          );
      await tester.tapAt(r.linkRect(0, link('#Footnote_1')).center);
      await r.settle();
      final note = r.events<NoteTapped>().single.note;
      expect(note.detection, NoteDetection.heuristic);
      expect(note.target, DocumentPosition(0, r.byId(0, 'Footnote_1'), 0));
      expect(r.events<InternalLinkTapped>(), isEmpty);

      await tester.tapAt(r.linkRect(0, link('#FNanchor_1')).center);
      await r.settle();
      expect(
        r.events<InternalLinkTapped>().single.target,
        DocumentPosition(0, r.byId(0, 'FNanchor_1'), 0),
      );
      expect(r.events<NoteTapped>(), hasLength(1));
      await r.close();
    });
  }

  testWidgets('id da nota no parágrafo: o número dela volta ao texto', (
    tester,
  ) async {
    final r = await _open(
      tester,
      () => notesBook({
        'cap1.xhtml':
            '<h1>Capítulo 1</h1>'
            '<p>O rio secou<sup><a id="r1" href="#n1">1</a></sup> ontem.</p>'
            '<p id="n1"><sup id="v1"><a href="#r1">1</a></sup> A nota.</p>',
      }, epub2: true),
    );
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    expect(r.events<NoteTapped>(), hasLength(1));
    await tester.tapAt(r.linkCenter(0, 'v1'));
    await r.settle();
    expect(
      r.events<InternalLinkTapped>().single.target,
      DocumentPosition(0, r.byId(0, 'r1'), 0),
    );
    expect(r.events<NoteTapped>(), hasLength(1));
    await r.close();
  });

  testWidgets('sumário interno → InternalLinkTapped, sem saltar', (
    tester,
  ) async {
    final r = await _open(tester, _plainLinks);
    final page = r.h.state.page;
    final position = r.h.state.position;
    await tester.tapAt(r.linkCenter(0, 'toc'));
    await r.settle();
    final link = r.events<InternalLinkTapped>().single;
    expect(link.target, DocumentPosition(0, r.byId(0, 's3'), 0));
    expect(link.target.href, notesPath('cap1.xhtml'));
    expect(link.fromNote, isFalse);
    expect(r.events<NoteTapped>(), isEmpty);
    expect(r.h.state.page, page);
    expect(r.h.state.position, position);
    expect(r.taps, isEmpty);
    await r.close();
  });

  testWidgets('link externo → ExternalLinkTapped no mesmo quadro, sem ir ao '
      'worker', (tester) async {
    final r = await _open(tester, _plainLinks);
    await tester.tapAt(r.linkCenter(0, 'ext'));
    // Os eventos do controller são assíncronos: uma volta do laço, sem
    // fatia nem resposta do worker.
    await tester.pump();
    expect(r.events<ExternalLinkTapped>().single.uri, Uri.parse('http://x'));
    expect(r.h.source.noteCalls, isEmpty);
    expect(r.taps, isEmpty);
    await r.close();
  });

  testWidgets('notas.xhtml#nada → InternalLinkTapped no início do arquivo; '
      'arquivo inteiro → início dele', (tester) async {
    final r = await _open(tester, _plainLinks);
    await tester.tapAt(r.linkCenter(0, 'nada'));
    await r.settle();
    await tester.tapAt(r.linkCenter(0, 'file'));
    await r.settle();
    final links = r.events<InternalLinkTapped>();
    expect(links.map((e) => e.target), [
      const DocumentPosition(1, 0, 0),
      const DocumentPosition(1, 0, 0),
    ]);
    expect(links.first.target.href, notesPath('notas.xhtml'));
    expect(r.events<NoteTapped>(), isEmpty);
    await r.close();
  });

  testWidgets('fora de link: onTap do app (nenhum evento de link)', (
    tester,
  ) async {
    final r = await _open(tester, _plainLinks);
    await tester.tapAt(const Offset(_w / 2, _h - 20));
    await r.settle();
    expect(r.taps, hasLength(1));
    expect(r.events<NoteTapped>(), isEmpty);
    expect(r.events<InternalLinkTapped>(), isEmpty);
    expect(r.events<ExternalLinkTapped>(), isEmpty);
    await r.close();
  });

  testWidgets('dois toques antes da resposta: só o segundo emite, e um '
      'pedido de cada vez vai ao worker', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    final r1 = r.byId(0, 'r1');
    final r2 = r.byId(0, 'r2');
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    await tester.tapAt(r.linkCenter(0, 'r2'));
    await r.settle();
    // O segundo espera o primeiro voltar: não se acumulam na fila.
    expect(r.h.source.noteCalls, [(0, r1)]);
    expect(r.events<NoteTapped>(), isEmpty);
    r.h.source.holdNote = null;
    hold.complete();
    await r.settle();
    expect(r.h.source.noteCalls, [(0, r1), (0, r2)]);
    final notes = r.events<NoteTapped>();
    expect(notes, hasLength(1));
    expect(notes.single.note.referenceStart, DocumentPosition(0, r2, 0));
    expect(r.taps, isEmpty);
    await r.close();
  });

  testWidgets('toque e dispose antes da resposta: nenhum evento, sem '
      'exceção', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    final source = r.h.source;
    await r.close();
    hold.complete();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(r.events<NoteTapped>(), isEmpty);
    expect(r.events<InternalLinkTapped>(), isEmpty);
    expect(source.noteCalls, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('durante a espera: nenhum quadro agendado à toa e nenhuma '
      'fatia acima de 16 ms', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    final urgent = r.h.driver.urgentMicros.length;
    final idle = r.h.driver.idleMicros.length;
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.hasScheduledFrame, isFalse);
    for (final us in [
      ...r.h.driver.urgentMicros.skip(urgent),
      ...r.h.driver.idleMicros.skip(idle),
    ]) {
      expect(us, lessThanOrEqualTo(16000));
    }
    hold.complete();
    await r.settle();
    expect(r.events<NoteTapped>(), hasLength(1));
    await r.close();
  });

  testWidgets('o fragmento fica no cache (o segundo toque não volta ao '
      'worker) e releaseNote libera a época dele', (tester) async {
    final r = await _open(tester, notesSemanticAside, raw: true);
    final source = r.h.inners.last;
    final session = r.h.engine.session!;
    final before = source.liveEpochs;
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    final note = r.events<NoteTapped>().single.note;
    expect(source.liveEpochs, before + 1);
    final fragment = session.noteFragmentOf(note);
    expect(fragment, isNotNull);
    expect(fragment!.target, note.target);
    final sent = source.requestsSent;

    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    expect(r.events<NoteTapped>(), hasLength(2));
    expect(r.events<NoteTapped>().last.note, note);
    expect(source.requestsSent, sent, reason: 'veio do cache');

    session.releaseNote(note);
    expect(source.liveEpochs, before);
    expect(session.noteFragmentOf(note), isNull);
    await r.close();
  });

  testWidgets('I1: toque na chamada e depois na borda antes da resposta: a '
      'página vira e nenhum NoteTapped sai', (tester) async {
    final r = await _open(tester, _noteThenChapter, edges: true);
    final hold = r.h.source.holdNote = Completer<void>();
    final page = r.h.state.page;
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    await tester.tapAt(const Offset(_w - 10, _h / 2));
    await r.settle();
    hold.complete();
    await r.settle();
    await tester.pumpAndSettle();
    await r.settle();
    expect(r.h.state.page, page! + 1);
    expect(r.events<NoteTapped>(), isEmpty);
    expect(r.events<InternalLinkTapped>(), isEmpty);
    await r.close();
  });

  testWidgets('I1: toque na chamada e depois no meio (onTap) antes da '
      'resposta: nenhum NoteTapped', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    await tester.tapAt(const Offset(_w / 2, _h - 20));
    await r.settle();
    hold.complete();
    await r.settle();
    expect(r.taps, hasLength(1));
    expect(r.events<NoteTapped>(), isEmpty);
    await r.close();
  });

  testWidgets('fala não descarta a resposta de nota pendente', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    r.h.engine.session!.reportInteraction(InteractionKind.speech);
    await r.settle();
    hold.complete();
    await r.settle();
    expect(r.events<NoteTapped>(), hasLength(1));
    expect(
      r.events<ReaderInteraction>().map((e) => e.kind),
      contains(InteractionKind.speech),
    );
    await r.close();
  });

  testWidgets('relato tap/key antes da resposta: nenhum NoteTapped', (
    tester,
  ) async {
    for (final kind in [InteractionKind.key, InteractionKind.tap]) {
      final r = await _open(tester, notesSemanticAside);
      final hold = r.h.source.holdNote = Completer<void>();
      await tester.tapAt(r.linkCenter(0, 'r1'));
      await tester.pump();
      r.h.engine.session!.reportInteraction(kind);
      await r.settle();
      hold.complete();
      await r.settle();
      expect(r.events<NoteTapped>(), isEmpty, reason: '$kind');
      await r.close();
    }
  });

  testWidgets('controller.reportInteraction(key) antes da resposta: nenhum '
      'NoteTapped', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    final hold = r.h.source.holdNote = Completer<void>();
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await tester.pump();
    r.c.reportInteraction(InteractionKind.key);
    await r.settle();
    hold.complete();
    await r.settle();
    expect(r.events<NoteTapped>(), isEmpty);
    expect(r.events<ReaderInteraction>().map((e) => e.kind), [
      InteractionKind.tap,
      InteractionKind.key,
    ]);
    await r.close();
  });

  testWidgets('I2: alvo fora do spine não consome o toque (vai ao onTap) e '
      'avisa reading.linkTargetMissing uma vez por href', (tester) async {
    final r = await _open(tester, _outsideSpine);
    List<String> missing() => [
      for (final d in r.h.diagnostics(DiagnosticCodes.readingLinkTargetMissing))
        if (d.message.contains('fora.xhtml')) d.message,
    ];
    await tester.tapAt(r.linkCenter(0, 'fora'));
    await r.settle();
    await tester.tapAt(r.linkCenter(0, 'fora'));
    await r.settle();
    expect(r.taps, hasLength(2));
    expect(missing(), hasLength(1));
    expect(r.h.source.noteCalls, isEmpty);
    expect(r.events<InternalLinkTapped>(), isEmpty);
    await r.close();
  });

  testWidgets('I2: falha do worker no noteFragment cai para '
      'InternalLinkTapped com o alvo resolvido', (tester) async {
    final r = await _open(tester, notesSemanticAside);
    r.h.source.noteError = WorkerFailedException('caiu', fatal: false);
    await tester.tapAt(r.linkCenter(0, 'r1'));
    await r.settle();
    expect(r.events<NoteTapped>(), isEmpty);
    expect(
      r.events<InternalLinkTapped>().single.target,
      DocumentPosition(0, r.byId(0, 'n1'), 0),
    );
    expect(r.taps, isEmpty);
    await r.close();
  });
}
