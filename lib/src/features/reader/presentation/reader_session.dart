/// A sessão de leitura de um livro aberto (SP6 §8.2, §8.4, §8.14.3–4; Task
/// 17): o que se lê — estado, navegação e eventos —, tudo em `PageKey`
/// (capítulo, página local, geração). O número global de página só é
/// calculado na hora de falar com o paginador (`firstPageOfChapter(spine) +
/// local`) e no estado exibido.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ChangeNotifier, Listenable;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/core/errors/galley_exception.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:galley/src/features/container/domain/models/manifest.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';
import 'package:galley/src/features/document/domain/document_tree.dart'
    show NodeKind;
import 'package:galley/src/features/document/domain/names.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/geometry.dart'
    show LayoutRect;
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/layout/domain/page_geometry.dart'
    show wordRangeAtPoint;
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/domain/chapter_source.dart'
    show ChapterPriority, ChapterSource, NoteFragment;
import 'package:galley/src/features/reader/domain/chapter_demand.dart';
import 'package:galley/src/features/reader/domain/image_fit.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/domain/reader_state.dart';
import 'package:galley/src/features/reader/domain/saved_position.dart';
import 'package:galley/src/features/reader/domain/scroll_landing.dart';
import 'package:galley/src/features/reader/domain/scroll_line.dart';
import 'package:galley/src/features/reader/domain/scroll_window.dart';
import 'package:galley/src/features/reader/domain/toc_places.dart';
import 'package:galley/src/features/reader/domain/toc_table.dart';
import 'package:galley/src/features/reader/presentation/activation/activation_target.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_image.dart';
import 'package:galley/src/features/reader/presentation/activation/reader_link.dart';
import 'package:galley/src/features/reader/presentation/reader_events.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reader/presentation/table/reader_table.dart';
import 'package:galley/src/features/reading/domain/chapter_links.dart';
import 'package:galley/src/features/reading/domain/chapter_reading.dart';
import 'package:galley/src/features/reading/domain/highlight.dart';
import 'package:galley/src/features/reading/domain/notes.dart' show subtreeEnd;
import 'package:galley/src/features/reading/domain/reading_text.dart'
    show ReadingText, callIsSuperscript;
import 'package:galley/src/features/reading/presentation/marks_painter.dart';
import 'package:galley/src/features/reading/presentation/reader_note.dart';
import 'package:galley/src/features/reading/presentation/reader_selection.dart';
import 'package:galley/src/features/reading/presentation/selection_model.dart';
import 'package:meta/meta.dart' show internal, visibleForTesting;

/// Quantos fragmentos de nota a sessão guarda (spec §8.5).
const int kNoteFragmentCache = 8;

/// Uma página na tela (SP7 7a): onde ela está na área do leitor e o
/// intervalo do documento que ela cobre.
final class VisiblePage {
  /// Cria a página visível.
  const VisiblePage({
    required this.key,
    required this.rect,
    required this.start,
    required this.end,
  });

  /// A página.
  final PageKey key;

  /// Onde ela está, em coordenadas da área do leitor.
  final ui.Rect rect;

  /// Onde ela começa no documento.
  final DocumentPosition start;

  /// O início da página seguinte no índice; na última página do capítulo,
  /// `(spine, nodeCount do documento, 0)` (o fim do capítulo).
  final DocumentPosition end;

  @override
  String toString() => 'VisiblePage($key, $rect, $start..$end)';
}

/// A geometria de uma página guardada com o conteúdo de onde saiu.
final class _CachedGeometry {
  _CachedGeometry(this.content, this.geometry);
  final PageContent content;
  final PageGeometry geometry;
}

/// Avisa quem ouve (a geometria das vistas mudou).
final class _Ping extends ChangeNotifier {
  void ping() => notifyListeners();
}

/// Um pedido de navegação ainda não atendido: a partir de [base] (ou da
/// página na tela, se `null`), andar [delta] vistas. Pedidos seguidos se
/// fundem: `next`/`previous` somam ao [delta]; `goTo` troca a [base] e zera
/// o [delta] (vale o último).
final class _Request {
  _Request(this.base, this.delta, this.origin, {this.place = LinePlace.top})
    : jumps = false,
      tocEntry = null;

  /// Um salto para [base]; do sumário, com a [tocEntry] tocada.
  _Request.jump(
    DocumentPosition this.base,
    PageChangeOrigin this.origin, {
    required this.place,
    this.tocEntry,
  }) : delta = 0,
       jumps = true;

  DocumentPosition? base;

  /// Onde a linha de [base] fica; não vale com [delta] (uma virada).
  LinePlace place;
  int delta;

  /// Origem do `PageChanged` (`null`: manter a posição numa repaginação,
  /// sem evento).
  PageChangeOrigin? origin;

  /// Nasceu de um salto, e não de uma virada nem de uma repaginação.
  final bool jumps;

  /// A entrada pedida ao `goToTocEntry`: pode não ser do sumário.
  final NavPoint? tocEntry;

  final List<Completer<bool>> waiters = [];

  void complete(bool changed) {
    for (final w in waiters) {
      if (!w.isCompleted) w.complete(changed);
    }
    waiters.clear();
  }
}

/// Resultado de andar uma vista.
enum _Move { ok, unknown, edge }

/// Resultado da resolução de um pedido.
sealed class _Resolution {
  const _Resolution();
}

/// Falta layout: mirar em [focus] e esperar.
final class _Waiting extends _Resolution {
  const _Waiting(this.focus);
  final DocumentPosition focus;
}

/// A vista que começa em [key].
final class _Target extends _Resolution {
  const _Target(this.key);
  final PageKey key;
}

/// O livro não tem página nenhuma.
final class _NoPages extends _Resolution {
  const _NoPages();
}

/// Rolagem: a faixa e a posição do topo visível no pouso de um salto (`null`:
/// a faixa ainda sem conteúdo).
typedef _LandingTop = ({PageKey strip, DocumentPosition? position});

/// O toque longo que espera a resposta: o texto do link e a caixa dele, lida
/// ao emitir (`null`: nada sai).
typedef _LinkHold = ({String text, ui.Rect? Function() anchorRect});

/// Um pedido de nota de um toque: a chamada [entry] do capítulo [spine].
final class _NoteAsk {
  _NoteAsk(
    this.token,
    this.spine,
    this.entry,
    this.generation, {
    this.fromNote = false,
    this.fromTable = false,
    this.hold,
  });
  final int token;
  final int spine;
  final LinkEntry entry;
  final int generation;

  /// O toque veio de dentro de uma nota aberta (`GalleyNoteView`).
  final bool fromNote;

  /// O toque veio de uma tabela ampliada (`GalleyTableView`).
  final bool fromTable;

  /// O toque foi longo; `null` no simples.
  final _LinkHold? hold;
}

/// Tamanho do nome que o leitor de tela dá a uma tabela, tirado do livro.
const int _kTableNameLength = 120;

final RegExp _blanks = RegExp(r'\s+');

/// [PageLinkSemantics] sobre a sessão.
final class _LinkSemantics extends ChangeNotifier implements PageLinkSemantics {
  _LinkSemantics(this._of);
  final List<PageLinkNode> Function(PageKey key) _of;

  @override
  List<PageLinkNode> linksOf(PageKey key) => _of(key);

  void ping() => notifyListeners();
}

/// Estado, navegação e eventos de um livro aberto.
///
/// **Vistas:** uma página ([ReadingMode.singlePage], e cada faixa em
/// [ReadingMode.scroll]) ou um par **por capítulo** no lado a lado (a
/// página local par abre a vista; capítulo ímpar termina com um lado só).
/// [currentPage] é a página que abre a vista na tela.
///
/// **Navegação:** [turn] anda ±n vistas; `goTo` (pela [request]) mira numa
/// posição. A página na tela fica até a vista pedida estar pronta — o
/// conteúdo no paginador **e** os parágrafos de pintura dela na
/// [PageStore]; enquanto isso, a pedida vira o foco do agendador e, depois
/// de [repaginatingDelay], o estado diz `isRepaginating`. Pedidos que
/// chegam antes de a vista ficar pronta se fundem (vale o último). Na borda
/// do livro, nada acontece.
///
/// **Eventos:** um [PageChanged] por troca real de página (a abertura
/// emite com a origem dada a [start]); numa repaginação a posição é
/// mantida e não há evento.
///
/// **Marcações** (SP7 7a, §8.4): [highlights] vira um [HighlightIndex]
/// pintado pelas vistas por [marks]. As de um capítulo são ajustadas ao
/// texto dele (`clampToChapter`) quando ele está no [ReadingCache] na hora
/// da troca ou chega depois (`arrived`); até lá não são desenhadas nem
/// tocáveis, e a pintura pede o texto (`get`). Cada marcação que muda de
/// lugar dá um `reading.positionOutOfText`, uma vez por lista.
///
/// **Seleção** (SP7 7a, §8.3): [select] corta o par ao capítulo do início
/// (`clampToChapter`, com o texto do [ReadingCache]) e o guarda em
/// [selection]; [marks] a desenha e [onSelectionChanged] recebe a
/// [ReaderSelection] publicada (texto do `ReadingText`, âncora por
/// [unionRect]), recalculada quando as páginas na tela mudam. O long-press
/// usa [selectWordAt] (a palavra partida pela hifenização sai inteira) e
/// as alças acompanham [geometryChanges]; [layoutPending] as esconde.
///
/// **Links e notas** (SP7 7a, §8.4, §8.5, §8.8): [tapLink] fica com o toque
/// num link desenhado; o interno é decidido em segundo plano
/// (`noteFragment`, um pedido de cada vez, só o último toque emite) e o
/// fragmento fica num cache de [kNoteFragmentCache] ([noteFragmentOf],
/// [releaseNote]); a época de cada um é liberada quando ele sai. Cada link
/// visível vira um nó de semântica ([linkSemantics]).
final class ReaderSession {
  /// Sessão sobre [paginator], [scheduler] e [pages]; [spine] e [toc] dão o
  /// `href` e o capítulo do estado, e [manifest] os documentos de fallback
  /// dos itens dele; [onStateChanged] é chamado quando o
  /// [state] muda e [onViewChanged] quando a geração de layout da página na
  /// tela muda (a vista troca de configuração: modo, tamanho, margens).
  /// [onProgressKnown] é chamado quando [progressOf], ou a entrada do sumário
  /// de [chapterAt], passa a responder sem que o [state] mude (senão, basta
  /// [onStateChanged]).
  /// [chapters] responde aos toques em link interno (nota ou link comum) e
  /// [releaseEpoch] libera a época de um fragmento de nota que sai do
  /// cache.
  ReaderSession({
    required this._paginator,
    required LayoutScheduler scheduler,
    required PageStore pages,
    required List<SpineItem> spine,
    required Map<String, ManifestItem> manifest,
    List<NavPoint> toc = const [],
    this._onStateChanged,
    this._onProgressKnown,
    this._onViewChanged,
    DiagnosticSink? sink,
    ReadingCache? readings,
    this._onSelectionChanged,
    this.repaginatingDelay = kRepaginatingDelay,
    this._chapters,
    this._releaseEpoch,
    this._imageOf,
    this._bookFingerprint,
  }) : _readings = readings,
       _scheduler = scheduler,
       _pages = pages,
       _spine = spine,
       _hrefs = [for (final s in spine) s.item.path],
       _spineOfPath = spineIndexByPath(spine, manifest),
       _sink = sink ?? const NullDiagnosticSink() {
    tocTable = TocTable(TocEntries(toc, _spineOfPath));
    _subscriptions = [
      scheduler.changes.listen((_) => _evaluate()),
      pages.changes.listen((_) {
        _pruneGeometry();
        _evaluate();
        _queueSelectionAnchor();
      }),
      if (readings != null) readings.arrived.listen(_onReadingArrived),
      // Síncrono e antes do primeiro pedido de capítulo: quando um capítulo
      // chega, os lugares dele já estão na tabela.
      ?_chapters?.tocPlaces.listen(tocTable.put),
      // O texto de um capítulo chegou: os links dele entram na semântica
      // (só se ele ficou conferido: senão a semântica pediria de novo).
      if (readings != null)
        readings.arrived.listen((spine) {
          if (!_disposed && readings.peek(spine) != null) _links.ping();
        }),
    ];
    marks.onPending = _requestReading;
    selection.addListener(_syncSelectionMarks);
  }

  final ReadingCache? _readings;

  /// Quem decide se um link interno leva a uma nota (`noteFragment`) e
  /// acha o nó do alvo (`nodeOfId`); sem ela, link interno não é tocável.
  final ChapterSource? _chapters;

  /// Cria o [ReaderImage] dos eventos; sem ela, nenhuma imagem é ativada.
  final ReaderImageFactory? _imageOf;

  /// `EpubBook.contentFingerprint`, a identidade das tabelas dos eventos.
  final String? _bookFingerprint;

  /// Libera a época de um fragmento de nota que saiu de uso.
  final void Function(int styleEpoch)? _releaseEpoch;

  /// Os fragmentos de nota já pedidos, por (capítulo, chamada), do menos
  /// ao mais recente (`null`: a chamada não leva a uma nota).
  final LinkedHashMap<(int, int), NoteFragment?> _notes = LinkedHashMap();

  /// Conta os toques em link: só a resposta do último emite.
  int _linkToken = 0;

  /// Conta os movimentos do usuário (virada por gesto ou acessibilidade,
  /// arraste, rolagem do usuário, inclusive a de acessibilidade). Um salto que espera o
  /// worker (`goToTocEntry` com fragmento) é largado se este valor mudou.
  int _userMoves = 0;

  /// Ver [_userMoves].
  int get userMoves => _userMoves;

  /// Conta as trocas de estilo: um fragmento pedido antes de uma não entra
  /// no cache.
  int _noteGeneration = 0;

  /// Muda quando o estilo ou a página do livro muda: um fragmento pedido
  /// antes não vale mais. [notesChanged] avisa.
  int get styleGeneration => _noteGeneration;

  /// Há um `noteFragment` no worker; o pedido de um toque feito enquanto
  /// isso espera em [_nextNote] (só o último).
  bool _noteInFlight = false;
  _NoteAsk? _nextNote;

  late final _LinkSemantics _links = _LinkSemantics(_linkNodesOf);

  final _Ping _notesChanged = _Ping();

  /// Avisa quando um fragmento sai do cache de notas (LRU, troca de
  /// estilo, [releaseNote], `dispose`): quem mostra a nota confere
  /// [noteFragmentOf] de novo. Avisa também em toda troca de
  /// [styleGeneration].
  Listenable get notesChanged => _notesChanged;

  /// Os links visíveis de cada página, para a semântica das vistas.
  PageLinkSemantics get linkSemantics => _links;

  /// As marcações e a seleção que as vistas pintam.
  final MarksPainter marks = MarksPainter();

  /// A seleção corrente (posições já cortadas ao capítulo).
  final SelectionModel selection = SelectionModel();

  final void Function(ReaderSelection? selection)? _onSelectionChanged;

  /// O texto da seleção corrente (do `ReadingText`).
  String _selectionText = '';

  /// Conta os pedidos de seleção: um `select` que espera o texto do
  /// capítulo é largado se outro `select` ou `clearSelection` chegou.
  int _selectionToken = 0;

  /// A última seleção publicada.
  ReaderSelection? _publishedSelection;
  bool _anchorQueued = false;

  /// Capítulos cujo texto foi pedido para ajustar marcações.
  final Set<int> _readingRequested = {};

  final BookPaginator _paginator;
  final LayoutScheduler _scheduler;
  final PageStore _pages;
  final List<SpineItem> _spine;
  final List<String> _hrefs;

  /// The spine item of each path (with the fallback documents, #34).
  final Map<String, int> _spineOfPath;

  /// Onde começa cada entrada do sumário, como o worker as acha.
  @visibleForTesting
  late final TocTable tocTable;
  final void Function()? _onStateChanged;
  final void Function()? _onProgressKnown;
  final void Function()? _onViewChanged;

  /// A geração da página na tela no último [_publish].
  int? _shownGeneration;
  final DiagnosticSink _sink;
  late final List<StreamSubscription<void>> _subscriptions;

  /// Quanto um pedido espera antes de `isRepaginating`.
  final Duration repaginatingDelay;

  final StreamController<ReaderEvent> _events =
      StreamController<ReaderEvent>.broadcast();

  ReaderStatus _status = const ReaderOpening();
  int _generation = 0;

  /// A vista na tela (a página que a abre), da geração [_generation] ou de
  /// uma anterior enquanto a repaginação não termina.
  PageKey? _current;

  /// As páginas da vista na tela e das vizinhas (as últimas calculadas).
  List<PageKey> _view = const [];
  List<PageKey> _previousView = const [];
  List<PageKey> _nextView = const [];

  /// Rolagem: a janela informada pela vista ([focusScroll],
  /// [updateScrollWindow]); volta ao repouso num pedido novo ([turn],
  /// [request]) e numa repaginação ([beginReconfigure], [reconfigured]).
  ScrollWindow _window = kRestingWindow;

  /// Rolagem: os capítulos pedidos pela vista ([demandChapters]), os
  /// últimos passados ao agendador; zerados num pedido novo ([turn],
  /// [request]) e numa repaginação ([beginReconfigure]).
  List<ChapterDemand> _demands = const [];

  /// Rolagem: as faixas da janela, já com o teto de [kMaxMountedStrips]:
  /// as à frente (no sentido do movimento, da mais perto para a mais
  /// longe) e a de trás. `_previousView`/`_nextView` continuam as ±1 (o
  /// paginado e o `urgeNeighbor`).
  List<PageKey> _scrollAhead = const [];
  PageKey? _scrollBehind;

  /// A vizinha que um arrasto começou a trazer para a tela, montada como
  /// urgente enquanto [_current] é a página de onde ele partiu
  /// ([urgeNeighbor]). Caduca num pedido novo ([turn], [request]), numa
  /// reconfiguração e numa troca de tema ([forgetUrgedNeighbor]).
  ({PageKey from, List<PageKey> keys})? _urged;

  /// A última vizinha puxada passada à loja (não repete a mesma).
  List<PageKey> _mountUrged = const [];

  /// A âncora de leitura (com `href`), o lugar salvo: a posição pedida
  /// (abertura, `goTo`) até o usuário se mexer; depois, o início da página ou,
  /// na rolagem, o topo visível. É a posição mantida nas repaginações (não
  /// deriva). Na rolagem não é sempre o topo ([_scrollTop]): perto do fim do
  /// livro a posição pedida não chega a ele.
  DocumentPosition _anchor = const DocumentPosition(0, 0, 0);

  /// Onde a linha do lugar salvo fica: ver [linePlace].
  LinePlace _linePlace = LinePlace.top;

  _Request? _request;

  /// A entrada do último salto do sumário e o destino em que ele pousou: dá o
  /// nome do capítulo enquanto [_anchor] for esse destino. Uma virada não a
  /// apaga: desfeita, a âncora volta.
  ({NavPoint entry, DocumentPosition target})? _tocTarget;

  /// A última âncora assentada (emitida em `PositionSettled`, ou a da
  /// abertura): o dedup de [viewSettled] e o destino de uma virada desfeita.
  DocumentPosition? _lastSettled;

  /// A origem da última troca pedida desde a abertura (`null` antes de
  /// qualquer movimento): a do próximo `PositionSettled`.
  PageChangeOrigin? _moveOrigin;

  /// Rolagem: o topo visível: o último informado pela vista ou o do pouso da
  /// última troca (`null` se ele não era conhecido).
  DocumentPosition? _scrollTop;
  PageChangeOrigin _openOrigin = PageChangeOrigin.program;
  bool _started = false;

  /// A origem do último movimento, para [BookEndReached] (`null` antes de
  /// qualquer um). Separada de [_moveOrigin]: conta também a fala na mesma
  /// página e a rolagem que não troca a linha do topo, sem mudar o
  /// `PositionSettled`.
  PageChangeOrigin? _endOrigin;

  /// [BookEndReached] já saiu (uma vez por livro: a sessão é dele).
  bool _bookEndReached = false;

  /// O leitor já ficou pronto alguma vez (uma falha depois não o desfaz).
  bool _opened = false;

  /// [progressOf] respondia na última publicação.
  bool _progressKnown = false;

  /// A tabela do sumário se completou desde a última publicação: [chapterAt]
  /// responde o que não respondia.
  bool _tocCompleted = false;
  bool _empty = false;
  bool _repaginating = false;
  Timer? _repaginatingTimer;

  /// Entre [beginReconfigure] e [reconfigured].
  bool _paused = false;

  bool _evaluating = false;
  bool _again = false;
  bool _disposed = false;

  /// Conta as páginas que chegaram à tela por virada, salto ou repaginação: a
  /// resposta de um toque longo não sai sobre outra. O pedido que não muda nada
  /// (a borda do livro, a mesma página) não conta.
  int _viewChanges = 0;

  /// Ver [_viewChanges] (testes).
  @visibleForTesting
  int get debugViewChanges => _viewChanges;

  ReaderState _state = const ReaderState(status: ReaderOpening());

  /// A vista publicada mostra a última página do arquivo (o item do spine),
  /// com ele todo paginado. Numa repaginação fica o de antes, como o resto do
  /// [state], até a página nova chegar. Só diz algo com uma página na tela
  /// ([currentPage]).
  bool get atFileEnd => _atFileEnd;
  bool _atFileEnd = false;

  /// Último foco pedido ao agendador (não repete o mesmo).
  DocumentPosition? _focusTarget;
  List<int> _focusWant = const [];
  List<int> _focusAhead = const [];

  /// Última montagem pedida à loja (não repete a mesma).
  List<PageKey> _mountCurrent = const [];
  List<PageKey> _mountNeighbors = const [];
  List<PageKey> _mountWindow = const [];
  Set<PageKey> _mountFar = const {};

  List<(PageKey, ui.Rect)> _geometry = const [];
  final _Ping _geometryChanges = _Ping();

  /// A geometria de cada página consultada, enquanto o snapshot dela é o
  /// mesmo (ver [geometryOf]).
  final Map<PageKey, _CachedGeometry> _geometryCache = {};

  /// Quantas geometrias de página foram construídas (testes do cache).
  @visibleForTesting
  int debugGeometryBuilds = 0;

  /// O estado atual.
  ReaderState get state => _state;

  /// Os eventos (assíncronos).
  Stream<ReaderEvent> get events => _events.stream;

  /// A âncora de leitura: a posição mantida numa repaginação.
  DocumentPosition get anchor => _anchor;

  /// Onde a linha de [anchor] fica na área descoberta da rolagem, de 0 (o topo)
  /// a 1 (a base): o pedido no salto, mantido ao repaginar. Volta a 0 quando o
  /// usuário se mexe, numa virada (também na desfeita) e num salto sem ele. Os
  /// modos de página não o usam, mas o guardam: vale ao trocar para a rolagem.
  double get alignment => _linePlace.alignment;

  /// O [alignment] ou, depois de o usuário rolar, onde ele deixou a linha
  /// ([holdLine]): é onde a repaginação a repõe.
  LinePlace get linePlace => _linePlace;

  /// Geração da configuração de layout atual.
  int get generation => _generation;

  /// A página que abre a vista na tela; na rolagem, a faixa do topo visível
  /// (`null` antes de pronta, ou num livro sem páginas).
  PageKey? get currentPage => _current;

  /// As páginas da vista na tela por lado: no lado a lado a que abre fica à
  /// esquerda (à direita em `rtl`); com uma página só, à esquerda.
  ({PageKey? left, PageKey? right}) get currentView {
    final view = _view;
    if (view.isEmpty) return (left: null, right: null);
    if (_paginator.config.mode != ReadingMode.spread) {
      return (left: view.first, right: null);
    }
    final open = view.first;
    final close = view.length > 1 ? view[1] : null;
    return _paginator.direction == PageProgressionDirection.rtl
        ? (left: close, right: open)
        : (left: open, right: close);
  }

  /// As páginas montadas para a tela: vista anterior, atual e seguinte (as
  /// que já existem), em ordem de leitura.
  List<PageKey> get mountedPages {
    if (_paginator.config.mode != ReadingMode.scroll) {
      return List.unmodifiable([..._previousView, ..._view, ..._nextView]);
    }
    // Rolagem: a janela em volta da vista, em ordem de leitura.
    return List.unmodifiable(
      _window.direction >= 0
          ? [?_scrollBehind, ..._view, ..._scrollAhead]
          : [..._scrollAhead.reversed, ..._view, ?_scrollBehind],
    );
  }

  /// Rolagem: as faixas da janela, em ordem de prioridade (as à frente,
  /// da mais perto para a mais longe, e depois a de trás).
  List<PageKey> get scrollWindowPages =>
      List.unmodifiable([..._scrollAhead, ?_scrollBehind]);

  /// A última geometria registrada pelas vistas (página → retângulo na
  /// área do leitor).
  List<(PageKey, ui.Rect)> get viewGeometry => _geometry;

  /// Começa a sessão em [anchor] (já resolvida contra o spine, com
  /// `href`), com [delta] vistas pedidas antes de haver sessão; a abertura
  /// emite um `PageChanged` com [origin]. Na rolagem, a linha de [anchor] pousa
  /// em [alignment], já normalizado ([normalizeAlignment]).
  void start(
    DocumentPosition anchor, {
    required PageChangeOrigin origin,
    int delta = 0,
    double alignment = 0,
  }) {
    if (_disposed || _started) return;
    _started = true;
    _openOrigin = origin;
    _anchor = _withHref(anchor);
    // Já no estado publicado durante a abertura: salvo ali, é o que entrou.
    _linePlace = LinePlace.aligned(alignment);
    _request = _Request(_anchor, delta, origin, place: _linePlace);
    _evaluate();
  }

  /// Rolagem: a vista para a inércia (ou a animação de uma tecla) em curso.
  /// Chamado por [stopMotion].
  void Function()? onProgramRequest;

  /// Rolagem: há um salto novo ([landings]) e o estado publicado não mudou, como
  /// num `goTo` para a imagem cortada no topo, que já é o lugar salvo. Sem este
  /// aviso a vista não o saberia, e a tela não andaria.
  void Function()? onLanding;

  /// O app pediu um salto: a rolagem que ainda anda sozinha para, já no pedido
  /// e não no pouso — a inércia cancelaria um pedido que espera texto e levaria
  /// a leitura para longe do alvo. Um dedo arrastando continua a vencer.
  /// [turn] e [request] o chamam com origem `program`; o controller, também num
  /// resultado de busca já à vista, que não vira pedido.
  @internal
  void stopMotion() {
    if (!_disposed) onProgramRequest?.call();
  }

  /// Anda [deltaViews] vistas (negativo: para trás). Completa com `true`
  /// se a página na tela mudou por este pedido; `false` na borda do livro,
  /// se outro pedido o superou, ou se a sessão acabou.
  Future<bool> turn(int deltaViews, PageChangeOrigin origin) {
    if (_disposed || _status is ReaderFailed) return Future.value(false);
    if (origin == PageChangeOrigin.program) stopMotion();
    // Virada por gesto ou acessibilidade: a resposta de link pendente não
    // sai sobre a página nova. A virada por teclado cancela pelo relato do
    // app (`reportInteraction(key)` antes de `next()`), não pela origem.
    if (origin == PageChangeOrigin.gesture ||
        origin == PageChangeOrigin.accessibility) {
      cancelPendingLink();
      _userMoves++;
    }
    // Pedido novo: a vizinha puxada não disputa com o destino dele, e a
    // janela da rolagem volta ao repouso.
    _urged = null;
    _window = kRestingWindow;
    _dropDemands();
    final completer = Completer<bool>();
    final request = _request;
    if (request != null) {
      request
        ..delta += deltaViews
        ..origin = origin
        ..waiters.add(completer);
    } else {
      _request = _Request(_current == null ? _anchor : null, deltaViews, origin)
        ..waiters.add(completer);
    }
    _evaluate();
    return completer.future;
  }

  /// Anda uma vista no sentido [step] só se a troca acontece já: nada espera
  /// por ela na fila, onde uma repaginação a levaria para outro texto. Devolve
  /// `false` se não deu; a vizinha por montar passa a ser urgente.
  @internal
  bool turnNow(int step, PageChangeOrigin origin) {
    if (_disposed || _paused || _request != null || _status is! ReaderReady) {
      return false;
    }
    final keys = step > 0 ? _nextView : _previousView;
    if (keys.isEmpty ||
        _viewKeys(keys.first) == null ||
        keys.any((k) => _pages.snapshotOf(k) == null)) {
      urgeNeighbor(forward: step > 0);
      return false;
    }
    unawaited(turn(step, origin));
    return true;
  }

  /// Um arrasto começou a puxar a vista vizinha (a seguinte se [forward];
  /// senão a anterior): se ela ainda não tem snapshot, passa a ser montada
  /// em fatias urgentes, como a vista na tela. As vizinhas são montadas no
  /// fundo, que anda nos quadros de uma animação contínua mas pode não ter
  /// terminado quando o arrasto começa: com isto, o arrasto não espera por
  /// ela (#53; reserva desde a Task 3.1).
  /// Vizinha já pronta (o caso comum): nada muda. Vale enquanto a página na
  /// tela é a de agora.
  ///
  /// Devolve `false` se a vizinha ainda não é conhecida (o capítulo dela
  /// não chegou, ou a sessão está reconfigurando): o arrasto tenta de novo
  /// no movimento seguinte.
  bool urgeNeighbor({required bool forward}) {
    if (_disposed || _paused) return false;
    final current = _current;
    if (current == null || current.generation != _generation) return false;
    final keys = forward ? _nextView : _previousView;
    if (keys.isEmpty) return false;
    if (keys.every((k) => _pages.snapshotOf(k) != null)) return true;
    _urged = (from: current, keys: keys);
    _mount();
    return true;
  }

  /// O tema vai mudar: a vizinha puxada por um arrasto volta ao fundo
  /// (não é remontada como urgente fora da tela).
  void forgetUrgedNeighbor() {
    if (_disposed || _urged == null) return;
    _urged = null;
    _mount();
  }

  /// Vai para [position] (já resolvida contra o spine), na rolagem com
  /// [alignment] ([normalizeAlignment]). Completa como [turn]. Com [tocEntry],
  /// é o salto para essa entrada: se ela é do sumário, dá o nome do capítulo até
  /// o leitor se mexer.
  Future<bool> request(
    DocumentPosition position,
    PageChangeOrigin origin, {
    double alignment = 0,
    NavPoint? tocEntry,
  }) {
    if (_disposed || _status is ReaderFailed) return Future.value(false);
    if (origin == PageChangeOrigin.program) stopMotion();
    _urged = null;
    _window = kRestingWindow;
    _dropDemands();
    final completer = Completer<bool>();
    _request?.complete(false);
    _request = _Request.jump(
      _withHref(position),
      origin,
      place: LinePlace.aligned(normalizeAlignment(alignment)),
      tocEntry: tocEntry,
    )..waiters.add(completer);
    _evaluate();
    return completer.future;
  }

  /// Um sinal de atividade de leitura (gesto interno, teclado ou fala
  /// relatados pelo app): emite [ReaderInteraction]. Todo [kind] exceto
  /// [InteractionKind.speech] também descarta a resposta de link pendente.
  void reportInteraction(InteractionKind kind) {
    if (_disposed) return;
    // Uma interação nova invalida a resposta de link pendente (o toque num
    // link volta a pedir depois daqui). A fala não: chega a cada frase e
    // não é um gesto; se cancelasse, um toque em nota durante o TTS
    // falharia em silêncio.
    if (kind != InteractionKind.speech) cancelPendingLink();
    // Só o que move a leitura conta como movimento do usuário: toque
    // (menu), seleção, fala e tecla não (a tecla vem seguida de `next()`,
    // um pedido da API). A acessibilidade também não: o relato vem antes
    // de ativar um link ou nota; a virada e a rolagem dela contam pela
    // origem, em [turn] e [focusScroll].
    if (kind == InteractionKind.drag || kind == InteractionKind.scroll) {
      _userMoves++;
    }
    _events.add(ReaderInteraction(kind: kind));
  }

  /// A vista está em repouso (a virada ou a rolagem terminou): se a âncora
  /// mudou por um movimento desde a última assentada, emite
  /// `PositionSettled`. Não publica estado (pode ser chamado dentro do
  /// `setState` da vista).
  void viewSettled() {
    if (_disposed ||
        _paused ||
        _request != null ||
        _status is! ReaderReady ||
        _moveOrigin == null ||
        _anchor == _lastSettled) {
      return;
    }
    _lastSettled = _anchor;
    _events.add(
      PositionSettled(
        origin: _moveOrigin!,
        position: _anchor,
        progress: _state.progress,
      ),
    );
  }

  /// O usuário moveu a vista com [origin] (a rolagem, mesmo sem trocar a
  /// linha do topo, que [focusScroll] não vê): a origem do fim do livro.
  @internal
  void noteUserMove(PageChangeOrigin origin) => _endOrigin = origin;

  /// A vista informa se está parada ([atRest]: sem arraste, virada nem
  /// rolagem, e sem a pausa do repouso por cumprir) e se o fim do que ela
  /// mostra está na tela ([endVisible]: na paginada, sempre; na rolagem, o
  /// fim do conteúdo, não só o começo da última faixa). Com os dois e o fim
  /// exato do livro, emite [BookEndReached]. Vem depois de [viewSettled] e,
  /// diferente dele, vale sem movimento (abertura, repaginação, o capítulo
  /// seguinte que completa): só a vista chama, então sem leitor na tela nada
  /// sai.
  @internal
  void reportRest({required bool atRest, required bool endVisible}) {
    if (_disposed || !atRest || !endVisible) return;
    _checkBookEnd();
  }

  /// A vista na tela inclui a última página do livro, com tudo depois dela
  /// conhecido (nunca por estimativa: um capítulo incompleto não é o fim).
  bool get _showsExactEnd {
    final current = _current;
    if (current == null || current.generation != _generation) return false;
    final last = _view.isEmpty ? current : _view.last;
    return _move(last, 1).$1 == _Move.edge;
  }

  void _checkBookEnd() {
    if (_bookEndReached ||
        _paused ||
        _request != null ||
        _status is! ReaderReady ||
        !_showsExactEnd) {
      return;
    }
    _bookEndReached = true;
    _events.add(BookEndReached(origin: _endOrigin ?? _openOrigin));
  }

  /// Há um pedido de navegação (virar, `goTo`, repaginação) esperando a
  /// página ficar pronta. A rolagem não informa um topo que não veio do
  /// usuário enquanto isso: [focusScroll] cancelaria o pedido.
  bool get hasPendingRequest => _request != null;

  /// Rolagem contínua: o topo visível é [top] e as faixas visíveis são
  /// [visible] (em ordem). A posição publicada passa a ser [top] e a página atual,
  /// [current] (a faixa do topo visível; sem ela, ou fora de [visible], a
  /// primeira: as de cima dela, sob a barra de status, #88, continuam
  /// montadas); se a página atual mudou, emite `PageChanged(origin)`. [moved]: o
  /// usuário está rolando ([userMoves]).
  ///
  /// O lugar salvo ([anchor]) só vai para [top] com [scrolled] (a rolagem do
  /// usuário mudou o deslocamento), que é um movimento para o próximo
  /// [viewSettled]; ou com [refine] (o topo de antes saiu sem o texto da
  /// faixa), se ele era o topo — uma âncora já assentada continua assentada.
  /// Fora disso (salto, relayout), fica no trecho pedido, mesmo que ele não
  /// chegue ao topo (o fim do livro).
  ///
  /// [window] é a janela pela velocidade ([scrollWindowFor]): em movimento,
  /// as faixas dela são montadas em fatias urgentes à frente, na ordem de
  /// prioridade; em repouso, as ±1 no fundo.
  ///
  /// Com [top] `null` (o topo está além das faixas prontas do capítulo dele),
  /// só monta e pede [visible]: a posição, a página atual, os eventos e o
  /// repouso continuam os da última posição exata ([topUnknown]).
  void focusScroll(
    DocumentPosition? top,
    List<PageKey> visible, {
    required PageChangeOrigin origin,
    required bool moved,
    bool scrolled = false,
    bool refine = false,
    PageKey? current,
    ScrollWindow window = kRestingWindow,
  }) {
    if (_disposed || _paused || _status is! ReaderReady) return;
    if (moved) _userMoves++;
    final keys = [
      for (final k in visible)
        if (k.generation == _generation) k,
    ];
    if (keys.isEmpty) return;
    _request?.complete(false);
    _request = null;
    _stopRepaginating();
    if (top == null) {
      _topUnknown = true;
      _view = keys;
      _window = window;
      _refreshNeighbors();
      _mount();
      _focusMounted();
      _publish();
      return;
    }
    _topUnknown = false;
    final previous = _current;
    final shown = current != null && keys.contains(current)
        ? current
        : keys.first;
    _current = shown;
    final place = _withHref(top);
    if (scrolled) {
      _follow(place, shown, origin);
    } else if (refine && _anchor == _scrollTop) {
      if (_anchor == _lastSettled) _lastSettled = place;
      // O destino do sumário é o mesmo lugar, agora com o texto.
      if (_tocTarget case (:final entry, :final target)
          when target == _anchor) {
        _tocTarget = (entry: entry, target: place);
      }
      _anchor = place;
      _linePlace = LinePlace.top;
      _targetStrip = shown;
    }
    _scrollTop = place;
    _view = keys;
    _window = window;
    _refreshNeighbors();
    _mount();
    _focusMounted();
    if (previous == null || !_samePage(previous, shown)) {
      _emitPageChanged(origin);
    }
    _publish();
  }

  /// Rolagem: o usuário rolou sem mudar a linha do topo nem as faixas: solta o
  /// alvo do último salto, e o lugar salvo passa a ser o topo visível.
  void releaseTarget(PageChangeOrigin origin) {
    final top = _scrollTop;
    final current = _current;
    if (_disposed || _paused || _request != null || _status is! ReaderReady) {
      return;
    }
    if (top == null || current == null) return;
    // Onde o leitor deixou a linha ([holdLine]) fica até a rolagem parar.
    if (top == _anchor && _linePlace.alignment == 0) return;
    _follow(top, current, origin);
    _publish();
  }

  /// O usuário levou a leitura a [place], na faixa [strip].
  void _follow(DocumentPosition place, PageKey strip, PageChangeOrigin origin) {
    if (place != _anchor) _moveOrigin = origin;
    _anchor = place;
    _linePlace = LinePlace.top;
    _targetStrip = strip;
  }

  /// Rolagem: o usuário parou de rolar com a linha do topo ([anchor]) em
  /// [line]. Fica até ele se mexer: mudar e desfazer uma preferência devolve a
  /// tela ao mesmo lugar.
  void holdLine(HeldLine? line) {
    if (_disposed || _anchor != _scrollTop) return;
    _linePlace = line == null ? LinePlace.top : LinePlace.held(line);
  }

  /// Rolagem: a faixa do lugar salvo ([anchor]), a que o salto leva à tela.
  /// Não é sempre a do topo ([currentPage]): no fim do livro, ela fica mais
  /// abaixo.
  PageKey? get targetStrip => _targetStrip;
  PageKey? _targetStrip;

  /// Rolagem: o topo visível está num trecho ainda sem texto; a âncora e a
  /// página atual são as de antes de ele chegar ali. Um pedido atendido volta
  /// a dar a posição.
  bool get topUnknown => _topUnknown;
  bool _topUnknown = false;

  /// Rolagem: a faixa em que o topo está, num trecho ainda sem texto (ela
  /// pode nem existir ainda); `null` num trecho pronto. É de onde [turn]
  /// anda.
  PageKey? topPlace;

  /// Quantos pedidos de lugar já foram atendidos, também o que cai na faixa já
  /// na tela ou no lugar em que a leitura já estava: a vista faz um salto a
  /// cada um. Uma virada na borda do livro não conta. Nada tem com
  /// [_viewChanges], que conta o que chegou à tela.
  int get landings => _landings;
  int _landings = 0;

  /// Os [landings] já publicados.
  int _publishedLandings = 0;

  /// Rolagem: só a janela mudou ([window]: `N` mudou de degrau, o sentido
  /// inverteu, ou o leitor parou). Refaz a janela, a montagem e o foco; não
  /// mexe na âncora, nos movimentos do usuário ([userMoves]) nem emite
  /// `PageChanged`. Ignorado com um pedido esperando (ele manda na
  /// montagem e volta a janela ao repouso) ou fora da rolagem.
  void updateScrollWindow(ScrollWindow window) {
    if (_disposed ||
        _paused ||
        _status is! ReaderReady ||
        _request != null ||
        _paginator.config.mode != ReadingMode.scroll ||
        window == _window) {
      return;
    }
    _window = window;
    _refreshNeighbors();
    _mount();
    _focusMounted();
  }

  /// Rolagem: os capítulos ainda não postos que a vista pede com prazo
  /// ([chapterDemandsInView]), passados ao agendador sem repetir a mesma
  /// lista. Ignorado fora da rolagem, durante uma repaginação ou com um
  /// pedido esperando (ele zera as demandas, e a vista volta a pedir
  /// depois do salto).
  void demandChapters(List<ChapterDemand> demands) {
    if (_disposed ||
        _paused ||
        _status is! ReaderReady ||
        _request != null ||
        _paginator.config.mode != ReadingMode.scroll ||
        _sameDemands(demands, _demands)) {
      return;
    }
    _demands = List.unmodifiable(demands);
    _scheduler.demandChapters(_demands);
  }

  /// Rolagem: o capítulo na tela ainda em montagem ([spine]), ou `null`, e
  /// se o leitor chega logo ao fim do que está pronto
  /// ([LayoutScheduler.demandRest]). Ignorado como [demandChapters].
  void demandRest(int? spine, {required bool urgent, int? beside}) {
    if (_disposed ||
        _paused ||
        _status is! ReaderReady ||
        _request != null ||
        _paginator.config.mode != ReadingMode.scroll ||
        (spine, urgent, beside) == _rest) {
      return;
    }
    _rest = (spine, urgent, beside);
    _scheduler.demandRest(spine, urgent: urgent, beside: beside);
  }

  (int?, bool, int?) _rest = (null, false, null);

  /// Os capítulos pedidos de agora (testes).
  @visibleForTesting
  List<ChapterDemand> get debugDemands => _demands;

  /// O resto pedido antes do pedido em curso ([_dropDemands]): volta se ele
  /// acaba na mesma tela, porque a vista, parada, não o pediria de novo.
  (int?, bool, int?) _restBefore = (null, false, null);

  void _restoreRest() {
    final (spine, urgent, beside) = _restBefore;
    if (spine != null) demandRest(spine, urgent: urgent, beside: beside);
  }

  /// Zera as demandas de capítulo (o agendador solta os capítulos).
  void _dropDemands() {
    if (_rest.$1 != null) {
      _restBefore = _rest;
      _rest = (null, false, null);
      _scheduler.demandRest(null, urgent: false);
    }
    if (_demands.isEmpty) return;
    _demands = const [];
    _scheduler.demandChapters(const []);
  }

  static bool _sameDemands(List<ChapterDemand> a, List<ChapterDemand> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Rolagem: a área segura que a vista recebe do `MediaQuery` (#88). O
  /// salto pousa abaixo do recuo de cima, e o que está sob os recuos não
  /// está na vista ([isInView]). Não repagina nem notifica: a vista o
  /// atualiza a cada build, e só os próximos saltos e consultas o leem.
  ScrollInsets scrollInsets = ScrollInsets.zero;

  /// As vistas registram onde cada página está na área do leitor (para
  /// os ganchos do SP7).
  void setViewGeometry(List<(PageKey page, ui.Rect rectInViewport)> pages) {
    if (_disposed) return;
    final changed = !_sameList(pages, _geometry);
    _geometry = List.unmodifiable(pages);
    _queueSelectionAnchor();
    if (changed) _geometryChanges.ping();
  }

  /// Avisa quando a geometria registrada pelas vistas muda (as alças da
  /// seleção acompanham as páginas na tela).
  Listenable get geometryChanges => _geometryChanges;

  /// A tela ainda mostra uma configuração de layout que já não é a pedida
  /// (repaginando, reconfigurando ou com a página da geração nova por
  /// vir): as alças da seleção ficam escondidas.
  bool get layoutPending {
    if (_disposed) return true;
    final current = _current;
    return _paused ||
        _state.isRepaginating ||
        (current != null && current.generation != _generation);
  }

  /// A vista saiu da árvore (`dispose`): nada mais está na tela até outra
  /// registrar. As vistas registram depois do quadro, então a que entra
  /// numa troca de modo registra depois de a que sai limpar.
  void clearViewGeometry() {
    final had = _geometry.isNotEmpty;
    _geometry = const [];
    _geometryCache.clear();
    _queueSelectionAnchor();
    // A vista sai no `dispose` (árvore travada): o aviso vai depois.
    if (had && !_disposed) {
      scheduleMicrotask(() {
        if (!_disposed) _geometryChanges.ping();
      });
    }
  }

  /// A geometria da página [key], guardada enquanto o snapshot dela na loja
  /// tem o mesmo conteúdo (uma troca de geração dá outra chave; uma página
  /// reposta ou fora da loja, outra construção ou `null`). `null` se a
  /// página não tem snapshot.
  PageGeometry? geometryOf(PageKey key) {
    if (_disposed) return null;
    final content = _pages.snapshotOf(key)?.content;
    if (content == null) {
      _geometryCache.remove(key);
      return null;
    }
    final cached = _geometryCache[key];
    if (cached != null && identical(cached.content, content)) {
      return cached.geometry;
    }
    debugGeometryBuilds++;
    final geometry = pageGeometryOf(content);
    _geometryCache[key] = _CachedGeometry(content, geometry);
    return geometry;
  }

  /// Tira do cache as geometrias de páginas que saíram da loja.
  void _pruneGeometry() {
    if (_geometryCache.isEmpty) return;
    _geometryCache.removeWhere(
      (key, entry) =>
          !identical(_pages.snapshotOf(key)?.content, entry.content),
    );
  }

  /// As páginas na tela, na ordem da última geometria registrada (a de
  /// cima por último), com o intervalo de cada uma. Páginas sem snapshot
  /// ficam de fora. Vazia sem vista na árvore.
  List<VisiblePage> get visiblePages {
    if (_disposed || _geometry.isEmpty) return const [];
    final out = <VisiblePage>[];
    for (final (key, rect) in _geometry) {
      final content = _pages.snapshotOf(key)?.content;
      if (content == null) continue;
      out.add(
        VisiblePage(
          key: key,
          rect: rect,
          start: content.start,
          end: _pageEnd(key),
        ),
      );
    }
    return List.unmodifiable(out);
  }

  /// O fim do intervalo de [key]: o início da página seguinte do mesmo
  /// capítulo no índice; senão (última página, ou página de uma geração
  /// anterior durante a repaginação, que o índice já não descreve), o fim
  /// do capítulo.
  DocumentPosition _pageEnd(PageKey key) {
    final n = _globalOf(key);
    if (n != null && key.local + 1 < _paginator.index.pageCountOf(key.spine)) {
      return _paginator.positionOf(n + 1);
    }
    final nodes = _paginator.nodeCountOf(key.spine) ?? _unknownChapterEnd;
    return DocumentPosition(key.spine, nodes, 0);
  }

  /// Fim de capítulo de documento não carregado (maior que qualquer nó).
  static const int _unknownChapterEnd = 1 << 30;

  /// A palavra sob [viewportPoint] (coordenadas da área do leitor), como
  /// `wordRangeAtPoint` na página de cima que contém o ponto; `null` fora
  /// das páginas, sem texto ou em espaço. Nunca lança.
  ({DocumentPosition start, DocumentPosition end})? wordAt(
    ui.Offset viewportPoint,
  ) {
    if (_disposed) return null;
    try {
      for (final (key, rect) in _geometry.reversed) {
        if (!_inRect(rect, viewportPoint)) continue;
        final content = _pages.snapshotOf(key)?.content;
        if (content == null) continue;
        final local = viewportPoint - rect.topLeft;
        return wordRangeAtPoint(content, local.dx, local.dy);
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// Long-press (SP7 7a, §8.3): seleciona a palavra sob [viewportPoint]
  /// (a de [wordAt]) com [adjusting] e devolve o par selecionado; `null`
  /// (nada muda) fora das páginas, sem texto ou em espaço. Uma palavra
  /// partida pela hifenização no fim de uma linha — também com a outra
  /// metade na página vizinha — sai inteira: as metades se juntam pelo
  /// texto de leitura do capítulo. Nunca lança.
  ({DocumentPosition start, DocumentPosition end})? selectWordAt(
    ui.Offset viewportPoint, {
    bool adjusting = true,
  }) {
    if (_disposed) return null;
    try {
      for (final (key, rect) in _geometry.reversed) {
        if (!_inRect(rect, viewportPoint)) continue;
        final content = _pages.snapshotOf(key)?.content;
        if (content == null) continue;
        final local = viewportPoint - rect.topLeft;
        final word = wordRangeAtPoint(content, local.dx, local.dy);
        if (word == null) return null;
        final breaks = _wordBreaks(content);
        final after = breaks.contains(word.end);
        final before =
            breaks.contains(word.start) ||
            (word.start == content.start &&
                _wordBreaks(_previousPage(key)).contains(word.start));
        return _select(
          word.start,
          word.end,
          adjusting: adjusting,
          fromGesture: true,
          extend: after || before ? _wholeWord : null,
        );
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// As pontas dos parágrafos medidos de [page] que caem no meio de uma
  /// palavra (com hífen inserido ou não): o fim da primeira metade e o
  /// começo da outra, em posições do documento.
  static List<DocumentPosition> _wordBreaks(PageContent? page) {
    if (page == null) return const [];
    final out = <DocumentPosition>[];
    final spine = page.start.spineIndex;
    for (var i = 0; i < page.paragraphs.length; i++) {
      final source = page.sourceOf(i);
      if (source == null) continue;
      final map = source.map;
      if (source.startsInWord) {
        final o = -source.delta;
        out.add(DocumentPosition(spine, map.nodeAt(o), map.nodeOffsetAt(o)));
      }
      if (!source.hyphen && !source.endsInWord) continue;
      // Com hífen, o `-` é o último caractere medido (fora a marca de
      // direção que pode vir depois dele); o último antes dele que vem do
      // documento fecha a primeira metade.
      final last = insertedHyphenIndex(page.paragraphs[i].spec.text);
      for (var k = source.hyphen ? last - 1 : last; k >= 0; k--) {
        final o = k - source.delta;
        if (o < 0 || o >= map.length) break;
        if (!map.fromDocument(o)) continue;
        final end = map.sourceEndAt(o);
        out.add(DocumentPosition(spine, end.node, end.offset));
        break;
      }
    }
    return out;
  }

  /// O conteúdo da página antes de [key] no mesmo capítulo (o snapshot
  /// montado ou a página pronta no paginador), ou `null`.
  PageContent? _previousPage(PageKey key) {
    if (key.local <= 0) return null;
    final previous = PageKey(key.spine, key.local - 1, key.generation);
    final own = _pages.snapshotOf(previous)?.content;
    if (own != null) return own;
    final n = _globalOf(previous);
    return n == null ? null : _paginator.pageIfReady(n);
  }

  /// Caractere de palavra: letra, marca ou dígito (sem espaço, pontuação
  /// nem hífen).
  static final RegExp _wordChar = RegExp(r'[\p{L}\p{M}\p{N}]', unicode: true);

  /// A palavra inteira em volta de [a]..[b] no texto de leitura (que não
  /// tem os hífens da hifenização nem o U+00AD): estendida pelos caracteres
  /// de palavra contíguos dos dois lados. Os dois, e não só o da quebra:
  /// um medidor que separa palavras nos U+00AD de candidatos da linha (o
  /// falso; o ICU os ignora, UAX #29 WB4) daria só o pedaço até a quebra.
  static (DocumentPosition, DocumentPosition) _wholeWord(
    ReadingText text,
    DocumentPosition a,
    DocumentPosition b,
  ) {
    if (a.spineIndex != text.spine || b.spineIndex != text.spine) {
      return (a, b);
    }
    final chars = text.text;
    bool word(int i) => _wordChar.hasMatch(chars[i]);
    // Pelo último caractere dela: o fim de um parágrafo, como posição, pode
    // valer o começo do seguinte.
    var from = text.offsetOf(b);
    if (b.offset > 0) {
      final last = DocumentPosition(b.spineIndex, b.node, b.offset - 1);
      final i = text.offsetOf(last);
      if (i < chars.length && text.positionAt(i) == last) from = i + 1;
    }
    var o = from;
    while (o < chars.length && word(o)) {
      o++;
    }
    if (o > from) {
      final last = text.positionAt(o - 1);
      b = DocumentPosition(text.spine, last.node, last.offset + 1);
    }
    o = text.offsetOf(a);
    while (o > 0 && word(o - 1)) {
      o--;
    }
    return (text.positionAt(o), b);
  }

  /// O fim do capítulo [spine]: depois do último nó (o `text.end` do texto
  /// de leitura).
  DocumentPosition chapterEndOf(int spine) => _withHref(
    DocumentPosition(
      spine,
      _paginator.nodeCountOf(spine) ?? _unknownChapterEnd,
      0,
    ),
  );

  /// A posição do documento sob [viewportPoint] (coordenadas da área do
  /// leitor), pela última geometria registrada; `null` se o ponto não cai
  /// em página alguma (entre páginas, fora da área) ou a página não tem
  /// texto. Só translada: durante uma transição que gira ou escala a página,
  /// o resultado vale para a página parada. Nunca lança.
  DocumentPosition? positionAt(ui.Offset viewportPoint) {
    if (_disposed) return null;
    try {
      // A última da lista fica por cima (a de entrada, numa transição).
      for (final (key, rect) in _geometry.reversed) {
        if (!_inRect(rect, viewportPoint)) continue;
        final geometry = geometryOf(key);
        if (geometry == null) continue;
        return geometry.positionAt(viewportPoint - rect.topLeft);
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// As caixas de `[start, end)` nas páginas na tela, em coordenadas da área
  /// do leitor (lista vazia se nada do intervalo está nas páginas
  /// visíveis). Nunca lança.
  List<ui.Rect> rectsFor(DocumentPosition start, DocumentPosition end) {
    if (_disposed) return const [];
    final out = <ui.Rect>[];
    try {
      for (final (key, rect) in _geometry) {
        final geometry = geometryOf(key);
        if (geometry == null) continue;
        for (final r in geometry.rectsFor(start, end)) {
          out.add(r.shift(rect.topLeft));
        }
      }
    } on Object {
      return const [];
    }
    return out;
  }

  /// O capítulo de [p] no spine, ou `null`: a posição não é do livro, ou o
  /// livro nunca ficou pronto (abrindo, ou falhou ao abrir). Numa falha
  /// depois de pronto, segue respondendo: o paginador continua vivo.
  int? _spineOf(DocumentPosition p) =>
      _disposed || !_opened ? null : spineIndexOf(p, _hrefs);

  /// O capítulo do texto em [p], uma posição do livro: o arquivo dela e a
  /// última entrada do sumário que começa até ela.
  ReaderChapter chapterAtPosition(DocumentPosition p) =>
      _chapter(p.spineIndex, tocTable.entryAt(p));

  ReaderChapter _chapter(int spine, NavPoint? entry) =>
      ReaderChapter(spineIndex: spine, item: _spine[spine], tocEntry: entry);

  /// O capítulo de uma posição qualquer (`GalleyController.chapterOf`).
  ReaderChapter? chapterAt(DocumentPosition p) {
    final spine = _spineOf(p);
    return spine == null
        ? null
        : chapterAtPosition(DocumentPosition(spine, p.node, p.offset));
  }

  /// O progresso de uma posição qualquer (`GalleyController.progressOf`):
  /// a conta do [ReaderState.progress], ou `null` enquanto ela seria um
  /// palpite.
  double? progressOf(DocumentPosition p) {
    final spine = _spineOf(p);
    return spine == null
        ? null
        : _paginator.knownProgressOf(DocumentPosition(spine, p.node, p.offset));
  }

  /// [p] está na vista (SP7b, I3). Paginada: dentro do intervalo de uma
  /// das páginas na tela (`start <= p < end`). Rolagem: a primeira caixa de
  /// `[p, p + 1 unidade)` cruza a área descoberta do leitor, sem os recuos
  /// de cima e de baixo de [scrollInsets] (uma faixa só em parte na tela
  /// não basta; o que está sob a barra de status não está na vista, #88);
  /// sem caixa, não está. Sem vista, `false`.
  bool isInView(DocumentPosition p) {
    if (_disposed) return false;
    final config = _paginator.config;
    if (config.mode == ReadingMode.scroll) {
      final next = DocumentPosition(p.spineIndex, p.node, p.offset + 1);
      final boxes = rectsFor(p, next);
      if (boxes.isEmpty) return false;
      // Só os recuos verticais: um recorte lateral não muda com a rolagem,
      // e contá-lo faria cada `showSpoken` saltar sem tirar o texto dele.
      final insets = scrollInsets.within(config.viewportHeight);
      final viewport = ui.Rect.fromLTRB(
        0,
        insets.top,
        config.viewportWidth,
        config.viewportHeight - insets.bottom,
      );
      return boxes.first.overlaps(viewport);
    }
    for (final vp in visiblePages) {
      if (vp.key.spine != p.spineIndex) continue;
      if (vp.start <= p && p < vp.end) return true;
    }
    return false;
  }

  /// O início da página que mostra [p] (a da tela, se é uma delas); na
  /// rolagem, o topo visível. `null` se não se sabe, ou se não é do capítulo de
  /// [p] ou vem depois dela.
  DocumentPosition? viewStartOf(DocumentPosition p) {
    DocumentPosition? start;
    if (_paginator.config.mode == ReadingMode.scroll) {
      start = _scrollTop;
    } else {
      for (final vp in visiblePages) {
        if (vp.key.spine == p.spineIndex && vp.start <= p && p < vp.end) {
          return vp.start;
        }
      }
      final n = _paused ? null : _paginator.pageOf(p);
      if (n != null) start = _paginator.positionOf(n);
    }
    return start != null && start.spineIndex == p.spineIndex && start <= p
        ? start
        : null;
  }

  /// A união das caixas de `[start, end)` nas páginas na tela, em
  /// coordenadas da área do `GalleyReader` ([rectsFor]); [ui.Rect.zero] se
  /// nada do intervalo está na tela. Nunca lança.
  ui.Rect unionRect(DocumentPosition start, DocumentPosition end) {
    final rects = rectsFor(start, end);
    if (rects.isEmpty) return ui.Rect.zero;
    return rects.reduce((a, b) => a.expandToInclude(b));
  }

  // ------------------------------------------------------------ marcações

  /// As marcações da lista em vigor.
  List<Highlight> get highlights => marks.highlights.all;

  /// Troca as marcações: um índice novo (as de capítulos com texto no
  /// cache são ajustadas já) e uma repintura das camadas.
  set highlights(List<Highlight> value) {
    if (_disposed) return;
    final index = HighlightIndex(value);
    for (final spine in index.spines) {
      final reading = _readings?.peek(spine);
      if (reading != null) _adjust(index, reading);
    }
    marks.highlights = index;
  }

  void _adjust(HighlightIndex index, ChapterReading reading) {
    index.adjust(
      reading.spine,
      reading.text,
      (h) => _report(
        DiagnosticCodes.readingPositionOutOfText,
        'Highlight ${h.id} (${h.start}..${h.end}) does not fit in the text '
        'of chapter ${reading.spine}; drawn on the nearest range.',
      ),
    );
  }

  /// O texto de [spine] chegou (ou mudou): ajusta as marcações dele.
  void _onReadingArrived(int spine) {
    if (_disposed) return;
    final index = marks.highlights;
    if (!index.hasSpine(spine)) return;
    final reading = _readings?.peek(spine);
    if (reading == null) return;
    _adjust(index, reading);
    marks.changed();
  }

  /// A pintura achou marcações de [spine] por ajustar: pede o texto (fora
  /// da pintura, uma vez por vez).
  void _requestReading(int spine) {
    final readings = _readings;
    if (_disposed || readings == null || !_readingRequested.add(spine)) {
      return;
    }
    scheduleMicrotask(() async {
      try {
        if (_disposed) return;
        final reading = await readings.get(spine);
        if (_disposed) return;
        final index = marks.highlights;
        if (!index.hasSpine(spine) || index.isAdjusted(spine)) return;
        _adjust(index, reading);
        marks.changed();
      } on Object {
        // Sem texto (livro fechado, falha do worker): fica sem desenhar.
      } finally {
        _readingRequested.remove(spine);
      }
    });
  }

  /// Toque em [viewportPoint] (coordenadas da área do leitor): se cai em
  /// marcações desenhadas na página de cima que contém o ponto, emite
  /// [HighlightTapped] (as que contêm o ponto, a mais recente na lista
  /// primeiro; âncora: a união das caixas visíveis da primeira) e devolve
  /// `true` (o toque foi consumido). Nunca lança.
  bool tapHighlight(ui.Offset viewportPoint) {
    if (_disposed || marks.highlights.isEmpty) return false;
    try {
      for (final (key, rect) in _geometry.reversed) {
        if (!_inRect(rect, viewportPoint)) continue;
        final content = _pages.snapshotOf(key)?.content;
        if (content == null) continue;
        final range = drawnRangeOf(content);
        if (range == null) return false;
        final local = viewportPoint - rect.topLeft;
        final geometry = geometryOf(key)!;
        final hits = [
          for (final h in marks.drawable(key.spine, range.start, range.end))
            if (geometry.rectsFor(h.start, h.end).any((r) => r.contains(local)))
              h,
        ];
        if (hits.isEmpty) return false;
        final first = hits.last;
        _events.add(
          HighlightTapped(
            ids: [for (final h in hits.reversed) h.id],
            anchorRect: unionRect(first.start, first.end),
          ),
        );
        return true;
      }
    } on Object {
      return false;
    }
    return false;
  }

  // ------------------------------------------------------- links e notas

  /// Descarta a resposta de link pendente: o `NoteTapped`, o
  /// `InternalLinkTapped` ou o `LinkLongPressed` anterior não sai mais (o
  /// pedido que já está no worker termina, e o fragmento vai ao cache).
  void cancelPendingLink() {
    _linkToken++;
    _nextNote = null;
  }

  /// Toque em [viewportPoint] (coordenadas da área do leitor) num link
  /// desenhado na página de cima que contém o ponto (spec §8.4, §8.5):
  /// - externo → [ExternalLinkTapped] já;
  /// - interno → consome o toque já e pergunta ao worker, em segundo plano,
  ///   se a chamada leva a uma nota: sim → [NoteTapped]; não →
  ///   [InternalLinkTapped] (o Galley nunca salta sozinho). Só o último
  ///   toque emite; nada sai depois do [dispose].
  ///
  /// Com o texto do capítulo fora do [ReadingCache], não consome (o toque
  /// segue para a marcação, as bordas e o `onTap`) e o pede para o próximo
  /// toque. `true` se consumiu. Nunca lança.
  bool tapLink(ui.Offset viewportPoint) {
    try {
      final link = _linkUnder(viewportPoint);
      return link != null && _activateLink(link.$1, link.$2);
    } on Object {
      return false;
    }
  }

  /// Um toque em [viewportPoint] seguiria um link: a parte "achar" de
  /// [tapLink], sem ativar nem emitir nada. Nunca lança.
  bool hasLinkAt(ui.Offset viewportPoint) {
    try {
      final link = _linkUnder(viewportPoint);
      return link != null && takesLink(link.$2);
    } on Object {
      return false;
    }
  }

  /// O link desenhado sob [viewportPoint] na página de cima (o capítulo e a
  /// entrada), ou `null`. Sem o texto do capítulo, pede-o.
  (int, LinkEntry)? _linkUnder(ui.Offset viewportPoint) {
    final readings = _readings;
    if (_disposed || readings == null) return null;
    for (final (key, rect) in _geometry.reversed) {
      if (!_inRect(rect, viewportPoint)) continue;
      final geometry = geometryOf(key);
      if (geometry == null) return null;
      final local = viewportPoint - rect.topLeft;
      final p = geometry.positionAt(local);
      if (p == null) return null;
      final reading = readings.peek(key.spine);
      if (reading == null) {
        _requestLinks(key.spine);
        return null;
      }
      final entry = reading.links.linkAt(p.node);
      if (entry == null) return null;
      // A posição é a do trecho mais próximo: o ponto precisa cair numa
      // caixa do link.
      final (start, end) = _linkRange(key.spine, entry);
      if (!geometry.rectsFor(start, end).any((r) => r.contains(local))) {
        return null;
      }
      return (key.spine, entry);
    }
    return null;
  }

  /// O link [entry] leva a algum lugar: fica com o toque (ver
  /// [_activateLink]) e com o toque longo.
  bool takesLink(LinkEntry entry) => switch (entry.kind) {
    LinkKind.external => entry.external != null,
    LinkKind.internal =>
      _chapters != null && _spineOfPath.containsKey(entry.targetPath),
  };

  /// O link que toma o toque longo em [viewportPoint] (coordenadas da área do
  /// leitor), ou `null`: fora de link, num sem destino no livro ou com seleção
  /// ativa, que fica com o gesto. Nunca lança.
  LinkHit? linkHitAt(ui.Offset viewportPoint) {
    if (_disposed || selection.isActive) return null;
    try {
      final link = _linkUnder(viewportPoint);
      return link != null && takesLink(link.$2)
          ? LinkHit(owner: this, spine: link.$1, entry: link.$2)
          : null;
    } on Object {
      return null;
    }
  }

  /// O link [hit] da página foi segurado: [longPressLink] com o texto e a
  /// caixa dele na área do leitor. Nada sai se a página mudar antes da
  /// resposta, ou se o link está fora da tela. Nunca lança.
  void longPressHit(LinkHit hit, {required InteractionKind via}) {
    if (_disposed || !identical(hit.owner, this)) return;
    try {
      final reading = _readings?.peek(hit.spine);
      if (reading == null) return;
      final (start, end) = _linkRange(hit.spine, hit.entry);
      final view = _viewChanges;
      final internal = hit.entry.kind == LinkKind.internal;
      longPressLink(
        hit.spine,
        hit.entry,
        text: _linkLabel(reading.text, start, end),
        anchorRect: () {
          // Outra página já chegou, ou está por vir. O externo não espera
          // resposta: vale o que está na tela.
          if (view != _viewChanges || internal && _request != null) return null;
          final config = _paginator.config;
          final area =
              ui.Offset.zero &
              ui.Size(config.viewportWidth, config.viewportHeight);
          final rect = unionRect(start, end);
          return rect.overlaps(area) ? rect : null;
        },
        via: via,
      );
    } on Object {
      // Um gesto não derruba o leitor.
    }
  }

  /// O link [entry] do capítulo [spine] foi segurado, na página, numa nota
  /// ([fromNote]) ou numa tabela ampliada ([fromTable]): relata a interação e
  /// emite [LinkLongPressed]. O externo sai já; o interno, quando o worker diz
  /// se é nota, como em [tapLink]. [anchorRect] é lida ao emitir; `null`: não
  /// emite. `false` se o link não toma o gesto.
  bool longPressLink(
    int spine,
    LinkEntry entry, {
    required String text,
    required ui.Rect? Function() anchorRect,
    required InteractionKind via,
    bool fromNote = false,
    bool fromTable = false,
  }) {
    if (_disposed || !takesLink(entry)) return false;
    // Antes do pedido: depois, o relato cancelaria a própria resposta.
    reportInteraction(via);
    return _activateLink(
      spine,
      entry,
      fromNote: fromNote,
      fromTable: fromTable,
      hold: (text: text, anchorRect: anchorRect),
    );
  }

  // ------------------------------------------------- alvos de ativação

  /// O alvo de [targets] sob [viewportPoint] (coordenadas da área do
  /// leitor), ou `null`. Seleção ativa e link vencem o alvo; a borda de
  /// virar é da vista. Nunca lança.
  ActivationHit? activationAt(
    ui.Offset viewportPoint,
    Set<ActivationTarget> targets,
  ) {
    if (_disposed || targets.isEmpty || selection.isActive) return null;
    try {
      final hit = _targetUnder(viewportPoint, targets);
      if (hit == null) return null;
      return hasLinkAt(viewportPoint) ? null : hit;
    } on Object {
      return null;
    }
  }

  /// O alvo sob [viewportPoint] ainda é o de [hit] (a página não mudou
  /// enquanto o toque esperava). Nunca lança.
  bool isStillAt(ActivationHit hit, ui.Offset viewportPoint) {
    if (_disposed) return false;
    try {
      return hit.isSameAs(_targetUnder(viewportPoint, {hit.target}));
    } on Object {
      return false;
    }
  }

  /// A ação do leitor de tela para a imagem do elemento [node] na página
  /// [key], ou `null` se ela não é um alvo (numa com link, a ação é a do
  /// link). Dispara na hora. Nunca lança.
  ui.VoidCallback? imageActionOf(PageKey key, int node) {
    if (_disposed) return null;
    try {
      final item = _imageOn(key, node);
      if (item == null || !_isImageTarget(key.spine, item)) return null;
    } on Object {
      return null;
    }
    return () {
      if (_disposed) return;
      final item = _imageOn(key, node);
      final hit = item == null
          ? null
          : _hitOf(ActivationTarget.image, key, node);
      if (hit != null) activate(hit, via: InteractionKind.accessibility);
    };
  }

  /// As tabelas-alvo da página [key] para o leitor de tela, uma vez cada (a
  /// de dentro de outra é da de fora). O nome é o da legenda; sem ela,
  /// [label], o do app; sem os dois, o começo do texto. A que não tem nada que
  /// ler não ganha nó. A ação dispara na hora.
  ///
  /// Sem o texto do capítulo, pede-o e devolve a lista vazia ([linkSemantics]
  /// avisa quando ele chega). Nunca lança.
  List<PageTableNode> tableNodesOf(PageKey key, {String? label}) {
    final readings = _readings;
    if (_disposed || readings == null) return const [];
    try {
      final content = _pages.snapshotOf(key)?.content;
      if (content == null) return const [];
      final targets = _tableTargets(content);
      final out = <PageTableNode>[];
      for (final item in content.items) {
        if (item is! TableRegionItem) continue;
        final node = item.node;
        if (_outermostTable(key.spine, targets, node) != node) continue;
        final rect = _drawnRect(content, _rectOf(item.rect));
        if (rect.isEmpty) continue;
        final reading = readings.peek(key.spine);
        if (reading == null) {
          _requestLinks(key.spine);
          return const [];
        }
        final (name, ofBook) = _tableName(key.spine, node, reading.text, label);
        if (name.isEmpty) continue;
        out.add((
          label: name,
          ofBook: ofBook,
          rect: rect,
          onTap: () {
            final hit = _hitOf(ActivationTarget.table, key, node);
            if (hit != null) activate(hit, via: InteractionKind.accessibility);
          },
        ));
      }
      return out;
    } on Object {
      return const [];
    }
  }

  /// O nome da tabela do elemento [node] e se ele vem do livro.
  (String, bool) _tableName(
    int spine,
    int node,
    ReadingText text,
    String? label,
  ) {
    final tree = _paginator.treeOf(spine);
    if (tree != null) {
      // A legenda é o primeiro elemento da tabela.
      var first = tree.firstChildOf(node);
      while (first >= 0 && tree.kindOf(first) != NodeKind.element) {
        first = tree.nextSiblingOf(first);
      }
      if (first >= 0 &&
          tree.localNameOf(first) == 'caption' &&
          tree.namespaceOf(first) == Namespaces.xhtml) {
        final caption = _headOf(text, spine, first, subtreeEnd(tree, first));
        if (caption.isNotEmpty) return (caption, true);
      }
    }
    final own = label?.trim() ?? '';
    if (own.isNotEmpty) return (own, false);
    final end = tree == null ? text.nodeCount : subtreeEnd(tree, node);
    return (_headOf(text, spine, node, end), true);
  }

  /// O começo do texto dos nós `[from, to)`, numa linha só, com no máximo
  /// [_kTableNameLength] caracteres mais as reticências; sem texto, o dos
  /// `alt` das imagens deles.
  static String _headOf(ReadingText text, int spine, int from, int to) {
    final start = DocumentPosition(spine, from, 0);
    final end = DocumentPosition(spine, to, 0);
    final a = text.offsetOf(start);
    final b = text.endOffsetOf(end);
    // Só o começo: a tabela pode ter milhares de células.
    var cut = math.min(b, a + 4 * _kTableNameLength);
    var head = a < cut ? _oneLine(text.text.substring(a, cut)) : '';
    if (head.isEmpty) {
      cut = b;
      head = _oneLine(_linkLabel(text, start, end));
    }
    if (head.length <= _kTableNameLength) return cut < b ? '$head…' : head;
    var last = head.lastIndexOf(' ', _kTableNameLength);
    if (last <= 0) {
      last = _kTableNameLength;
      // Não parte um par substituto.
      if (head.codeUnitAt(last - 1) & 0xFC00 == 0xD800) last--;
    }
    return '${head.substring(0, last)}…';
  }

  static String _oneLine(String s) =>
      s.replaceAll('\uFFFC', '').replaceAll(_blanks, ' ').trim();

  /// Ativa [hit] (toque duplo ou leitor de tela, [via]): emite o
  /// [ReaderInteraction] e o evento do alvo, com o retângulo de agora. Nada
  /// sai se o alvo é de outro livro ou saiu da tela. Nunca lança.
  void activate(ActivationHit hit, {required InteractionKind via}) {
    if (_disposed || !identical(hit.owner, this)) return;
    try {
      switch (hit.target) {
        case ActivationTarget.image:
          _activateImage(hit, via);
        case ActivationTarget.table:
          _activateTable(hit, via);
      }
    } on Object {
      // Sem evento.
    }
  }

  void _activateImage(ActivationHit hit, InteractionKind via) {
    final item = _imageOn(hit.page, hit.node);
    final rect = _visibleRect(hit.target, hit.page, hit.node);
    final size = item == null ? null : _paginator.imageSizeOf(item.path);
    final create = _imageOf;
    if (item == null || rect == null || size == null || create == null) return;
    final image = create(
      href: item.path,
      position: _withHref(DocumentPosition(hit.spine, hit.node, 0)),
      naturalSize: ui.Size(size.width, size.height),
      alt: item.alt?.trim(),
    );
    reportInteraction(via);
    _events.add(ImageActivated(image: image, anchorRect: rect));
  }

  void _activateTable(ActivationHit hit, InteractionKind via) {
    final content = _pages.snapshotOf(hit.page)?.content;
    final rect = _visibleRect(hit.target, hit.page, hit.node);
    if (content == null || rect == null) return;
    for (final item in content.items) {
      if (item is! TableRegionItem || item.node != hit.node) continue;
      final table = ReaderTable(
        position: _withHref(DocumentPosition(hit.spine, hit.node, 0)),
        naturalWidth: item.naturalWidth,
        isSqueezed: item.squeezed,
        bookFingerprint: _bookFingerprint,
      );
      reportInteraction(via);
      _events.add(TableActivated(table: table, anchorRect: rect));
      return;
    }
  }

  /// A imagem do elemento [node] na página [key], ou `null`.
  ImageItem? _imageOn(PageKey key, int node) {
    final content = _pages.snapshotOf(key)?.content;
    if (content == null) return null;
    for (final item in content.items) {
      if (item is ImageItem && item.node == node) return item;
    }
    return null;
  }

  /// O alvo de [targets] desenhado sob [viewportPoint]; a imagem vence a
  /// tabela em que está.
  ActivationHit? _targetUnder(
    ui.Offset viewportPoint,
    Set<ActivationTarget> targets,
  ) {
    for (final (key, rect) in _geometry.reversed) {
      if (!_inRect(rect, viewportPoint)) continue;
      final content = _pages.snapshotOf(key)?.content;
      if (content == null) return null;
      final local = viewportPoint - rect.topLeft;
      // O pintado por último está por cima.
      for (final item in content.items.reversed) {
        if (item is! ImageItem) continue;
        if (!_drawnRect(content, _paintedRect(item)).contains(local)) continue;
        if (targets.contains(ActivationTarget.image) &&
            _isImageTarget(key.spine, item)) {
          return _hitOf(ActivationTarget.image, key, item.node);
        }
        if (_isLinked(key.spine, item.node)) return null;
        break;
      }
      if (!targets.contains(ActivationTarget.table)) return null;
      for (final item in content.items) {
        if (item is! TableRegionItem) continue;
        if (!_drawnRect(content, _rectOf(item.rect)).contains(local)) continue;
        final node = _outermostTable(
          key.spine,
          _tableTargets(content),
          item.node,
        );
        return _hitOf(ActivationTarget.table, key, node);
      }
      return null;
    }
    return null;
  }

  /// Os elementos das tabelas-alvo de [content].
  static Set<int> _tableTargets(PageContent content) => {
    for (final item in content.items)
      if (item is TableRegionItem) item.node,
  };

  /// A tabela de [targets] mais de fora em que a do elemento [node] está (ela
  /// mesma, se nenhuma).
  int _outermostTable(int spine, Set<int> targets, int node) {
    final tree = targets.length < 2 ? null : _paginator.treeOf(spine);
    if (tree == null) return node;
    var out = node;
    for (var n = tree.parentOf(node); n >= 0; n = tree.parentOf(n)) {
      if (targets.contains(n)) out = n;
    }
    return out;
  }

  /// A imagem [item] do capítulo [spine] vale a ampliação: não é enfeite
  /// (`alt=""`), não é pequena, foi lida e não está num link.
  bool _isImageTarget(int spine, ImageItem item) {
    final alt = item.alt;
    if (alt != null && alt.trim().isEmpty) return false;
    final painted = _paintedRect(item);
    if (!(painted.longestSide >= kMinImageTarget)) return false;
    if (_paginator.imageSizeOf(item.path) == null) return false;
    return !_isLinked(spine, item.node);
  }

  /// O elemento [node] de [spine] está num link que fica com o toque. Antes
  /// de o texto do capítulo chegar, pela árvore: o primeiro toque numa
  /// imagem com link não pode abri-la.
  bool _isLinked(int spine, int node) {
    final reading = _readings?.peek(spine);
    if (reading != null) {
      final entry = reading.links.linkAt(node);
      return entry != null && takesLink(entry);
    }
    final tree = _paginator.treeOf(spine);
    if (tree == null) return false;
    for (var n = node; n >= 0; n = tree.parentOf(n)) {
      if (tree.kindOf(n) == NodeKind.element &&
          tree.localNameOf(n) == 'a' &&
          tree.namespaceOf(n) == Namespaces.xhtml &&
          tree.attribute(n, Namespaces.none, 'href') != null) {
        return true;
      }
    }
    return false;
  }

  ActivationHit? _hitOf(ActivationTarget target, PageKey key, int node) {
    final rect = _visibleRect(target, key, node);
    return rect == null
        ? null
        : ActivationHit(
            owner: this,
            target: target,
            page: key,
            node: node,
            anchorRect: rect,
          );
  }

  /// A parte visível do alvo [node] na página [key], na área do leitor; na
  /// rolagem, a união das partes de todas as faixas na tela. `null` se nada
  /// dele está na tela.
  ui.Rect? _visibleRect(ActivationTarget target, PageKey key, int node) {
    final config = _paginator.config;
    final scroll = config.mode == ReadingMode.scroll;
    final area = ui.Rect.fromLTWH(
      0,
      0,
      config.viewportWidth,
      config.viewportHeight,
    );
    ui.Rect? out;
    for (final (page, rect) in _geometry) {
      if (scroll ? page.spine != key.spine : page != key) continue;
      final content = _pages.snapshotOf(page)?.content;
      if (content == null) continue;
      for (final item in content.items) {
        final drawn = switch (item) {
          ImageItem() when target == ActivationTarget.image =>
            item.node == node ? _paintedRect(item) : null,
          TableRegionItem() when target == ActivationTarget.table =>
            item.node == node ? _rectOf(item.rect) : null,
          _ => null,
        };
        if (drawn == null) continue;
        final part = _drawnRect(
          content,
          drawn,
        ).shift(rect.topLeft).intersect(area);
        if (part.isEmpty) continue;
        out = out?.expandToInclude(part) ?? part;
      }
    }
    return out;
  }

  static ui.Rect _rectOf(LayoutRect r) =>
      ui.Rect.fromLTWH(r.left, r.top, r.width, r.height);

  /// A parte da caixa de [item] que a imagem ocupa, pelo `object-fit`, em
  /// coordenadas da página (ver o pintor); o resto da caixa é página.
  ui.Rect _paintedRect(ImageItem item) {
    final box = _rectOf(item.rect);
    final size = _paginator.imageSizeOf(item.path);
    if (size == null || !(size.width > 0 && size.height > 0)) return box;
    final (width, height) = fittedImageSize(
      item.objectFit,
      boxWidth: box.width,
      boxHeight: box.height,
      width: size.width,
      height: size.height,
    );
    return ui.Rect.fromCenter(
      center: box.center,
      width: width,
      height: height,
    ).intersect(box);
  }

  /// [rect] recortado na área de conteúdo de [page], como a pintura.
  static ui.Rect _drawnRect(PageContent page, ui.Rect rect) => ui.Rect.fromLTRB(
    math.max(rect.left, page.clip.left),
    math.max(rect.top, page.clip.top),
    math.min(rect.right, page.clip.right),
    math.min(rect.bottom, page.clip.bottom),
  );

  /// O fragmento da nota [note] guardado na sessão, ou `null` (não pedido,
  /// a chamada não leva a uma nota, ou já liberado). Para o
  /// `GalleyNoteView`.
  NoteFragment? noteFragmentOf(ReaderNote note) {
    if (_disposed) return null;
    return _notes[_noteKey(note)];
  }

  /// A nota [note] deixou de ser necessária (o popup fechou): tira o
  /// fragmento dela do cache e libera a época dele no worker.
  void releaseNote(ReaderNote note) {
    final key = _noteKey(note);
    if (!_notes.containsKey(key)) return;
    _releaseFragment(_notes.remove(key));
    _notesChanged.ping();
  }

  /// O fragmento da nota [note]: o do cache, ou pedido de novo ao worker
  /// (saiu do cache numa troca de estilo ou pelo LRU) e guardado. `null`
  /// se a chamada não leva mais a uma nota, se a sessão fechou ou se o
  /// worker falhou. Para o `GalleyNoteView`.
  Future<NoteFragment?> loadNote(ReaderNote note) async {
    final chapters = _chapters;
    if (_disposed || chapters == null) return null;
    final key = _noteKey(note);
    if (_notes.containsKey(key)) return _notes[key];
    final generation = _noteGeneration;
    NoteFragment? fragment;
    try {
      fragment = await chapters.noteFragment(
        key.$1,
        key.$2,
        callSuperscript: _callSuperscript(key.$1, key.$2),
      );
    } on Object {
      return null;
    }
    if (_disposed || generation != _noteGeneration) {
      _releaseFragment(fragment);
      return null;
    }
    // Outro pedido guardou um antes: fica o guardado.
    if (_notes.containsKey(key)) {
      _releaseFragment(fragment);
      return _notes[key];
    }
    _rememberNote(key, fragment);
    return fragment;
  }

  /// Toque (ou ação de acessibilidade) no link [entry] do capítulo
  /// [spine] **dentro de uma nota aberta**: o mesmo caminho de [tapLink],
  /// com `fromNote: true` nos eventos. `true` se o link é tocável.
  bool tapNoteLink(int spine, LinkEntry entry) {
    try {
      return _activateLink(spine, entry, fromNote: true);
    } on Object {
      return false;
    }
  }

  /// Toque (ou ação de acessibilidade) no link [entry] do capítulo [spine]
  /// **numa tabela ampliada**, como [tapNoteLink], com `fromTable: true`.
  bool tapTableLink(int spine, LinkEntry entry) {
    try {
      return _activateLink(spine, entry, fromTable: true);
    } on Object {
      return false;
    }
  }

  static (int, int) _noteKey(ReaderNote note) =>
      (note.referenceStart.spineIndex, note.referenceStart.node);

  /// `[(element, 0), (subtreeEnd, 0))` do link [entry] de [spine].
  (DocumentPosition, DocumentPosition) _linkRange(int spine, LinkEntry entry) =>
      (
        _withHref(DocumentPosition(spine, entry.element, 0)),
        _withHref(DocumentPosition(spine, entry.subtreeEnd, 0)),
      );

  /// Pede o texto de [spine] (para o próximo toque e a semântica), um
  /// pedido por vez.
  void _requestLinks(int spine) {
    final readings = _readings;
    if (_disposed || readings == null || !_linksRequested.add(spine)) return;
    unawaited(
      readings
          .get(spine, priority: ChapterPriority.prefetch)
          .then<void>((_) {}, onError: (Object _) {})
          .whenComplete(() => _linksRequested.remove(spine)),
    );
  }

  /// Alvos fora do spine já avisados (`path#id`).
  final Set<String> _missingTargets = {};

  /// Capítulos cujo texto foi pedido para os links.
  final Set<int> _linksRequested = {};

  /// Ativa o link [entry] de [spine] (toque ou semântica; toque longo, com
  /// [hold]); `true` se ficou com o toque. Um toque novo invalida a resposta pendente do anterior.
  bool _activateLink(
    int spine,
    LinkEntry entry, {
    bool fromNote = false,
    bool fromTable = false,
    _LinkHold? hold,
  }) {
    if (_disposed) return false;
    switch (entry.kind) {
      case LinkKind.external:
        final uri = entry.external;
        if (uri == null) return false;
        _linkToken++;
        _nextNote = null;
        if (hold != null) {
          final (start, end) = _linkRange(spine, entry);
          _emitHold(
            hold,
            ExternalLink(start: start, end: end, text: hold.text, uri: uri),
            fromNote: fromNote,
            fromTable: fromTable,
          );
          return true;
        }
        _events.add(
          ExternalLinkTapped(
            uri: uri,
            fromNote: fromNote,
            fromTable: fromTable,
          ),
        );
        return true;
      case LinkKind.internal:
        final path = entry.targetPath;
        if (_chapters == null || path == null) return false;
        if (!_spineOfPath.containsKey(path)) {
          // Alvo fora do spine: o toque segue (marcação, bordas, `onTap`).
          final href = '$path#${entry.targetId ?? ''}';
          if (_missingTargets.add(href)) {
            _report(
              DiagnosticCodes.readingLinkTargetMissing,
              'link to an item outside the spine ($href)',
            );
          }
          return false;
        }
        final token = ++_linkToken;
        _askNote(
          _NoteAsk(
            token,
            spine,
            entry,
            _noteGeneration,
            fromNote: fromNote,
            fromTable: fromTable,
            hold: hold,
          ),
        );
        return true;
    }
  }

  /// Resolve [ask]: pelo cache, já; senão pelo worker, um pedido de cada
  /// vez (o de um toque feito enquanto outro espera fica em [_nextNote]).
  void _askNote(_NoteAsk ask) {
    final key = (ask.spine, ask.entry.element);
    if (_notes.containsKey(key)) {
      final fragment = _notes.remove(key);
      _notes[key] = fragment;
      _emitNote(ask, fragment);
      return;
    }
    if (_noteInFlight) {
      _nextNote = ask;
      return;
    }
    _noteInFlight = true;
    unawaited(_fetchNote(ask));
  }

  Future<void> _fetchNote(_NoteAsk ask) async {
    NoteFragment? fragment;
    var ok = true;
    try {
      fragment = await _chapters!.noteFragment(
        ask.spine,
        ask.entry.element,
        callSuperscript: _callSuperscript(ask.spine, ask.entry.element),
      );
    } on Object {
      // Livro fechado ou falha do worker: o toque fica sem evento.
      ok = false;
    }
    _noteInFlight = false;
    if (_disposed) {
      _releaseFragment(fragment);
      return;
    }
    if (ok) {
      if (ask.generation == _noteGeneration) {
        _rememberNote((ask.spine, ask.entry.element), fragment);
      } else {
        // Pedido antes de uma troca de estilo: não guarda o velho.
        _releaseFragment(fragment);
      }
    }
    final next = _nextNote;
    _nextNote = null;
    if (next != null && next.token == _linkToken) _askNote(next);
    if (ask.token != _linkToken) return;
    // Falha do worker: o alvo do link é conhecido; vira link comum (F21).
    if (ok) {
      _emitNote(ask, fragment);
    } else {
      unawaited(_emitInternalLink(ask));
    }
  }

  /// Emite [LinkLongPressed] com [link], se a caixa de [hold] ainda vale.
  void _emitHold(
    _LinkHold hold,
    ReaderLink link, {
    required bool fromNote,
    required bool fromTable,
  }) {
    final rect = hold.anchorRect();
    if (rect == null) return;
    _events.add(
      LinkLongPressed(
        link: link,
        anchorRect: rect,
        fromNote: fromNote,
        fromTable: fromTable,
      ),
    );
  }

  /// Emite o resultado de [ask] (o último toque): [NoteTapped] com
  /// [fragment], ou [InternalLinkTapped] para o alvo (o nó do `id` pelo
  /// worker; sem ele, o início do capítulo). No toque longo, o mesmo num
  /// [LinkLongPressed].
  void _emitNote(_NoteAsk ask, NoteFragment? fragment) {
    if (fragment != null) {
      final (start, end) = _linkRange(ask.spine, ask.entry);
      final note = ReaderNote(
        id: '${ask.spine}:${ask.entry.element}',
        referenceStart: start,
        referenceEnd: end,
        target: _withHref(fragment.target),
        anchorRect: unionRect(start, end),
        detection: fragment.detection,
      );
      if (ask.hold case final hold?) {
        _emitHold(
          hold,
          NoteLink(start: start, end: end, text: hold.text, note: note),
          fromNote: ask.fromNote,
          fromTable: ask.fromTable,
        );
        return;
      }
      _events.add(
        NoteTapped(
          note: note,
          fromNote: ask.fromNote,
          fromTable: ask.fromTable,
        ),
      );
      return;
    }
    unawaited(_emitInternalLink(ask));
  }

  Future<void> _emitInternalLink(_NoteAsk ask) async {
    final spine = _spineOfPath[ask.entry.targetPath!] ?? -1;
    // Alvo fora do spine (o worker já avisou): nada a oferecer ao app.
    if (spine < 0) return;
    var node = 0;
    final id = ask.entry.targetId;
    if (id != null) {
      try {
        node = await _chapters!.nodeOfId(spine, id) ?? 0;
      } on Object {
        node = 0;
      }
    }
    if (_disposed || ask.token != _linkToken) return;
    final target = _withHref(DocumentPosition(spine, node, 0));
    if (ask.hold case final hold?) {
      final (start, end) = _linkRange(ask.spine, ask.entry);
      _emitHold(
        hold,
        InternalLink(start: start, end: end, text: hold.text, target: target),
        fromNote: ask.fromNote,
        fromTable: ask.fromTable,
      );
      return;
    }
    _events.add(
      InternalLinkTapped(
        target: target,
        fromNote: ask.fromNote,
        fromTable: ask.fromTable,
      ),
    );
  }

  /// O sinal "sobrescrito" da chamada [element] de [spine], pelo estilo do
  /// capítulo no raiz ([callIsSuperscript]); `false` sem ele.
  bool _callSuperscript(int spine, int element) {
    final tree = _paginator.treeOf(spine);
    final styled = _paginator.styledOf(spine);
    if (tree == null || styled == null) return false;
    try {
      return callIsSuperscript(tree, styled, element);
    } on Object {
      return false;
    }
  }

  /// Guarda [fragment] (LRU de [kNoteFragmentCache]); o que sai libera a
  /// época.
  void _rememberNote((int, int) key, NoteFragment? fragment) {
    final old = _notes.remove(key);
    if (!identical(old, fragment)) _releaseFragment(old);
    _notes[key] = fragment;
    var evicted = false;
    while (_notes.length > kNoteFragmentCache) {
      _releaseFragment(_notes.remove(_notes.keys.first));
      evicted = true;
    }
    if (evicted || (old != null && !identical(old, fragment))) {
      _notesChanged.ping();
    }
  }

  /// Esquece todos os fragmentos (troca de estilo, `dispose`).
  /// Avisa se havia algum, ou, com [always], de qualquer jeito.
  void _forgetNotes({bool always = false}) {
    final fragments = _notes.values.toList();
    _notes.clear();
    fragments.forEach(_releaseFragment);
    if (always || fragments.isNotEmpty) _notesChanged.ping();
  }

  void _releaseFragment(NoteFragment? fragment) {
    if (fragment == null) return;
    try {
      _releaseEpoch?.call(fragment.input.styleEpoch);
    } on Object {
      // Liberar não derruba o leitor.
    }
  }

  /// Os links desenhados na página [key], para a semântica: rótulo = o
  /// texto do link, caixa = a união das caixas dele na página, toque = o
  /// mesmo caminho do toque na tela. Vazia sem o texto do capítulo (pedido
  /// aqui; [linkSemantics] avisa quando chega). Uma falha dá a lista
  /// vazia: nada lança na semântica.
  List<PageLinkNode> _linkNodesOf(PageKey key) {
    try {
      return _linkNodesOrThrow(key);
    } on Object {
      return const [];
    }
  }

  List<PageLinkNode> _linkNodesOrThrow(PageKey key) {
    final readings = _readings;
    if (_disposed || readings == null) return const [];
    final content = _pages.snapshotOf(key)?.content;
    if (content == null) return const [];
    final range = drawnRangeOf(content);
    if (range == null) return const [];
    final reading = readings.peek(key.spine);
    if (reading == null) {
      _requestLinks(key.spine);
      return const [];
    }
    final candidates = _linksBetween(
      reading.links,
      range.start.node,
      range.end.node,
    );
    // Página sem link: nem constrói a geometria.
    if (candidates.isEmpty) return const [];
    final geometry = geometryOf(key);
    if (geometry == null) return const [];
    final out = <PageLinkNode>[];
    for (final entry in candidates) {
      final (start, end) = _linkRange(key.spine, entry);
      final rects = geometry.rectsFor(start, end);
      if (rects.isEmpty) continue;
      final label = _linkLabel(reading.text, start, end);
      if (label.isEmpty) continue;
      out.add((
        element: entry.element,
        label: label,
        rect: rects.reduce((a, b) => a.expandToInclude(b)),
        url: entry.kind == LinkKind.external ? entry.external : null,
        onTap: () {
          if (_disposed) return;
          reportInteraction(InteractionKind.accessibility);
          _activateLink(key.spine, entry);
        },
      ));
    }
    return out;
  }

  /// A ação de toque longo do leitor de tela para o link do elemento
  /// [element] na página [key], ou `null` se ele não toma o gesto. Nunca
  /// lança.
  ui.VoidCallback? linkLongPressActionOf(PageKey key, int element) {
    if (_disposed) return null;
    final entry = _readings?.peek(key.spine)?.links.linkAt(element);
    if (entry == null || entry.element != element || !takesLink(entry)) {
      return null;
    }
    final hit = LinkHit(owner: this, spine: key.spine, entry: entry);
    return () => longPressHit(hit, via: InteractionKind.accessibility);
  }

  /// O rótulo de um link: o texto dele; sem texto (só imagem), os `alt`
  /// das imagens dele; vazio se nem isso.
  static String _linkLabel(
    ReadingText text,
    DocumentPosition start,
    DocumentPosition end,
  ) {
    final label = text.textBetween(start, end).trim();
    if (label.isNotEmpty) return label;
    final from = text.offsetOf(start);
    final to = text.endOffsetOf(end);
    final alts = [
      for (final MapEntry(key: at, value: alt) in text.imageAlts.entries)
        if (at >= from && at < to && alt.trim().isNotEmpty) (at, alt.trim()),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return alts.map((a) => a.$2).join(' ');
  }

  /// Os links de [links] que cruzam os nós `[from, to]`: o que contém
  /// [from] e os que começam até [to], em ordem.
  static List<LinkEntry> _linksBetween(ChapterLinks links, int from, int to) {
    final entries = links.entries;
    var lo = 0;
    var hi = entries.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (entries[mid].element < from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final around = links.linkAt(from);
    return [
      if (around != null && around.element < from) around,
      for (var i = lo; i < entries.length && entries[i].element <= to; i++)
        entries[i],
    ];
  }

  // ------------------------------------------------------------ seleção

  /// Seleciona de [a] a [b] (em qualquer ordem), no capítulo do início:
  /// uma ponta além dele para no fim do capítulo, e uma fora do texto vai
  /// ao ponto visível mais próximo (`clampToChapter`), com um
  /// `reading.positionOutOfText` por chamada. Com o texto do capítulo fora
  /// do [ReadingCache], pede-o e publica quando chega (largado se outro
  /// pedido de seleção chegou antes). Sem [ReadingCache], nada acontece.
  /// [fromGesture]: o pedido vem de um gesto do usuário — o texto é pedido
  /// ao worker em primeiro plano (`ChapterPriority.target`).
  void select(
    DocumentPosition a,
    DocumentPosition b, {
    bool adjusting = false,
    bool fromGesture = false,
  }) {
    _select(a, b, adjusting: adjusting, fromGesture: fromGesture);
  }

  /// O gesto que ajustava a seleção acabou: ela passa a `isAdjusting:
  /// false` — já, ou, se o último `select` ainda espera o texto do
  /// capítulo, quando ele chegar.
  void settleSelection() {
    if (_disposed) return;
    if (_waitingToken == _selectionToken) {
      _settleOnArrival = true;
      return;
    }
    final a = selection.start;
    final b = selection.end;
    if (a == null || b == null || !selection.isAdjusting) return;
    _select(a, b, adjusting: false);
  }

  /// O `select` que espera o texto do capítulo (o token dele), e se o gesto
  /// acabou antes de o texto chegar.
  int _waitingToken = -1;
  bool _settleOnArrival = false;

  /// [select] com as pontas passadas antes por [extend] (com o texto do
  /// capítulo). Devolve o par selecionado (o texto estava no cache) ou o
  /// pedido (à espera do texto); `null` sem [ReadingCache].
  ({DocumentPosition start, DocumentPosition end})? _select(
    DocumentPosition a,
    DocumentPosition b, {
    required bool adjusting,
    bool fromGesture = false,
    (DocumentPosition, DocumentPosition) Function(
      ReadingText text,
      DocumentPosition a,
      DocumentPosition b,
    )?
    extend,
  }) {
    final readings = _readings;
    if (_disposed || readings == null) return null;
    final token = ++_selectionToken;
    _settleOnArrival = false;
    if (a > b) (a, b) = (b, a);
    final reading = readings.peek(a.spineIndex);
    if (reading != null) {
      if (extend != null) (a, b) = extend(reading.text, a, b);
      _applySelection(reading, a, b, adjusting: adjusting);
      final start = selection.start;
      final end = selection.end;
      return start == null || end == null ? null : (start: start, end: end);
    }
    _waitingToken = token;
    unawaited(
      readings
          .get(
            a.spineIndex,
            priority: fromGesture
                ? ChapterPriority.target
                : ChapterPriority.background,
          )
          .then(
            (reading) {
              if (_disposed || token != _selectionToken) return;
              _waitingToken = -1;
              // O dedo soltou antes de o texto chegar: sai assentada.
              final adjust = adjusting && !_settleOnArrival;
              _settleOnArrival = false;
              if (extend != null) (a, b) = extend(reading.text, a, b);
              _applySelection(reading, a, b, adjusting: adjust);
            },
            // Sem texto (livro fechado, falha do worker): não seleciona.
            onError: (Object _) {
              if (token == _waitingToken) _waitingToken = -1;
            },
          ),
    );
    return (start: a, end: b);
  }

  /// Sem seleção (e um `select` à espera do texto é largado).
  void clearSelection() {
    if (_disposed) return;
    _selectionToken++;
    _selectionText = '';
    selection.clear();
    _publishSelection();
  }

  void _applySelection(
    ChapterReading reading,
    DocumentPosition a,
    DocumentPosition b, {
    required bool adjusting,
  }) {
    final text = reading.text;
    final clamped = clampToChapter(a, b, text);
    if (clamped.adjusted) {
      _report(
        DiagnosticCodes.readingPositionOutOfText,
        'Selection ($a..$b) does not fit in the text of chapter '
        '${reading.spine}; cut to ${clamped.start}..${clamped.end}.',
      );
    }
    _selectionText = text.textBetween(clamped.start, clamped.end);
    selection.set(
      _withHref(clamped.start),
      _withHref(clamped.end),
      adjusting: adjusting,
    );
    _publishSelection();
  }

  /// O [marks] desenha o que está em [selection].
  void _syncSelectionMarks() {
    final start = selection.start;
    final end = selection.end;
    marks.selection = start == null || end == null
        ? null
        : (start: start, end: end);
  }

  /// As páginas na tela mudaram: a âncora da seleção é recalculada fora da
  /// pintura e da construção (numa microtarefa; as vistas registram a
  /// geometria depois do quadro, e o app pode reconstruir ao ouvir).
  void _queueSelectionAnchor() {
    if (_anchorQueued || _disposed || !selection.isActive) return;
    _anchorQueued = true;
    scheduleMicrotask(() {
      _anchorQueued = false;
      _publishSelection();
    });
  }

  /// Publica a seleção corrente (só se mudou).
  void _publishSelection() {
    if (_disposed) return;
    final start = selection.start;
    final end = selection.end;
    final next = start == null || end == null
        ? null
        : ReaderSelection(
            start: start,
            end: end,
            text: _selectionText,
            anchorRect: unionRect(start, end),
            isAdjusting: selection.isAdjusting,
          );
    if (next == _publishedSelection) return;
    _publishedSelection = next;
    _onSelectionChanged?.call(next);
  }

  static bool _inRect(ui.Rect r, ui.Offset p) =>
      p.dx >= r.left && p.dx < r.right && p.dy >= r.top && p.dy < r.bottom;

  /// O paginador vai ser reconfigurado: até [reconfigured], a sessão não
  /// olha o índice (os números de página vão mudar) e a loja não busca
  /// páginas novas; a página na tela fica. Um pedido relativo à página na
  /// tela passa a partir da posição de leitura. Sem [restyled], o estilo é o
  /// mesmo, e as notas abertas valem.
  void beginReconfigure({bool restyled = true}) {
    if (_disposed) return;
    _paused = true;
    _urged = null;
    // Os capítulos pedidos são da configuração velha: soltos já.
    _dropDemands();
    // A janela da rolagem volta ao repouso: as faixas além de ±1 saem
    // (o índice ainda é o antigo: as ±1 são as da tela).
    if (_window != kRestingWindow) {
      _window = kRestingWindow;
      _refreshNeighbors();
      _mount();
    }
    // Os fragmentos são do estilo antigo (e as épocas, descartadas).
    if (restyled) {
      _noteGeneration++;
      _forgetNotes(always: true);
    }
    _pages.layoutGeneration = -1;
    final request = _request;
    if (request == null) {
      _request = _Request(_anchor, 0, null, place: _linePlace);
    } else if (request.base == null) {
      request
        ..base = _anchor
        ..place = _linePlace;
    }
    _startRepaginating();
  }

  /// O paginador foi reconfigurado (geração [generation]): a sessão mira
  /// na posição mantida; a página na tela fica até a nova estar pronta.
  void reconfigured(int generation) {
    if (_disposed) return;
    _paused = false;
    _generation = generation;
    _pages.layoutGeneration = generation;
    _window = kRestingWindow;
    _focusTarget = null;
    final request = _request;
    if (request == null) {
      _request = _Request(_anchor, 0, null, place: _linePlace);
    } else if (request.base == null) {
      request
        ..base = _anchor
        ..place = _linePlace;
    }
    _evaluate();
  }

  /// Entre [beginReconfigure] e [reconfigured].
  bool get paused => _paused;

  /// A faixa antiga até onde o leitor rolou na espera de uma repaginação
  /// ([followScroll]); `null` se ele não rolou.
  PageKey? _followed;

  /// Rolagem: com as faixas antigas ainda na tela, o leitor rolou até [top], na
  /// faixa [strip]. A troca passa a mirar ali, em vez de desfazer o que ele
  /// rolou. Só se ela mantém a posição: um pedido (`goTo`, virar) tem o destino
  /// dele. Vale também antes de o paginador ser reconfigurado: a sessão só
  /// procura a posição depois. [line]: onde a linha de [top] está.
  void followScroll(
    DocumentPosition top,
    PageKey strip,
    PageChangeOrigin origin, {
    HeldLine? line,
  }) {
    final request = _request;
    if (_disposed || request == null || request.origin != null) return;
    final anchor = _withHref(top);
    // Também na mesma linha: ela parou noutra altura, e um alinhamento pedido
    // antes já não vale.
    final aligned = _linePlace.alignment != 0;
    request.place = _linePlace = line == null
        ? LinePlace.top
        : LinePlace.held(line);
    if (anchor == _anchor && !aligned) return;
    _followed = strip;
    _userMoves++;
    _endOrigin = _moveOrigin = origin;
    request.base = _scrollTop = _anchor = anchor;
    _evaluate();
  }

  /// Rolagem: o texto do capítulo [spine], na geração atual, está na tela, e a
  /// posição de leitura é a dela. Não com o topo num trecho sem texto: a
  /// posição é a de antes, e voltar a ela tiraria o leitor de onde está.
  bool showsChapter(int spine) =>
      !_topUnknown &&
      _current?.generation == _generation &&
      _view.any((k) => k.spine == spine && k.generation == _generation);

  /// As páginas de um capítulo fora da tela mudaram na mesma geração (o layout
  /// dele falhou): refaz o foco e as vizinhas.
  void chapterReset() {
    if (_disposed) return;
    _focusTarget = null;
    _evaluate();
  }

  /// O leitor falhou: nenhum pedido é mais atendido.
  void fail(GalleyException error) {
    if (_disposed) return;
    _status = ReaderFailed(error);
    _request?.complete(false);
    _request = null;
    _stopRepaginating();
    _publish();
  }

  /// Encerra a sessão (idempotente). Não descarta paginador, agendador nem
  /// loja (são do dono).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _repaginatingTimer?.cancel();
    _geometry = const [];
    _geometryCache.clear();
    // As vistas podem ainda ouvir o pintor (e as alças, a geometria) até
    // reconstruírem: ficam vivos (sem `dispose`), mas o pintor não pede
    // mais texto.
    marks.onPending = null;
    selection.removeListener(_syncSelectionMarks);
    _request?.complete(false);
    _request = null;
    // Nenhuma resposta de link pendente emite depois daqui.
    cancelPendingLink();
    _forgetNotes();
    unawaited(_events.close());
  }

  /// A estatística do livro terminou: todo arquivo que se lê já mandou os
  /// lugares do sumário, e os que faltam ficam no começo do arquivo deles.
  ///
  /// A estimativa que vem logo depois publica o estado, e é ela que avisa.
  void tocStatsDone() {
    if (tocTable.finish()) _tocCompleted = true;
  }

  // ------------------------------------------------------------ resolução

  void _evaluate() {
    if (_disposed || !_started) return;
    if (_evaluating) {
      _again = true;
      return;
    }
    _evaluating = true;
    try {
      var guard = 0;
      do {
        _again = false;
        _step();
      } while (_again && !_disposed && ++guard < 64);
    } finally {
      _evaluating = false;
    }
    if (!_disposed) _publish();
  }

  void _step() {
    if (_status is ReaderFailed || _paused) return;
    final current = _current;
    if (current != null && current.generation == _generation) {
      // O índice cresce: as vizinhas podem ter aparecido.
      _refreshView();
    }
    final request = _request;
    if (request == null) {
      if (_status is ReaderReady) {
        _mount();
        _focusMounted();
      }
      return;
    }
    switch (_resolve(request)) {
      case _Waiting(:final focus):
        _focus(focus, const []);
        _mount();
        _startRepaginating();
      case _NoPages():
        _request = null;
        request.complete(false);
        _empty = true;
        _current = null;
        _view = _previousView = _nextView = _scrollAhead = const [];
        _scrollBehind = null;
        _anchor = _withHref(request.base ?? _anchor);
        _landToc(request);
        _linePlace = LinePlace.top;
        _status = const ReaderReady();
        _opened = true;
        _stopRepaginating();
      case _Target(:final key):
        _toward(request, key);
    }
  }

  /// O pedido resolveu para a vista que começa em [key]: troca se ela está
  /// pronta; senão pede e espera.
  void _toward(_Request request, PageKey key) {
    final current = _current;
    if (current != null &&
        _status is ReaderReady &&
        current.generation == _generation &&
        !_topUnknown &&
        _samePage(current, key) &&
        _landsHere(request, key, current)) {
      // Já na tela (borda do livro, ou goTo na mesma página).
      _request = null;
      if (request.base != null && request.delta == 0) {
        final anchor = _withHref(request.base!);
        // Mantida a posição (a repaginação, sem origem), nada se move.
        final origin = request.origin;
        if (origin != null) {
          _aimOnSamePage(anchor, origin);
          _landings++;
        }
        _anchor = anchor;
        _linePlace = request.place;
        _targetStrip = key;
      }
      _landToc(request);
      request.complete(false);
      _stopRepaginating();
      _mount();
      _focusMounted();
      _restoreRest();
      return;
    }
    var view = _viewKeys(key);
    final jumps = request.base != null && request.delta == 0;
    var target = jumps ? request.base! : _positionOf(key);
    final place = jumps ? request.place : LinePlace.top;
    // Virada desfeita (D3): voltar à vista da última posição assentada
    // devolve a âncora a ela, não ao início da página. Janela conhecida:
    // depois de um `goTo` na mesma página (âncora Y, ainda não assentada),
    // virar e voltar antes do `viewSettled` devolve a âncora a X (a
    // assentada), não a Y; a vista chama `viewSettled` no quadro seguinte.
    // Com alinhamento, a faixa do alvo pode ser a seguinte à do topo: `next()`
    // vai ao começo dela, e nada foi desfeito.
    final settled = _lastSettled;
    if (request.base == null &&
        settled != null &&
        (_linePlace.alignment == 0 || settled != _anchor) &&
        _viewKeyOf(settled) == key) {
      target = settled;
    }
    if (view == null) {
      // A página que fecha o par ainda não saiu do paginador.
      _focus(target, [?_globalOf(key)]);
      _mount(target: [key]);
      _startRepaginating();
      return;
    }
    // Rolagem (#42): as outras faixas que ficam na tela depois do salto (a
    // de baixo, com a linha de destino abaixo do topo da faixa; as de um
    // capítulo curto; as de cima, com a rolagem parada no fim do livro)
    // entram na vista pedida: são montadas como urgentes e a troca espera
    // as snapshots delas, como a do par lado a lado. Montadas só depois,
    // chegariam uma fatia depois do quadro que mostra o salto (ou mais,
    // com outro capítulo ainda por carregar), e a tela ficaria em branco
    // nelas nesses quadros.
    // Com a barra de status por cima (#88), as faixas inteiras sob ela
    // entram na vista, mas a troca não as espera: ficam cobertas, e a de
    // cima de um começo de seção pode ser o fim de um capítulo longo fora
    // da memória (refazê-lo atrasaria o salto do sumário).
    var wait = view;
    _LandingTop? top;
    if (_paginator.config.mode == ReadingMode.scroll) {
      final (:all, :shown, :partial, top: landing) = _scrollView(
        key,
        target,
        place,
      );
      if (partial) {
        // O resto da tela é do mesmo capítulo e ainda não foi montado.
        _focus(target, _wantOf(shown));
        _mount(target: shown);
        _startRepaginating();
        return;
      }
      view = all;
      wait = shown;
      top = landing;
    }
    // Só a vista pedida: as vizinhas dela vêm depois da troca (uma vizinha
    // cujo capítulo espera o worker não atrasa a página pedida).
    _focus(target, _wantOf(wait));
    _mount(target: wait);
    final ready = wait.every((k) => _pages.snapshotOf(k) != null);
    if (!ready) {
      _startRepaginating();
      return;
    }
    _commit(request, key, view, target, linePlace: place, top: top);
  }

  /// O pedido, para a página [key], já na tela ([current]), não precisa de
  /// outra: não é um salto na rolagem, ou o topo dele pousa na mesma faixa e
  /// todas as que aparecem têm texto. Senão ele espera como os outros (#42).
  bool _landsHere(_Request request, PageKey key, PageKey current) {
    final base = request.base;
    if (_paginator.config.mode != ReadingMode.scroll ||
        base == null ||
        request.delta != 0 ||
        request.origin == null) {
      return true;
    }
    final (all: _, :shown, :partial, :top) = _scrollView(
      key,
      base,
      request.place,
    );
    return !partial &&
        top?.strip == current &&
        shown.every((k) => _pages.snapshotOf(k) != null);
  }

  /// Um salto pousou em [_anchor]: a entrada tocada é a dele; nenhuma, se ele
  /// não veio do sumário (uma página da lista de páginas não é capítulo) ou se
  /// uma virada se somou a ele. Uma virada e uma repaginação não mexem nela.
  void _landToc(_Request request) {
    if (!request.jumps) return;
    final entry = request.tocEntry;
    _tocTarget =
        entry == null ||
            request.delta != 0 ||
            !tocTable.holds(entry, _anchor.spineIndex)
        ? null
        : (entry: entry, target: _anchor);
  }

  /// Um pedido leva a âncora a [anchor] sem trocar a página na tela.
  void _aimOnSamePage(DocumentPosition anchor, PageChangeOrigin origin) {
    if (anchor == _anchor) return;
    _endOrigin = origin;
    if (origin == PageChangeOrigin.speech) {
      // A fala na mesma página (uma frase adiante) não emite: só o fim de
      // uma virada conta, senão sairia um evento por frase. Com nada
      // pendente, a âncora nova já conta como assentada. Caso aceito: um
      // `goTo` na mesma página ainda pendente seguido de fala na mesma
      // página emite uma vez, com a origem do `goTo` e a posição falada.
      if (_anchor == _lastSettled) _lastSettled = anchor;
    } else {
      _moveOrigin = origin;
    }
  }

  /// Troca para a vista [view], com o alvo [target] na página [key]. Na
  /// rolagem, [top] é a faixa e a posição do topo visível no pouso, se já se
  /// sabe: é dela a página atual, e a do evento.
  void _commit(
    _Request request,
    PageKey key,
    List<PageKey> view,
    DocumentPosition target, {
    required LinePlace linePlace,
    _LandingTop? top,
  }) {
    final previous = _current;
    final shown = top?.strip ?? key;
    final topPosition = top?.position;
    final place = topPosition == null ? null : _withHref(topPosition);
    final wasReady = _status is ReaderReady;
    final followed = _followed;
    _followed = null;
    // `next()` no fim do livro cai na mesma tela: nada chegou a ela.
    if (previous != shown || place == null || place != _scrollTop) {
      _viewChanges++;
    }
    _request = null;
    _topUnknown = false;
    topPlace = null;
    _landings++;
    final anchor = _withHref(target);
    // Um pedido com origem que atravessa uma repaginação pode cair em
    // (capítulo, local) igual ao antigo e ser outra página: a geração conta.
    final changed =
        previous == null ||
        !_samePage(previous, shown) ||
        (request.origin != null && previous.generation != shown.generation);
    if (wasReady && !changed && request.origin != null) {
      _aimOnSamePage(anchor, request.origin!);
    }
    _current = shown;
    _view = view;
    _anchor = anchor;
    _landToc(request);
    _linePlace = linePlace;
    _targetStrip = key;
    _scrollTop = place;
    _status = const ReaderReady();
    _opened = true;
    _empty = false;
    _stopRepaginating();
    _refreshNeighbors();
    _mount();
    _focusMounted();
    if (!wasReady) {
      // A abertura não emite `PositionSettled`: a âncora dela já conta
      // como assentada.
      _lastSettled = _anchor;
      _moveOrigin = null;
      _emitPageChanged(_openOrigin);
    } else if (changed && request.origin != null) {
      _moveOrigin = request.origin;
      _endOrigin = request.origin;
      _emitPageChanged(request.origin!);
    } else if (request.origin == null &&
        followed != null &&
        previous != null &&
        !_samePage(previous, followed)) {
      // Cruzou de faixa rolando na espera: só agora a página dela existe.
      _emitPageChanged(_moveOrigin!);
    }
    request.complete(changed);
  }

  /// Rolagem: as faixas na tela depois do salto para [target], na faixa
  /// [key], em ordem de leitura. Segue a `GalleyScrollView`, com a mesma conta
  /// ([scrollTargetLanding]); com [place] fora do topo, e sob o recuo de cima,
  /// entram as faixas acima da de [target] (#88). A rolagem para nas bordas do livro.
  /// A tela tem a altura de uma faixa inteira. Sem a página montada, conta com
  /// a linha em qualquer ponto da faixa: pode sobrar faixa montada fora da
  /// tela, nunca faltar. Para numa faixa ainda fora do índice
  /// (`_Move.unknown`); `partial` diz que ela é, para baixo, do capítulo de
  /// [key]: a troca a espera. Um capítulo vizinho, ou a faixa de cima, não
  /// segura a troca (o sumário não espera o capítulo anterior), salvo o
  /// seguinte com a linha guardada já cortada pelo topo ou acima dele: sem a 1ª
  /// faixa dele, a tela ficaria quase em branco (#113). `shown` são as
  /// que cruzam a área descoberta (as que a troca espera): fora delas, só as
  /// de cima inteiras sob o recuo de cima em qualquer pouso possível. `top` é
  /// o topo visível no pouso; `null` sem a linha de [target], ou num trecho
  /// ainda sem faixa.
  ({List<PageKey> all, List<PageKey> shown, bool partial, _LandingTop? top})
  _scrollView(PageKey key, DocumentPosition target, LinePlace place) {
    final global = _globalOf(key);
    if (global == null) {
      return (all: [key], shown: [key], partial: false, top: null);
    }
    double height(PageKey k) =>
        _paginator.scrollStripHeightOf(_globalOf(k) ?? global);
    final screen = _paginator.config.pageHeight;
    // Onde o topo da tela pode cair, a partir do topo de [key]: [lo, hi].
    final insets = scrollInsets.within(screen);
    final chapterTop = -key.local * screen;
    double lo;
    double hi;
    final page =
        _pages.snapshotOf(key)?.content ?? _paginator.pageIfReady(global);
    final leads =
        target.spineIndex != key.spine ||
        target < _paginator.positionOf(global);
    final LinePlace(:alignment, :held) = place;
    final known = page != null || leads && alignment == 0 && held == null;
    if (page != null) {
      lo = hi = scrollTargetLanding(
        page,
        target,
        insets,
        shownHere: true,
        place: place,
        viewport: screen,
        chapterTop: chapterTop,
      );
    } else {
      // A linha em qualquer ponto da faixa, com qualquer altura.
      lo = scrollLanding(
        0,
        insets,
        alignment: alignment,
        viewport: screen,
        chapterTop: chapterTop,
      );
      hi = scrollLanding(known ? 0 : height(key), insets);
      if (held != null) {
        // Até uma tela acima (sem passar do começo do capítulo) ou, com a
        // linha já fora da tela, o que faltar abaixo.
        lo = math.max(lo - math.max(0, held.top), chapterTop - insets.top);
        hi += math.max(0, -held.top);
      }
    }
    final keys = [key];
    var bottom = height(key);
    var last = key;
    var top = 0.0;
    var first = key;
    // O pé de cada faixa de cima de [key].
    final bottoms = <PageKey, double>{};
    var partial = false;
    // Desce até [to]; devolve se parou no fim do livro.
    bool down(double to) {
      while (bottom < to) {
        final (move, next) = _move(last, 1);
        if (move != _Move.ok) {
          partial =
              last.spine == key.spine &&
              (!_paginator.index.isComplete(key.spine) ||
                  move == _Move.unknown && held != null && held.top < 0);
          return move == _Move.edge;
        }
        keys.add(next!);
        bottom += height(next);
        last = next;
      }
      return false;
    }

    // Sobe até [to]; devolve se parou no começo do livro.
    bool up(double to) {
      while (top > to) {
        final (move, previous) = _move(first, -1);
        if (move != _Move.ok) return move == _Move.edge;
        keys.insert(0, previous!);
        bottoms[previous] = top;
        top -= height(previous);
        first = previous;
      }
      return false;
    }

    // Até o pé da tela. A rolagem para no fim do livro: o topo da tela não
    // passa de `bottom - screen`, e as faixas de cima de [key] entram.
    final end = down(hi + screen);
    final floor = end ? math.min(lo, bottom - screen) : lo;
    // Até o topo da tela (sob o recuo de cima, a faixa de cima). A rolagem
    // para no começo do livro: o topo da tela é ele, e a tela desce até
    // `top + screen`.
    final start = up(floor);
    if (start) down(top + screen);
    // O topo da área descoberta no pouso mais alto possível: no começo do
    // livro, o começo; senão, o piso. Uma faixa de cima cujo pé não passa
    // dele fica sob o recuo em qualquer pouso.
    final cover = (start ? top : floor) + insets.top;
    final shown = [
      for (final k in keys)
        if ((bottoms[k] ?? double.infinity) > cover) k,
    ];
    return (
      all: keys,
      shown: shown,
      partial: partial,
      top: known && !partial
          ? _landingTop(
              keys,
              height,
              top: top,
              landing: start ? math.max(floor, top) : floor,
              key: key,
              target: target,
            )
          : null,
    );
  }

  /// O topo visível de um salto que pousa em [landing], medido, como [top] (o
  /// começo de [keys]), a partir do topo de [key], a faixa de [target]. É a
  /// conta que a `GalleyScrollView` faz depois do pouso.
  _LandingTop? _landingTop(
    List<PageKey> keys,
    double Function(PageKey) height, {
    required double top,
    required double landing,
    required PageKey key,
    required DocumentPosition target,
  }) {
    final inset = scrollInsets.within(_paginator.config.pageHeight).top;
    final y = landing + inset;
    var from = top;
    for (final strip in keys) {
      final to = from + height(strip);
      if (y + kScrollEdgeSlack >= from && y + kScrollEdgeSlack < to) {
        final global = _globalOf(strip)!;
        final page =
            _pages.snapshotOf(strip)?.content ?? _paginator.pageIfReady(global);
        return (
          strip: strip,
          position: page == null
              ? null
              : scrollTopPosition(
                      page,
                      y - from,
                      keep: target,
                      shownHere: strip == key,
                      atBookStart:
                          inset > 0 &&
                          landing <= top &&
                          _move(keys.first, -1).$1 == _Move.edge,
                    ) ??
                    _paginator.positionOf(global),
        );
      }
      from = to;
    }
    return null;
  }

  /// A vista de destino de [request]: a da base (ou da página na tela) e
  /// [_Request.delta] vistas adiante, parando na borda do livro.
  _Resolution _resolve(_Request request) {
    PageKey start;
    var delta = request.delta;
    final base = request.base;
    final current = _current;
    final place = topPlace;
    if (base != null || current == null || current.generation != _generation) {
      var pos = base ?? _anchor;
      final count = _paginator.chapterCount;
      if (count <= 0) return const _NoPages();
      final spine = pos.spineIndex.clamp(0, count - 1);
      final nodes = _paginator.nodeCountOf(spine);
      if (nodes != null && pos.node >= nodes && pos.spineIndex == spine) {
        // Nó além do capítulo (Revisão 4, §8.14.9): início do capítulo.
        _report(
          DiagnosticCodes.readerPositionMismatch,
          'Node ${pos.node} does not exist in chapter $spine ($nodes nodes); '
          'going back to the start of the chapter.',
        );
        pos = _withHref(DocumentPosition(spine, 0, 0));
        // A altura era a da linha que não existe mais.
        request
          ..base = pos
          ..place = LinePlace.top;
      }
      // Assim que o capítulo está carregado, a posição pedida é
      // normalizada (spec SP7 §8.2a): dentro de um elemento, `(elemento,
      // 0)` — `(br, 1)` salvo antes da 7a vira `(br, 0)`. A posição
      // publicada é a normalizada.
      final tree = base != null && pos.spineIndex == spine
          ? _paginator.treeOf(spine)
          : null;
      if (tree != null) {
        final normalized = normalizeElementOffset(pos, tree);
        if (!identical(normalized, pos)) {
          pos = _withHref(normalized);
          request.base = pos;
        }
      }
      final n = _paginator.pageOf(pos);
      if (n == null) {
        if (_paginator.complete && _paginator.index.length == 0) {
          return const _NoPages();
        }
        return _Waiting(pos);
      }
      start = _viewStart(_keyOfGlobal(n));
    } else if (place != null && place.generation == _generation) {
      // O topo está num trecho sem texto: anda dali, e espera o destino.
      final PageKey(:spine, :local, :generation) = place;
      final index = _paginator.index;
      final ready = index.pageCountOf(spine);
      final to = local + delta;
      if (to < 0 || (ready == 0 && index.isComplete(spine))) {
        start = PageKey(spine, 0, generation);
        if (to < 0) delta = to;
      } else if (to < ready) {
        return _Target(PageKey(spine, to, generation));
      } else if (!index.isComplete(spine)) {
        return _Waiting(
          ready == 0
              ? _withHref(DocumentPosition(spine, 0, 0))
              : _positionOf(PageKey(spine, ready - 1, generation)),
        );
      } else {
        // Acabou antes dali: a última faixa, para não pular texto.
        return _Target(PageKey(spine, ready - 1, generation));
      }
    } else {
      start = current;
    }
    var key = start;
    while (delta != 0) {
      final step = delta > 0 ? 1 : -1;
      final from = step > 0 ? (_viewKeys(key)?.last ?? key) : key;
      final (move, next) = _move(from, step);
      if (move == _Move.edge) break;
      if (move == _Move.unknown) return _Waiting(_positionOf(from));
      key = next!;
      delta -= step;
    }
    return _Target(key);
  }

  // ------------------------------------------------------------ vistas

  int get _stride => _paginator.config.mode == ReadingMode.spread ? 2 : 1;

  /// A vista que contém [key] começa em…
  PageKey _viewStart(PageKey key) => _stride == 2 && key.local.isOdd
      ? PageKey(key.spine, key.local - 1, key.generation)
      : key;

  /// As páginas da vista que começa em [key], ou `null` se a que fecha o
  /// par ainda pode aparecer (capítulo incompleto).
  List<PageKey>? _viewKeys(PageKey key) {
    if (_stride == 1) return [key];
    final index = _paginator.index;
    final close = key.local + 1;
    if (close < index.pageCountOf(key.spine)) {
      return [key, PageKey(key.spine, close, key.generation)];
    }
    if (!index.isComplete(key.spine)) return null;
    return [key];
  }

  /// A vista ao lado de [from] (`step` 1: a seguinte, a partir da última
  /// página da vista; −1: a anterior, a partir da que abre).
  (_Move, PageKey?) _move(PageKey from, int step) {
    final index = _paginator.index;
    final count = _paginator.chapterCount;
    final g = from.generation;
    if (step > 0) {
      final local = from.local + 1;
      if (local < index.pageCountOf(from.spine)) {
        return (_Move.ok, _viewStart(PageKey(from.spine, local, g)));
      }
      if (!index.isComplete(from.spine)) return (_Move.unknown, null);
      for (var c = from.spine + 1; c < count; c++) {
        if (index.pageCountOf(c) > 0) return (_Move.ok, PageKey(c, 0, g));
        if (!index.isComplete(c)) return (_Move.unknown, null);
      }
      return (_Move.edge, null);
    }
    if (from.local > 0) {
      return (_Move.ok, _viewStart(PageKey(from.spine, from.local - 1, g)));
    }
    for (var c = from.spine - 1; c >= 0; c--) {
      if (!index.isComplete(c)) return (_Move.unknown, null);
      final pages = index.pageCountOf(c);
      if (pages > 0) return (_Move.ok, _viewStart(PageKey(c, pages - 1, g)));
    }
    return (_Move.edge, null);
  }

  void _refreshView() {
    final current = _current!;
    // Rolagem: a vista são as faixas que [focusScroll] informou como
    // visíveis (podem ser duas, num topo no meio da faixa) ou as que o salto
    // calculou (com a rolagem parada no fim do livro, faixas acima de
    // [current]). Reduzi-la a [current] rebaixaria as outras a vizinhas
    // ociosas, que não são montadas enquanto há quadro pedido: o resto da
    // tela ficaria em branco (#42).
    if (_paginator.config.mode == ReadingMode.scroll &&
        (_topUnknown || _view.contains(current))) {
      _refreshNeighbors();
      return;
    }
    final view = _viewKeys(current);
    if (view != null && !_sameList(view, _view)) _view = view;
    _refreshNeighbors();
  }

  void _refreshNeighbors() {
    final current = _current;
    if (current == null || current.generation != _generation) return;
    final previous = _move(_view.isEmpty ? current : _view.first, -1);
    final next = _move(_view.isEmpty ? current : _view.last, 1);
    _previousView = previous.$1 == _Move.ok
        ? (_viewKeys(previous.$2!) ?? [previous.$2!])
        : const [];
    _nextView = next.$1 == _Move.ok
        ? (_viewKeys(next.$2!) ?? [next.$2!])
        : const [];
    _refreshScrollWindow(current);
  }

  /// Rolagem: as faixas da janela [_window] em volta da vista (uma faixa é
  /// uma vista), com o teto de [kMaxMountedStrips].
  void _refreshScrollWindow(PageKey current) {
    _scrollAhead = const [];
    _scrollBehind = null;
    if (_paginator.config.mode != ReadingMode.scroll) return;
    final first = _view.isEmpty ? current : _view.first;
    final last = _view.isEmpty ? current : _view.last;
    final step = _window.direction < 0 ? -1 : 1;
    final ahead = <PageKey>[];
    var from = step > 0 ? last : first;
    for (var i = 0; i < _window.ahead; i++) {
      final (move, key) = _move(from, step);
      if (move != _Move.ok) break;
      ahead.add(key!);
      from = key;
    }
    PageKey? behind;
    if (_window.behind > 0) {
      final (move, key) = _move(step > 0 ? first : last, -step);
      if (move == _Move.ok) behind = key;
    }
    final capped = capStrips(math.max(_view.length, 1), ahead, behind);
    _scrollAhead = List.unmodifiable([
      for (final k in capped)
        if (k != behind) k,
    ]);
    _scrollBehind = behind != null && capped.contains(behind) ? behind : null;
  }

  // ------------------------------------------------------------ apoio

  int? _globalOf(PageKey key) {
    if (key.generation != _generation) return null;
    final index = _paginator.index;
    if (key.spine < 0 || key.spine >= _paginator.chapterCount) return null;
    if (key.local >= index.pageCountOf(key.spine)) return null;
    return index.firstPageOfChapter(key.spine) + key.local;
  }

  /// A vista (da geração atual) que contém [p], ou `null` se a página dela
  /// ainda não existe no índice.
  PageKey? _viewKeyOf(DocumentPosition p) {
    final n = _paginator.pageOf(p);
    if (n == null) return null;
    return _viewStart(_keyOfGlobal(n));
  }

  PageKey _keyOfGlobal(int n) {
    final index = _paginator.index;
    final spine = index.spineOf(n);
    return PageKey(spine, n - index.firstPageOfChapter(spine), _generation);
  }

  DocumentPosition _positionOf(PageKey key) {
    final n = _globalOf(key);
    if (n == null) return _anchor;
    return _withHref(_paginator.positionOf(n));
  }

  List<int> _wantOf(List<PageKey> keys) => [
    for (final k in keys) ?_globalOf(k),
  ];

  static bool _samePage(PageKey a, PageKey b) =>
      a.spine == b.spine && a.local == b.local;

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  DocumentPosition _withHref(DocumentPosition p) {
    final i = p.spineIndex;
    if (i < 0 || i >= _hrefs.length) return p;
    return p.withHref(_hrefs[i]);
  }

  void _focus(
    DocumentPosition target,
    List<int> want, {
    List<int> ahead = const [],
  }) {
    if (_focusTarget == target &&
        _focusTarget?.href == target.href &&
        _sameList(_focusWant, want) &&
        _sameList(_focusAhead, ahead)) {
      return;
    }
    _focusTarget = target;
    _focusWant = want;
    _focusAhead = ahead;
    _scheduler.focus(target, wantPages: want, aheadPages: ahead);
  }

  /// Foco na âncora com as páginas montadas. Rolagem em movimento: pede a
  /// vista e a janela como `aheadPages` (depois do alvo, na ordem de
  /// prioridade); em repouso (e no paginado), a vista e as ±1, como antes.
  void _focusMounted() {
    // Sem o topo exato, mira o que aparece, não a posição de antes.
    final aim = _topUnknown && _view.isNotEmpty
        ? _positionOf(_view.first)
        : _anchor;
    if (_scrollMoving) {
      _focus(aim, _wantOf(_view), ahead: _wantOf(scrollWindowPages));
    } else {
      _focus(aim, _wantOf(mountedPages));
    }
  }

  /// Rolagem em movimento (a janela não é a de repouso).
  bool get _scrollMoving =>
      _window.direction != 0 && _paginator.config.mode == ReadingMode.scroll;

  /// Monta na loja a vista na tela (e [target], a pedida) como atuais e as
  /// vizinhas da tela.
  void _mount({List<PageKey> target = const []}) {
    _scheduler.showing({
      for (final k in _view)
        if (k.generation == _generation) k.spine,
    });
    // A vizinha puxada por um arrasto ([urgeNeighbor]) entra com a vista,
    // enquanto a página na tela é a de onde ele partiu e ela ainda é
    // vizinha.
    final urged = _urged;
    if (urged != null && urged.from != _current) _urged = null;
    final current = [
      ..._view,
      for (final k in target)
        if (!_view.contains(k)) k,
    ];
    final pulled = [
      if (_urged != null)
        for (final k in _urged!.keys)
          if (!current.contains(k) &&
              (_previousView.contains(k) || _nextView.contains(k)))
            k,
    ];
    // Rolagem: em movimento, a janela (urgente, na ordem de prioridade;
    // as além de ±1 fora da barreira de tema); em repouso, as ±1 como
    // vizinhas (no fundo). Paginado: a vista anterior e a seguinte.
    final scroll = _paginator.config.mode == ReadingMode.scroll;
    final moving = _scrollMoving;
    bool free(PageKey k) => !current.contains(k) && !pulled.contains(k);
    final window = [
      if (moving)
        for (final k in scrollWindowPages)
          if (free(k)) k,
    ];
    final near = {?_scrollAhead.firstOrNull, ?_scrollBehind};
    final far = {
      for (final k in window)
        if (!near.contains(k)) k,
    };
    final neighbors = [
      for (final k
          in scroll
              ? (moving ? const <PageKey>[] : scrollWindowPages)
              : [..._previousView, ..._nextView])
        if (free(k)) k,
    ];
    if (_sameList(current, _mountCurrent) &&
        _sameList(neighbors, _mountNeighbors) &&
        _sameList(pulled, _mountUrged) &&
        _sameList(window, _mountWindow) &&
        _sameList(far.toList(), _mountFar.toList())) {
      return;
    }
    _mountCurrent = current;
    _mountNeighbors = neighbors;
    _mountUrged = pulled;
    _mountWindow = window;
    _mountFar = far;
    _pages.mount(
      current,
      neighbors,
      urgentNeighbors: pulled,
      window: window,
      farWindow: far,
    );
  }

  void _startRepaginating() {
    if (_status is! ReaderReady || _repaginatingTimer != null) return;
    _repaginatingTimer = Timer(repaginatingDelay, () {
      _repaginatingTimer = null;
      if (_disposed || _request == null) return;
      _repaginating = true;
      _publish();
    });
  }

  void _stopRepaginating() {
    _repaginatingTimer?.cancel();
    _repaginatingTimer = null;
    _repaginating = false;
  }

  void _emitPageChanged(PageChangeOrigin origin) {
    final current = _current;
    final n = current == null ? null : _globalOf(current);
    if (n == null) return;
    _events.add(
      PageChanged(
        origin: origin,
        page: _paginator.estimatedPageNumberOf(n) + 1,
        position: _visiblePosition(),
      ),
    );
  }

  void _report(String code, String message) {
    try {
      _sink.report(
        Diagnostic(
          severity: DiagnosticSeverity.warning,
          code: code,
          message: message,
        ),
      );
    } on Object {
      // Um sink defeituoso não derruba a leitura.
    }
  }

  // ------------------------------------------------------------ estado

  void _publish() {
    if (_disposed) return;
    final shown = _current?.generation;
    if (shown != _shownGeneration) {
      _shownGeneration = shown;
      _onViewChanged?.call();
    }
    final known = _opened && _paginator.progressKnown;
    final becameKnown = known && !_progressKnown || _tocCompleted;
    _progressKnown = known;
    _tocCompleted = false;
    final next = _computeState();
    final landed = _landings != _publishedLandings;
    _publishedLandings = _landings;
    if (next == _state) {
      if (landed) onLanding?.call();
      if (becameKnown) _onProgressKnown?.call();
      return;
    }
    _state = next;
    _onStateChanged?.call();
  }

  /// A posição publicada: o início da página (ou vista) na tela, com
  /// `href`; na rolagem, o topo visível informado pela vista ou, logo depois
  /// de uma troca pedida, o calculado para o pouso (a âncora, se ele não é
  /// conhecido). Sem página na
  /// tela (abrindo, livro vazio) ou durante uma repaginação, a de antes (ou
  /// a âncora).
  DocumentPosition _visiblePosition() {
    final fallback = _state.position ?? _anchor;
    if (_paginator.config.mode == ReadingMode.scroll) {
      return _scrollTop ?? _anchor;
    }
    final current = _current;
    if (_paused || current == null || current.generation != _generation) {
      return _status is ReaderReady ? fallback : _anchor;
    }
    final n = _globalOf(current);
    if (n == null) return fallback;
    return _withHref(_paginator.positionOf(n));
  }

  ReaderState _computeState() {
    final visible = _visiblePosition();
    final count = _paginator.chapterCount;
    final spine = count > 0 ? visible.spineIndex.clamp(0, count - 1) : null;
    final current = _current;
    // Até a página da paginação nova chegar, a da tela é a antiga, e o total
    // publicado é o dela.
    final stale =
        _paused || (current != null && current.generation != _generation);
    final complete = !stale && _paginator.complete;
    var state = _state.copyWith(
      status: _status,
      position: _started ? visible : null,
      // A âncora de leitura: só muda quando o leitor assenta num lugar novo
      // (pedido, virada, rolagem); as repaginações a preservam.
      resumePosition: _started ? _anchor : null,
      clearResumePosition: !_started,
      resumeAlignment: alignment,
      estimatedTotalPages: stale
          ? _state.estimatedTotalPages
          : _paginator.estimatedTotalPages,
      layoutComplete: complete,
      pageIsEstimate: !complete,
      // O progresso é o da posição, que na rolagem anda com o texto antigo. Sem
      // a estimativa ainda, a conta recomeçaria do zero: fica o de antes.
      progress: _paused || (stale && !_paginator.progressKnown)
          ? _state.progress
          : (_started ? _paginator.progressOf(visible) : 0),
      isRepaginating: _repaginating,
    );
    if (spine != null && spine < _spine.length) {
      // Até a página nova chegar, o nome é o da página na tela, salvo se o
      // leitor rola as faixas antigas: aí ele acompanha a posição.
      if (!stale || _followed != null || _state.chapter?.spineIndex != spine) {
        state = state.copyWith(chapter: _shownChapter(visible, spine));
      }
    }
    // As faixas antigas não têm lugar no índice novo: se o leitor rola até
    // outro capítulo na espera, a contagem não se sabe.
    if (stale && !_sameCount(state.chapter, _state.chapter)) {
      state = state.copyWith(clearPagesLeftInChapter: true);
    }
    if (_empty && _status is ReaderReady) {
      return state.copyWith(
        clearPage: true,
        clearPagesLeftInChapter: true,
        isFirstPage: true,
        isLastPage: true,
      );
    }
    if (stale || current == null) return state;
    final n = _globalOf(current);
    if (n == null) return state;
    final last = _view.isEmpty ? current : _view.last;
    final index = _paginator.index;
    final leftInFile = index.isComplete(current.spine)
        ? index.pageCountOf(current.spine) -
              1 -
              (_topUnknown ? current : last).local
        : null;
    // Na rolagem, o arquivo do topo pode acabar na tela, antes da última faixa.
    _atFileEnd =
        leftInFile == 0 || (!_topUnknown && current.spine < last.spine);
    final left = _pagesLeft(visible, _topUnknown ? current : last);
    return state.copyWith(
      // Número exibido: base 1 ("página X de Y").
      page: _paginator.estimatedPageNumberOf(n) + 1,
      isFirstPage: _move(current, -1).$1 == _Move.edge,
      isLastPage: !_topUnknown && _move(last, 1).$1 == _Move.edge,
      pagesLeftInChapter: left,
      clearPagesLeftInChapter: left == null,
    );
  }

  /// [a] e [b] são o mesmo capítulo para a contagem: a mesma entrada ou, num
  /// livro sem sumário, o mesmo arquivo.
  bool _sameCount(ReaderChapter? a, ReaderChapter? b) => tocTable.isEmpty
      ? a?.spineIndex == b?.spineIndex
      : identical(a?.tocEntry, b?.tocEntry);

  /// As páginas entre a vista, que começa em [visible] e acaba em [last], e a
  /// página em que começa a próxima entrada do sumário: 0 se é a página
  /// seguinte, ou se a entrada já está na tela (rolagem). Sem próxima, até o
  /// fim do livro; num livro sem sumário, até o fim do arquivo. `null` enquanto
  /// alguma parcela não se sabe.
  int? _pagesLeft(DocumentPosition visible, PageKey last) {
    final index = _paginator.index;
    // Páginas de um arquivo depois de [last], e o arquivo todo.
    int? rest(int spine) => index.isComplete(spine)
        ? index.pageCountOf(spine) - (spine == last.spine ? last.local + 1 : 0)
        : null;
    if (tocTable.isEmpty) {
      // Na rolagem, o arquivo do topo pode já ter acabado na tela.
      return visible.spineIndex < last.spine ? 0 : rest(last.spine);
    }
    final (:place, :known) = tocTable.nextStart(
      last.spine,
      last.local,
      index.nodeAfterPage,
      after: _paginator.config.mode == ReadingMode.scroll ? visible : null,
    );
    if (!known) return null;
    final end = place?.spineIndex ?? _paginator.chapterCount;
    var left = 0;
    // No começo do arquivo, ele não precisa estar paginado.
    if (place != null && place.node > 0) {
      if (!index.isComplete(end)) return null;
      left = index.localPageOf(end, place);
    }
    if (end < last.spine) return 0;
    if (end == last.spine) return math.max(0, left - last.local - 1);
    for (var spine = last.spine; spine < end; spine++) {
      final pages = rest(spine);
      if (pages == null) return null;
      left += pages;
    }
    return left;
  }

  /// O capítulo da vista na tela, que começa em [visible], no arquivo
  /// [spine]: a entrada tocada no sumário, até o leitor se mexer; senão, em
  /// páginas, a primeira entrada que começa nela; sem nenhuma, e na rolagem, a
  /// do texto em [visible].
  ReaderChapter _shownChapter(DocumentPosition visible, int spine) {
    if (_tocTarget case (:final entry, :final target) when target == _anchor) {
      return _chapter(spine, entry);
    }
    final current = _current;
    NavPoint? entry;
    if (_paginator.config.mode != ReadingMode.scroll &&
        current != null &&
        current.generation == _generation &&
        current.spine == spine) {
      // Lado a lado, as duas páginas são do mesmo arquivo.
      entry = tocTable.entryStartingIn(
        spine,
        current.local,
        _view.isEmpty ? current.local : _view.last.local,
        _localPageOf,
      );
    }
    return _chapter(
      spine,
      entry ??
          tocTable.entryAt(
            DocumentPosition(spine, visible.node, visible.offset),
          ),
    );
  }

  /// A página de [p] no arquivo dele, ou `null` enquanto ela pode mudar.
  int? _localPageOf(DocumentPosition p) {
    final index = _paginator.index;
    final spine = p.spineIndex;
    return index.isComplete(spine) || index.isDetermined(spine, p)
        ? index.localPageOf(spine, p)
        : null;
  }
}
