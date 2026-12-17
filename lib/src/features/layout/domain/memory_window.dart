/// Janela de memória do paginador (spec §8.6, §8.12 item 6; Task 13): os
/// `PageContent` (e com eles os parágrafos medidos — objetos nativos no
/// medidor real) ficam só para as páginas perto da atual; fora dela, os
/// parágrafos são descartados e a página é refeita a partir do índice
/// quando voltar a ser pedida.
library;

import 'dart:typed_data';

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';
import 'package:meta/meta.dart';

/// Páginas guardadas atrás da atual (página única e rolagem).
const int kWindowPagesBehind = 1;

/// Páginas guardadas atrás da atual no lado a lado: a vista anterior
/// inteira, com o foco na primeira página da vista.
const int kSpreadWindowPagesBehind = 2;

/// Páginas guardadas à frente da atual.
const int kWindowPagesAhead = 2;

/// Mínimo de páginas da reserva: ao refazer o capítulo até a página `k`
/// (pedida fora da janela), as páginas de `k − max(este, k ÷ 2)` a `k − 1`
/// ficam guardadas (Revisão final B-I1).
const int kReplayPagesBehindMin = 4;

/// Teto de parágrafos da reserva (somados por página; um parágrafo partido
/// conta nas duas). Ao passar, saem as páginas mais para trás (as que
/// seriam lidas por último), também com [kReplayReserveMaxPages].
///
/// A reserva de metade do caminho refeito torna ler para trás linear (cada
/// refazer cobre a metade restante: `k + k/2 + k/4…` ≤ `2k`) em capítulos
/// de até uns 2 × [kReplayReserveMaxParagraphs] parágrafos; acima disso,
/// cada refazer adianta ~[kReplayReserveMaxParagraphs] parágrafos. Ler
/// para a frente nunca cria reserva. O teto é o que a rolagem já prende
/// por capítulo (`kScrollHoldMaxParagraphs` = 2000); com 512, ler para trás
/// 4.000 parágrafos custava 7,4× ler para a frente.
const int kReplayReserveMaxParagraphs = 2000;

/// Teto de páginas da reserva (página só de imagem conta 0 parágrafo) e da
/// faixa da rolagem ([MemoryWindow.beginBand]).
const int kReplayReserveMaxPages = 256;

/// Páginas guardadas: `[atual − pagesBehind, atual + kWindowPagesAhead]`
/// ([pagesBehind]: [kWindowPagesBehind], ou [kSpreadWindowPagesBehind] no
/// lado a lado), mais a reserva do último refazer.
///
/// Reserva (Revisão final B-I1): uma página fora da janela é refeita do
/// início do capítulo; as páginas antes da pedida que o refazer produz
/// ([offer] com `reserve`) ficam guardadas enquanto estão em `[atual −
/// alcance, alvo]` (o alvo e o alcance de [beginReserve]), com
/// teto de [kReplayReserveMaxParagraphs] parágrafos e
/// [kReplayReserveMaxPages] páginas. Assim ler para trás não refaz o
/// capítulo a cada virada. A reserva só serve enquanto o foco não passou da
/// página que provocou o refazer (o alvo de [beginReserve]): quando passa
/// (leitura para a frente depois de um salto), ela sai inteira.
///
/// A âncora é uma página ([focus]) ou uma posição ([focusPosition], que o
/// paginador usa com o alvo do passo e na repaginação); como os números
/// globais mudam quando um capítulo anterior termina, a página é guardada
/// como (capítulo, página local) e a faixa da janela é recalculada pelo
/// índice. Enquanto a página da posição ainda não se sabe (o capítulo dela
/// pagina), a janela guarda as últimas páginas do capítulo da âncora.
///
/// Descarte por identidade: um parágrafo partido aparece em duas páginas
/// (e uma linha cortada na borda de uma faixa, em duas faixas), então o
/// `dispose` só acontece quando nenhuma página guardada nem presa
/// ([pin] — a última página de um layout em andamento, cujo parágrafo
/// ainda pode continuar na seguinte) o mostra, e no máximo uma vez. Cada
/// parágrafo conta as páginas vivas que o mostram, então soltar uma página
/// custa os parágrafos dela, não os vivos.
///
/// Rolagem (Ruling T13): o capítulo atual fica inteiro posto ([hold]: a
/// página única dele, de altura infinita, e as faixas, que são fatias dela
/// sem layout próprio), com os parágrafos contados em [paragraphCount]; os
/// capítulos presos fora de `atual ± 1` (capítulo) são descartados. Acima
/// do teto de parágrafos, o refazer guarda uma faixa de faixas em volta da
/// pedida ([beginBand], [offer] com `band`), que fica enquanto o foco está
/// nela.
///
/// Quem pegou um `PageContent` não deve usá-lo depois que a janela sai de
/// perto dele (os parágrafos podem ter sido descartados), salvo se o
/// prendeu com [pin] (o `BookPaginator.retain` do SP6): presa, a página
/// não é descartada por foco, [dropChapter] nem [clear].
final class MemoryWindow {
  /// Janela sobre [index]; [pageOf] resolve a âncora por posição (`null`
  /// enquanto não se sabe).
  MemoryWindow(this._index, this._pageOf);

  final PageIndex _index;
  final int? Function(DocumentPosition) _pageOf;

  /// Páginas guardadas atrás da atual (o paginador ajusta pelo modo; vale
  /// no próximo foco).
  int pagesBehind = kWindowPagesBehind;

  /// Páginas da reserva: (capítulo, página local) → parágrafos contados.
  final Map<(int, int), int> _reserve = {};

  /// Parágrafos somados das páginas da reserva.
  int _reserveParagraphs = 0;

  /// Alcance da reserva atrás da página atual.
  int _reserveSpan = 0;

  /// Página (capítulo, local) que provocou o refazer da reserva.
  (int, int) _reserveTarget = (0, 0);

  int _anchorSpine = 0;
  int _anchorLocal = 0;
  DocumentPosition? _anchorPosition = const DocumentPosition(0, 0, 0);

  /// Páginas guardadas: capítulo → página local → conteúdo.
  final Map<int, Map<int, PageContent>> _pages = {};

  /// Páginas presas (dono → página): a última de cada layout em andamento
  /// e as retidas por quem as pinta.
  final Map<Object, PageContent> _pinned = Map.identity();

  /// A página pedida fora da janela (guardada até o próximo foco).
  (int, int)? _loose;

  /// Capítulos inteiros presos (rolagem): capítulo → (página única,
  /// faixas).
  final Map<int, (PageContent, List<PageContent>)> _held = {};

  /// Capítulo preso pedido fora da janela (guardado até o próximo foco).
  int? _looseHeld;

  /// Faixa da rolagem: (capítulo, primeira, última página local).
  (int, int, int)? _band;

  /// Páginas da faixa (as guardadas por ela e as da janela dentro dela).
  final Set<(int, int)> _bandKeys = {};

  final Expando<bool> _disposed = Expando('descartado');

  /// Páginas vivas (guardadas, presas e a página única de cada capítulo
  /// preso; as faixas são fatias dela) que mostram cada parágrafo. Uma
  /// página em dois lugares conta duas vezes. Sem entrada: nenhuma.
  final _RefCounts _refs = _RefCounts();

  void _ref(PageContent page) {
    for (final p in page.paragraphs) {
      _refs.increment(p);
    }
  }

  void _unref(PageContent page) {
    paragraphVisits += page.paragraphs.length;
    for (final p in page.paragraphs) {
      _refs.decrement(p);
    }
  }

  /// Guarda [page] em (capítulo [spine], local [local]).
  void _put(int spine, int local, PageContent page) {
    final chapter = _pages[spine] ??= {};
    final old = chapter[local];
    if (identical(old, page)) return;
    chapter[local] = page;
    _ref(page);
    if (old != null) {
      _unref(old);
      _release([old]);
    }
  }

  /// Tira a página guardada em (capítulo [spine], local [local]), sem
  /// descartá-la.
  PageContent? _take(int spine, int local) {
    final chapter = _pages[spine];
    final gone = chapter?.remove(local);
    if (chapter != null && chapter.isEmpty) _pages.remove(spine);
    if (gone != null) _unref(gone);
    _bandKeys.remove((spine, local));
    return gone;
  }

  /// Tira as páginas guardadas do capítulo [spine], sem descartá-las.
  Iterable<PageContent> _takeChapter(int spine) {
    final pages = _pages.remove(spine)?.values ?? const <PageContent>[];
    pages.forEach(_unref);
    _bandKeys.removeWhere((k) => k.$1 == spine);
    return pages;
  }

  /// Tira o capítulo preso [spine], sem descartá-lo.
  (PageContent, List<PageContent>)? _takeHeld(int spine) {
    final h = _held.remove(spine);
    if (h != null) _unref(h.$1);
    return h;
  }

  /// Centraliza a janela na página global [page] e descarta o que sai.
  void focus(int page) {
    final spine = _index.spineOf(page);
    _anchorSpine = spine;
    _anchorLocal = page - _index.firstPageOfChapter(spine);
    _anchorPosition = null;
    _loose = null;
    _looseHeld = null;
    _evict();
  }

  /// Centraliza a janela na página que mostra [position] (quando ela se
  /// souber) e descarta o que sai.
  void focusPosition(DocumentPosition position) {
    _anchorPosition = position;
    _loose = null;
    _looseHeld = null;
    _evict();
  }

  /// Página global atual, ou `null` enquanto não se sabe.
  int? get current {
    final p = _anchorPosition;
    if (p != null) return _pageOf(p);
    if (_anchorSpine >= _index.chapterCount ||
        _anchorLocal >= _index.pageCountOf(_anchorSpine)) {
      return null;
    }
    return _index.firstPageOfChapter(_anchorSpine) + _anchorLocal;
  }

  /// Capítulo da âncora.
  int get _anchorChapter {
    final p = _anchorPosition;
    if (p == null) return _anchorSpine;
    return p.spineIndex.clamp(0, _index.chapterCount - 1);
  }

  /// Parágrafos distintos nas páginas guardadas e nos capítulos presos.
  int get paragraphCount {
    final seen = Set<MeasuredParagraph>.identity();
    for (final chapter in _pages.values) {
      for (final page in chapter.values) {
        seen.addAll(page.paragraphs);
      }
    }
    for (final h in _held.values) {
      seen.addAll(h.$1.paragraphs);
    }
    return seen.length;
  }

  /// Capítulos inteiros presos (rolagem).
  Iterable<int> get heldChapters => _held.keys;

  /// Todas as páginas que a janela segura: guardadas, de capítulos presos
  /// e presas por dono (inclusive as de antes de um `clear`).
  Iterable<PageContent> get livePages sync* {
    for (final chapter in _pages.values) {
      yield* chapter.values;
    }
    for (final h in _held.values) {
      yield h.$1;
      yield* h.$2;
    }
    yield* _pinned.values;
  }

  /// Páginas guardadas.
  int get pageCount {
    var n = 0;
    for (final chapter in _pages.values) {
      n += chapter.length;
    }
    return n;
  }

  /// A página local [local] do capítulo [spine], se guardada (ou faixa de
  /// capítulo preso).
  PageContent? lookup(int spine, int local) {
    final held = _held[spine];
    if (held != null && local >= 0 && local < held.$2.length) {
      return held.$2[local];
    }
    return _pages[spine]?[local];
  }

  /// Capítulo da página atual (o da âncora, enquanto não se sabe).
  int get _currentChapter {
    final c = current;
    if (c == null || c >= _index.length) return _anchorChapter;
    return _index.spineOf(c);
  }

  /// O capítulo [spine] pode ficar inteiro preso: `atual ± 1`.
  bool _holds(int spine) => (spine - _currentChapter).abs() <= 1;

  /// Prende o capítulo [spine] inteiro (rolagem): [whole] é a página única
  /// dele e [strips] as faixas (fatias de [whole], com as posições de
  /// leitura do índice). Fica se o capítulo está em `atual ± 1` ou se
  /// [requested] (até o próximo foco); senão é descartado.
  void hold(
    int spine,
    PageContent whole,
    List<PageContent> strips, {
    bool requested = false,
  }) {
    final old = _takeHeld(spine);
    if (requested) {
      _looseHeld = spine;
    } else if (!_holds(spine)) {
      if (old != null) _release([old.$1, ...old.$2]);
      _release([whole, ...strips]);
      return;
    }
    _held[spine] = (whole, strips);
    _ref(whole);
    final pages = _takeChapter(spine);
    for (final k in [..._reserve.keys]) {
      if (k.$1 == spine) _forgetReserve(k);
    }
    final out = <PageContent>[?old?.$1, ...?old?.$2, ...pages];
    _release(out);
  }

  /// A página (capítulo [spine], local [local]) está na janela.
  bool covers(int spine, int local) {
    if (local < 0 || local >= _index.pageCountOf(spine)) return false;
    final c = current;
    if (c == null) return spine == _anchorChapter;
    final g = _index.firstPageOfChapter(spine) + local;
    return g >= c - pagesBehind && g <= c + kWindowPagesAhead;
  }

  /// A página fica: na janela, na faixa com o foco dentro dela, ou na
  /// reserva e dentro do alcance dela.
  bool _keeps(int spine, int local) {
    if (covers(spine, local)) return true;
    if (_inBand(spine, local)) return true;
    if (!_reserve.containsKey((spine, local))) return false;
    final c = current;
    if (c == null) return true;
    if (local >= _index.pageCountOf(spine)) return false;
    final (ts, tl) = _reserveTarget;
    if (ts >= _index.chapterCount || tl >= _index.pageCountOf(ts)) {
      return false;
    }
    // Passou do alvo: a reserva (só útil para voltar) sai.
    final target = _index.firstPageOfChapter(ts) + tl;
    if (c > target) return false;
    // Até o alvo (não só até atual + 2): voltar algumas páginas e avançar de
    // novo não refaz o capítulo (re-revisão N-1).
    final g = _index.firstPageOfChapter(spine) + local;
    return g >= c - _reserveSpan && g <= target;
  }

  /// Começa a reserva de um refazer até a página [local] do capítulo
  /// [spine] (o alvo), com alcance [span] páginas atrás da atual; as
  /// páginas da reserva anterior seguem o alvo e o alcance novos. Um alvo
  /// adiante do anterior (outro capítulo ou página local maior: o refazer
  /// continua para a frente) solta a reserva, salvo se a reserva existe e
  /// o alvo novo está na janela (a outra página da vista no lado a lado):
  /// aí nada muda.
  void beginReserve(int spine, int local, int span) {
    final (ts, tl) = _reserveTarget;
    if (spine != ts || local > tl) {
      if (_reserve.isNotEmpty && spine == ts && covers(spine, local)) {
        return;
      }
      _dropReserve();
    }
    _reserveTarget = (spine, local);
    _reserveSpan = span;
  }

  /// A página é da faixa e o foco está dentro dela. Com a página atual
  /// ainda desconhecida a faixa não segura nada (como em [_evict]).
  bool _inBand(int spine, int local) {
    final b = _band;
    if (b == null || !_bandKeys.contains((spine, local))) return false;
    final c = current;
    if (c == null) return false;
    final (bs, lo, hi) = b;
    if (bs >= _index.chapterCount) return false;
    final first = _index.firstPageOfChapter(bs);
    return c >= first + lo && c <= first + hi;
  }

  /// Começa a faixa da rolagem do capítulo [spine], páginas locais [first]
  /// a [last] (as [offer] com `band` que vêm em seguida): as páginas da
  /// faixa anterior fora dela saem, salvo as da janela e a pedida.
  void beginBand(int spine, int first, int last) {
    bool inside((int, int) k) => k.$1 == spine && k.$2 >= first && k.$2 <= last;
    final out = <PageContent>[];
    for (final k in [..._bandKeys]) {
      if (inside(k)) continue;
      _bandKeys.remove(k);
      final (s, l) = k;
      if (covers(s, l) || _loose == k || _reserve.containsKey(k)) continue;
      final gone = _take(s, l);
      if (gone != null) out.add(gone);
    }
    _band = (spine, first, last);
    _release(out);
  }

  /// Tira da memória as páginas da reserva fora da janela.
  void _dropReserve() {
    if (_reserve.isEmpty) return;
    final out = <PageContent>[];
    for (final (s, l) in _reserve.keys) {
      if (covers(s, l) || _loose == (s, l)) continue;
      final gone = _take(s, l);
      if (gone != null) out.add(gone);
    }
    _reserve.clear();
    _reserveParagraphs = 0;
    _release(out);
  }

  /// Oferece a página recém-feita [page] (capítulo [spine], local [local]):
  /// fica se está na janela (ou se [requested]: a página pedida, guardada
  /// até o próximo foco); senão é descartada. Uma página já guardada nesse
  /// lugar fica (a nova é descartada). Com [reserve] (página antes da
  /// pedida, num refazer), fica também fora da janela, como reserva; com
  /// [band], é da faixa de [beginBand] e fica enquanto o foco está nela.
  void offer(
    int spine,
    int local,
    PageContent page, {
    bool requested = false,
    bool reserve = false,
    bool band = false,
  }) {
    if (band) _bandKeys.add((spine, local));
    final old = lookup(spine, local);
    if (old != null && !identical(old, page)) {
      _release([page]);
      if (requested) _keepLoose(spine, local);
      return;
    }
    if (requested) {
      // Guarda antes de soltar a pedida anterior: um parágrafo partido
      // entre as duas fica.
      _put(spine, local, page);
      _keepLoose(spine, local);
    } else if (!covers(spine, local)) {
      if (band) {
        _put(spine, local, page);
        return;
      }
      if (!reserve) {
        _release([page]);
        return;
      }
      _put(spine, local, page);
      _addReserve(spine, local, page.paragraphs.length);
      return;
    } else {
      _put(spine, local, page);
    }
    if (current == null) _evict();
  }

  /// Põe (capítulo [spine], local [local]) na reserva e tira dela as
  /// páginas mais para trás (menor capítulo e página local: as que seriam
  /// lidas por último) enquanto passa de [kReplayReserveMaxParagraphs]
  /// parágrafos ou [kReplayReserveMaxPages] páginas.
  void _addReserve(int spine, int local, int paragraphs) {
    _reserve[(spine, local)] = paragraphs;
    _reserveParagraphs += paragraphs;
    while ((_reserveParagraphs > kReplayReserveMaxParagraphs ||
            _reserve.length > kReplayReserveMaxPages) &&
        _reserve.length > 1) {
      (int, int)? oldest;
      for (final k in _reserve.keys) {
        if (oldest == null ||
            k.$1 < oldest.$1 ||
            (k.$1 == oldest.$1 && k.$2 < oldest.$2)) {
          oldest = k;
        }
      }
      final (s, l) = oldest!;
      _forgetReserve(oldest);
      final gone = _take(s, l);
      if (gone != null) _release([gone]);
    }
  }

  void _forgetReserve((int, int) key) {
    final n = _reserve.remove(key);
    if (n != null) _reserveParagraphs -= n;
  }

  void _keepLoose(int spine, int local) {
    final prev = _loose;
    _loose = (spine, local);
    if (prev != null && prev != _loose && !_keeps(prev.$1, prev.$2)) {
      final gone = _take(prev.$1, prev.$2);
      if (gone != null) _release([gone]);
    }
  }

  /// Prende [page] para o dono [owner] (um layout em andamento, ou quem a
  /// pinta), soltando a presa antes por ele; `null` só solta. Os parágrafos
  /// de uma página presa não são descartados enquanto ela está presa.
  void pin(Object owner, PageContent? page) {
    final old = page == null ? _pinned.remove(owner) : _pinned[owner];
    if (identical(old, page)) return;
    if (page != null) {
      _pinned[owner] = page;
      _ref(page);
    }
    if (old != null) {
      _unref(old);
      _release([old]);
    }
  }

  /// Descarta as páginas guardadas do capítulo [spine] (o índice dele
  /// recomeçou).
  void dropChapter(int spine) {
    final chapter = _takeChapter(spine);
    final held = _takeHeld(spine);
    for (final k in [..._reserve.keys]) {
      if (k.$1 == spine) _forgetReserve(k);
    }
    _release([...chapter, ?held?.$1, ...?held?.$2]);
    if (_loose?.$1 == spine) _loose = null;
    if (_looseHeld == spine) _looseHeld = null;
  }

  /// Descarta tudo o que está guardado (as presas continuam com os donos).
  void clear() {
    final all = <PageContent>[];
    for (final spine in [..._pages.keys]) {
      all.addAll(_takeChapter(spine));
    }
    for (final spine in [..._held.keys]) {
      final h = _takeHeld(spine)!;
      all.addAll([h.$1, ...h.$2]);
    }
    _reserve.clear();
    _reserveParagraphs = 0;
    _bandKeys.clear();
    _band = null;
    _loose = null;
    _looseHeld = null;
    _release(all);
  }

  /// Tira as páginas fora da janela. Com o centro ainda desconhecido,
  /// fica só a última página guardada do capítulo da âncora e as
  /// [pagesBehind] antes dela (e a reserva).
  void _evict() {
    final out = <PageContent>[];
    final c = current;
    var keepFrom = -1;
    if (c == null) {
      final chapter = _pages[_anchorChapter];
      if (chapter != null && chapter.isNotEmpty) {
        var last = -1;
        for (final l in chapter.keys) {
          if (l > last) last = l;
        }
        keepFrom = last - pagesBehind;
      }
    }
    for (final spine in [..._pages.keys]) {
      final chapter = _pages[spine]!;
      for (final local in [...chapter.keys]) {
        final loose = _loose == (spine, local);
        final keep =
            loose ||
            (c == null
                ? (spine == _anchorChapter && local >= keepFrom) ||
                      _reserve.containsKey((spine, local))
                : _keeps(spine, local));
        if (!keep) {
          _forgetReserve((spine, local));
          _bandKeys.remove((spine, local));
          final gone = chapter.remove(local)!;
          _unref(gone);
          out.add(gone);
        }
      }
      if (chapter.isEmpty) _pages.remove(spine);
    }
    for (final spine in [..._held.keys]) {
      if (spine == _looseHeld || _holds(spine)) continue;
      final h = _takeHeld(spine)!;
      out.addAll([h.$1, ...h.$2]);
    }
    _release(out);
  }

  /// Descarta, de [paragraphs] (os medidos por um layout largado), os que
  /// nenhuma página guardada, presa ou capítulo preso mostra e que ainda
  /// não foram descartados.
  void disposeUnused(Iterable<MeasuredParagraph> paragraphs) {
    for (final p in paragraphs) {
      if (_refs.contains(p) || _disposed[p] == true) continue;
      _disposed[p] = true;
      p.dispose();
    }
  }

  /// Registra que [p] já foi descartado (por quem o mediu).
  void markDisposed(MeasuredParagraph p) => _disposed[p] = true;

  /// Consultas a [isDisposed] (a higiene do layout em andamento consulta
  /// os parágrafos que ele mediu).
  @visibleForTesting
  int disposedChecks = 0;

  /// [p] já foi descartado.
  bool isDisposed(MeasuredParagraph p) {
    disposedChecks++;
    return _disposed[p] == true;
  }

  /// Parágrafos visitados para soltar páginas (tirar a contagem e decidir
  /// o descarte): O(parágrafos das páginas soltas).
  @visibleForTesting
  int paragraphVisits = 0;

  /// Páginas soltas dentro de [batch], descartadas no fim dele.
  List<PageContent>? _batched;

  /// Roda [body] adiando o descarte das páginas que ele solta para o fim
  /// (#52). O descarte é avaliado no fim: um parágrafo que alguma página
  /// ainda mostra então fica. Aninhado, vale o de fora.
  void batch(void Function() body) {
    if (_batched != null) {
      body();
      return;
    }
    final pending = _batched = [];
    var completed = false;
    try {
      body();
      completed = true;
    } finally {
      _batched = null;
      try {
        _release(pending);
      } catch (_) {
        // Um `dispose` que lança não esconde a exceção do corpo.
        if (completed) rethrow;
      }
    }
  }

  /// Descarta os parágrafos de [pages] que nenhuma página guardada ou presa
  /// mostra (cada um uma vez); dentro de [batch], só no fim dele. Quem
  /// chama já tirou [pages] da contagem ([_unref]).
  void _release(Iterable<PageContent> pages) {
    final batched = _batched;
    if (batched != null) {
      batched.addAll(pages);
      return;
    }
    Object? error;
    StackTrace? trace;
    for (final page in pages) {
      paragraphVisits += page.paragraphs.length;
      for (final p in page.paragraphs) {
        if (_refs.contains(p) || _disposed[p] == true) continue;
        _disposed[p] = true;
        // Um `dispose` que lança não deixa os seguintes sem descarte: todos
        // são descartados e a primeira exceção sobe no fim.
        try {
          p.dispose();
        } catch (e, s) {
          if (error == null) {
            error = e;
            trace = s;
          }
        }
      }
    }
    if (error != null) Error.throwWithStackTrace(error, trace!);
  }
}

/// Contagem por identidade (parágrafo → páginas vivas que o mostram), em
/// endereçamento aberto com sondagem linear e remoção por deslocamento para
/// trás (sem lápides).
///
/// Não é um `Map.identity()`: cada página presa e solta põe e tira os
/// parágrafos dela, e no mapa da VM as remoções deixam lápides que obrigam a
/// refazer a tabela (alocando e reinserindo os vivos) a cada poucas
/// páginas; no paginado, isso custava mais que a contagem em si. Aqui
/// remover não deixa resto e a tabela só cresce (ocupação ≤ ½).
final class _RefCounts {
  static const int _minCapacity = 256;

  List<Object?> _keys = List.filled(_minCapacity, null);
  Int32List _hashes = Int32List(_minCapacity);
  Int32List _counts = Int32List(_minCapacity);
  int _length = 0;

  /// Lugar de [key], ou o vazio onde ela entraria.
  int _slot(Object key, int hash) {
    final keys = _keys;
    final mask = keys.length - 1;
    var i = hash & mask;
    while (true) {
      final k = keys[i];
      if (k == null || identical(k, key)) return i;
      i = (i + 1) & mask;
    }
  }

  /// [key] tem contagem.
  bool contains(Object key) => _keys[_slot(key, identityHashCode(key))] != null;

  /// Soma 1 à contagem de [key].
  void increment(Object key) {
    final hash = identityHashCode(key);
    final i = _slot(key, hash);
    if (_keys[i] != null) {
      _counts[i]++;
      return;
    }
    _keys[i] = key;
    _hashes[i] = hash;
    _counts[i] = 1;
    if (++_length * 2 > _keys.length) _grow();
  }

  /// Tira 1 da contagem de [key] (que tem contagem); em 0, sai.
  void decrement(Object key) {
    final i = _slot(key, identityHashCode(key));
    assert(_keys[i] != null, 'contagem sem entrada');
    if (--_counts[i] == 0) _removeAt(i);
  }

  void _removeAt(int hole) {
    final keys = _keys;
    final mask = keys.length - 1;
    keys[hole] = null;
    _length--;
    var i = hole;
    var j = hole;
    while (true) {
      j = (j + 1) & mask;
      final k = keys[j];
      if (k == null) return;
      // A entrada em j pode ir para o buraco em i se o lugar ideal dela não
      // está (circularmente) em (i, j].
      final ideal = _hashes[j] & mask;
      final stays = i <= j ? ideal > i && ideal <= j : ideal > i || ideal <= j;
      if (stays) continue;
      keys[i] = k;
      _hashes[i] = _hashes[j];
      _counts[i] = _counts[j];
      keys[j] = null;
      i = j;
    }
  }

  void _grow() {
    final oldKeys = _keys;
    final oldHashes = _hashes;
    final oldCounts = _counts;
    final capacity = oldKeys.length * 2;
    _keys = List.filled(capacity, null);
    _hashes = Int32List(capacity);
    _counts = Int32List(capacity);
    final mask = capacity - 1;
    for (var n = 0; n < oldKeys.length; n++) {
      final k = oldKeys[n];
      if (k == null) continue;
      var i = oldHashes[n] & mask;
      while (_keys[i] != null) {
        i = (i + 1) & mask;
      }
      _keys[i] = k;
      _hashes[i] = oldHashes[n];
      _counts[i] = oldCounts[n];
    }
  }
}
