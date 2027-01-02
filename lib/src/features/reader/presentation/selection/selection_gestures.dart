/// Os gestos de seleção do leitor (SP7 7a, spec §8.3): long-press na
/// palavra, arraste das alças e a travessia de páginas pela alça.
///
/// - **Long-press:** seleciona a palavra sob o dedo
///   (`ReaderSession.selectWordAt`); segurar e arrastar estende a partir
///   dela (`isAdjusting` até soltar); soltar mostra as alças. Sem palavra
///   (margem, entre as páginas do lado a lado, imagem sem caixa) ou com a
///   vista virando, nada acontece.
/// - **Alças:** cada uma arrasta a sua ponta; a outra fica. Passar uma além
///   da outra troca os papéis (o par é ordenado). A posição seguida é a do
///   cursor (o dedo mais o deslocamento do agarre); as bordas contam pelo
///   dedo (a alça).
/// - **Travessia, só dentro do capítulo:** na paginada, a alça parada a
///   menos de [kHandleEdgeBand] px da borda lateral por [kHandleEdgeDwell]
///   vira a página (origem `gesture`) e continua na nova; na última (na
///   primeira) página do capítulo não vira e a ponta vai ao fim (ao
///   início) do capítulo. No lado a lado as duas páginas são uma área só.
///   Na rolagem, a alça a menos de [kAutoScrollZone] px do topo ou do fim
///   rola sozinha a `1500 × (1 − d / 48)` px/s e para na fronteira do
///   capítulo.
///
/// Cada gesto que seleciona emite `ReaderInteraction(select)`.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/reader_engine.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:meta/meta.dart' show internal, visibleForTesting;

/// Distância (px) da borda lateral em que a alça segura vira a página.
const double kHandleEdgeBand = 24;

/// Quanto a alça fica na faixa da borda antes de a página virar.
const Duration kHandleEdgeDwell = Duration(milliseconds: 500);

/// De quanto em quanto tempo a alça na borda tenta de novo a virada que não
/// pôde acontecer no fim de [kHandleEdgeDwell].
const Duration kHandleEdgeRetry = Duration(milliseconds: 50);

/// Distância (px) do topo ou do fim da área em que a alça faz rolar.
const double kAutoScrollZone = 48;

/// Velocidade da autorrolagem com a alça na borda (px/s).
const double kAutoScrollMaxSpeed = 1500;

/// Um arraste de alça em curso.
final class _HandleDrag {
  _HandleDrag({
    required this.session,
    required this.fixed,
    required this.moving,
    required this.delta,
    required this.point,
  });

  /// A sessão da seleção arrastada.
  final ReaderSession session;

  /// A ponta que fica.
  final DocumentPosition fixed;

  /// A ponta arrastada.
  DocumentPosition moving;

  /// Do dedo ao cursor da alça (no agarre).
  final ui.Offset delta;

  /// O cursor da alça, na área do leitor (o ponto da posição seguida).
  ui.Offset point;

  /// O dedo (a alça), na área do leitor: é ele que chega às bordas.
  ui.Offset get finger => point - delta;
}

/// Os gestos de seleção de um `GalleyReader`, com o estado que as alças e
/// as vistas leem.
@internal
final class SelectionGestures extends ChangeNotifier {
  /// Gestos sobre o engine de [engine] (o do controller atual); [toLocal]
  /// leva um ponto global à área do leitor e [area] dá o tamanho dela.
  SelectionGestures({
    required TickerProvider vsync,
    required this._engine,
    required this._toLocal,
    required this._area,
  }) {
    _ticker = vsync.createTicker(_onScrollTick);
  }

  final ReaderEngine Function() _engine;
  final ui.Offset Function(ui.Offset global) _toLocal;
  final ui.Size Function() _area;
  late final Ticker _ticker;
  bool _disposed = false;

  ReaderSession? get _session => _engine().session;

  // ------------------------------------------------------------ vistas

  bool _viewMoving = false;

  /// A vista paginada está numa virada (animando ou arrastada): as alças
  /// se escondem e o long-press não seleciona. A paginada informa depois de
  /// cada quadro.
  bool get viewMoving => _viewMoving;
  set viewMoving(bool value) {
    if (_disposed || value == _viewMoving) return;
    _viewMoving = value;
    // A virada assentou: a alça segura segue o cursor na página nova (e, se
    // ainda está na borda, conta o tempo de novo).
    if (!value && _drag != null) {
      _follow();
      _traverse();
    }
    notifyListeners();
  }

  /// A posição da rolagem contínua na tela (`null` fora dela).
  ScrollPosition? scrollPosition;

  // ------------------------------------------------------------ estado

  bool _pressing = false;
  ({DocumentPosition start, DocumentPosition end})? _word;
  _HandleDrag? _drag;
  ReaderSession? _listened;

  Timer? _dwell;
  int _dwellDirection = 0;

  /// A ponta arrastada está presa no fim (1) ou no início (−1) do capítulo
  /// pela borda da última (primeira) página; 0 se não.
  int _pinned = 0;

  double _scrollVelocity = 0;

  /// Um passo da autorrolagem está rolando agora (o `jumpTo` notifica a
  /// vista dentro dele).
  bool _autoScrollStep = false;

  /// A autorrolagem em curso já foi relatada à sessão.
  bool _autoScrollReported = false;

  /// A vista de rolagem vai relatar o início de uma rolagem
  /// (`ReaderInteraction(scroll)`): `false` num passo da autorrolagem que
  /// não é o primeiro — uma autorrolagem é um relato só, não um por quadro.
  bool shouldReportScroll() {
    if (!_autoScrollStep) return true;
    if (_autoScrollReported) return false;
    _autoScrollReported = true;
    return true;
  }

  Duration? _lastTick;

  /// Um long-press está em curso (as alças só aparecem ao soltar).
  bool get pressing => _pressing;

  /// Uma alça está sendo arrastada.
  bool get dragging => _drag != null;

  /// A alça na borda lateral espera para virar a página.
  @visibleForTesting
  bool get waitingAtEdge => _dwell != null;

  /// A sessão do arraste em curso; `null` se a seleção dele acabou (limpa, ou
  /// de outro livro) e a alça ainda não saiu da árvore.
  ReaderSession? get _dragSession {
    final s = _drag?.session;
    return s != null && identical(s, _session) && s.selection.isActive
        ? s
        : null;
  }

  /// As alças ficam escondidas: long-press em curso, virada de página ou
  /// repaginação.
  bool get handlesHidden =>
      _pressing || _viewMoving || (_session?.layoutPending ?? true);

  // ------------------------------------------------------------ long-press

  /// O long-press começou em [p] (área do leitor).
  void longPressStart(ui.Offset p) {
    final s = _session;
    if (_disposed || s == null || _viewMoving || _drag != null) return;
    final word = s.selectWordAt(p);
    if (word == null) return;
    s.reportInteraction(InteractionKind.select);
    _word = word;
    _pressing = true;
    notifyListeners();
  }

  /// O dedo do long-press andou até [p]: a seleção vai da palavra até ele.
  void longPressMove(ui.Offset p) {
    final s = _session;
    final word = _word;
    if (!_pressing || s == null || word == null) return;
    final q = s.positionAt(p);
    if (q == null) return;
    final c = _inChapter(s, word.start.spineIndex, q);
    s.select(
      c < word.start ? c : word.start,
      c > word.end ? c : word.end,
      adjusting: true,
      fromGesture: true,
    );
  }

  /// O long-press terminou: a seleção para de se ajustar e as alças
  /// aparecem.
  void longPressEnd() {
    if (!_pressing) return;
    _pressing = false;
    _word = null;
    _settle();
    notifyListeners();
  }

  // ------------------------------------------------------------ alças

  /// O dedo pegou a alça de início ([isStart]) ou de fim em [global].
  void handleStart({required bool isStart, required ui.Offset global}) {
    final s = _session;
    final a = s?.selection.start;
    final b = s?.selection.end;
    if (_disposed || s == null || a == null || b == null) return;
    final local = _toLocal(global);
    final carets = caretRects();
    final rect = isStart ? carets.start : carets.end;
    final caret = rect == null ? local : _grabPoint(s, rect, isStart ? a : b);
    _drag = _HandleDrag(
      session: s,
      fixed: isStart ? b : a,
      moving: isStart ? a : b,
      delta: caret - local,
      point: caret,
    );
    _pinned = 0;
    _listen(s);
    s
      ..reportInteraction(InteractionKind.select)
      ..select(a, b, adjusting: true, fromGesture: true);
    notifyListeners();
  }

  /// O ponto seguido no agarre da ponta [moving] com o cursor [caret]: o
  /// ponto do cursor, ou meio pixel ao lado, o primeiro cuja posição é a da
  /// ponta — o agarre parado não muda a seleção. A posição sob uma borda é
  /// a do caractere cuja caixa começa nela, então, numa linha RTL, a borda
  /// lógica dá o caractere vizinho.
  static ui.Offset _grabPoint(
    ReaderSession s,
    ui.Rect caret,
    DocumentPosition moving,
  ) {
    final at = caret.centerLeft;
    for (final dx in const [0.0, -0.5, 0.5]) {
      final p = at.translate(dx, 0);
      if (s.positionAt(p) == moving) return p;
    }
    return at;
  }

  /// O dedo da alça andou até [global].
  void handleUpdate(ui.Offset global) {
    final drag = _drag;
    if (drag == null) return;
    drag.point = _toLocal(global) + drag.delta;
    _traverse();
    _follow();
  }

  /// O dedo da alça soltou (ou o gesto foi cancelado).
  void handleEnd() {
    final drag = _drag;
    if (drag == null) return;
    _stopTraversal();
    _drag = null;
    _unlisten();
    drag.session.settleSelection();
    // O leitor pode ter saído da árvore junto com a alça.
    if (!_disposed) notifyListeners();
  }

  /// A ponta arrastada segue o cursor (a posição sob ele, presa ao capítulo
  /// da outra ponta).
  void _follow() {
    final s = _dragSession;
    final drag = _drag;
    if (s == null || drag == null || _viewMoving) return;
    final spine = drag.fixed.spineIndex;
    DocumentPosition? q;
    if (_pinned > 0) {
      q = s.chapterEndOf(spine);
    } else if (_pinned < 0) {
      q = DocumentPosition(spine, 0, 0);
    } else {
      final p = s.positionAt(drag.point);
      q = p == null ? null : _inChapter(s, spine, p);
    }
    if (q == null) return;
    drag.moving = q;
    s.select(drag.fixed, q, adjusting: true, fromGesture: true);
  }

  /// Termina o ajuste: a seleção corrente sem `isAdjusting` (ou, se ela
  /// ainda espera o texto do capítulo, quando ele chegar).
  void _settle() => _session?.settleSelection();

  /// [p] dentro do capítulo [spine]: depois dele, o fim; antes, o início.
  static DocumentPosition _inChapter(
    ReaderSession s,
    int spine,
    DocumentPosition p,
  ) {
    if (p.spineIndex > spine) return s.chapterEndOf(spine);
    if (p.spineIndex < spine) return DocumentPosition(spine, 0, 0);
    return p;
  }

  void _listen(ReaderSession s) {
    if (identical(s, _listened)) return;
    _unlisten();
    _listened = s;
    s.geometryChanges.addListener(_onGeometry);
  }

  void _unlisten() {
    _listened?.geometryChanges.removeListener(_onGeometry);
    _listened = null;
  }

  /// As páginas na tela mudaram (rolagem, virada): a ponta segue o cursor.
  void _onGeometry() => _follow();

  // ------------------------------------------------------------ travessia

  bool get _scrollMode =>
      _engine().shownLayoutConfig?.mode == ReadingMode.scroll;

  /// Liga ou desliga a virada pela borda (paginada) ou a autorrolagem
  /// (rolagem) conforme onde está o cursor.
  void _traverse() {
    final drag = _drag;
    if (drag == null) return;
    final area = _area();
    final p = drag.finger;
    if (_scrollMode) {
      _cancelDwell();
      final h = area.height;
      double v = 0;
      if (p.dy < kAutoScrollZone) {
        v = -_speed(p.dy);
      } else if (p.dy > h - kAutoScrollZone) {
        v = _speed(h - p.dy);
      }
      // Fora da zona (ou para o outro lado), a ponta deixa a fronteira.
      if (v == 0 || (v > 0) != (_pinned > 0)) _pinned = 0;
      _scrollVelocity = v;
      if (v == 0) {
        _stopScroll();
      } else if (!_ticker.isActive) {
        _lastTick = null;
        unawaited(_ticker.start());
      }
      return;
    }
    _stopScroll();
    final direction = _edgeAt(p, area);
    if (direction == 0 || direction != _pinned) _pinned = 0;
    if (direction == 0) {
      _cancelDwell();
      return;
    }
    if (_pinned != 0 || (_dwell != null && direction == _dwellDirection)) {
      return;
    }
    _cancelDwell();
    _dwellDirection = direction;
    _dwell = Timer(kHandleEdgeDwell, () => _dwellFired(direction));
  }

  /// A borda lateral em que [p] está, em ordem de leitura (1: a de avançar);
  /// 0 fora delas.
  int _edgeAt(ui.Offset p, ui.Size area) {
    final rtl = _engine().direction == PageProgressionDirection.rtl;
    if (p.dx > area.width - kHandleEdgeBand) return rtl ? -1 : 1;
    if (p.dx < kHandleEdgeBand) return rtl ? 1 : -1;
    return 0;
  }

  /// `1500 × (1 − d / 48)` px/s, com [d] a distância até a borda.
  static double _speed(double d) {
    final t = d.isFinite ? d.clamp(0.0, kAutoScrollZone) : kAutoScrollZone;
    return kAutoScrollMaxSpeed * (1 - t / kAutoScrollZone);
  }

  /// A alça ficou [kHandleEdgeDwell] na borda: vira a página no sentido
  /// [direction] (em ordem de leitura) ou, na borda do capítulo, prende a
  /// ponta nela.
  ///
  /// Só na página que fica: com outra configuração pedida ou uma página a
  /// caminho, a espera continua ([kHandleEdgeRetry]), e acaba sem virar se o que
  /// chega é a rolagem ou se o dedo já não está na borda (rotação).
  void _dwellFired(int direction) {
    _dwell = null;
    if (_scrollMode) return;
    final s = _dragSession;
    final drag = _drag;
    if (_disposed || s == null || drag == null) return;
    if (_edgeAt(drag.finger, _area()) != direction) return;
    // Parado no erro: a página pedida nunca chega.
    if (s.state.status is ReaderFailed) return;
    final engine = _engine();
    if (engine.targetLayoutConfig != engine.shownLayoutConfig ||
        s.hasPendingRequest) {
      _retryDwell(direction);
      return;
    }
    final spine = drag.fixed.spineIndex;
    final current = s.currentPage;
    final state = s.state;
    final inChapter = current != null && current.spine == spine;
    final canTurn = direction > 0
        ? inChapter && !s.atFileEnd && !state.isLastPage
        : inChapter && current.local > 0;
    if (canTurn) {
      if (!s.turnNow(direction, PageChangeOrigin.gesture)) {
        _retryDwell(direction);
      }
      return;
    }
    _pinned = direction;
    _follow();
  }

  void _retryDwell(int direction) {
    _dwellDirection = direction;
    _dwell = Timer(kHandleEdgeRetry, () => _dwellFired(direction));
  }

  void _cancelDwell() {
    _dwell?.cancel();
    _dwell = null;
    _dwellDirection = 0;
  }

  void _stopScroll() {
    _scrollVelocity = 0;
    _lastTick = null;
    if (_ticker.isActive) _ticker.stop();
    _autoScrollReported = false;
  }

  void _stopTraversal() {
    _cancelDwell();
    _stopScroll();
    _pinned = 0;
  }

  /// Um quadro da autorrolagem: anda `velocidade × dt`, sem passar a
  /// fronteira do capítulo da outra ponta pelo cursor.
  void _onScrollTick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    final position = scrollPosition;
    final drag = _drag;
    final s = _dragSession;
    final v = _scrollVelocity;
    if (position == null ||
        drag == null ||
        s == null ||
        v == 0 ||
        !position.hasPixels) {
      _stopScroll();
      return;
    }
    if (last == null) return;
    final dt = (elapsed - last).inMicroseconds / Duration.microsecondsPerSecond;
    var delta = v * dt;
    final spine = drag.fixed.spineIndex;
    final y = drag.point.dy;
    for (final page in s.visiblePages) {
      if (delta > 0 && page.key.spine > spine) {
        delta = math.min(delta, page.rect.top - y);
      } else if (delta < 0 && page.key.spine < spine) {
        delta = math.max(delta, page.rect.bottom - y);
      }
    }
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    // A fronteira do capítulo chegou ao cursor (ou o livro acabou): para,
    // com a ponta no fim (no início) do capítulo.
    if (delta == 0 || (delta > 0) != (v > 0) || target == position.pixels) {
      if (_pinned == 0) {
        _pinned = v > 0 ? 1 : -1;
        _follow();
      }
      return;
    }
    _autoScrollStep = true;
    try {
      position.jumpTo(target);
    } finally {
      _autoScrollStep = false;
    }
  }

  // ------------------------------------------------------------ alças

  /// Os cursores das pontas da seleção na tela (área do leitor): de
  /// largura zero, na borda **lógica** do caractere da ponta (numa linha
  /// RTL, o início fica na borda direita e o fim na esquerda); `null` na
  /// ponta fora das páginas na tela.
  ///
  /// As caixas do medidor vêm em ordem **visual**, uma por trecho de
  /// direção: numa linha bidi mista (número ou latim no meio de hebraico),
  /// a primeira não é a do início lógico. A caixa da ponta é a que contém
  /// o caractere dela ([_endBox]), e a borda sai de onde ele está nela
  /// ([_caretAt]).
  ({ui.Rect? start, ui.Rect? end}) caretRects() {
    final s = _session;
    final a = s?.selection.start;
    final b = s?.selection.end;
    if (s == null || a == null || b == null) return (start: null, end: null);
    final pages = [...s.visiblePages]
      ..sort((x, y) => x.start.compareTo(y.start));
    ui.Rect? start;
    ui.Rect? end;
    for (final page in pages) {
      final hasStart = page.start <= a && a < page.end;
      final hasEnd = page.start < b && b <= page.end;
      if (!hasStart && !hasEnd) continue;
      final geometry = s.geometryOf(page.key);
      if (geometry == null) continue;
      final rects = geometry.rectsFor(a, b);
      if (rects.isEmpty) continue;
      final origin = page.rect.topLeft;
      if (hasStart && start == null) {
        final char = _charBox(geometry, a, forward: true);
        final box = _endBox(rects, char) ?? rects.first;
        start = _caretAt(s, box, char, origin, isStart: true);
      }
      if (hasEnd) {
        final char = _charBox(geometry, b, forward: false);
        final box = _endBox(rects, char) ?? rects.last;
        end = _caretAt(s, box, char, origin, isStart: false);
      }
    }
    return (start: start, end: end);
  }

  /// A caixa (na página) do caractere logo depois de [p] ([forward]) ou
  /// logo antes; `null` se não há (ponta na borda do nó). Um par
  /// substituto pode pedir dois deslocamentos.
  static ui.Rect? _charBox(
    PageGeometry geometry,
    DocumentPosition p, {
    required bool forward,
  }) {
    for (final n in const [1, 2]) {
      final o = forward ? p.offset + n : p.offset - n;
      if (o < 0) return null;
      final q = DocumentPosition(p.spineIndex, p.node, o);
      final rects = forward ? geometry.rectsFor(p, q) : geometry.rectsFor(q, p);
      if (rects.isNotEmpty) return forward ? rects.first : rects.last;
    }
    return null;
  }

  /// A caixa de [rects] (as da seleção na página) que contém o caractere
  /// [char]: a da mesma linha cujo intervalo horizontal tem o centro dele.
  static ui.Rect? _endBox(List<ui.Rect> rects, ui.Rect? char) {
    if (char == null) return null;
    final c = char.center;
    for (final r in rects) {
      if (c.dy < r.top || c.dy > r.bottom) continue;
      if (c.dx >= r.left - 0.5 && c.dx <= r.right + 0.5) return r;
    }
    return null;
  }

  /// O cursor da ponta na caixa [box] (página), levado à área do leitor
  /// por [origin]. Uma caixa de um trecho só começa no caractere da ponta
  /// de início e acaba no da ponta de fim, na ordem lógica: o cursor fica
  /// na borda da caixa do lado em que [char] está (sem consultar
  /// posições). Caixa de um caractere só (ou sem [char]): [_caretOf].
  static ui.Rect _caretAt(
    ReaderSession s,
    ui.Rect box,
    ui.Rect? char,
    ui.Offset origin, {
    required bool isStart,
  }) {
    if (char == null || box.width - char.width <= 0.5) {
      return _caretOf(s, box.shift(origin), isStart: isStart);
    }
    final atLeft = char.left - box.left <= box.right - char.right;
    final x = (atLeft ? box.left : box.right) + origin.dx;
    return ui.Rect.fromLTRB(x, box.top + origin.dy, x, box.bottom + origin.dy);
  }

  /// O cursor (largura zero) da ponta de início ([isStart]) ou de fim na
  /// caixa [box] (área do leitor), na borda lógica dela.
  ///
  /// A geometria não leva a direção das caixas: ela sai da ordem das
  /// posições sob as duas bordas (bidi-cientes, `positionAt`). Primeiro
  /// por dentro da caixa (um caractere de cada ponta); numa caixa de um
  /// caractere só, pelos vizinhos de fora (em RTL, o da esquerda vem
  /// depois). Sem como decidir, LTR.
  static ui.Rect _caretOf(
    ReaderSession s,
    ui.Rect box, {
    required bool isStart,
  }) {
    final y = box.center.dy;
    int order(double left, double right) {
      final l = s.positionAt(ui.Offset(left, y));
      final r = s.positionAt(ui.Offset(right, y));
      if (l == null || r == null) return 0;
      return l.compareTo(r);
    }

    final inset = math.min(1.0, box.width / 4);
    var o = order(box.left + inset, box.right - inset);
    if (o == 0) o = order(box.left - 1, box.right + 1);
    final rtl = o > 0;
    final x = isStart != rtl ? box.left : box.right;
    return ui.Rect.fromLTRB(x, box.top, x, box.bottom);
  }

  @override
  void dispose() {
    _disposed = true;
    _stopTraversal();
    _unlisten();
    _ticker.dispose();
    super.dispose();
  }
}
