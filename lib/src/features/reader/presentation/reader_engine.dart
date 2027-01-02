/// A fachada interna que os widgets do leitor recebem (SP6, Task 17): a
/// sessão e a loja do livro aberto, os caches de `Picture` e de imagens, o
/// contexto de pintura do tema e o tamanho da área do leitor. Não faz parte
/// da API pública (`readerEngineOf`).
library;

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:galley/src/features/container/domain/models/spine.dart';
import 'package:galley/src/features/layout/domain/book_paginator.dart';
import 'package:galley/src/features/layout/domain/layout_config.dart';
import 'package:galley/src/features/reader/data/image_cache.dart';
import 'package:galley/src/features/reader/domain/layout_scheduler.dart';
import 'package:galley/src/features/reader/presentation/page/galley_page.dart';
import 'package:galley/src/features/reader/presentation/page_store.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:galley/src/features/reader/presentation/painting/unavailable_block.dart';
import 'package:galley/src/features/reader/presentation/reader_session.dart';
import 'package:galley/src/features/reader/presentation/reading_cache.dart';
import 'package:galley/src/features/reading/presentation/marks_painter.dart'
    show kDefaultSelectionColor;

/// As partes do livro aberto que os widgets usam.
@internal
final class ReaderEngineParts {
  /// Cria o conjunto.
  const ReaderEngineParts({
    required this.session,
    required this.readings,
    required this.pages,
    required this.pictures,
    required this.images,
    required this.config,
    required this.direction,
    required this.bookLanguage,
    required this.paginator,
    this.scheduler,
    this.configOf,
    this.targetConfig,
    this.titleOf,
    this.layoutChanges = const Stream.empty(),
  });

  /// A sessão.
  final ReaderSession session;

  /// O texto de leitura dos capítulos (marcações, seleção, notas).
  final ReadingCache readings;

  /// A loja de páginas.
  final PageStore pages;

  /// O cache de `Picture`.
  final PagePictureCache pictures;

  /// O cache de imagens.
  final DecodedImageCache images;

  /// A configuração de layout atual.
  final LayoutConfig Function() config;

  /// A configuração com que a geração de layout dada foi paginada (`null`
  /// se não é conhecida).
  final LayoutConfig? Function(int generation)? configOf;

  /// Ver [ReaderEngine.targetLayoutConfig].
  final LayoutConfig Function()? targetConfig;

  /// O título do item do spine dado pelo sumário (`null` sem entrada).
  final String? Function(int spine)? titleOf;

  /// Direção de progressão do livro.
  final PageProgressionDirection direction;

  /// Idioma do livro (`dc:language`).
  final String? bookLanguage;

  /// O paginador (a rolagem lê a extensão das faixas e o índice).
  final BookPaginator paginator;

  /// Emite quando o índice cresce ou a estimativa muda (as mudanças do
  /// agendador).
  final Stream<void> layoutChanges;

  /// O agendador de layout (testes: o custo das fatias por quadro).
  final LayoutScheduler? scheduler;
}

/// Fachada do motor do leitor para os widgets.
///
/// Notifica quando as partes mudam (um livro aberto, fechado ou trocado) e
/// quando o contexto de pintura muda (tema). Sem livro aberto, [session],
/// [pages], [pictures] e [images] são `null`.
final class ReaderEngine extends ChangeNotifier {
  /// Fachada; [onViewport] recebe cada [attachViewport].
  @internal
  ReaderEngine({
    required this._onViewport,
    this._paintContext = kDefaultPaintContext,
  });

  final void Function(double width, double height, double dpr) _onViewport;
  ReaderEngineParts? _parts;
  PagePaintContext _paintContext;
  int _selectionColor = kDefaultSelectionColor;
  bool _disposed = false;

  /// Cor da seleção (ARGB) dada pelo `GalleyReader`: passa ao pintor das
  /// marcações do livro aberto e de cada livro aberto depois. Não notifica
  /// (só as camadas repintam).
  int get selectionColor => _selectionColor;
  set selectionColor(int value) {
    if (_disposed) return;
    _selectionColor = value;
    _parts?.session.marks.selectionColor = value;
  }

  /// Os gestos de seleção estão ligados (`GalleyReader.enableSelection`).
  /// Desligados, `select` do controller continua valendo. Não notifica.
  bool enableSelection = true;

  /// A sessão do livro aberto.
  ReaderSession? get session => _parts?.session;

  /// O texto de leitura dos capítulos do livro aberto.
  ReadingCache? get readings => _parts?.readings;

  /// A loja de páginas do livro aberto.
  PageStore? get pages => _parts?.pages;

  /// O cache de `Picture` do livro aberto.
  PagePictureCache? get pictures => _parts?.pictures;

  /// O cache de imagens do livro aberto.
  DecodedImageCache? get images => _parts?.images;

  /// A configuração de layout atual do livro aberto.
  LayoutConfig? get layoutConfig => _parts?.config();

  /// A configuração pedida pelo app e pelo tamanho da tela, que pode ainda não
  /// ter chegado ao paginador ([layoutConfig]).
  LayoutConfig? get targetLayoutConfig {
    final parts = _parts;
    return parts?.targetConfig?.call() ?? parts?.config();
  }

  /// A configuração da vista **na tela**: a da geração da página mostrada.
  /// Numa troca de modo, tamanho ou margens, é a antiga até a página da
  /// geração nova ficar pronta (§8.14.4); sem página na tela, a atual.
  LayoutConfig? get shownLayoutConfig {
    final parts = _parts;
    if (parts == null) return null;
    final shown = parts.session.currentPage?.generation;
    return (shown == null ? null : parts.configOf?.call(shown)) ??
        parts.config();
  }

  /// O paginador do livro aberto (a rolagem contínua lê dele a extensão
  /// das faixas).
  @internal
  BookPaginator? get paginator => _parts?.paginator;

  /// O agendador de layout do livro aberto (testes: o custo das fatias).
  @visibleForTesting
  LayoutScheduler? get scheduler => _parts?.scheduler;

  /// Emite quando o índice do livro aberto cresce ou a estimativa muda
  /// (vazio sem livro).
  @internal
  Stream<void> get layoutChanges =>
      _parts?.layoutChanges ?? const Stream.empty();

  /// Cores do tema e falhas da pintura (estável entre builds: só muda com
  /// o tema).
  PagePaintContext get paintContext => _paintContext;

  /// O [paintContext] com os textos do bloco de aviso (capítulo
  /// indisponível): o título pelo sumário do livro aberto e a mensagem no
  /// idioma [locale] do app. O mesmo objeto enquanto nada disso muda (os
  /// widgets comparam por identidade).
  @internal
  PagePaintContext paintContextFor(Locale? locale) {
    final message = unavailableChapterMessage(locale);
    final known = _noticeContext;
    if (known != null &&
        identical(_noticeBase, _paintContext) &&
        identical(_noticeParts, _parts) &&
        known.unavailableMessage == message) {
      return known;
    }
    _noticeBase = _paintContext;
    _noticeParts = _parts;
    return _noticeContext = _paintContext.copyWith(
      unavailableTitle: _parts?.titleOf,
      unavailableMessage: message,
    );
  }

  /// O último [paintContextFor] e aquilo de que ele veio.
  PagePaintContext? _noticeContext;
  PagePaintContext? _noticeBase;
  ReaderEngineParts? _noticeParts;

  /// Direção de progressão do livro (`rtl` inverte gestos, transições e o
  /// par do lado a lado).
  PageProgressionDirection get direction =>
      _parts?.direction ?? PageProgressionDirection.unspecified;

  /// Idioma do livro.
  String? get bookLanguage => _parts?.bookLanguage;

  /// O widget mediu a área do leitor: [width] × [height] px lógicos com
  /// densidade [devicePixelRatio]. Antes do primeiro, o `open` espera; um
  /// tamanho novo repagina mantendo a posição.
  void attachViewport(double width, double height, double devicePixelRatio) {
    if (_disposed) return;
    _onViewport(width, height, devicePixelRatio);
  }

  /// Troca as partes (abrir, fechar).
  @internal
  void install(ReaderEngineParts? parts) {
    if (_disposed || identical(parts, _parts)) return;
    _parts = parts;
    _noticeContext = null;
    _noticeParts = null;
    parts?.session.marks.selectionColor = _selectionColor;
    notifyListeners();
  }

  /// A vista na tela passou a ser de outra geração de layout (ver
  /// [shownLayoutConfig]).
  @internal
  void viewChanged() {
    if (!_disposed) notifyListeners();
  }

  /// Troca o contexto de pintura (tema).
  @internal
  set paintContext(PagePaintContext value) {
    if (_disposed || identical(value, _paintContext)) return;
    _paintContext = value;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _parts = null;
    _noticeContext = null;
    _noticeParts = null;
    super.dispose();
  }
}
