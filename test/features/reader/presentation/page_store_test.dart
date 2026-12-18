// Loja de páginas do leitor (SP6, Task 17): retenção das páginas montadas
// (I1), paleta por (capítulo, época) e geração de cor, e os parágrafos de
// pintura montados pelo agendador em fatias (N3) — a troca de tema mantém o
// snapshot antigo até o novo ficar pronto.
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/layout/domain/chapter_colors.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/fake_text_measurer.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/domain/frame_driver.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/style/domain/reader_preferences.dart';
import 'package:galley/src/features/style/domain/style_environment.dart';

import '../../../support/layout_fixture.dart' show wordsForLines;
import '../../../support/paint_fixture.dart' show Pixels;
import '../../../support/scheduler_rig.dart';

/// PNG 1 × 1.
const List<int> _png = [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

/// Lado a lado 2 × 448 de largura.
const LayoutConfig _spread = LayoutConfig(
  viewportWidth: 896,
  viewportHeight: 624,
  mode: ReadingMode.spread,
);

/// Capítulo de muitos parágrafos curtos (2 linhas cada): cada parágrafo de
/// pintura custa pouco e uma página tem vários.
String _shortParagraphs(int _) =>
    [for (var i = 0; i < 60; i++) '<p>${wordsForLines(2)}</p>'].join();

/// Fábrica de pintura que avança [clock] em [microsPerChar] por caractere
/// montado e registra a cor de reserva recebida.
final class _ClockedFactory implements PaintParagraphFactory {
  _ClockedFactory(this.clock);

  final FakeClock clock;
  final int microsPerChar = 5;
  int calls = 0;
  final Set<int> fallbackTexts = {};

  @override
  ui.Paragraph build(
    ParagraphSpec spec,
    double width,
    ChapterColors colors, {
    required bool justify,
    required int fallbackText,
  }) {
    calls++;
    fallbackTexts.add(fallbackText);
    clock.advance(microsPerChar * spec.text.length);
    return const FlutterPaintParagraphFactory().build(
      spec,
      width,
      colors,
      justify: justify,
      fallbackText: fallbackText,
    );
  }
}

final class _Setup {
  _Setup(this.rig, this.store, this.factory, this.pictures, this.images);
  final Rig rig;
  final PageStore store;
  final _ClockedFactory factory;
  final PagePictureCache pictures;
  final DecodedImageCache images;
  final CollectingDiagnosticSink sink = CollectingDiagnosticSink();

  Future<void> close() async {
    store.dispose();
    pictures.dispose();
    images.dispose();
    await rig.close();
  }
}

Future<_Setup> _open({
  LayoutConfig config = _spread,
  int chapters = 3,
  CollectingDiagnosticSink? sink,
  PagePaintContext? paintContext,
  String Function(int spine) body = _shortParagraphs,
  String css = kRigCss,
  Map<String, Object> extra = const {},
}) async {
  late final PageStore store;
  final rig = await Rig.open(
    chapters: chapters,
    config: config,
    body: body,
    css: css,
    extra: extra,
    onInput: (spine, input) => store.rememberInput(spine, input),
  );
  final factory = _ClockedFactory(rig.clock);
  final pictures = PagePictureCache();
  final images = DecodedImageCache(read: rig.source.resource);
  store = PageStore(
    paginator: rig.paginator,
    source: rig.source,
    scheduler: rig.scheduler,
    pictures: pictures,
    images: images,
    factory: factory,
    clock: rig.clock,
    sink: sink,
    paintContext: paintContext,
  );
  return _Setup(rig, store, factory, pictures, images);
}

PageKey _k(int spine, int local) => PageKey(spine, local, 0);

/// Pede ao agendador as páginas [keys] (como a sessão faz com as montadas).
void _want(Rig rig, List<PageKey> keys) {
  final index = rig.paginator.index;
  rig.scheduler.focus(
    const DocumentPosition(0, 0, 0),
    wantPages: [
      for (final k in keys) index.firstPageOfChapter(k.spine) + k.local,
    ],
  );
}

/// A vista atual (0: 2, 3) e as vizinhas (0: 0, 1) e (1: 0, 1) — os
/// capítulos têm 4 páginas.
final List<PageKey> _current = [_k(0, 2), _k(0, 3)];
final List<PageKey> _neighbors = [_k(0, 0), _k(0, 1), _k(1, 0), _k(1, 1)];

/// A página composta como o render: fundo, depois o `Picture`.
Future<ui.Image> _composed(
  ui.Picture picture,
  PageSnapshot snap,
  PagePaintContext fallback,
) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  paintPageBackground(
    canvas,
    snap.pageSize,
    snap.colors,
    snap.paintContext ?? fallback,
  );
  canvas.drawPicture(picture);
  return recorder.endRecording().toImage(448, 624);
}

void main() {
  test('debugBuiltKeys: uma entrada por página cujo builder começou', () async {
    final s = await _open();
    addTearDown(s.close);
    _want(s.rig, [..._current, _neighbors.first]);
    s.store.mount(_current, [_neighbors.first]);
    await s.rig.driver.drain();
    expect(s.store.debugBuiltKeys, {..._current, _neighbors.first});
  });

  test('debugBuildCount: uma chave remontada conta 2', () async {
    final s = await _open();
    addTearDown(s.close);
    final k = _current.first;
    _want(s.rig, [k]);
    s.store.mount([k], const []);
    await s.rig.driver.drain();
    expect(s.store.debugBuildCount, {k: 1});
    // Sai da loja e volta: o builder recomeça do zero.
    s.store.mount([_k(2, 0)], const []);
    await s.rig.driver.drain();
    s.store.mount([_k(2, 0)], const []);
    await s.rig.driver.drain();
    _want(s.rig, [k]);
    s.store.mount([k], const []);
    await s.rig.driver.drain();
    expect(s.store.debugBuildCount[k], 2);
  });

  test(
    'N3: recolor em fatias ≤ 4.000 µs, snapshot antigo até o novo',
    () async {
      final s = await _open();
      addTearDown(s.close);
      final rig = s.rig;
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      expect(rig.paginator.complete, isTrue);

      s.store.mount(_current, _neighbors);
      _want(rig, [..._current, ..._neighbors]);
      await rig.driver.drain();
      for (final k in [..._current, ..._neighbors]) {
        expect(s.store.snapshotOf(k)?.colorGeneration, 0, reason: '$k');
      }
      final before = {
        for (final k in [..._current, ..._neighbors]) k: s.store.snapshotOf(k)!,
      };

      // Tema escuro: só cor.
      final kind = await rig.source.restyle(
        const ReaderPreferences(
          theme: Preference(
            ReaderTheme(
              background: 0xFF000000,
              text: 0xFFEEEEEE,
              link: 0xFF88AAFF,
            ),
          ),
        ),
        const StyleEnvironment(pageWidth: 448, pageHeight: 624),
      );
      expect(kind.name, 'colorsOnly');

      final layoutCalls = rig.measurer.layoutCalls;
      final calls = s.factory.calls;
      rig.driver.urgentMicros.clear();
      rig.driver.idleMicros.clear();
      final done = s.store.recolor(1);
      expect(s.store.colorGeneration, 1);
      var sawOld = false;
      for (var i = 0; i < 10000; i++) {
        final all = [
          ..._current,
          ..._neighbors,
        ].every((k) => s.store.snapshotOf(k)?.colorGeneration == 1);
        if (all) break;
        final cur = s.store.snapshotOf(_current.first)!;
        if (cur.colorGeneration == 0) {
          sawOld = true;
          expect(identical(cur, before[_current.first]), isTrue);
        }
        await rig.driver.pump();
      }
      await done;
      await rig.driver.drain();
      expect(sawOld, isTrue, reason: 'a troca levou mais de uma fatia');
      for (final k in [..._current, ..._neighbors]) {
        final snap = s.store.snapshotOf(k)!;
        expect(snap.colorGeneration, 1, reason: '$k');
        expect(identical(snap.content, before[k]!.content), isTrue);
        // Texto do tema escuro na paleta nova.
        expect(snap.colors.textColor(0), isNot(before[k]!.colors.textColor(0)));
      }
      expect(s.factory.calls, greaterThan(calls));
      expect(rig.measurer.layoutCalls, layoutCalls, reason: 'nada medido');
      final slices = [...rig.driver.urgentMicros, ...rig.driver.idleMicros];
      expect(slices.length, greaterThan(1));
      for (final us in slices) {
        expect(us, lessThanOrEqualTo(kFrameBudgetMicros));
      }
    },
  );

  test('Fix round 2: tema amarrado à geração; nenhuma página nova com o '
      'fundo velho', () async {
    const light = PagePaintContext(
      fallbackBackground: 0xFFFFFFFF,
      fallbackText: 0xFF000000,
      imageOf: _noImage,
      onItemError: _ignore,
    );
    const dark = PagePaintContext(
      fallbackBackground: 0xFF000000,
      fallbackText: 0xFFEEEEEE,
      imageOf: _noImage,
      onItemError: _ignore,
    );
    final s = await _open(paintContext: light);
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    s.store.mount(_current, _neighbors);
    _want(rig, [..._current, ..._neighbors]);
    await rig.driver.drain();
    for (final k in [..._current, ..._neighbors]) {
      expect(identical(s.store.snapshotOf(k)!.paintContext, light), isTrue);
    }
    await rig.source.restyle(
      const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF000000,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      ),
      const StyleEnvironment(pageWidth: 448, pageHeight: 624),
    );
    s.store.paintContext = dark;
    final done = s.store.recolor(1);
    var mixed = false;
    var notices = 0;
    final sub = s.store.changes.listen((_) => notices++);
    var pumps = 0;
    for (var i = 0; i < 10000; i++) {
      final snaps = [
        for (final k in [..._current, ..._neighbors]) s.store.snapshotOf(k)!,
      ];
      if (snaps.every((x) => x.colorGeneration == 1)) break;
      // A vista inteira (as duas do par e as vizinhas montadas para o
      // arraste) numa geração só, a cada fatia.
      final gens = {for (final x in snaps) x.colorGeneration};
      if (gens.length > 1) mixed = true;
      for (final snap in snaps) {
        // Cada snapshot com o tema da SUA geração; gravado com o contexto
        // velho de quem pinta, o fundo ainda é o do tema dele.
        final expected = snap.colorGeneration == 1 ? dark : light;
        expect(identical(snap.paintContext, expected), isTrue);
        if (snap.colorGeneration == 1) {
          final picture = s.pictures.pictureFor(snap, light);
          final image = await _composed(picture, snap, light);
          final px = await Pixels.of(image);
          image.dispose();
          expect(
            px.count(const ui.Rect.fromLTWH(0, 0, 448, 624), 0xFFFFFFFF),
            0,
          );
        }
      }
      await rig.driver.pump();
      pumps++;
    }
    await done;
    await sub.cancel();
    expect(pumps, greaterThan(1), reason: 'a montagem levou várias fatias');
    expect(mixed, isFalse, reason: 'troca de tema atômica por vista');
    expect(notices, 1, reason: 'um aviso só, na troca da vista inteira');
  });

  test('troca de tema: a última página que a barreira esperava, sem snapshot '
      'anterior, solta as que esperavam', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    final cur = _k(0, 2);
    final a = _k(0, 0);
    final b = _k(0, 1);
    s.store.mount([cur], const []);
    _want(rig, [cur, a, b]);
    await rig.driver.drain();
    expect(s.store.snapshotOf(cur)?.colorGeneration, 0);
    await rig.source.restyle(
      const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF000000,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      ),
      const StyleEnvironment(pageWidth: 448, pageHeight: 624),
    );
    // Duas vizinhas novas, ainda sem snapshot, quando o tema troca: a
    // atual (urgente) fica pronta primeiro e espera; a vizinha [a] fica
    // pronta e espera [b]; [b] é a última, sem snapshot anterior.
    s.store.mount([cur], [a, b]);
    expect(s.store.snapshotOf(a), isNull);
    expect(s.store.snapshotOf(b), isNull);
    final done = s.store.recolor(1);
    await done;
    await rig.driver.drain();
    for (final k in [cur, a, b]) {
      expect(s.store.snapshotOf(k)?.colorGeneration, 1, reason: '$k');
    }
  });

  test('vizinhas: no ocioso em regime normal; urgentes só enquanto a troca '
      'de tema as espera', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    final cur = _k(0, 2);
    final a = _k(0, 0);
    final b = _k(0, 1);
    final c = _k(0, 3);
    s.store.mount([cur], [a, b]);
    _want(rig, [cur, a, b, c]);

    // Regime normal: só as urgentes montam a atual; as vizinhas esperam o
    // ocioso.
    await rig.driver.urgentOnly();
    expect(s.store.snapshotOf(cur)?.colorGeneration, 0);
    expect(s.store.snapshotOf(a), isNull);
    expect(s.store.snapshotOf(b), isNull);
    // Controle: o ocioso as monta.
    await rig.driver.idleOnly(slices: 50);
    expect(s.store.snapshotOf(a)?.colorGeneration, 0);
    expect(s.store.snapshotOf(b)?.colorGeneration, 0);

    // Troca de tema: só fatias urgentes bastam para a vista inteira,
    // vizinhas inclusive (a barreira as espera).
    await rig.source.restyle(
      const ReaderPreferences(
        theme: Preference(
          ReaderTheme(
            background: 0xFF000000,
            text: 0xFFEEEEEE,
            link: 0xFF88AAFF,
          ),
        ),
      ),
      const StyleEnvironment(pageWidth: 448, pageHeight: 624),
    );
    await s.store.recolor(1);
    final idle = rig.driver.idleSlices;
    await rig.driver.urgentOnly();
    expect(rig.driver.idleSlices, idle, reason: 'nenhuma fatia ociosa');
    for (final k in [cur, a, b]) {
      expect(s.store.snapshotOf(k)?.colorGeneration, 1, reason: '$k');
    }

    // Troca concluída: uma vizinha nova volta ao ocioso.
    s.store.mount([cur], [a, b, c]);
    await rig.driver.urgentOnly();
    expect(s.store.snapshotOf(c), isNull, reason: 'fora da troca: ocioso');
    // Controle: o ocioso a monta, já no tema novo.
    await rig.driver.idleOnly(slices: 50);
    expect(s.store.snapshotOf(c)?.colorGeneration, 1);
  });

  test('o fundo de um snapshot sem fundo na paleta é o do tema dele', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    s.store.mount([_k(0, 0)], const []);
    await rig.driver.drain();
    final base = s.store.snapshotOf(_k(0, 0))!;
    const theme = PagePaintContext(
      fallbackBackground: 0xFF123456,
      fallbackText: 0xFFABCDEF,
      imageOf: _noImage,
      onItemError: _ignore,
    );
    final snap = PageSnapshot(
      key: const PageKey(9, 9, 9),
      colorGeneration: 3,
      content: base.content,
      colors: ChapterColors.empty(),
      paragraphs: base.paragraphs,
      pageSize: base.pageSize,
      paintContext: theme,
    );
    final picture = s.pictures.pictureFor(snap, _ctx());
    final image = await _composed(picture, snap, _ctx());
    final px = await Pixels.of(image);
    image.dispose();
    expect(px.at(2, 2), theme.fallbackBackground);
  });

  test('vizinha puxada (urgente, fora da tela): a gravação que não coube '
      'numa fatia ociosa vai para a seguinte (#53)', () async {
    // Cada imagem desenhada na gravação gasta o orçamento inteiro: a fatia
    // grava uma página e para.
    late final FakeClock clock;
    final s = await _open(
      body: (_) => [
        for (var i = 0; i < 60; i++)
          '<p><img src="i.png" alt=""/></p><p>${wordsForLines(1)}</p>',
      ].join(),
      css: '$kRigCss img{display:block; width:20px; height:20px}',
      extra: {'OEBPS/i.png': _png},
      paintContext: PagePaintContext(
        fallbackBackground: kDefaultPageBackground,
        fallbackText: kDefaultPageText,
        imageOf: (_) {
          clock.advance(kFrameBudgetMicros * 2);
          return null;
        },
        onItemError: (_, _) {},
      ),
    );
    addTearDown(s.close);
    final rig = s.rig;
    clock = rig.clock;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    final pulled = [_k(0, 0), _k(0, 1)];
    s.store.mount(const [], const [], urgentNeighbors: pulled);
    _want(rig, pulled);
    for (
      var i = 0;
      i < 200 && pulled.any((k) => s.store.snapshotOf(k) == null);
      i++
    ) {
      await rig.driver.urgentUpTo(1);
    }
    expect(pulled.every((k) => s.store.snapshotOf(k) != null), isTrue);
    expect(s.pictures.recordCount, 0, reason: 'montadas, não gravadas');
    for (var i = 0; i < 50 && s.pictures.recordCount == 0; i++) {
      await rig.driver.idleOnly();
    }
    // Controle: o orçamento acabou depois da primeira.
    expect(s.pictures.recordCount, 1);
    await rig.driver.idleOnly(slices: 50);
    expect(s.pictures.recordCount, 2);
  });

  test('I1: páginas montadas presas; nada lança; dispose solta', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    // Só até o alvo: o resto do livro fica para as fatias ociosas.
    await rig.untilTargetReady();
    final mounted = [_k(0, 0), _k(0, 1), _k(0, 2), _k(0, 3)];
    s.store.mount(mounted.take(2).toList(), mounted.skip(2).toList());
    _want(rig, mounted);
    for (
      var i = 0;
      i < 200 && mounted.any((k) => s.store.snapshotOf(k) == null);
      i++
    ) {
      await rig.driver.pump();
    }
    expect(mounted.every((k) => s.store.snapshotOf(k) != null), isTrue);
    // Leitura avança: o paginador mira longe e o ocioso pagina o resto.
    rig.scheduler.focus(const DocumentPosition(2, 0, 0));
    await rig.driver.idleOnly(slices: 50);
    await rig.driver.drain();
    expect(s.store.debugRetained, mounted.length);

    s.pictures.invalidateImage('OEBPS/x.png');
    for (final k in mounted) {
      final snap = s.store.snapshotOf(k)!;
      final page = snap.content;
      expect(
        () => rectsForRange(page, page.start, DocumentPosition(0, 1 << 30, 0)),
        returnsNormally,
      );
      for (final m in page.paragraphs) {
        expect(m.spec.text, isNotEmpty);
        expect(() => m.lineAt(0), returnsNormally);
        expect(() => m.boxesFor(0, m.spec.text.length), returnsNormally);
      }
      expect(() => s.pictures.pictureFor(snap, _ctx()), returnsNormally);
    }

    s.store.dispose();
    expect(s.store.debugRetained, 0);
    for (final k in mounted) {
      expect(s.store.snapshotOf(k), isNull);
    }
    expect(() => s.store.mount(mounted, const []), returnsNormally);
    expect(() => s.store.recolor(2), returnsNormally);
    s.store.dispose();
  });

  test('a primeira montagem usa a paleta do ChapterInput', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    s.store.mount([_k(0, 0), _k(0, 1)], [_k(0, 2), _k(0, 3)]);
    _want(rig, [_k(0, 0), _k(0, 1), _k(0, 2), _k(0, 3)]);
    await rig.driver.drain();
    expect(s.store.snapshotOf(_k(0, 0)), isNotNull);
    expect(s.store.snapshotOf(_k(0, 3)), isNotNull);
    expect(rig.source.colorsCalls, isEmpty);
  });

  test('a cor de reserva do builder é a do contexto de pintura', () async {
    const ctx = PagePaintContext(
      fallbackBackground: 0xFF101010,
      fallbackText: 0xFFABCDEF,
      imageOf: _noImage,
      onItemError: _ignore,
    );
    final s = await _open(paintContext: ctx);
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    s.store.mount([_k(0, 0), _k(0, 1)], const []);
    await rig.driver.drain();
    expect(s.factory.fallbackTexts, {ctx.fallbackText});
    expect(s.store.paintContext.fallbackText, ctx.fallbackText);
  });

  test(
    'justify que cai no alinhamento do medido: 1 diagnóstico por capítulo',
    () async {
      final sink = CollectingDiagnosticSink();
      final s = await _open(sink: sink);
      addTearDown(s.close);
      s.store.reportJustifyFallback(0);
      s.store.reportJustifyFallback(0);
      s.store.reportJustifyFallback(1);
      expect(
        sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.readerJustifyFallback,
        ),
        hasLength(2),
      );
    },
  );

  test('desmontar solta a retenção e o snapshot', () async {
    final s = await _open();
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.untilTargetReady();
    s.store.mount([_k(0, 0), _k(0, 1)], [_k(0, 2), _k(0, 3)]);
    _want(rig, [_k(0, 0), _k(0, 1), _k(0, 2), _k(0, 3)]);
    await rig.driver.drain();
    expect(s.store.debugRetained, 4);
    // As que saem ficam presas até a montagem seguinte (transição).
    s.store.mount([_k(0, 2), _k(0, 3)], const []);
    expect(s.store.debugMounted, 2);
    expect(s.store.debugRetained, 4);
    // A que sai ainda serve o snapshot (a vista pode tê-la na tela) até a
    // montagem seguinte.
    expect(s.store.snapshotOf(_k(0, 0)), isNotNull);
    expect(s.store.snapshotOf(_k(0, 2)), isNotNull);
    s.store.mount([_k(0, 2)], const []);
    expect(s.store.snapshotOf(_k(0, 0)), isNull);
    expect(s.store.debugRetained, 2, reason: '(0,3) ainda saindo');
    s.store.mount([_k(0, 2)], const []);
    expect(s.store.debugRetained, 1);
    // Voltar a montar uma que estava saindo a reaproveita.
    final snap = s.store.snapshotOf(_k(0, 2));
    s.store.mount([_k(0, 3)], const []);
    s.store.mount([_k(0, 2)], const []);
    expect(identical(s.store.snapshotOf(_k(0, 2)), snap), isTrue);
  });

  test(
    'Fix round 1 (Task 25): uma fatia da loja que lança vira '
    'reader.layoutFailed e a loja volta a montar no aviso seguinte',
    () async {
      final rig = await Rig.open(chapters: 2, body: _shortParagraphs);
      final clock = _FailingClock(rig.clock);
      final pictures = PagePictureCache();
      final images = DecodedImageCache(read: rig.source.resource);
      final store = PageStore(
        paginator: rig.paginator,
        source: rig.source,
        scheduler: rig.scheduler,
        pictures: pictures,
        images: images,
        factory: _ClockedFactory(rig.clock),
        clock: clock,
      );
      addTearDown(() async {
        store.dispose();
        pictures.dispose();
        images.dispose();
        await rig.close();
      });
      rig.scheduler.focus(const DocumentPosition(0, 0, 0));
      await rig.driver.drain();
      store.mount([_k(0, 0)], const []);
      _want(rig, [_k(0, 0), _k(0, 1)]);
      // A montagem começou; a fatia dela lança.
      clock.fail = true;
      await rig.driver.drain();
      expect(store.snapshotOf(_k(0, 0)), isNull);
      expect(
        rig.sink.diagnostics.where(
          (d) => d.code == DiagnosticCodes.readerLayoutFailed,
        ),
        hasLength(1),
      );

      clock.fail = false;
      store.mount([_k(0, 0), _k(0, 1)], const []);
      await rig.driver.drain();
      expect(store.snapshotOf(_k(0, 0)), isNotNull);
      expect(store.snapshotOf(_k(0, 1)), isNotNull);
    },
  );

  test('Task 25: mount dentro de um aviso de mudança, com uma página sem '
      'parágrafos (pronta já): sem StateError, o aviso dela vem logo depois '
      'do atual', () async {
    // Capítulo 1: só um bloco decorado (itens, nenhum parágrafo).
    final s = await _open(
      config: kRigConfig,
      chapters: 2,
      body: (i) => i == 1
          ? '<div style="height:100px;background:#c00"></div>'
          : _shortParagraphs(i),
    );
    addTearDown(s.close);
    final rig = s.rig;
    rig.scheduler.focus(const DocumentPosition(0, 0, 0));
    await rig.driver.drain();
    expect(rig.paginator.complete, isTrue);
    final empty = _k(1, 0);

    var events = 0;
    final errors = <Object>[];
    s.store.changes.listen((_) {
      events++;
      if (events != 1) return;
      // Como a sessão: reage ao aviso montando a vista seguinte.
      try {
        s.store.mount([_k(0, 0), empty], const []);
      } on Object catch (e) {
        errors.add(e);
      }
    });
    s.store.mount([_k(0, 0)], const []);
    _want(rig, [_k(0, 0), empty]);
    await rig.driver.drain();
    expect(errors, isEmpty);
    expect(s.store.snapshotOf(empty)?.content.paragraphs, isEmpty);
    expect(events, 2);
  });
}

ui.Image? _noImage(ImageItem _) => null;

void _ignore(Object _, int _) {}

PagePaintContext _ctx() => const PagePaintContext(
  fallbackBackground: 0xFFFFFFFF,
  fallbackText: 0xFF000000,
  imageOf: _noImage,
  onItemError: _ignore,
);

/// Relógio que lança enquanto [fail] (uma fatia da loja que falha).
final class _FailingClock implements LayoutClock {
  _FailingClock(this.inner);
  final FakeClock inner;
  bool fail = false;

  @override
  int get elapsedMicros {
    if (fail) throw StateError('relógio quebrado');
    return inner.elapsedMicros;
  }
}
