/// A base das vistas que mostram um fragmento do livro fora do leitor (a
/// nota; a tabela): trabalho em fatias no agendador do livro, troca de tema
/// e de largura sem piscar, imagens, links, semântica e a devolução do
/// fragmento. O que muda de uma para outra é a [FragmentSource].
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/link_long_press_recognizer.dart';
import 'package:galley/src/features/reader/presentation/fragment/fragment_job.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/notes.dart'
    show textContentOf;
import 'package:galley/src/features/reading/presentation/marks_painter.dart'
    show drawnRangeOf;

/// De onde vem o fragmento e com que largura é montado.
///
/// Quem a cria (o `State` da vista pública) guarda a mesma fonte enquanto o
/// que ela mostra não muda.
@internal
abstract interface class FragmentSource {
  /// O que a fonte mostra; mudou (`==`), a vista larga tudo e recarrega.
  Object get identity;

  /// O capítulo do fragmento (paleta, links, `PageKey`, hifenização); vale
  /// depois que [cached] devolve um.
  int get spine;

  /// O fragmento em mãos, ou `null` se ainda não veio ou deixou de valer.
  /// Chamado a cada `build`: o mesmo fragmento é sempre o mesmo objeto.
  ///
  /// [kit] muda quando o controller troca de livro, sem [release] antes: a
  /// fonte que guarda o próprio fragmento confere que ele veio deste [kit],
  /// senão mostraria o do livro antigo.
  ChapterInput? cached(NoteLayoutKit kit);

  /// Pede o fragmento, que passa a sair de [cached]; `null` se não há o que
  /// mostrar ou se o pedido falhou (não lança).
  Future<ChapterInput?> load(NoteLayoutKit kit);

  /// A vista não precisa mais do fragmento. Chamado também sem nenhum em
  /// mãos, inclusive com um [load] em andamento: a fonte que guarda o
  /// próprio fragmento devolve o que chegar depois. Trocar ou fechar o livro
  /// não chama [release] no livro antigo, que solta tudo ao fechar.
  void release(NoteLayoutKit kit);

  /// A configuração do layout de [input] dentro de [constraints]. Chamado a
  /// cada `build`; só fragmento ou largura novos refazem o layout.
  LayoutConfig configFor(
    NoteLayoutKit kit,
    BoxConstraints constraints,
    ChapterInput input,
  );

  /// O link [entry] do capítulo [spine] foi ativado (toque ou leitor de
  /// tela); a interação já foi informada.
  void onLink(NoteLayoutKit kit, int spine, LinkEntry entry);

  /// O link [entry] do capítulo [spine], de texto [text], foi segurado (dedo
  /// ou leitor de tela, [via]); a interação ainda não foi informada.
  /// [anchorRect] dá a caixa dele na vista, ou `null` se ela já não o mostra.
  void onLinkLongPress(
    NoteLayoutKit kit,
    int spine,
    LinkEntry entry, {
    required String text,
    required Rect? Function() anchorRect,
    required InteractionKind via,
  });
}

/// Quanto a vista pode andar na tela, com o dedo parado, sem perder o toque
/// longo: só o que não se vê.
const double _stillSlop = 0.5;

/// O link sob o dedo que o segura, de que conteúdo ele é e onde o ponto está
/// na tela.
typedef _HeldLink = ({
  NoteLayoutKit kit,
  Object identity,
  int spine,
  LinkEntry entry,
  Offset screen,
});

/// Monta, pinta e dá semântica ao fragmento de [source]; o tamanho é o do
/// conteúdo.
@internal
class FragmentView extends StatefulWidget {
  /// Mostra o fragmento de [source] do livro aberto em [controller].
  const FragmentView({
    super.key,
    required this.controller,
    required this.source,
    required this.placeholder,
    this.what = 'note',
    this.longPressTargets = const {},
    this.consumeTaps = true,
    this.onlyVisible = false,
    this.bookBackground = false,
  });

  /// O controller do livro.
  final GalleyController controller;

  /// O que mostrar.
  final FragmentSource source;

  /// O que mostrar enquanto não há conteúdo. `loading`: ele está vindo;
  /// `false` se falhou, se não existe ou se não há livro aberto.
  final Widget Function(bool loading) placeholder;

  /// O que o fragmento é, no diagnóstico de falha.
  final String what;

  /// O que responde ao toque longo.
  final Set<LongPressTarget> longPressTargets;

  /// A vista fica com todo toque; `false`: só com o que cai num link, e o
  /// resto é do app.
  final bool consumeTaps;

  /// Monta só a parte do conteúdo que está à vista e a vizinhança dela: um
  /// fragmento longo não pesa na memória nem atrasa o quadro em que aparece.
  final bool onlyVisible;

  /// Pinta em toda a vista o fundo que o fragmento tem no livro, com os dos
  /// ancestrais dele: sem isso, a letra clara de um quadro escuro some.
  final bool bookBackground;

  /// Links cuja caixa e rótulo foram calculados, somando todas as vistas.
  @visibleForTesting
  static int debugLinkNodes = 0;

  @override
  State<FragmentView> createState() => _FragmentViewState();
}

class _FragmentViewState extends State<FragmentView> {
  static int _serials = 0;

  ReaderEngine? _engine;
  NoteLayoutKit? _kit;
  ReaderSession? _session;

  /// O pedido do fragmento em andamento.
  int _loadToken = 0;
  bool _loading = false;

  /// O estilo e o tema ([_generationOf]) do último pedido que não trouxe
  /// fragmento (não há o que mostrar, ou o worker falhou): não pede de novo
  /// até eles, a fonte, o controller ou o livro mudarem.
  (int, int)? _gaveUp;

  /// O trabalho do conteúdo novo; o que falhou fica, para não recomeçar.
  FragmentJob? _job;

  /// O trabalho de uma faixa que falta em [_shown].
  FragmentJob? _stripJob;
  FragmentShown? _shown;

  /// O que saiu da tela no último quadro (liberado na próxima troca).
  FragmentShown? _retired;
  final List<FragmentLayout> _retiredLayouts = [];

  PagePictureCache? _pictures;
  bool _rebuildQueued = false;

  /// A parte à vista ([FragmentView.onlyVisible]), em px do topo da primeira
  /// faixa; `null` antes do primeiro quadro com o conteúdo.
  (double, double)? _visible;

  /// A altura da tela: a parte à vista enquanto não há [_visible]. Sem ela, a
  /// da página do livro.
  double? _screen;

  /// Os nós de link de cada faixa, e de que layout, links e idioma são.
  final Map<int, List<Widget>> _stripLinks = {};
  Object? _linkNodesOf;

  /// O texto de leitura do capítulo do fragmento foi pedido (links).
  int? _readingAsked;

  @override
  void initState() {
    super.initState();
    _listen();
    if (widget.onlyVisible) _watchVisible();
  }

  @override
  void didUpdateWidget(FragmentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = !identical(
      oldWidget.controller,
      widget.controller,
    );
    if (controllerChanged ||
        oldWidget.source.identity != widget.source.identity) {
      // O fragmento antigo é do controller antigo: é no livro dele que ele
      // está.
      _release(oldWidget.controller, oldWidget.source);
      _reset();
      if (controllerChanged) {
        _unlisten();
        _listen();
      }
    } else if (!widget.onlyVisible && (_job?.failed ?? false)) {
      // A nota tenta de novo quando o app a reconstrói.
      _cancelJob();
    }
  }

  @override
  void dispose() {
    // Primeiro sai dos avisos: liberar o fragmento pode avisar a vista.
    _unlisten();
    _release(widget.controller, widget.source);
    _reset();
    _disposeRetired();
    _pictures?.dispose();
    _pictures = null;
    super.dispose();
  }

  /// Ouve o motor do controller; um controller já descartado não avisa
  /// mais nada (a vista fica no `placeholder`).
  void _listen() {
    if (readerControllerDisposed(widget.controller)) return;
    final engine = _engine = readerEngineOf(widget.controller);
    engine.addListener(_onChange);
  }

  void _unlisten() {
    _engine?.removeListener(_onChange);
    _engine = null;
    _session?.notesChanged.removeListener(_onChange);
    _session = null;
  }

  /// Devolve o fragmento de [source] ao livro aberto em [controller].
  static void _release(GalleyController controller, FragmentSource source) {
    try {
      final kit = readerNoteKitOf(controller);
      if (kit != null) source.release(kit);
    } on Object {
      // Liberar não derruba a vista.
    }
  }

  /// Larga tudo do fragmento atual (trabalho, layout, tela).
  void _reset() {
    _loadToken++;
    _loading = false;
    _gaveUp = null;
    _readingAsked = null;
    _visible = null;
    _linkNodesOf = null;
    _stripLinks.clear();
    _cancelStripJob();
    _job?.cancel();
    final jobLayout = _job?.layout;
    _job = null;
    if (jobLayout != null && !identical(jobLayout, _shown?.layout)) {
      jobLayout.dispose();
    }
    final shown = _shown;
    _shown = null;
    if (shown != null) _retire(shown);
  }

  void _retire(FragmentShown shown) {
    _disposeRetired();
    _retired = shown;
    _retiredLayouts.add(shown.layout);
  }

  void _disposeRetired() {
    _retired?.disposeParagraphs();
    _retired = null;
    for (final l in _retiredLayouts) {
      if (!identical(l, _shown?.layout) && !identical(l, _job?.layout)) {
        l.dispose();
      }
    }
    _retiredLayouts.clear();
  }

  /// O livro, o tema ou o cache de notas mudou (talvez no meio do `build`
  /// de outro widget ou do descarte da árvore: reconstrói depois do
  /// quadro).
  void _onChange() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      if (_rebuildQueued) return;
      _rebuildQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _rebuildQueued = false;
        _onChange();
      });
      SchedulerBinding.instance.scheduleFrame();
      return;
    }
    setState(() {});
  }

  // ---------------------------------------------------- a parte à vista

  /// Confere a parte à vista depois de cada quadro, sem pedir nenhum: o app
  /// move a vista como quiser (rolagem, `InteractiveViewer`, animação), e nem
  /// todo movimento a repinta.
  void _watchVisible() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _watchVisible();
      final shown = _shown;
      if (shown == null) return;
      final area = _visibleArea();
      if (area == null) return;
      final top = shown.layout.top;
      _visible = (area.top + top, area.bottom + top);
      if (_stripJob == null && _missingStrip(shown) != null ||
          _farStrips(shown).isNotEmpty) {
        _onChange();
      }
    });
  }

  /// O que os ancestrais deixam ver da vista, nas coordenadas dela; `null` se
  /// nada.
  Rect? _visibleArea() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    var area = Offset.zero & box.size;
    final toRoot = Matrix4.identity();
    RenderObject child = box;
    for (var parent = child.parent; parent != null; parent = child.parent) {
      final step = Matrix4.identity();
      parent.applyPaintTransform(child, step);
      toRoot.setFrom(step.multiplied(toRoot));
      area = MatrixUtils.transformRect(step, area);
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) area = area.intersect(clip);
      if (parent is RenderView) {
        area = area.intersect(Offset.zero & parent.flutterView.physicalSize);
      }
      if (area.width <= 0 || area.height <= 0) return null;
      child = parent;
    }
    final fromRoot = Matrix4.tryInvert(toRoot);
    if (fromRoot == null) return null;
    area = MatrixUtils.transformRect(
      fromRoot,
      area,
    ).intersect(Offset.zero & box.size);
    return area.isFinite && area.height > 0 ? area : null;
  }

  /// As faixas de [layout] à vista, com [screens] vezes a altura à vista a
  /// mais para cada lado.
  (int, int) _stripsAround(FragmentLayout layout, double screens) {
    if (!widget.onlyVisible) return (0, layout.pages.length - 1);
    final screen = _screen ?? _kit?.targetConfig.pageHeight ?? 0;
    final (from, to) = _visible ?? (layout.top, layout.top + screen);
    final more = (to - from) * screens;
    return layout.stripsBetween(from - more, to + more);
  }

  /// A próxima faixa a montar: as à vista primeiro, depois as vizinhas.
  int? _missingStrip(FragmentShown shown) {
    if (shown.layout.pages.isEmpty) return null;
    for (final screens in const [0.0, 1.0]) {
      final (first, last) = _stripsAround(shown.layout, screens);
      for (var i = first; i <= last; i++) {
        if (!shown.snapshots.containsKey(i) && !shown.failed.contains(i)) {
          return i;
        }
      }
    }
    return null;
  }

  /// As faixas montadas que já estão longe da parte à vista.
  List<int> _farStrips(FragmentShown shown) {
    if (shown.snapshots.isEmpty) return const [];
    final (first, last) = _stripsAround(shown.layout, 2);
    return [
      for (final i in shown.snapshots.keys)
        if (i < first || i > last) i,
    ];
  }

  /// Solta as faixas longe da parte à vista (depois do quadro que as tira da
  /// tela) e monta a próxima que falta. Também enquanto o conteúdo novo não
  /// vem, ou se ele falhou: a tabela pode ser arrastada.
  void _syncStrips(NoteLayoutKit kit, FragmentShown shown) {
    final far = [for (final i in _farStrips(shown)) shown.snapshots.remove(i)!];
    if (far.isNotEmpty) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        for (final s in far) {
          s.paragraphs.dispose();
        }
      });
    }
    if (_stripJob != null) return;
    final strip = _missingStrip(shown);
    if (strip == null) return;
    final job = _stripJob = FragmentJob.strip(
      kit: kit,
      shown: shown,
      strip: strip,
      what: widget.what,
      onDone: _onJobDone,
      onFailed: (job) {
        if (!mounted || !identical(job, _stripJob)) return;
        _stripJob = null;
        shown.failed.add(strip);
        _onChange();
      },
    );
    kit.scheduler.addUrgentWork(job.slice);
  }

  void _cancelStripJob() {
    _stripJob?.cancel();
    _stripJob = null;
  }

  /// Confere o livro, o fragmento, a largura e o tema e começa o trabalho
  /// que falta. Chamado no `build` (só agenda; nada é medido aqui).
  void _sync(BoxConstraints constraints) {
    final kit = readerNoteKitOf(widget.controller);
    if (!identical(kit, _kit)) {
      // Livro trocado, fechado ou controller descartado.
      _session?.notesChanged.removeListener(_onChange);
      _session = null;
      _reset();
      _kit = kit;
      _pictures?.dispose();
      _pictures = null;
      if (kit != null) {
        _session = kit.session..notesChanged.addListener(_onChange);
        _pictures = PagePictureCache(sink: kit.sink);
      }
    }
    if (kit == null) return;
    _syncContent(kit, constraints);
    final shown = _shown;
    if (shown != null) _syncStrips(kit, shown);
  }

  /// Pede o fragmento ou começa o trabalho dele, se o que está na tela ou em
  /// curso não serve.
  void _syncContent(NoteLayoutKit kit, BoxConstraints constraints) {
    final source = widget.source;
    final input = source.cached(kit);
    if (input == null) {
      _load(kit);
      return;
    }
    _askReading(kit, source.spine);
    final context = _engine?.paintContext;
    if (context == null) return;
    final config = source.configFor(kit, constraints, input);
    final width = config.viewportWidth;
    final job = _job;
    final shown = _shown;
    if (job != null &&
        (!job.cancelled || job.failed) &&
        _serves(job.layout, input, width) &&
        identical(job.context, context)) {
      return;
    }
    if (shown != null &&
        _serves(shown.layout, input, width) &&
        identical(shown.context, context) &&
        (shown.colorGeneration == kit.colorGeneration ||
            kit.colorGeneration == 0)) {
      _cancelJob();
      return;
    }
    _start(kit, input, config, context);
  }

  static bool _serves(FragmentLayout l, ChapterInput input, double width) =>
      identical(l.input, input) && l.width == width;

  void _cancelJob() {
    final job = _job;
    if (job == null) return;
    job.cancel();
    _job = null;
    if (!identical(job.layout, _shown?.layout)) job.layout.dispose();
  }

  void _start(
    NoteLayoutKit kit,
    ChapterInput input,
    LayoutConfig config,
    PagePaintContext context,
  ) {
    final width = config.viewportWidth;
    final spine = widget.source.spine;
    final previous = _job;
    final shown = _shown;
    // O layout na tela serve (só o tema mudou): monta de novo só a pintura.
    FragmentLayout? layout;
    if (shown != null && _serves(shown.layout, input, width)) {
      layout = shown.layout;
    } else if (previous != null &&
        !previous.failed &&
        _serves(previous.layout, input, width)) {
      layout = previous.layout;
    }
    previous?.cancel();
    if (previous != null &&
        !identical(previous.layout, layout) &&
        !identical(previous.layout, shown?.layout)) {
      previous.layout.dispose();
    }
    layout ??= FragmentLayout(
      input,
      spine,
      width,
      kit.paginatorFor(input, spine, config),
    );
    final job = _job = FragmentJob(
      kit: kit,
      layout: layout,
      context: context,
      serial: ++_serials,
      what: widget.what,
      range: (layout) => _stripsAround(layout, 0),
      bookBackground: widget.bookBackground,
      onDone: _onJobDone,
      onFailed: (job) {
        if (mounted && identical(job, _job)) _onChange();
      },
    );
    kit.scheduler.addUrgentWork(job.slice);
  }

  void _onJobDone(FragmentJob job, FragmentShown shown) {
    final strip = identical(job, _stripJob);
    if (!mounted || !strip && !identical(job, _job)) {
      shown.disposeParagraphs();
      return;
    }
    if (strip) {
      _stripJob = null;
      _shown!.snapshots.addAll(shown.snapshots);
    } else {
      final old = _shown;
      if (shown.layout.pages.isEmpty &&
          (widget.onlyVisible || (old?.layout.pages.isNotEmpty ?? false))) {
        // O layout falhou (o paginador deixa o fragmento vazio e relata), ou a
        // tabela não tem nada: fica o que estava, ou o `placeholder`. A nota
        // vazia na primeira abertura fica vazia.
        job
          ..cancel()
          ..failed = true;
        _onChange();
        return;
      }
      _job = null;
      _cancelStripJob();
      _shown = shown;
      if (old != null) _retire(old);
    }
    _onChange();
  }

  /// Pede o fragmento (ainda não veio, ou deixou de valer: troca de estilo,
  /// LRU das notas); o conteúdo antigo fica até o novo ficar pronto.
  void _load(NoteLayoutKit kit) {
    final generation = _generationOf(kit);
    if (_loading || _gaveUp == generation) return;
    _loading = true;
    final token = ++_loadToken;
    final source = widget.source;
    void done(ChapterInput? input) {
      if (token != _loadToken) {
        // Pedido superado (outra fonte, outro livro, vista fora da
        // árvore): o fragmento que ele guardou não é de ninguém.
        final current =
            mounted &&
            widget.source.identity == source.identity &&
            identical(_kit, kit);
        if (input != null && !current) source.release(kit);
        return;
      }
      _loading = false;
      _gaveUp = input == null ? generation : null;
      _onChange();
    }

    unawaited(
      source.load(kit).then<void>(done, onError: (Object _) => done(null)),
    );
  }

  static (int, int) _generationOf(NoteLayoutKit kit) =>
      (kit.session.styleGeneration, kit.colorGeneration);

  /// Pede o texto de leitura do capítulo do fragmento (os links dele).
  void _askReading(NoteLayoutKit kit, int spine) {
    if (_readingAsked == spine) return;
    _readingAsked = spine;
    if (kit.readings.peek(spine) != null) return;
    unawaited(
      kit.readings
          .get(spine)
          .then<void>((_) => _onChange(), onError: (Object _) {}),
    );
  }

  // ------------------------------------------------------------- toque

  /// O link sob [local] (coordenadas do conteúdo), ou `null`.
  (int, LinkEntry)? _linkAt(Offset local) {
    final shown = _shown;
    final kit = _kit;
    if (shown == null || kit == null) return null;
    final spine = shown.layout.spine;
    final links = kit.readings.peek(spine)?.links;
    if (links == null) return null;
    local = local.translate(0, shown.layout.top);
    final layout = shown.layout;
    for (var i = 0; i < layout.pages.length; i++) {
      final top = layout.tops[i];
      if (local.dy >= top && local.dy < top + layout.heights[i]) {
        final point = local - Offset(0, top);
        final geometry = pageGeometryOf(layout.pages[i]);
        final p = geometry.positionAt(point);
        if (p == null) return null;
        final entry = links.linkAt(p.node);
        if (entry == null) return null;
        final rects = geometry.rectsFor(
          DocumentPosition(0, entry.element, 0),
          DocumentPosition(0, entry.subtreeEnd, 0),
        );
        if (!rects.any((r) => r.contains(point))) return null;
        return (spine, entry);
      }
    }
    return null;
  }

  void _onTapUp(TapUpDetails details) {
    final hit = _linkAt(details.localPosition);
    final kit = _kit;
    if (hit == null || kit == null) return;
    kit.session.reportInteraction(InteractionKind.tap);
    widget.source.onLink(kit, hit.$1, hit.$2);
  }

  // ------------------------------------------------------- toque longo

  bool get _holdsLinks =>
      widget.longPressTargets.contains(LongPressTarget.link);

  /// O link sob [local] que toma o toque longo, ou `null`.
  _HeldLink? _heldAt(Offset local) {
    final hit = _linkAt(local);
    final kit = _kit;
    if (hit == null || kit == null || !kit.session.takesLink(hit.$2)) {
      return null;
    }
    return (
      kit: kit,
      identity: widget.source.identity,
      spine: hit.$1,
      entry: hit.$2,
      screen: _onScreen(local),
    );
  }

  /// Onde o ponto [local] da vista está na tela agora.
  Offset _onScreen(Offset local) =>
      (context.findRenderObject()! as RenderBox).localToGlobal(local);

  void _onHold(_HeldLink held, Offset local) {
    // O conteúdo, o pedido do app ou o lugar da vista (a inércia de um
    // `InteractiveViewer`) pode ter mudado com o dedo na tela. O [local] é o de
    // quando o dedo desceu: só vale se a vista não andou.
    final now = _holdsLinks ? _heldAt(local) : null;
    if (now == null ||
        !identical(now.kit, held.kit) ||
        now.identity != held.identity ||
        now.spine != held.spine ||
        now.entry.element != held.entry.element ||
        (now.screen - held.screen).distance > _stillSlop) {
      return;
    }
    _longPress(now.kit, now.spine, now.entry, InteractionKind.tap);
  }

  void _longPress(
    NoteLayoutKit kit,
    int spine,
    LinkEntry entry,
    InteractionKind via,
  ) {
    final shown = _shown;
    if (shown == null) return;
    final source = widget.source;
    final identity = source.identity;
    source.onLinkLongPress(
      kit,
      spine,
      entry,
      text: _linkLabel(shown.layout.input.document.tree, entry),
      anchorRect: () =>
          mounted && identical(_kit, kit) && widget.source.identity == identity
          ? _linkRect(entry)
          : null,
      via: via,
    );
  }

  /// A união das caixas de [entry] em todas as faixas do conteúdo na tela, nas
  /// coordenadas da vista; `null` se não há nenhuma.
  Rect? _linkRect(LinkEntry entry) {
    final layout = _shown?.layout;
    if (layout == null) return null;
    Rect? out;
    for (var i = 0; i < layout.pages.length; i++) {
      final box = _linkRectIn(layout, i, entry);
      if (box != null) out = out?.expandToInclude(box) ?? box;
    }
    return out;
  }

  /// A caixa de [entry] na faixa [strip], nas coordenadas da vista, ou `null`
  /// se ele não está nela.
  static Rect? _linkRectIn(FragmentLayout layout, int strip, LinkEntry entry) {
    final page = layout.pages[strip];
    final range = drawnRangeOf(page);
    if (range == null ||
        entry.subtreeEnd <= range.start.node ||
        entry.element > range.end.node) {
      return null;
    }
    return _boxOf(pageGeometryOf(page), layout, strip, entry);
  }

  static Rect? _boxOf(
    PageGeometry geometry,
    FragmentLayout layout,
    int strip,
    LinkEntry entry,
  ) {
    final rects = geometry.rectsFor(
      DocumentPosition(0, entry.element, 0),
      DocumentPosition(0, entry.subtreeEnd, 0),
    );
    return rects.isEmpty
        ? null
        : rects
              .reduce((a, b) => a.expandToInclude(b))
              .shift(Offset(0, layout.tops[strip] - layout.top));
  }

  // --------------------------------------------------------- semântica

  /// Os links das faixas montadas: rótulo, caixa (coordenadas do conteúdo) e
  /// ação. Os das outras o Flutter tiraria da semântica, por estarem fora do
  /// recorte de quem as esconde.
  /// Cada faixa é calculada uma vez: a vista se refaz a cada faixa que chega.
  List<Widget> _linkNodes(FragmentShown shown, Locale? locale) {
    final kit = _kit;
    if (kit == null) return const [];
    final links = kit.readings.peek(shown.layout.spine)?.links;
    if (links == null || links.entries.isEmpty) return const [];
    final of = (shown.layout, links, locale, _holdsLinks);
    if (_linkNodesOf != of) {
      _linkNodesOf = of;
      _stripLinks.clear();
    }
    return [
      for (final i in shown.snapshots.keys.toList()..sort())
        ..._stripLinks[i] ??= _linkNodesIn(kit, shown.layout, i, links, locale),
    ];
  }

  List<Widget> _linkNodesIn(
    NoteLayoutKit kit,
    FragmentLayout layout,
    int strip,
    ChapterLinks links,
    Locale? locale,
  ) {
    final page = layout.pages[strip];
    final range = drawnRangeOf(page);
    if (range == null) return const [];
    final spine = layout.spine;
    final tree = layout.input.document.tree;
    final geometry = pageGeometryOf(page);
    final out = <Widget>[];
    for (final entry in links.entries) {
      if (entry.subtreeEnd <= range.start.node ||
          entry.element > range.end.node) {
        continue;
      }
      FragmentView.debugLinkNodes++;
      final rect = _boxOf(geometry, layout, strip, entry);
      if (rect == null) continue;
      final label = _linkLabel(tree, entry);
      if (label.isEmpty) continue;
      out.add(
        Positioned.fromRect(
          rect: rect,
          child: Semantics(
            container: true,
            link: true,
            linkUrl: entry.kind == LinkKind.external ? entry.external : null,
            attributedLabel: attributedInLocale(label, locale),
            onTap: () {
              kit.session.reportInteraction(InteractionKind.accessibility);
              widget.source.onLink(kit, spine, entry);
            },
            onLongPress: _holdsLinks && kit.session.takesLink(entry)
                ? () => _longPress(
                    kit,
                    spine,
                    entry,
                    InteractionKind.accessibility,
                  )
                : null,
            child: const SizedBox.expand(),
          ),
        ),
      );
    }
    return out;
  }

  /// O texto do link; sem texto (só imagem), os `alt` das imagens dele.
  static String _linkLabel(DocumentTree tree, LinkEntry entry) {
    final text = textContentOf(tree, entry.element).trim();
    if (text.isNotEmpty) return text;
    final alts = <String>[];
    for (var n = entry.element + 1; n < entry.subtreeEnd; n++) {
      if (tree.kindOf(n) != NodeKind.element) continue;
      if (tree.localNameOf(n) != 'img') continue;
      final alt = tree.attribute(n, Namespaces.none, 'alt')?.trim();
      if (alt != null && alt.isNotEmpty) alts.add(alt);
    }
    return alts.join(' ');
  }

  // -------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final engine = _engine;
      if (widget.onlyVisible) {
        _screen = MediaQuery.maybeHeightOf(context);
      }
      _sync(constraints);
      final shown = _shown;
      final kit = _kit;
      final pictures = _pictures;
      if (shown == null || kit == null || pictures == null || engine == null) {
        final loading =
            kit != null &&
            (_loading || _gaveUp == null) &&
            !(_job?.failed ?? false);
        return widget.placeholder(loading);
      }
      final locale = localeOfLanguageTag(kit.bookLanguage);
      final layout = shown.layout;
      final (text, direction) = layout.semantics;
      return Semantics(
        container: true,
        explicitChildNodes: true,
        textDirection: direction,
        attributedLabel: attributedInLocale(text, locale),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            _LinkTapRecognizer:
                GestureRecognizerFactoryWithHandlers<_LinkTapRecognizer>(
                  () => _LinkTapRecognizer(debugOwner: this),
                  (recognizer) => recognizer
                    ..accepts = widget.consumeTaps
                        ? null
                        : ((local) => _linkAt(local) != null)
                    ..onTapUp = _onTapUp
                    ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                      context,
                    ),
                ),
            if (_holdsLinks)
              LinkLongPressRecognizer<_HeldLink>:
                  GestureRecognizerFactoryWithHandlers<
                    LinkLongPressRecognizer<_HeldLink>
                  >(
                    () => LinkLongPressRecognizer(
                      hitAt: _heldAt,
                      alone: true,
                      debugOwner: this,
                    ),
                    (recognizer) => recognizer.onHold = _onHold,
                  ),
          },
          child: SizedBox(
            width: layout.width,
            height: layout.height,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (widget.bookBackground)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Color(
                        shown.colors.pageBackground ??
                            shown.context.fallbackBackground,
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  top: -layout.top,
                  width: layout.width,
                  height: layout.extent,
                  child: ExcludeSemantics(
                    child: Stack(
                      children: [
                        for (final MapEntry(key: i, value: s)
                            in shown.snapshots.entries)
                          Positioned(
                            key: ValueKey(i),
                            left: 0,
                            top: layout.tops[i],
                            width: layout.width,
                            height: layout.heights[i],
                            child: GalleyPage(
                              snapshot: s,
                              pictures: pictures,
                              images: kit.images,
                              paint: shown.context,
                              language: kit.bookLanguage,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                ..._linkNodes(shown, locale),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// O toque da vista. Com [accepts], só entra na disputa se o dedo desceu onde
/// ele vale.
final class _LinkTapRecognizer extends TapGestureRecognizer {
  _LinkTapRecognizer({super.debugOwner});

  bool Function(Offset local)? accepts;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      (accepts?.call(event.localPosition) ?? true) &&
      super.isPointerAllowed(event);
}
