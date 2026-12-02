import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:galley/galley.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/reader_settings.dart';
import 'reader_providers.dart';

/// Abre o painel de preferências numa folha inferior.
Future<void> showPreferencesSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const PreferencesSheet(),
    );

/// Painel de preferências: modo de leitura, tema, fonte e espaçamentos.
class PreferencesSheet extends ConsumerWidget {
  /// Cria o painel.
  const PreferencesSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(readerSettingsProvider);
    final notifier = ref.read(readerSettingsProvider.notifier);
    final labelStyle = Theme.of(context).textTheme.titleSmall;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.8,
      ),
      child: ListView(
        key: const Key('preferences-list'),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          Text('Modo de leitura', style: labelStyle),
          const SizedBox(height: 8),
          SegmentedButton<ReadingMode>(
            key: const Key('mode-selector'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ReadingMode.singlePage,
                label: Text('Página'),
              ),
              ButtonSegment(value: ReadingMode.spread, label: Text('Duas')),
              ButtonSegment(value: ReadingMode.scroll, label: Text('Rolagem')),
            ],
            selected: {s.mode},
            onSelectionChanged: (v) =>
                notifier.update((c) => c.copyWith(mode: v.first)),
          ),
          const SizedBox(height: 16),
          Text('Tema', style: labelStyle),
          const SizedBox(height: 8),
          SegmentedButton<ReaderThemeKind>(
            key: const Key('theme-selector'),
            showSelectedIcon: false,
            segments: [
              for (final k in ReaderThemeKind.values)
                ButtonSegment(value: k, label: Text(k.label)),
            ],
            selected: {s.themeKind},
            onSelectionChanged: (v) =>
                notifier.update((c) => c.copyWith(themeKind: v.first)),
          ),
          if (s.themeKind == ReaderThemeKind.custom) ...[
            const SizedBox(height: 8),
            _ColorRow(
              label: 'Fundo',
              value: s.custom.background,
              options: _backgrounds,
              onChanged: (v) => notifier.update(
                (c) => c.copyWith(
                  custom: (
                    background: v,
                    text: c.custom.text,
                    link: c.custom.link,
                  ),
                ),
              ),
            ),
            _ColorRow(
              label: 'Texto',
              value: s.custom.text,
              options: _texts,
              onChanged: (v) => notifier.update(
                (c) => c.copyWith(
                  custom: (
                    background: c.custom.background,
                    text: v,
                    link: c.custom.link,
                  ),
                ),
              ),
            ),
            _ColorRow(
              label: 'Links',
              value: s.custom.link,
              options: _links,
              onChanged: (v) => notifier.update(
                (c) => c.copyWith(
                  custom: (
                    background: c.custom.background,
                    text: c.custom.text,
                    link: v,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text('Fonte', style: labelStyle),
          const SizedBox(height: 8),
          SegmentedButton<ReaderFontKind>(
            key: const Key('font-selector'),
            showSelectedIcon: false,
            segments: [
              for (final k in ReaderFontKind.values)
                ButtonSegment(value: k, label: Text(k.label)),
            ],
            selected: {s.fontKind},
            onSelectionChanged: (v) =>
                notifier.update((c) => c.copyWith(fontKind: v.first)),
          ),
          const SizedBox(height: 16),
          Text('Alinhamento', style: labelStyle),
          const SizedBox(height: 8),
          SegmentedButton<ReaderTextAlign>(
            key: const Key('align-selector'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ReaderTextAlign.start,
                icon: Icon(Icons.format_align_left),
              ),
              ButtonSegment(
                value: ReaderTextAlign.center,
                icon: Icon(Icons.format_align_center),
              ),
              ButtonSegment(
                value: ReaderTextAlign.end,
                icon: Icon(Icons.format_align_right),
              ),
              ButtonSegment(
                value: ReaderTextAlign.justify,
                icon: Icon(Icons.format_align_justify),
              ),
            ],
            selected: {s.textAlign},
            onSelectionChanged: (v) =>
                notifier.update((c) => c.copyWith(textAlign: v.first)),
          ),
          _SliderRow(
            label: 'Tamanho',
            sliderKey: const Key('slider-font-size'),
            value: s.fontSize,
            range: ReaderRanges.fontSize,
            unit: 'px',
            onChanged: (v) => notifier.update((c) => c.copyWith(fontSize: v)),
          ),
          _SliderRow(
            label: 'Entrelinha',
            sliderKey: const Key('slider-line-height'),
            value: s.lineHeight,
            range: ReaderRanges.lineHeight,
            onChanged: (v) => notifier.update((c) => c.copyWith(lineHeight: v)),
          ),
          _SliderRow(
            label: 'Letras',
            sliderKey: const Key('slider-letter-spacing'),
            value: s.letterSpacing,
            range: ReaderRanges.letterSpacing,
            unit: 'px',
            onChanged: (v) =>
                notifier.update((c) => c.copyWith(letterSpacing: v)),
          ),
          _SliderRow(
            label: 'Parágrafo',
            sliderKey: const Key('slider-paragraph-spacing'),
            value: s.paragraphSpacing,
            range: ReaderRanges.paragraphSpacing,
            unit: 'px',
            onChanged: (v) =>
                notifier.update((c) => c.copyWith(paragraphSpacing: v)),
          ),
          _SliderRow(
            label: 'Margem',
            sliderKey: const Key('slider-margin'),
            value: s.margin,
            range: ReaderRanges.margin,
            unit: 'px',
            onChanged: (v) => notifier.update((c) => c.copyWith(margin: v)),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.sliderKey,
    required this.value,
    required this.range,
    required this.onChanged,
    this.unit = '',
  });

  final String label;
  final Key sliderKey;
  final double value;
  final (double, double) range;
  final String unit;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 84, child: Text(label)),
      Expanded(
        child: Slider(
          key: sliderKey,
          value: value.clamp(range.$1, range.$2),
          min: range.$1,
          max: range.$2,
          onChanged: onChanged,
        ),
      ),
      SizedBox(
        width: 56,
        child: Text(
          '${value.toStringAsFixed(1)}$unit',
          textAlign: TextAlign.end,
        ),
      ),
    ],
  );
}

class _ColorRow extends StatelessWidget {
  const _ColorRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final int value;
  final List<int> options;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 84, child: Text(label)),
      for (final color in options)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: InkResponse(
            onTap: () => onChanged(color),
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Color(color),
                shape: BoxShape.circle,
                border: Border.all(
                  width: color == value ? 3 : 1,
                  color: color == value
                      ? Theme.of(context).colorScheme.primary
                      : Colors.grey,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

const _backgrounds = <int>[
  0xFF1E2A35,
  0xFF0B0B0B,
  0xFFE6F0E6,
  0xFFFFF6D6,
  0xFFFFFFFF,
];
const _texts = <int>[
  0xFFE8E1D0,
  0xFFFFFFFF,
  0xFF222222,
  0xFF2B3A2B,
  0xFF4A3B1E,
];
const _links = <int>[
  0xFFF2A65A,
  0xFF4FA3FF,
  0xFF1A5FB4,
  0xFFB5179E,
  0xFF2E7D32,
];
