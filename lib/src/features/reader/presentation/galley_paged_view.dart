/// A vista paginada do leitor (SP6 §8.4; Task 18): uma página, ou o par do
/// lado a lado, com arraste, transições plugáveis ([PageTransition]),
/// toque nas bordas ([EdgeTapZones]) e `rtl`.
///
/// Tudo em `PageKey`: a vista na tela, a que sai e a que entra numa virada
/// são guardadas pela chave (capítulo, página local, geração), nunca pelo
/// número global — o ocioso terminando capítulos anteriores durante um
/// arraste muda os números, não as chaves. Quem decide a página na tela é a
/// `ReaderSession`; a vista só anima entre a que estava e a nova quando são
/// vizinhas e troca seco quando não são (salto, repaginação).
///
/// Acessibilidade (§8.10, Task 21): a vista é um nó com as ações
/// `scrollLeft`/`scrollRight` (trocadas em `rtl`), que viram a página com
/// origem `accessibility` e, depois da virada, anunciam o início do texto
/// da página nova. O arraste fica fora da semântica: as ações automáticas
/// dele virariam com origem `gesture`.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/galley_layout.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_taps.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/content_taps.dart';
import 'package:galley/src/features/reader/presentation/galley_controller.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/page_transition.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/selection/selection_gestures.dart';
import 'package:meta/meta.dart' show internal;

/// A mola da virada por arraste (a do `ScrollPhysics`).
final SpringDescription kPageTurnSpring = SpringDescription.withDampingRatio(
  mass: 0.5,
  stiffness: 100,
  ratio: 1.1,
);

/// Quanto o arraste anda, no máximo, na borda do livro (fração da largura).
const double kEdgeResistance = 0.15;

/// Quanto dura o assentamento na página mais próxima quando um toque pega
/// a virada no meio.
const Duration kSettleDuration = Duration(milliseconds: 150);

/// Uma virada na tela: a vista que sai, a que entra (vazia: borda do livro
/// ou vizinha sem snapshot — o arraste resiste e volta) e o sentido de
/// leitura.
final class _Turn {
  _Turn({
    required this.outgoing,
    required this.incoming,
    required this.forward,
    required this.completing,
    this.behind = const [],
  });

  final List<PageKey> outgoing;
  final List<PageKey> incoming;

  /// A vista do outro lado da [outgoing] (contra o sentido da virada),
  /// mostrada enquanto o progresso é negativo: o arremesso que pegou uma
  /// virada no meio e parte de um pouco antes da [outgoing].
  final List<PageKey> behind;

  /// Para a vista seguinte (em ordem de leitura).
  final bool forward;

  /// Termina na [incoming] (`false`: volta à [outgoing]).
  final bool completing;
}

/// As vistas montadas pela sessão: anterior, atual e seguinte.
typedef _Views = ({
  List<PageKey> previous,
  List<PageKey> view,
  List<PageKey> next,
});

const _Views _noViews = (previous: [], view: [], next: []);

/// A vista paginada (interna: o app usa o `GalleyReader`).
@internal
class GalleyPagedView extends StatefulWidget {
  /// Vista de [controller] em [size] (a área do leitor).
  const GalleyPagedView({
    super.key,
    required this.controller,
    required this.size,
    this.transition = PageTransitions.slide,
    this.edgeTaps,
    this.onTap,
    this.overlays = const [],
    this.turnDuration = const Duration(milliseconds: 280),
    this.selection,
    this.doubleTapTargets = const {},
    this.longPressTargets = const {},
    this.tableSemanticLabel,
  });

  /// O controller do leitor.
  final GalleyController controller;

  /// A área do leitor (já saneada: finita e ≥ 0).
  final Size size;

  /// Os gestos de seleção do leitor: a vista informa quando está numa
  /// virada (alças escondidas, long-press ignorado).
  final SelectionGestures? selection;

  /// A transição das viradas.
  final PageTransition transition;

  /// As zonas de toque nas bordas (`null`: desligadas).
  final EdgeTapZones? edgeTaps;

  /// Toque fora das zonas, na posição local.
  final ValueChanged<Offset>? onTap;

  /// Camadas do SP7.
  final List<PageOverlay> overlays;

  /// Duração da virada por toque ou pelo app.
  final Duration turnDuration;

  /// O que responde ao toque duplo.
  final Set<ActivationTarget> doubleTapTargets;

  /// O que responde ao toque longo.
  final Set<LongPressTarget> longPressTargets;

  /// O nome de uma tabela-alvo sem legenda, para o leitor de tela.
  final String? tableSemanticLabel;

  @override
  State<GalleyPagedView> createState() => _GalleyPagedViewState();
}

class _GalleyPagedViewState extends State<GalleyPagedView>
    with SingleTickerProviderStateMixin {
  late ReaderEngine _engine;
  PageStore? _pages;
  StreamSubscription<void>? _pagesSub;
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
  )..addListener(_onTick);

  /// A vista parada na tela (fora de uma virada, a que se vê).
  List<PageKey> _rest = const [];

  /// A virada em animação.
  _Turn? _turn;

  /// Conta as animações: a que terminou depois de superada é ignorada.
  int _animation = 0;

  /// Arraste em andamento: a vista arrastada e quanto andou (px, positivo
  /// = para a seguinte).
  bool _dragging = false;
  List<PageKey> _dragOut = const [];
  double _drag = 0;

  /// Ponteiros que tocaram no meio de uma virada: o toque deles não vai ao
  /// `onTap`. Numa zona de borda, anda uma vista a partir do destino da
  /// virada ([_stepFromTurn]); fora delas, assenta ([_settleNearest]).
  final Set<int> _settlePointers = {};

  /// O toque que vai terminar agora é de um ponteiro de [_settlePointers]
  /// (o `onPointerUp` vem antes do `onTapUp`).
  bool _swallowTap = false;

  /// O toque duplo nos alvos e o toque longo nos links. A borda de virar
  /// vence o alvo do duplo.
  late final ActivationTaps _activation = ActivationTaps(
    session: () => _session,
    targets: () => widget.doubleTapTargets,
    longPressTargets: () => widget.longPressTargets,
    moving: () => _turn != null || _dragging,
    mounted: () => mounted,
    blockedAt: (p) => _edgeStep(p) != 0,
  );

  /// Onde está a vista arrastada em relação à da sessão (−1, 0 ou 1, em
  /// ordem de leitura): fora de 0, só no arraste que pegou uma virada no
  /// meio e tem a vista mais próxima da tela como base.
  int _dragPos = 0;

  /// O arraste em curso pegou uma virada no meio: o sentido em que ela
  /// andava (1 = para a seguinte, −1 = para a anterior); 0 se não pegou.
  int _caughtDir = 0;

  /// A vista de trás da virada pega (`behind`) e onde ela fica em relação
  /// à da sessão: as vistas da sessão são só a anterior, a atual e a
  /// seguinte.
  ({int pos, List<PageKey> view})? _caughtBehind;

  /// Os sentidos (bit 0: para a seguinte; bit 1: para a anterior) cuja
  /// vizinha este arraste já pediu à sessão como urgente ([_urgeNeighbor]),
  /// na geração de layout [_urgedGeneration].
  int _urgedDirs = 0;
  int _urgedGeneration = -1;

  final Map<PageKey, GlobalKey> _boxes = {};

  /// A página virada por acessibilidade cujo anúncio espera o snapshot.
  PageKey? _announceKey;
  bool _geometryQueued = false;
  bool _changeQueued = false;

  /// Um aviso de repouso à sessão espera a microtarefa ([_notifySettled]).
  bool _settleQueued = false;

  ReaderSession? get _session => _engine.session;

  /// O idioma do app (`null` sem `Localizations`), o do bloco de aviso.
  Locale? _locale;

  /// O contexto de pintura das páginas, com os textos do bloco de aviso.
  PagePaintContext get _paint => _engine.paintContextFor(_locale);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _locale = Localizations.maybeLocaleOf(context);
  }

  bool get _rtl => _engine.direction == PageProgressionDirection.rtl;

  /// Viradas sem animação: só a instância de fábrica
  /// `identical(PageTransitions.none)` (uma transição do app que imite a
  /// troca seca anima a duração inteira) ou duração ≤ 0.
  bool get _instant =>
      identical(widget.transition, PageTransitions.none) ||
      widget.turnDuration <= Duration.zero;

  @override
  void initState() {
    super.initState();
    _listen(widget.controller);
    _sync();
  }

  @override
  void didUpdateWidget(GalleyPagedView old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      _unlisten(old.controller);
      _listen(widget.controller);
      _sync();
    }
  }

  @override
  void dispose() {
    // Fora da árvore: nada desta vista segue na tela para os ganchos.
    _session?.clearViewGeometry();
    final selection = widget.selection;
    if (selection != null && selection.viewMoving) {
      // Saiu no meio de uma virada: as alças não ficam escondidas por ela
      // (depois do quadro, fora da finalização da árvore). [_turn] não serve de
      // teste: a troca de modo a termina antes, no mesmo quadro, sem chegar ao
      // aviso de [_queueGeometry].
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => selection.viewMoving = false,
      );
    }
    _unlisten(widget.controller);
    _anim.dispose();
    super.dispose();
  }

  void _listen(GalleyController c) {
    _engine = readerEngineOf(c);
    c.addListener(_onChange);
    _engine.addListener(_onEngine);
    _subscribePages();
  }

  void _unlisten(GalleyController c) {
    c.removeListener(_onChange);
    _engine.removeListener(_onEngine);
    unawaited(_pagesSub?.cancel());
    _pagesSub = null;
    _pages = null;
  }

  void _subscribePages() {
    final pages = _engine.pages;
    if (identical(pages, _pages)) return;
    unawaited(_pagesSub?.cancel());
    _pages = pages;
    _pagesSub = pages?.changes.listen((_) => _onPages());
    // Outro livro (ou nenhum): as chaves da vista eram do anterior.
    _finish();
    _dragging = false;
    _dragOut = const [];
    _rest = const [];
    _boxes.clear();
    _announceKey = null;
    _shown = const [];
  }

  void _onEngine() {
    _subscribePages();
    _onChange();
  }

  /// Um snapshot da loja mudou: anuncia (a página virada por
  /// acessibilidade pode ter ficado pronta) e reconstrói só se o arraste ou
  /// a virada estão em curso (a vizinha que chega entra neles) ou se mudou
  /// o snapshot de uma página pintada no último `build`. Uma vizinha pronta
  /// com o leitor parado não pede quadro: só entra no `build` do gesto.
  void _onPages() {
    _announce();
    if (_dragging || _turn != null || _shownChanged()) _onChange();
  }

  /// Os snapshots das páginas pintadas no último `build`.
  List<(PageKey, PageSnapshot?)> _shown = const [];

  /// Alguma página pintada ganhou ou trocou de snapshot desde o último
  /// `build` (sem página pintada: sim).
  bool _shownChanged() {
    if (_shown.isEmpty) return true;
    final pages = _pages;
    for (final (k, snapshot) in _shown) {
      if (!identical(pages?.snapshotOf(k), snapshot)) return true;
    }
    return false;
  }

  /// Estado, partes ou snapshots mudaram: confere a vista e reconstrói (no
  /// meio do `build` de outro widget, depois do quadro).
  void _onChange() {
    if (!mounted) return;
    _announce();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_changeQueued) return;
      _changeQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _changeQueued = false;
        _onChange();
      });
      return;
    }
    setState(_sync);
  }

  /// O lado da virada montado no último `build` (`true`: o da `behind`,
  /// progresso negativo). Um tick que não troca de lado só recompõe a
  /// transição ([AnimatedBuilder] no `build`); a geometria vai à sessão a
  /// cada quadro.
  bool? _builtBack;

  void _onTick() {
    if (!mounted) return;
    final turn = _turn;
    if (turn == null || (_anim.value < 0) != _builtBack) {
      setState(() {});
    } else {
      _queueGeometry();
    }
  }

  // ------------------------------------------------------------ vistas

  _Views _views() {
    final session = _session;
    final current = session?.currentPage;
    if (session == null || current == null) return _noViews;
    final mounted = session.mountedPages;
    final i = mounted.indexOf(current);
    if (i < 0) return (previous: const [], view: [current], next: const []);
    final cv = session.currentView;
    final count = math.max(
      1,
      (cv.left == null ? 0 : 1) + (cv.right == null ? 0 : 1),
    );
    final end = math.min(mounted.length, i + count);
    return (
      previous: mounted.sublist(0, i),
      view: mounted.sublist(i, end),
      next: mounted.sublist(end),
    );
  }

  /// Confere a vista ([_syncView]) e, se ela ficou em repouso, avisa a
  /// sessão ([_notifySettled]). Todo caminho de [_syncView] passa aqui:
  /// o fim de uma virada animada (`_settled`), a troca seca e a vista já
  /// igual à da sessão.
  void _sync() {
    _syncView();
    _notifySettled();
  }

  /// Confere a vista parada com a página na tela da sessão: igual, nada;
  /// vizinha, anima a virada; outra (salto, repaginação), troca seco.
  /// Durante o arraste, nada troca (a página arrastada fica).
  void _syncView() {
    // Durante o arraste, nada troca nem anima por baixo do dedo (a página
    // arrastada é a `_dragOut`; uma virada do app é vista ao soltar).
    if (_dragging) return;
    final session = _session;
    if (session == null) {
      _finish();
      _rest = const [];
      return;
    }
    final views = _views();
    final view = views.view;
    final turn = _turn;
    if (turn != null) {
      // A virada em curso já mira nesta vista.
      if (turn.completing &&
          view.isNotEmpty &&
          turn.incoming.isNotEmpty &&
          view.first == turn.incoming.first) {
        return;
      }
      if (!turn.completing &&
          view.isNotEmpty &&
          view.first == turn.outgoing.first) {
        return;
      }
      _finish();
    }
    if (view.isEmpty) {
      // Abrindo ou livro sem páginas: o que estava fica (ou o fundo).
      if (session.currentPage == null && session.state.status is ReaderReady) {
        _rest = const [];
      }
      return;
    }
    if (_rest.isEmpty || _rest.first == view.first) {
      _rest = view;
      return;
    }
    final from = _rest;
    final forward =
        views.previous.isNotEmpty && views.previous.first == from.first;
    final backward = views.next.isNotEmpty && views.next.first == from.first;
    if ((!forward && !backward) || _instant) {
      _rest = view;
      return;
    }
    _turn = _Turn(
      outgoing: from,
      incoming: view,
      forward: forward,
      completing: true,
    );
    _rest = view;
    _anim.value = 0;
    final token = ++_animation;
    unawaited(
      _anim
          .animateTo(1, duration: widget.turnDuration, curve: Curves.easeOut)
          .then((_) => _settled(token)),
    );
  }

  bool get _atRest => !_dragging && _turn == null && _rest.isNotEmpty;

  /// A vista em repouso (sem arraste, sem virada, com página) avisa a
  /// sessão, que emite `PositionSettled` se a âncora mudou por um
  /// movimento (o dedup é dela). Numa microtarefa: o `_sync` pode rodar
  /// dentro do `_publish` da sessão (o aviso da geração nova vem antes do
  /// estado novo), e o progresso do evento tem de ser o publicado. Na
  /// microtarefa, confere de novo o repouso e a sessão do momento.
  void _notifySettled() {
    if (!_atRest || _settleQueued) return;
    _settleQueued = true;
    scheduleMicrotask(() {
      _settleQueued = false;
      if (!mounted || !_atRest) return;
      _session
        ?..viewSettled()
        ..reportRest(atRest: true, endVisible: true);
    });
  }

  /// Termina a virada em curso na hora (outra troca ou outro arraste).
  void _finish() {
    final turn = _turn;
    if (turn == null) return;
    _animation++;
    _anim.stop();
    _turn = null;
    _rest = turn.completing ? turn.incoming : turn.outgoing;
  }

  void _settled(int token) {
    if (!mounted || token != _animation) return;
    setState(() {
      _finish();
      _sync();
    });
  }

  // ------------------------------------------------------------ gestos

  ReaderSession? _interact(InteractionKind kind) {
    final session = _session;
    session?.reportInteraction(kind);
    return session;
  }

  // ------------------------------------------------------ acessibilidade

  /// As ações de virar: `scrollLeft` avança e `scrollRight` volta; em
  /// `rtl`, o contrário. Só a borda conhecida do livro
  /// (`ReaderState.isFirstPage`/`isLastPage`) tira a ação; uma vizinha
  /// ainda não montada não (o `turn` espera por ela).
  ({VoidCallback? left, VoidCallback? right}) _semanticsActions() {
    final session = _session;
    if (session == null || session.currentPage == null) {
      return (left: null, right: null);
    }
    final state = session.state;
    final VoidCallback? next = state.isLastPage
        ? null
        : () => _accessibilityTurn(1);
    final VoidCallback? previous = state.isFirstPage
        ? null
        : () => _accessibilityTurn(-1);
    return _rtl ? (left: previous, right: next) : (left: next, right: previous);
  }

  /// Vira [delta] vistas por acessibilidade e, se virou, anuncia a página
  /// nova.
  void _accessibilityTurn(int delta) {
    final session = _interact(InteractionKind.accessibility);
    if (session == null) return;
    unawaited(
      session.turn(delta, PageChangeOrigin.accessibility).then((changed) {
        if (!changed || !mounted || !identical(session, _session)) return;
        _announceKey = session.currentPage;
        _announce();
      }),
    );
  }

  /// Anuncia o início do texto da página [_announceKey] quando o snapshot
  /// dela está pronto (senão espera a próxima mudança da loja); outra
  /// página na tela antes disso cancela o anúncio.
  void _announce() {
    final key = _announceKey;
    if (key == null || !mounted) return;
    if (_session?.currentPage != key) {
      _announceKey = null;
      return;
    }
    final snapshot = _pages?.snapshotOf(key);
    if (snapshot == null) return;
    _announceKey = null;
    try {
      final data = pageSemanticsDataOf(snapshot.content, notice: _paint);
      final text = data?.head() ?? '';
      if (data == null || text.isEmpty) return;
      final direction = switch (_engine.direction) {
        PageProgressionDirection.rtl => TextDirection.rtl,
        PageProgressionDirection.ltr => TextDirection.ltr,
        PageProgressionDirection.unspecified => data.textDirection,
      };
      unawaited(
        SemanticsService.sendAnnouncement(View.of(context), text, direction),
      );
    } on Object {
      // O anúncio é só um aviso: falhar não derruba a vista.
    }
  }

  /// Um dedo no meio de uma virada a para na hora (sem esperar o
  /// `kPressTimeout` do toque) e o toque dele fica marcado. O que ela vira
  /// depende do que o dedo faz: solto sem arrastar numa zona de borda, anda
  /// uma vista a partir do destino ([_stepFromTurn]); solto fora delas (ou
  /// com seleção ativa, que o toque só limpa), assenta na vista mais
  /// próxima ([_settleNearest]); arrastado, o arraste a pega
  /// ([_onDragStart]).
  void _onPointerDown(PointerDownEvent event) {
    if (_turn == null || _dragging) return;
    _settlePointers.add(event.pointer);
    _animation++;
    _anim.stop();
  }

  void _onPointerUp(PointerUpEvent event) {
    _swallowTap = _settlePointers.remove(event.pointer);
    // Antes do `onTapUp` e do fim do arraste: um arraste solta pelo
    // `_release`.
    if (!_swallowTap || _dragging) return;
    final session = _session;
    final step = _edgeStep(event.localPosition);
    if (step != 0 && session != null && !session.selection.isActive) {
      setState(() => _stepFromTurn(step));
    } else {
      setState(_settleNearest);
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (_settlePointers.remove(event.pointer) && !_dragging) {
      setState(_settleNearest);
    }
  }

  /// O progresso da virada em curso, finito, em `[-1, 1]` (negativo: do
  /// lado da `behind`).
  double get _progress {
    final v = _anim.value;
    return v.isFinite ? v.clamp(-1.0, 1.0) : 0.0;
  }

  /// Para a virada em curso e a volta para a vista mais próxima (a que
  /// entra com metade ou mais andada, senão a que sai), sem animar. A
  /// sessão acompanha (`PageChanged(gesture)`) só quando a página atual
  /// muda: a virada que completava e volta, ou a que voltava e completa.
  /// Devolve a virada redirecionada (`null`: sem virada).
  _Turn? _retarget() {
    final turn = _turn;
    if (turn == null) return null;
    final toIncoming = _progress >= 0.5 && turn.incoming.isNotEmpty;
    final dir = turn.forward ? 1 : -1;
    _animation++;
    _anim.stop();
    final settle = toIncoming == turn.completing
        ? turn
        : _Turn(
            outgoing: turn.outgoing,
            incoming: turn.incoming,
            behind: turn.behind,
            forward: turn.forward,
            completing: toIncoming,
          );
    // A virada nova antes da sessão: o `_sync` da mudança já a encontra.
    _turn = settle;
    _rest = toIncoming ? turn.incoming : turn.outgoing;
    final session = _session;
    if (session != null && toIncoming != turn.completing) {
      unawaited(
        session.turn(toIncoming ? dir : -dir, PageChangeOrigin.gesture),
      );
    }
    return identical(_turn, settle) ? settle : null;
  }

  /// Para a virada em curso e anima até a vista mais próxima
  /// ([_retarget]) em [kSettleDuration].
  void _settleNearest() {
    final p = _progress;
    final settle = _retarget();
    if (settle == null) return;
    final token = ++_animation;
    _anim.value = p;
    unawaited(
      _anim
          .animateTo(
            settle.completing ? 1 : 0,
            duration: kSettleDuration,
            curve: Curves.easeOut,
          )
          .then((_) => _settled(token)),
    );
  }

  /// O passo de um toque em [p] nas zonas de borda: 1 avança, −1 volta
  /// (esquerda volta e direita avança; em `rtl`, o contrário); 0 fora
  /// delas ou sem zonas.
  int _edgeStep(Offset p) {
    final zones = widget.edgeTaps;
    final width = widget.size.width;
    if (zones == null || !(width > 0)) return 0;
    final f = zones.fraction.isFinite ? zones.fraction.clamp(0.0, 0.5) : 0.0;
    final band = f * width;
    final left = p.dx < band;
    final right = p.dx > width - band;
    if (!left && !right) return 0;
    return right != _rtl ? 1 : -1;
  }

  /// Toque de borda no meio de uma virada (parada pelo `onPointerDown`):
  /// anda [step] vistas a partir do destino dela, como o arremesso no
  /// mesmo sentido (spec §8.2f, decisão do usuário). A sessão já está no
  /// destino (ou a caminho), e o `turn` soma aos pedidos pendentes: toques
  /// rápidos acumulam.
  ///
  /// - Para a outra vista da virada (o passo que a desfaz, ou o que
  ///   completa uma que voltava): a mesma virada, redirecionada, anima de
  ///   onde parou.
  /// - Senão: a virada termina no destino e o `_sync` da mudança anima a
  ///   seguinte.
  void _stepFromTurn(int step) {
    final turn = _turn;
    final session = _session;
    if (turn == null || session == null) return;
    final dir = turn.forward ? 1 : -1;
    final reverse =
        turn.incoming.isNotEmpty &&
        (turn.completing ? step == -dir : step == dir) &&
        !_instant;
    if (reverse) {
      final p = _progress;
      final redirected = _Turn(
        outgoing: turn.outgoing,
        incoming: turn.incoming,
        behind: turn.behind,
        forward: turn.forward,
        completing: !turn.completing,
      );
      // A virada nova antes da sessão: o `_sync` da mudança já a encontra.
      _turn = redirected;
      _rest = redirected.completing ? turn.incoming : turn.outgoing;
      final token = ++_animation;
      _anim.value = p;
      unawaited(
        _anim
            .animateTo(
              redirected.completing ? 1 : 0,
              duration: widget.turnDuration,
              curve: Curves.easeOut,
            )
            .then((_) => _settled(token)),
      );
    } else {
      _finish();
    }
    unawaited(session.turn(step, PageChangeOrigin.gesture));
  }

  void _onTapUp(TapUpDetails details) => _activation.route(
    details.localPosition,
    deliver: ({required waited}) => _tap(details.localPosition, waited: waited),
  );

  /// O toque simples em [p]. O que esperou pelo segundo ([waited]) não pegou
  /// virada nenhuma, e [_swallowTap] já é de outro ponteiro.
  void _tap(Offset p, {required bool waited}) {
    if (_swallowTap && !waited) {
      // O toque pegou uma virada (assentou ou andou a partir dela): não
      // vira outra nem vai ao app; com seleção ativa, também a limpa
      // (ruling F22, spec §8.4).
      _swallowTap = false;
      final session = _interact(InteractionKind.tap);
      if (session != null) clearActiveSelection(session);
      return;
    }
    final session = _interact(InteractionKind.tap);
    // Seleção ativa, link/nota e marcação ficam com o toque antes das
    // bordas e do app (spec §8.4).
    if (session != null && readerContentTaps(session).handle(p)) return;
    final step = _edgeStep(p);
    if (step != 0 && session != null) {
      unawaited(session.turn(step, PageChangeOrigin.gesture));
      return;
    }
    widget.onTap?.call(p);
  }

  void _onDragStart(DragStartDetails details) {
    final session = _interact(InteractionKind.drag);
    final width = widget.size.width;
    _dragPos = 0;
    _caughtDir = 0;
    _caughtBehind = null;
    _urgedDirs = 0;
    final turn = _turn;
    if (turn != null &&
        session != null &&
        width > 0 &&
        turn.outgoing.isNotEmpty) {
      // No meio de uma virada: o arraste pega a página de onde ela está,
      // com a vista mais próxima na tela como a arrastada. A sessão fica
      // onde está (no destino da virada) até a soltura decidir.
      final q = _progress;
      final dir = turn.forward ? 1 : -1;
      final near = q >= 0.5 && turn.incoming.isNotEmpty;
      // A sessão está na que entra se a virada completava; senão, na que
      // sai.
      final outPos = turn.completing ? -dir : 0;
      final double advance;
      if (near) {
        advance = (q - 1) * dir;
      } else if (turn.incoming.isEmpty) {
        // Na resistência, o progresso é o resistido: o arraste parte da
        // distância que o produz.
        advance =
            _atanh(math.min(math.max(q, 0) / kEdgeResistance, 0.999)) * dir;
      } else {
        advance = q * dir;
      }
      final base = near ? turn.incoming : turn.outgoing;
      setState(() {
        _animation++;
        _anim.stop();
        _turn = null;
        _rest = base;
        _dragging = true;
        _dragOut = base;
        _dragPos = near ? outPos + dir : outPos;
        _caughtDir = turn.completing ? dir : -dir;
        _caughtBehind = turn.behind.isEmpty
            ? null
            : (pos: outPos - dir, view: turn.behind);
        _drag = advance * width;
      });
      return;
    }
    setState(() {
      _finish();
      _sync();
      _finish();
      _dragging = _rest.isNotEmpty && _session != null;
      _dragOut = _rest;
      _drag = 0;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final dx = details.delta.dx;
    if (!dx.isFinite) return;
    setState(() => _drag += _rtl ? dx : -dx);
    _urgeNeighbor();
  }

  /// A vizinha no sentido do arraste ainda sem snapshot passa a ser
  /// montada como urgente (uma vez por sentido em cada arraste): no fundo
  /// ela pode ainda não ter ficado pronta (#53; reserva desde a Task 3.1).
  /// Só as vizinhas da sessão (−1 e 1); no arraste que pegou uma virada, a
  /// outra ponta já é a página da sessão ou fica fora delas.
  void _urgeNeighbor() {
    final session = _session;
    if (_drag == 0 || session == null) return;
    // Reconfigurou no meio do arraste: as vizinhas são outras.
    if (session.generation != _urgedGeneration) {
      _urgedGeneration = session.generation;
      _urgedDirs = 0;
    }
    final forward = _drag > 0;
    final bit = forward ? 1 : 2;
    if (_urgedDirs & bit != 0) return;
    final target = _dragPos + (forward ? 1 : -1);
    // Vizinha ainda desconhecida (capítulo por vir, reconfigurando): o bit
    // fica livre e o próximo movimento tenta de novo.
    if ((target != 1 && target != -1) ||
        session.urgeNeighbor(forward: target > 0)) {
      _urgedDirs |= bit;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.velocity.pixelsPerSecond.dx;
    _release(_rtl ? vx : -vx);
  }

  void _onDragCancel() => _release(0);

  /// Solta o arraste com velocidade [velocity] (px/s, positiva = para a
  /// seguinte): completa com um arremesso no sentido do arraste ou com
  /// metade andada; senão volta. Na borda do livro (ou vizinha sem
  /// snapshot), sempre volta.
  ///
  /// O arraste que pegou uma virada no meio:
  /// - arremessado no sentido da virada, anda uma vista a partir do
  ///   destino dela (a virada já foi comandada), qualquer que seja o
  ///   progresso;
  /// - arremessado no sentido contrário, anda uma vista a partir da mais
  ///   próxima (a arrastada) — também quando ela ainda está um pouco atrás
  ///   (contra o deslocamento);
  /// - solto sem velocidade, fica na mais próxima, como qualquer arraste.
  ///
  /// A virada pode partir de progresso negativo (a vista de trás à
  /// mostra): passa pela de partida sem salto.
  void _release(double velocity) {
    if (!_dragging) return;
    final width = widget.size.width;
    final drag = _drag;
    final out = _dragOut;
    final dragPos = _dragPos;
    final caughtDir = _caughtDir;
    _dragging = false;
    _dragOut = const [];
    _drag = 0;
    _dragPos = 0;
    _caughtDir = 0;
    if (width <= 0 || out.isEmpty || (drag == 0 && dragPos == 0)) {
      _caughtBehind = null;
      setState(_sync);
      return;
    }
    final v = velocity.isFinite ? velocity : 0.0;
    final fling = v.abs() >= kMinFlingVelocity;
    final f = v > 0 ? 1 : -1;
    final advance = drag / width;
    var pos = dragPos;
    if (pos != 0 && !(fling && f == caughtDir)) {
      // A base é a mais próxima, não o destino da virada pega: a sessão
      // vai para ela antes (a página atual muda), e as vizinhas passam a
      // ser as dela.
      unawaited(_session?.turn(pos, PageChangeOrigin.gesture));
      if (_viewAt(0)?.first == out.first) pos = 0;
    }

    _Turn? turn;
    var start = 0.0;
    var delta = 0;

    if (caughtDir != 0 && fling && f == caughtDir) {
      // No sentido da virada pega: a partir do destino (o da sessão).
      final dest = _viewAt(0);
      final ahead = dest == null ? null : _neighborOf(dest, 0, forward: f > 0);
      if (dest != null && ahead != null) {
        turn = _Turn(
          outgoing: dest,
          incoming: ahead,
          behind: _viewAt(-f) ?? const [],
          forward: f > 0,
          completing: true,
        );
        // O quanto o destino já andou: o da arrastada menos a distância
        // entre as duas.
        start = math.min(1.0, (advance + pos) * f);
        delta = f;
      }
    }
    if (turn == null) {
      final forward = drag > 0;
      final distance = drag.abs() / width;
      final incoming = drag == 0
          ? null
          : _neighborOf(out, pos, forward: forward);
      final ahead = caughtDir != 0 && fling && (f > 0) != forward
          ? _neighborOf(out, pos, forward: f > 0)
          : null;
      if (ahead != null) {
        // Contra o deslocamento: a vista seguinte à arrastada, no sentido
        // do arremesso, partindo de um pouco antes dela.
        turn = _Turn(
          outgoing: out,
          incoming: ahead,
          behind: incoming ?? const [],
          forward: f > 0,
          completing: true,
        );
        start = -(incoming == null
            ? _resisted(distance)
            : math.min(1.0, distance));
        delta = pos + f;
      } else if (incoming == null) {
        turn = _Turn(
          outgoing: out,
          incoming: const [],
          forward: forward,
          completing: false,
        );
        start = _resisted(distance);
        delta = pos;
      } else {
        final complete = fling ? (v > 0) == forward : distance >= 0.5;
        turn = _Turn(
          outgoing: out,
          incoming: incoming,
          forward: forward,
          completing: complete,
        );
        start = math.min(1.0, distance);
        delta = complete ? pos + (forward ? 1 : -1) : pos;
      }
    }
    _caughtBehind = null;
    final settled = turn;
    setState(() {
      _turn = settled;
      _rest = settled.completing ? settled.incoming : settled.outgoing;
    });
    // A sessão vai para onde a virada termina (um só `PageChanged`).
    if (delta != 0) {
      unawaited(_session?.turn(delta, PageChangeOrigin.gesture));
    }
    if (!mounted || !identical(_turn, settled)) return;
    if (_instant) {
      setState(() {
        _finish();
        _sync();
      });
      return;
    }
    final token = ++_animation;
    final simulation = SpringSimulation(
      kPageTurnSpring,
      start,
      settled.completing ? 1 : 0,
      (settled.forward ? v : -v) / width,
    );
    _anim.value = start;
    unawaited(_anim.animateWith(simulation).then((_) => _settled(token)));
  }

  /// A vista em [pos] em relação à da sessão (−1 a anterior, 0 a atual, 1
  /// a seguinte; ou a de trás da virada pega); `null` se não há.
  List<PageKey>? _viewAt(int pos) {
    final views = _views();
    final view = switch (pos) {
      -1 => views.previous,
      0 => views.view,
      1 => views.next,
      _ => const <PageKey>[],
    };
    if (view.isNotEmpty) return view;
    final behind = _caughtBehind;
    return behind != null && behind.pos == pos ? behind.view : null;
  }

  /// A vista vizinha de [out] (em [pos] em relação à da sessão) no sentido
  /// dado, se [out] ainda está lá e todas as páginas da vizinha já têm
  /// snapshot; senão `null` (resiste).
  List<PageKey>? _neighborOf(
    List<PageKey> out,
    int pos, {
    required bool forward,
  }) {
    final pages = _pages;
    if (pages == null || out.isEmpty) return null;
    final at = _viewAt(pos);
    if (at == null || at.first != out.first) return null;
    final neighbor = _viewAt(pos + (forward ? 1 : -1));
    if (neighbor == null) return null;
    for (final k in neighbor) {
      if (pages.snapshotOf(k) == null) return null;
    }
    return neighbor;
  }

  static double _resisted(double distance) => kEdgeResistance * _tanh(distance);

  static double _atanh(double x) => 0.5 * math.log((1 + x) / (1 - x));

  static double _tanh(double x) {
    final e = math.exp(-2 * x.abs());
    final t = (1 - e) / (1 + e);
    return x < 0 ? -t : t;
  }

  // ------------------------------------------------------------ montagem

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    // A configuração da vista na tela (a da geração mostrada): numa troca
    // de modo ou de margens, a página antiga fica inteira, no slot dela,
    // até a nova ficar pronta (§8.14.4).
    final layout =
        _engine.shownLayoutConfig ??
        layoutConfigOf(widget.controller.layout, size.width, size.height);
    final spread = layout.mode == ReadingMode.spread;
    final used = <PageKey>{};
    Widget view(List<PageKey> keys) =>
        _view(keys, size: size, layout: layout, spread: spread, used: used);

    // A moldura (fundo, vão, lado vazio, entrada na resistência) tem o tema
    // da vista mostrada — o do snapshot dela, não o do engine: numa troca
    // de tema, a página fica com a geração antiga até a nova ficar pronta
    // e a moldura acompanha.
    final List<PageKey> shown;
    Widget content;
    if (_dragging && _dragOut.isNotEmpty) {
      final forward = _drag >= 0;
      final width = size.width;
      final distance = width > 0 ? _drag.abs() / width : 0.0;
      final incoming = _drag == 0
          ? null
          : _neighborOf(_dragOut, _dragPos, forward: forward);
      shown = _dragOut;
      content = _compose(
        outgoing: view(_dragOut),
        incoming: incoming == null
            ? ColoredBox(color: _backgroundOf(_dragOut))
            : view(incoming),
        forward: forward,
        progress: incoming == null
            ? _resisted(distance)
            : math.min(1.0, distance),
      );
    } else if (_turn case final turn?) {
      shown = turn.outgoing;
      // Progresso negativo: a que sai ainda do lado da `behind` (o
      // arremesso pego no meio, antes de passar pela base).
      final back = _anim.value < 0;
      _builtBack = back;
      final other = back ? turn.behind : turn.incoming;
      final outgoing = view(turn.outgoing);
      final incoming = other.isEmpty
          ? ColoredBox(color: _backgroundOf(turn.outgoing))
          : view(other);
      final forward = back ? !turn.forward : turn.forward;
      content = AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          final value = _anim.value;
          return _compose(
            outgoing: outgoing,
            incoming: incoming,
            forward: forward,
            progress: back ? -value : value,
          );
        },
      );
    } else {
      shown = _rest;
      content = view(_rest);
    }
    _boxes.removeWhere((k, _) => !used.contains(k));
    _shown = [for (final k in used) (k, _pages?.snapshotOf(k))];
    _queueGeometry();

    final actions = _semanticsActions();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      onScrollLeft: actions.left,
      onScrollRight: actions.right,
      child: _gestures(size, shown, content),
    );
  }

  Widget _gestures(Size size, List<PageKey> shown, Widget content) {
    return Listener(
      onPointerDown: _onPointerDown,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: _detector(size, shown, content),
    );
  }

  Widget _detector(Size size, List<PageKey> shown, Widget content) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Sem `scrollLeft`/`scrollRight` automáticos (viraria um
      // `PageChanged(gesture)`): as ações de acessibilidade, com a origem
      // certa, são as do `Semantics` acima.
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onTapUp: _onTapUp,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: _activation.detector(
        child: ClipRect(
          child: ColoredBox(
            color: _backgroundOf(shown),
            child: SizedBox.fromSize(size: size, child: content),
          ),
        ),
      ),
    );
  }

  Widget _compose({
    required Widget outgoing,
    required Widget incoming,
    required bool forward,
    required double progress,
  }) {
    // Direção na tela: em `rtl`, a seguinte é para trás.
    final direction = forward != _rtl
        ? PageTurnDirection.forward
        : PageTurnDirection.backward;
    final p = progress.isFinite ? progress.clamp(0.0, 1.0) : 0.0;
    return widget.transition.build(
      context,
      outgoing: outgoing,
      incoming: incoming,
      direction: direction,
      progress: p,
    );
  }

  /// Uma vista: a página na área toda, ou o par lado a lado (a que abre à
  /// esquerda; à direita em `rtl`) com o fundo no lado vazio.
  Widget _view(
    List<PageKey> keys, {
    required Size size,
    required LayoutConfig layout,
    required bool spread,
    required Set<PageKey> used,
  }) {
    final background = _backgroundOf(keys);
    if (keys.isEmpty) return ColoredBox(color: background);
    if (!spread) {
      return _page(keys.first, size, background, used);
    }
    final pageSize = Size(math.min(layout.pageWidth, size.width), size.height);
    final gap = math.max(0.0, size.width - 2 * pageSize.width);
    final open = keys.first;
    final close = keys.length > 1 ? keys[1] : null;
    final (left, right) = _rtl ? (close, open) : (open, close);
    // A ordem de leitura é a do par (a que abre primeiro), não a da tela:
    // em `rtl`, a que abre está à direita.
    Widget side(PageKey? k) => k == null
        ? SizedBox.fromSize(
            size: pageSize,
            child: ColoredBox(color: background),
          )
        : Semantics(
            container: true,
            sortKey: OrdinalSortKey(k == open ? 0 : 1),
            child: _page(k, pageSize, background, used),
          );
    return Row(
      // Lados físicos (o `rtl` do livro já trocou o par acima).
      textDirection: TextDirection.ltr,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        side(left),
        SizedBox(width: gap),
        side(right),
      ],
    );
  }

  /// Uma página na caixa [slot]: o `Picture` é desenhado sem escala, na
  /// caixa do tamanho da página (o do snapshot; numa repaginação, a antiga
  /// fica até a nova, recortada ou com o fundo em volta).
  /// O fundo do tema da vista [keys]: o do contexto do snapshot da que
  /// abre (a geração de cor mostrada); sem ele, o do engine.
  Color _backgroundOf(List<PageKey> keys) {
    final snapshot = keys.isEmpty ? null : _pages?.snapshotOf(keys.first);
    return Color(
      (snapshot?.paintContext ?? _engine.paintContext).fallbackBackground,
    );
  }

  Widget _page(PageKey key, Size slot, Color background, Set<PageKey> used) {
    final pages = _pages;
    final pictures = _engine.pictures;
    final images = _engine.images;
    if (pages == null || pictures == null || images == null) {
      return SizedBox.fromSize(
        size: slot,
        child: ColoredBox(color: background),
      );
    }
    final snapshot = pages.snapshotOf(key);
    final pageSize = snapshot?.pageSize ?? slot;
    final own = snapshot?.paintContext;
    final fill = own == null ? background : Color(own.fallbackBackground);
    // Uma chave global por página (a página que entra vira a parada sem
    // recriar o RenderObject); nunca duas vezes no mesmo quadro.
    final box = used.add(key) ? _boxes.putIfAbsent(key, GlobalKey.new) : null;
    return SizedBox.fromSize(
      size: slot,
      child: ClipRect(
        child: ColoredBox(
          color: fill,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: pageSize.width,
            maxWidth: pageSize.width,
            minHeight: pageSize.height,
            maxHeight: pageSize.height,
            child: RepaintBoundary(
              key: box,
              child: GalleyPage(
                snapshot: snapshot,
                pictures: pictures,
                images: images,
                paint: _paint,
                overlays: widget.overlays,
                marks: _engine.session?.marks,
                language: _engine.bookLanguage,
                links: _engine.session?.linkSemantics,
                activation: _activation.semantics(
                  label: widget.tableSemanticLabel,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ geometria

  /// Depois do quadro, registra na sessão onde cada página está na área do
  /// leitor (a cada layout e a cada quadro de animação).
  void _queueGeometry() {
    if (_geometryQueued) return;
    _geometryQueued = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _geometryQueued = false;
      if (!mounted) return;
      // Antes da geometria: quem a ouve (a alça segura) sabe se a vista
      // ainda está virando.
      widget.selection?.viewMoving = _dragging || _turn != null;
      final session = _session;
      final root = context.findRenderObject();
      if (session == null || root is! RenderBox || !root.attached) return;
      final out = <(PageKey, Rect)>[];
      for (final MapEntry(:key, :value) in _boxes.entries) {
        final box = value.currentContext?.findRenderObject();
        if (box is! RenderBox || !box.attached || !box.hasSize) continue;
        try {
          final rect = MatrixUtils.transformRect(
            box.getTransformTo(root),
            Offset.zero & box.size,
          );
          out.add((key, rect));
        } on Object {
          // Fora da árvore no meio de uma troca: fica de fora.
        }
      }
      session.setViewGeometry(out);
    });
  }
}
