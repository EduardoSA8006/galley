// `PositionSettled` (#16) na sessão, sem vista: a vista avisa o repouso por
// `ReaderSession.viewSettled()`; a sessão faz o dedup e emite a âncora com
// a origem da última troca. Os eventos são assíncronos (broadcast): toda
// contagem espera `settle()`, e os casos de 0 eventos têm um controle
// positivo no mesmo cenário.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';

import '../../../support/controller_harness.dart';
import '../../../support/reader_fixture.dart';
import '../../../support/scheduler_rig.dart' show kRigCss;

/// 3 capítulos de 100 linhas: 4 páginas cada.
Future<EpubBook> _book() =>
    readerBook(chapters: 3, linesPerChapter: 100, css: kRigCss);

ControllerHarness _harness() {
  final h = ControllerHarness();
  addTearDown(h.close);
  return h;
}

ReaderSession _session(ControllerHarness h) => h.engine.session!;

/// Uma posição entre o início da página global [page] e o da seguinte, no
/// mesmo parágrafo.
DocumentPosition _midPage(ControllerHarness h, int page) {
  final p = readerPaginatorOf(h.controller)!;
  final s0 = p.positionOf(page);
  final s1 = p.positionOf(page + 1);
  expect(s1.spineIndex, s0.spineIndex);
  expect(s1.node, s0.node);
  expect(s1.offset - s0.offset, greaterThan(10));
  return DocumentPosition(
    s0.spineIndex,
    s0.node,
    (s0.offset + s1.offset) ~/ 2,
    href: readerChapterPath(s0.spineIndex),
  );
}

/// Uma posição no meio da 1ª página do capítulo 1 (aberto num leitor à
/// parte, só para medir).
Future<DocumentPosition> _midFirstPageOfChapter1(EpubBook book) async {
  final probe = ControllerHarness();
  await probe.openReady(book);
  await probe.drain();
  final first = readerPaginatorOf(probe.controller)!.index
      .firstPageOfChapter(1);
  final at = _midPage(probe, first);
  await probe.close();
  return at;
}

/// `viewSettled` e espera os eventos.
Future<void> _settle(ControllerHarness h) async {
  _session(h).viewSettled();
  await h.settle();
}

void main() {
  test('abertura com e sem at: 0 PositionSettled; PageChanged(restore/'
      'program) continua', () async {
    final book = await _book();
    final at = await _midFirstPageOfChapter1(book);

    final plain = _harness();
    await plain.openReady(book);
    await plain.drain();
    await _settle(plain);
    expect(plain.pageChanges.single.origin, PageChangeOrigin.program);
    expect(plain.settles, isEmpty);
    // Controle: depois de mover, o mesmo viewSettled emite.
    await plain.run(plain.controller.next);
    await _settle(plain);
    expect(plain.settles, hasLength(1));

    final restored = _harness();
    await restored.openReady(book, at: at);
    await restored.drain();
    await _settle(restored);
    expect(restored.pageChanges.single.origin, PageChangeOrigin.restore);
    expect(restored.settles, isEmpty);
    await restored.run(restored.controller.next);
    await _settle(restored);
    expect(restored.settles, hasLength(1));
  });

  test('viewSettled depois de next(): 1 PositionSettled(program) com '
      'position == value.resumePosition', () async {
    final h = _harness();
    await h.openReady(await _book());
    await h.drain();
    await h.run(h.controller.next);
    await _settle(h);
    final e = h.settles.single;
    expect(e.origin, PageChangeOrigin.program);
    expect(e.position, h.state.resumePosition);
    expect(e.position.href, h.state.resumePosition!.href);
    expect(e.position.href, isNotNull);
  });

  test('viewSettled duas vezes sem mover: 1 evento só', () async {
    final h = _harness();
    await h.openReady(await _book());
    await h.drain();
    await h.run(h.controller.next);
    await _settle(h);
    await _settle(h);
    expect(h.settles, hasLength(1));
    // Mover de novo volta a emitir.
    await h.run(h.controller.next);
    await _settle(h);
    expect(h.settles, hasLength(2));
    expect(h.settles[0].position, isNot(h.settles[1].position));
  });

  test('viewSettled com pedido pendente ou durante beginReconfigure: '
      '0', () async {
    final book = await _book();
    final h = _harness();
    await h.openReady(book);
    await h.drain();
    final session = _session(h);

    // Pedido pendente: goTo para um capítulo que ainda não está montado.
    final far = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
    final f = h.controller.goTo(far);
    expect(session.hasPendingRequest, isTrue);
    await _settle(h);
    expect(h.settles, isEmpty);
    await h.run(() => f);
    await _settle(h);
    expect(h.settles, hasLength(1), reason: 'controle: o goTo assentou');
    expect(h.settles.single.position, far);

    // Reconfigurando: depois de mover, a fonte muda e a sessão pausa.
    await h.run(h.controller.next);
    h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.2),
    );
    await h.until(() => session.layoutPending && session.hasPendingRequest);
    await _settle(h);
    expect(h.settles, hasLength(1));
    await h.until(() => h.currentPage?.generation == 1);
    await h.drain();
    await _settle(h);
    expect(h.settles, hasLength(2), reason: 'controle: a virada assenta');
    expect(h.settles.last.position, h.state.resumePosition);
  });

  test('repaginação (setPreferences) + viewSettled: 0 eventos, '
      'resumePosition igual', () async {
    final book = await _book();
    final at = await _midFirstPageOfChapter1(book);
    final h = _harness();
    await h.openReady(book, at: at);
    await h.drain();
    h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.2),
    );
    await h.until(() => h.currentPage?.generation == 1);
    await h.drain();
    await _settle(h);
    expect(h.settles, isEmpty);
    expect(h.state.resumePosition, at);
    // Controle: virar e assentar emite.
    await h.run(h.controller.next);
    await _settle(h);
    expect(h.settles, hasLength(1));
  });

  test('goTo para outra posição na mesma página + viewSettled: 1 '
      'PositionSettled(program) com a posição nova', () async {
    final book = await _book();
    final at = await _midFirstPageOfChapter1(book);
    final h = _harness();
    await h.openReady(book, at: at);
    await h.drain();
    final page = h.currentPage;
    // Outra posição na mesma página: o início dela.
    final other = h.visibleStart!.withHref(readerChapterPath(1));
    expect(other, isNot(at));
    await h.run(() => h.controller.goTo(other));
    expect(h.currentPage, page, reason: 'a página não mudou');
    await _settle(h);
    final e = h.settles.single;
    expect(e.origin, PageChangeOrigin.program);
    expect(e.position, other);
    expect(h.state.resumePosition, other);
  });

  test('fala na mesma página (pedido speech) + viewSettled: 0; a fala que '
      'troca de página emite 1 PositionSettled(speech)', () async {
    final book = await _book();
    final h = _harness();
    await h.openReady(book);
    await h.drain();
    final page = h.currentPage;
    final p = readerPaginatorOf(h.controller)!;
    final same = _midPage(h, 0);
    await h.run(() => _session(h).request(same, PageChangeOrigin.speech));
    expect(h.currentPage, page, reason: 'a página não mudou');
    await _settle(h);
    expect(h.settles, isEmpty);
    // Controle positivo: a frase da página seguinte vira e emite.
    final next = p.positionOf(1).withHref(readerChapterPath(0));
    await h.run(() => _session(h).request(next, PageChangeOrigin.speech));
    expect(h.currentPage, isNot(page));
    await _settle(h);
    final e = h.settles.single;
    expect(e.origin, PageChangeOrigin.speech);
    expect(e.position, h.state.resumePosition);
  });

  test('depois de mover e assentar, fala na mesma página + viewSettled: 0; '
      'goTo (program) na mesma página ainda emite', () async {
    final book = await _book();
    final h = _harness();
    await h.openReady(book);
    await h.drain();
    await h.run(h.controller.next);
    await _settle(h);
    expect(h.settles, hasLength(1));
    final page = h.currentPage;
    final same = _midPage(h, 1);
    await h.run(() => _session(h).request(same, PageChangeOrigin.speech));
    expect(h.currentPage, page);
    await _settle(h);
    expect(h.settles, hasLength(1), reason: 'a fala sem virar não emite');
    // Controle: goTo para outra posição na mesma página emite (program).
    final other = DocumentPosition(
      same.spineIndex,
      same.node,
      same.offset + 3,
      href: same.href,
    );
    await h.run(() => h.controller.goTo(other));
    expect(h.currentPage, page);
    await _settle(h);
    expect(h.settles, hasLength(2));
    expect(h.settles.last.origin, PageChangeOrigin.program);
    expect(h.settles.last.position, other);
  });

  test('goTo para a mesma posição + viewSettled: 0', () async {
    final book = await _book();
    final at = await _midFirstPageOfChapter1(book);
    final h = _harness();
    await h.openReady(book, at: at);
    await h.drain();
    await h.run(() => h.controller.goTo(at));
    await _settle(h);
    expect(h.settles, isEmpty);
    // Controle: um goTo para outra posição emite.
    final other = h.visibleStart!.withHref(readerChapterPath(1));
    await h.run(() => h.controller.goTo(other));
    await _settle(h);
    expect(h.settles, hasLength(1));
  });

  test('virada desfeita: next() e previous() antes do viewSettled: 0 '
      'eventos e resumePosition == at', () async {
    final book = await _book();
    final at = await _midFirstPageOfChapter1(book);
    final h = _harness();
    await h.openReady(book, at: at);
    await h.drain();
    final page = h.currentPage;
    await h.run(h.controller.next);
    expect(h.currentPage, isNot(page));
    await h.run(h.controller.previous);
    expect(h.currentPage, page);
    await _settle(h);
    expect(h.settles, isEmpty);
    expect(h.state.resumePosition, at);
    expect(h.anchor, at);
    // Controle: a mesma virada, assentada, emite.
    await h.run(h.controller.next);
    await _settle(h);
    expect(h.settles, hasLength(1));
  });

  test('progress do evento == value.progress no instante', () async {
    final h = _harness();
    await h.openReady(await _book());
    await h.drain();
    await h.run(h.controller.next);
    await h.run(h.controller.next);
    final progress = h.state.progress;
    expect(progress, greaterThan(0));
    await _settle(h);
    expect(h.settles.single.progress, progress);
  });

  test('depois de dispose, viewSettled não emite nem lança', () async {
    final book = await _book();
    // Controle: o mesmo cenário sem dispose emite.
    final control = _harness();
    await control.openReady(book);
    await control.drain();
    await control.run(control.controller.next);
    await _settle(control);
    expect(control.settles, hasLength(1));

    final h = _harness();
    await h.openReady(book);
    await h.drain();
    await h.run(h.controller.next);
    final session = _session(h);
    await h.close();
    expect(session.viewSettled, returnsNormally);
    await h.settle();
    expect(h.settles, isEmpty);
  });

  test('pedido pendente depois de mover: viewSettled não emite; ao chegar, '
      '1 evento com o destino', () async {
    final h = _harness();
    await h.openReady(await _book());
    await h.drain();
    final session = _session(h);
    // Moveu (a virada assentou na sessão), sem viewSettled.
    await h.run(h.controller.next);
    expect(session.hasPendingRequest, isFalse);
    // Um goTo para um capítulo ainda não montado fica pendente: só a
    // guarda do pedido segura o evento (nem pausa nem abertura).
    final far = DocumentPosition(2, 0, 0, href: readerChapterPath(2));
    final f = h.controller.goTo(far);
    expect(session.hasPendingRequest, isTrue);
    expect(session.layoutPending, isFalse);
    expect(h.state.status, isA<ReaderReady>());
    await _settle(h);
    expect(h.settles, isEmpty);
    // Controle: o goTo chega e assenta no destino.
    await h.run(() => f);
    await _settle(h);
    expect(h.settles.single.position, far);
    expect(h.settles.single.origin, PageChangeOrigin.program);
  });

  test('mover, assentar e repaginar em segundo plano: viewSettled não '
      'reemite com a origem antiga', () async {
    final book = await _book();
    final h = _harness();
    await h.openReady(book);
    await h.drain();
    await h.run(h.controller.next);
    await _settle(h);
    expect(h.settles, hasLength(1), reason: 'controle: a virada assentou');
    h.controller.preferences = const ReaderPreferences(
      fontSize: Preference(1.2),
    );
    await h.until(() => h.currentPage?.generation == 1);
    await h.drain();
    await _settle(h);
    await _settle(h);
    expect(h.settles, hasLength(1));
    expect(h.state.resumePosition, h.settles.single.position);
  });

  test('leitor falhou: viewSettled não emite', () async {
    final book = await _book();
    // Controle: o mesmo cenário sem falha emite.
    final control = _harness();
    await control.openReady(book);
    await control.drain();
    await control.run(control.controller.next);
    await _settle(control);
    expect(control.settles, hasLength(1));

    final h = _harness();
    await h.openReady(book);
    await h.drain();
    await h.run(h.controller.next);
    _session(h).fail(WorkerFailedException('caiu'));
    expect(h.engine.session!.state.status, isA<ReaderFailed>());
    await _settle(h);
    expect(h.settles, isEmpty);
  });
}
