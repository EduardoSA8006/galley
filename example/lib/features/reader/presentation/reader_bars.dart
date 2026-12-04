import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'read_aloud_controller.dart';
import 'reader_providers.dart';

/// Texto do indicador de página: "página ~N de ~T" enquanto o número é
/// estimado (`pageIsEstimate`), "página N de T" depois.
String pageIndicatorText(ReaderState state) {
  final page = state.page;
  if (page == null) return '';
  final tilde = state.pageIsEstimate ? '~' : '';
  return 'página $tilde$page de $tilde${state.estimatedTotalPages}';
}

/// Moldura que mostra ou esconde uma barra (some com fade e deixa de
/// receber toques).
class _BarFrame extends ConsumerWidget {
  const _BarFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visible = ref.watch(barsVisibleProvider);
    final colors = ref.watch(readerSettingsProvider.select((s) => s.colors));
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: Material(
          color: Color(colors.background).withValues(alpha: 0.94),
          child: IconTheme(
            data: IconThemeData(color: Color(colors.text)),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: Color(colors.text)),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Barra de cima: voltar, título, sumário e preferências.
class ReaderTopBar extends ConsumerWidget {
  /// Cria a barra.
  const ReaderTopBar({
    super.key,
    required this.controller,
    required this.onToc,
    required this.onPreferences,
    required this.onSearch,
  });

  /// Controller do leitor (o título do capítulo vem do estado).
  final GalleyController controller;

  /// Abre o sumário.
  final VoidCallback onToc;

  /// Abre o painel de preferências.
  final VoidCallback onPreferences;

  /// Abre a busca no livro.
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(bookProvider).value;
    final canSpeak = ref.watch(speechAvailableProvider).value ?? false;
    final reading = ref.watch(readAloudProvider.select((s) => s.active));
    return _BarFrame(
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: kToolbarHeight,
          child: Row(
            children: [
              IconButton(
                key: const Key('reader-back'),
                tooltip: 'Voltar',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              ),
              Expanded(
                child: Text(
                  book?.metadata.title ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: DefaultTextStyle.of(context).style.color,
                  ),
                ),
              ),
              IconButton(
                key: const Key('reader-search'),
                tooltip: 'Buscar',
                icon: const Icon(Icons.search),
                onPressed: onSearch,
              ),
              if (canSpeak)
                IconButton(
                  key: const Key('reader-read-aloud'),
                  tooltip: reading ? 'Parar' : 'Ler em voz alta',
                  icon: Icon(reading ? Icons.stop : Icons.record_voice_over),
                  onPressed: () {
                    final reader = ref.read(readAloudProvider.notifier);
                    unawaited(reading ? reader.stop() : reader.start());
                  },
                ),
              IconButton(
                key: const Key('reader-toc'),
                tooltip: 'Sumário',
                icon: const Icon(Icons.list),
                onPressed: onToc,
              ),
              IconButton(
                key: const Key('reader-preferences'),
                tooltip: 'Preferências',
                icon: const Icon(Icons.text_fields),
                onPressed: onPreferences,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barra de baixo: progresso e "página ~N de ~T".
class ReaderBottomBar extends StatelessWidget {
  /// Cria a barra.
  const ReaderBottomBar({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  @override
  Widget build(BuildContext context) => _BarFrame(
    child: SafeArea(
      top: false,
      child: ValueListenableBuilder<ReaderState>(
        valueListenable: controller,
        builder: (context, state, _) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: state.progress.clamp(0, 1)),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    pageIndicatorText(state),
                    key: const Key('page-indicator'),
                  ),
                  if (state.isRepaginating) const Text('repaginando…'),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Faixa fina no topo enquanto o leitor repagina (aparece mesmo com as
/// barras escondidas).
class RepaginatingIndicator extends StatelessWidget {
  /// Cria o indicador.
  const RepaginatingIndicator({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ReaderState>(
    valueListenable: controller,
    builder: (context, state, _) => state.isRepaginating
        ? const LinearProgressIndicator(
            key: Key('repaginating-indicator'),
            minHeight: 2,
          )
        : const SizedBox.shrink(),
  );
}
