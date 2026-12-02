import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import 'preferences_sheet.dart';
import 'reader_bars.dart';
import 'reader_providers.dart';
import 'toc_sheet.dart';

/// Tela de leitura: o `GalleyReader` com barras que somem, sumário e painel
/// de preferências.
class ReaderPage extends ConsumerWidget {
  /// Cria a tela.
  const ReaderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(readerControllerProvider);
    final colors = ref.watch(readerSettingsProvider.select((s) => s.colors));
    return Scaffold(
      backgroundColor: Color(colors.background),
      body: controller.when(
        data: (c) => _ReaderBody(controller: c),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('Erro ao abrir: $error')),
      ),
    );
  }
}

class _ReaderBody extends ConsumerStatefulWidget {
  const _ReaderBody({required this.controller});

  final GalleyController controller;

  @override
  ConsumerState<_ReaderBody> createState() => _ReaderBodyState();
}

class _ReaderBodyState extends ConsumerState<_ReaderBody> {
  StreamSubscription<ReaderEvent>? _events;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(_ReaderBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      unawaited(_events?.cancel());
      _subscribe();
    }
  }

  void _subscribe() {
    // Arrastar ou rolar é leitura: as barras saem do caminho.
    _events = widget.controller.events.listen((event) {
      if (event is ReaderInteraction &&
          (event.kind == InteractionKind.drag ||
              event.kind == InteractionKind.scroll)) {
        ref.read(barsVisibleProvider.notifier).hide();
      }
    });
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  Future<void> _openSheet(Future<void> Function() show) async {
    final bars = ref.read(barsVisibleProvider.notifier)..hold();
    await show();
    if (mounted) bars.show();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Stack(
      children: [
        Positioned.fill(
          child: SafeArea(
            child: GalleyReader(
              controller: controller,
              edgeTaps: const EdgeTapZones(),
              onTap: (_) => ref.read(barsVisibleProvider.notifier).toggle(),
            ),
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ReaderTopBar(
            controller: controller,
            onToc: () =>
                _openSheet(() => showTocSheet(context, controller: controller)),
            onPreferences: () =>
                _openSheet(() => showPreferencesSheet(context)),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: ReaderBottomBar(controller: controller),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: RepaginatingIndicator(controller: controller),
        ),
      ],
    );
  }
}
