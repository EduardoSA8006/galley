import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/router.dart';

import 'image_viewer_page.dart';
import 'link_sheet.dart';
import 'note_sheet.dart';
import 'preferences_sheet.dart';
import 'reader_bars.dart';
import 'reader_providers.dart';
import 'reader_status_view.dart';
import 'search_sheet.dart';
import 'selection_menu.dart';
import 'table_viewer_page.dart';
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
        error: (error, _) =>
            ReaderErrorView(error: error, onBack: () => leaveReader(context)),
      ),
    );
  }
}

/// Sai do leitor: volta pela pilha ou, aberto direto em `/reader` (sem
/// pilha), vai para a biblioteca.
void leaveReader(BuildContext context) =>
    context.canPop() ? context.pop() : context.go(libraryPath);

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
    _events = widget.controller.events.listen(_onEvent);
  }

  void _onEvent(ReaderEvent event) {
    switch (event) {
      // Arrastar ou rolar é leitura: as barras saem do caminho.
      case ReaderInteraction(:final kind)
          when kind == InteractionKind.drag || kind == InteractionKind.scroll:
        ref.read(barsVisibleProvider.notifier).hide();
      case HighlightTapped(:final ids):
        unawaited(_openSheet(() => _showHighlightSheet(ids)));
      case NoteTapped(:final note):
        _showNote(note);
      case InternalLinkTapped(:final target):
        _goTo(target);
      case ExternalLinkTapped(:final uri):
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('Link externo: $uri')));
      case ImageActivated(:final image):
        unawaited(_openSheet(() => showImageViewer(context, image)));
      case TableActivated(:final table):
        unawaited(
          _openSheet(
            () => showTableViewer(
              context,
              controller: widget.controller,
              table: table,
            ),
          ),
        );
      case LinkLongPressed(:final link):
        unawaited(Feedback.forLongPress(context));
        _showLink(link);
      default:
        break;
    }
  }

  /// O link segurado: a nota, na folha dela; os outros, com o que dá para
  /// fazer.
  void _showLink(ReaderLink link) {
    if (link case NoteLink(:final note)) {
      _showNote(note);
      return;
    }
    unawaited(
      _openSheet(() => showLinkSheet(context, link: link, onGoTo: _goTo)),
    );
  }

  /// A nota aberta; `null` com a folha fechada.
  ValueNotifier<ReaderNote>? _note;

  void _showNote(ReaderNote note) {
    final open = _note;
    if (open != null) {
      // Uma nota dentro da nota troca o conteúdo da mesma folha.
      open.value = note;
      return;
    }
    final current = _note = ValueNotifier(note);
    unawaited(
      _openSheet(
        () => showNoteSheet(
          context,
          controller: widget.controller,
          current: current,
          // A um terço da tela, com o texto de antes à vista.
          onGoTo: (note) => _goTo(note.target, alignment: 1 / 3),
        ),
      ).whenComplete(() {
        _note = null;
        current.dispose();
      }),
    );
  }

  /// Vai a [target] no livro, fechando o que estiver por cima dele: a nota, a
  /// tabela ampliada ou a nota aberta da tabela. [alignment] como no
  /// `GalleyController.goTo`.
  void _goTo(DocumentPosition target, {double alignment = 0}) {
    final book = ModalRoute.of(context);
    Navigator.of(context).popUntil((route) => route == book || route.isFirst);
    unawaited(widget.controller.goTo(target, alignment: alignment));
  }

  Future<void> _showHighlightSheet(List<String> ids) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => HighlightSheet(ids: ids),
    );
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
            child: Stack(
              children: [
                Positioned.fill(
                  child: GalleyReader(
                    controller: controller,
                    edgeTaps: const EdgeTapZones(),
                    doubleTapTargets: const {
                      ActivationTarget.image,
                      ActivationTarget.table,
                    },
                    longPressTargets: const {LongPressTarget.link},
                    tableSemanticLabel: 'Tabela',
                    onTap: (_) {
                      // O resultado escolhido na busca some no próximo toque.
                      controller.clearSearchHighlight();
                      ref.read(barsVisibleProvider.notifier).toggle();
                    },
                  ),
                ),
                SelectionMenu(controller: controller),
                // Progresso e falha por cima do leitor. O indicador de
                // abertura não pode engolir toques: só a falha, com o
                // "Voltar", os recebe; o resto vai para o GalleyReader.
                Positioned.fill(
                  child: ValueListenableBuilder<ReaderState>(
                    valueListenable: controller,
                    builder: (context, state, _) => IgnorePointer(
                      ignoring: state.status is! ReaderFailed,
                      child: ReaderStatusView(
                        status: state.status,
                        onBack: () => leaveReader(context),
                      ),
                    ),
                  ),
                ),
              ],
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
            onSearch: () => _openSheet(
              () => showSearchSheet(context, controller: controller),
            ),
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

/// Folha de um destaque tocado: o trecho e "Remover".
class HighlightSheet extends ConsumerWidget {
  /// Cria a folha para os destaques [ids] sob o toque.
  const HighlightSheet({super.key, required this.ids});

  /// Destaques sob o toque (podem se sobrepor).
  final List<String> ids;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(highlightsProvider);
    final shown = [
      for (final h in all)
        if (ids.contains(h.id)) h,
    ];
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final h in shown)
            ListTile(
              title: Text(h.text, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: TextButton(
                onPressed: () {
                  ref.read(highlightsProvider.notifier).remove(h.id);
                  if (shown.length == 1) Navigator.of(context).pop();
                },
                child: const Text('Remover'),
              ),
            ),
        ],
      ),
    );
  }
}
