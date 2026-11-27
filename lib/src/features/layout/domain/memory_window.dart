/// Janela de memória do paginador (spec §8.6, §8.12 item 6; Task 13): os
/// `PageContent` (e com eles os parágrafos medidos — objetos nativos no
/// medidor real) ficam só para as páginas perto da atual; fora dela, os
/// parágrafos são descartados e a página é refeita a partir do índice
/// quando voltar a ser pedida.
library;

import 'package:galley/src/features/layout/domain/document_position.dart';
import 'package:galley/src/features/layout/domain/page_index.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

/// Páginas guardadas atrás da atual.
const int kWindowPagesBehind = 1;

/// Páginas guardadas à frente da atual.
const int kWindowPagesAhead = 2;

/// Páginas guardadas: `[atual − kWindowPagesBehind, atual +
/// kWindowPagesAhead]`.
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
/// ainda pode continuar na seguinte) o mostra, e no máximo uma vez.
///
/// Rolagem (Ruling T13): o capítulo atual fica inteiro posto ([hold]: a
/// página única dele, de altura infinita, e as faixas, que são fatias dela
/// sem layout próprio), com os parágrafos contados em [paragraphCount]; os
/// capítulos presos fora de `atual ± 1` (capítulo) são descartados.
///
/// Quem pegou um `PageContent` não deve usá-lo depois que a janela sai de
/// perto dele (os parágrafos podem ter sido descartados).
final class MemoryWindow {
  /// Janela sobre [index]; [pageOf] resolve a âncora por posição (`null`
  /// enquanto não se sabe).
  MemoryWindow(this._index, this._pageOf);

  final PageIndex _index;
  final int? Function(DocumentPosition) _pageOf;

  int _anchorSpine = 0;
  int _anchorLocal = 0;
  DocumentPosition? _anchorPosition = const DocumentPosition(0, 0, 0);

  /// Páginas guardadas: capítulo → página local → conteúdo.
  final Map<int, Map<int, PageContent>> _pages = {};

  /// Páginas presas por quem ainda faz layout (dono → página).
  final Map<Object, PageContent> _pinned = Map.identity();

  /// A página pedida fora da janela (guardada até o próximo foco).
  (int, int)? _loose;

  /// Capítulos inteiros presos (rolagem): capítulo → (página única,
  /// faixas).
  final Map<int, (PageContent, List<PageContent>)> _held = {};

  /// Capítulo preso pedido fora da janela (guardado até o próximo foco).
  int? _looseHeld;

  final Expando<bool> _disposed = Expando('descartado');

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
    final old = _held.remove(spine);
    if (requested) {
      _looseHeld = spine;
    } else if (!_holds(spine)) {
      if (old != null) _release([old.$1, ...old.$2]);
      _release([whole, ...strips]);
      return;
    }
    _held[spine] = (whole, strips);
    final pages = _pages.remove(spine);
    final out = <PageContent>[?old?.$1, ...?old?.$2, ...?pages?.values];
    _release(out);
  }

  /// A página (capítulo [spine], local [local]) está na janela.
  bool covers(int spine, int local) {
    if (local < 0 || local >= _index.pageCountOf(spine)) return false;
    final c = current;
    if (c == null) return spine == _anchorChapter;
    final g = _index.firstPageOfChapter(spine) + local;
    return g >= c - kWindowPagesBehind && g <= c + kWindowPagesAhead;
  }

  /// Oferece a página recém-feita [page] (capítulo [spine], local [local]):
  /// fica se está na janela (ou se [requested]: a página pedida, guardada
  /// até o próximo foco); senão é descartada. Uma página já guardada nesse
  /// lugar fica (a nova é descartada).
  void offer(int spine, int local, PageContent page, {bool requested = false}) {
    final old = lookup(spine, local);
    if (old != null && !identical(old, page)) {
      _release([page]);
      if (requested) _keepLoose(spine, local);
      return;
    }
    if (requested) {
      _keepLoose(spine, local);
    } else if (!covers(spine, local)) {
      _release([page]);
      return;
    }
    (_pages[spine] ??= {})[local] = page;
    if (current == null) _evict();
  }

  void _keepLoose(int spine, int local) {
    final prev = _loose;
    _loose = (spine, local);
    if (prev != null && prev != _loose && !covers(prev.$1, prev.$2)) {
      final gone = _pages[prev.$1]?.remove(prev.$2);
      if (gone != null) _release([gone]);
    }
  }

  /// Prende [page] para o dono [owner] (um layout em andamento), soltando a
  /// presa antes por ele; `null` só solta.
  void pin(Object owner, PageContent? page) {
    final old = page == null ? _pinned.remove(owner) : _pinned[owner];
    if (page != null) _pinned[owner] = page;
    if (old != null && !identical(old, page)) _release([old]);
  }

  /// Descarta as páginas guardadas do capítulo [spine] (o índice dele
  /// recomeçou).
  void dropChapter(int spine) {
    final chapter = _pages.remove(spine);
    final held = _held.remove(spine);
    _release([...?chapter?.values, ?held?.$1, ...?held?.$2]);
    if (_loose?.$1 == spine) _loose = null;
    if (_looseHeld == spine) _looseHeld = null;
  }

  /// Descarta tudo o que está guardado (as presas continuam com os donos).
  void clear() {
    final all = [
      for (final c in _pages.values) ...c.values,
      for (final h in _held.values) ...[h.$1, ...h.$2],
    ];
    _pages.clear();
    _held.clear();
    _loose = null;
    _looseHeld = null;
    _release(all);
  }

  /// Tira as páginas fora da janela. Com o centro ainda desconhecido,
  /// fica só a última página guardada do capítulo da âncora e as
  /// [kWindowPagesBehind] antes dela.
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
        keepFrom = last - kWindowPagesBehind;
      }
    }
    for (final spine in [..._pages.keys]) {
      final chapter = _pages[spine]!;
      for (final local in [...chapter.keys]) {
        final loose = _loose == (spine, local);
        final keep =
            loose ||
            (c == null
                ? spine == _anchorChapter && local >= keepFrom
                : covers(spine, local));
        if (!keep) out.add(chapter.remove(local)!);
      }
      if (chapter.isEmpty) _pages.remove(spine);
    }
    for (final spine in [..._held.keys]) {
      if (spine == _looseHeld || _holds(spine)) continue;
      final h = _held.remove(spine)!;
      out.addAll([h.$1, ...h.$2]);
    }
    _release(out);
  }

  /// Descarta, de [paragraphs] (os medidos por um layout largado), os que
  /// nenhuma página guardada, presa ou capítulo preso mostra e que ainda
  /// não foram descartados.
  void disposeUnused(Iterable<MeasuredParagraph> paragraphs) {
    final live = _live();
    for (final p in paragraphs) {
      if (live.contains(p) || _disposed[p] == true) continue;
      _disposed[p] = true;
      p.dispose();
    }
  }

  /// Registra que [p] já foi descartado (por quem o mediu).
  void markDisposed(MeasuredParagraph p) => _disposed[p] = true;

  /// [p] já foi descartado.
  bool isDisposed(MeasuredParagraph p) => _disposed[p] == true;

  Set<MeasuredParagraph> _live() {
    final live = Set<MeasuredParagraph>.identity();
    for (final chapter in _pages.values) {
      for (final page in chapter.values) {
        live.addAll(page.paragraphs);
      }
    }
    for (final page in _pinned.values) {
      live.addAll(page.paragraphs);
    }
    for (final h in _held.values) {
      live.addAll(h.$1.paragraphs);
    }
    return live;
  }

  /// Descarta os parágrafos de [pages] que nenhuma página guardada ou presa
  /// mostra (cada um uma vez).
  void _release(Iterable<PageContent> pages) {
    final list = pages.toList();
    if (list.isEmpty) return;
    final live = _live();
    for (final page in list) {
      for (final p in page.paragraphs) {
        if (live.contains(p) || _disposed[p] == true) continue;
        _disposed[p] = true;
        p.dispose();
      }
    }
  }
}
