// O leitor inteiro com imagens, para os alvos de ativação (toque duplo e
// ação do leitor de tela): `ControllerHarness` sob um `GalleyReader`.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/crc32.dart';
import 'package:galley/src/features/container/domain/epub_book.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';

import 'controller_harness.dart';
import 'reader_fixture.dart';
import 'scheduler_rig.dart' show kRigCss;

/// Um PNG RGBA de [w] × [h], transparente.
Uint8List pngOf(int w, int h) {
  List<int> u32(int v) =>
      (ByteData(4)..setUint32(0, v)).buffer.asUint8List().toList();
  List<int> chunk(String type, List<int> data) {
    final body = Uint8List.fromList([...type.codeUnits, ...data]);
    return [...u32(data.length), ...body, ...u32(crc32(body))];
  }

  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...u32(w), ...u32(h), 8, 6, 0, 0, 0]),
    ...chunk('IDAT', ZLibCodec().encode(Uint8List((w * 4 + 1) * h))),
    ...chunk('IEND', const []),
  ]);
}

/// Texto que enche algumas páginas (palavras distintas).
String fillerText(String tag, {int words = 300}) =>
    '<p>${List.generate(words, (k) => '$tag$k').join(' ')}</p>';

/// O leitor aberto; [reader] monta o widget (o que varia entre os testes).
final class ActivationRig {
  ActivationRig._(this.tester, this.h, this.book, this._size);

  final WidgetTester tester;
  final ControllerHarness h;
  final EpubBook book;
  final Size _size;

  /// Os toques que chegaram ao `onTap`.
  final List<Offset> taps = [];

  late Widget Function(ActivationRig rig) _reader;

  GalleyController get c => h.controller;
  ReaderSession get session => h.engine.session!;

  static Future<ActivationRig> open(
    WidgetTester tester, {
    required String Function(int spine) body,
    required Widget Function(ActivationRig rig) reader,
    int chapters = 1,
    Map<String, Object> extra = const {},
    GalleyLayout layout = const GalleyLayout(),
    String spineAttrs = '',
    String css = kRigCss,
    Size size = const Size(448, 624),
    ProbeChapterSource Function(ChapterSource inner)? wrap,
    ByteSource Function(ByteSource inner)? source,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final book = (await tester.runAsync(
      () => readerBook(
        chapters: chapters,
        css: css,
        spineAttrs: spineAttrs,
        body: body,
        extra: extra,
        source: source,
      ),
    ))!;
    final h = ControllerHarness(layout: layout, wrap: wrap)
      ..settler = tester.pump;
    final r = ActivationRig._(tester, h, book, size);
    await r.pumpReader(reader);
    unawaited(h.controller.open(book));
    await r.ready();
    return r;
  }

  /// Fatias até o livro pedido ficar pronto e nada estar pendente.
  Future<void> ready() async {
    for (var i = 0; i < 20000; i++) {
      final s = h.state.status;
      if (s is ReaderReady || s is ReaderFailed) break;
      await tester.pump();
      await h.driver.pump();
    }
    expect(h.state.status, isA<ReaderReady>());
    await settle();
  }

  /// Remonta o leitor com [reader] (ou com o último).
  Future<void> pumpReader([Widget Function(ActivationRig rig)? reader]) {
    if (reader != null) _reader = reader;
    return tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: _size.width,
            height: _size.height,
            child: _reader(this),
          ),
        ),
      ),
    );
  }

  Future<void> settle() async {
    await h.drain();
    await tester.pump();
    await h.drain();
    await tester.pump();
  }

  List<T> events<T extends ReaderEvent>() => h.events.whereType<T>().toList();

  /// Os itens de imagem de [path] na tela: a página e a caixa dela na área
  /// do leitor.
  List<(PageKey, Rect)> images([String path = 'm.png']) => [
    for (final (key, rect) in session.viewGeometry)
      for (final item in h.engine.pages!.snapshotOf(key)!.content.items)
        if (item is ImageItem && item.path == 'OEBPS/$path')
          (
            key,
            Rect.fromLTWH(
              item.rect.left,
              item.rect.top,
              item.rect.width,
              item.rect.height,
            ).shift(rect.topLeft),
          ),
  ];

  /// A caixa da primeira imagem de [path] na tela.
  Rect imageRect([String path = 'm.png']) {
    final all = images(path);
    expect(all, isNotEmpty, reason: '$path está na tela');
    return all.first.$2;
  }

  /// Rolagem: o deslocamento do topo de `m.png` no livro, com a rolagem em
  /// [offset]. Procura nas faixas montadas do capítulo 0, na tela ou não.
  double imageRectInBook(double offset) {
    final strips = readerPaginatorOf(c)!;
    final height = strips.config.viewportHeight;
    for (var k = 0; k < strips.index.pageCountOf(0); k++) {
      final page = strips.pageIfReady(k);
      if (page == null) continue;
      for (final item in page.items) {
        if (item is ImageItem) return k * height + item.rect.top;
      }
    }
    throw StateError('sem imagem');
  }

  /// O alvo de imagem sob [p].
  ActivationHit? hit(Offset p) =>
      session.activationAt(p, const {ActivationTarget.image});

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    h.controller.dispose();
    // O prazo da decodificação das imagens, que não chega no relógio falso.
    await tester.pump(const Duration(seconds: 11));
  }
}
