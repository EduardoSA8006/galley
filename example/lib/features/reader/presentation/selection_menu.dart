import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_providers.dart';

/// Cores de fundo oferecidas para o destaque (ARGB).
const List<int> highlightColors = [
  0x66FFEB3B,
  0x6681C784,
  0x6664B5F6,
  0x66F06292,
];

/// Cor do sublinhado.
const int underlineColor = 0xFFE53935;

/// Menu flutuante da seleção: Copiar, quatro cores de fundo e sublinhado.
///
/// Fica acima do `anchorRect` da seleção (abaixo, se não couber) e some
/// enquanto o leitor ajusta as alças (`isAdjusting`). Deve ser filho do mesmo
/// `Stack` do `GalleyReader`, que é o espaço de coordenadas do `anchorRect`.
class SelectionMenu extends ConsumerWidget {
  /// Cria o menu.
  const SelectionMenu({super.key, required this.controller});

  /// Controller do leitor.
  final GalleyController controller;

  static const double _height = 48;
  static const double _width = 292;
  static const double _gap = 8;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<ReaderSelection?>(
      valueListenable: controller.selection,
      builder: (context, selection, _) {
        if (selection == null || selection.isAdjusting) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, box) {
            final rect = selection.anchorRect;
            var top = rect.top - _height - _gap;
            if (top < 0) top = rect.bottom + _gap;
            final maxLeft = box.maxWidth - _width;
            final left = (rect.center.dx - _width / 2).clamp(
              0.0,
              maxLeft < 0 ? 0.0 : maxLeft,
            );
            return Stack(
              children: [
                Positioned(
                  key: const Key('selection-menu'),
                  left: left,
                  top: top,
                  child: Material(
                    elevation: 4,
                    borderRadius: BorderRadius.circular(24),
                    child: SizedBox(
                      height: _height,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            key: const Key('selection-copy'),
                            onPressed: () => _copy(selection),
                            child: const Text('Copiar'),
                          ),
                          for (final argb in highlightColors)
                            _Swatch(
                              argb: argb,
                              onTap: () => _highlight(
                                ref,
                                selection,
                                HighlightStyle.background(argb),
                              ),
                            ),
                          IconButton(
                            key: const Key('selection-underline'),
                            tooltip: 'Sublinhar',
                            icon: const Icon(Icons.format_underlined),
                            onPressed: () => _highlight(
                              ref,
                              selection,
                              const HighlightStyle.underline(underlineColor),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _copy(ReaderSelection selection) async {
    await Clipboard.setData(ClipboardData(text: selection.text));
    controller.clearSelection();
  }

  void _highlight(WidgetRef ref, ReaderSelection s, HighlightStyle style) {
    ref
        .read(highlightsProvider.notifier)
        .add(start: s.start, end: s.end, style: style, text: s.text);
    controller.clearSelection();
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.argb, required this.onTap});

  final int argb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      key: Key('selection-color-${argb.toRadixString(16)}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: CircleAvatar(
          radius: 12,
          backgroundColor: Color(argb).withValues(alpha: 1),
        ),
      ),
    );
  }
}
