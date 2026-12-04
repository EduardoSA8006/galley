/// Cores de destaque da busca e da fala, derivadas do tema (SP7b). Dart puro.
library;

import 'package:galley/src/features/style/domain/reader_preferences.dart';

int _rgb(int argb) => argb & 0x00FFFFFF;

/// As cores de destaque (ARGB) para [theme]: o resultado de busca escolhido,
/// os demais resultados e a frase falada.
///
/// Sem `searchHighlight`/`speechHighlight` (ou sem tema), deriva das cores que
/// o tema já usa para contrastar com o fundo: o link a 40% e o texto a 14%,
/// legíveis no claro e no escuro.
({int searchHit, int searchOther, int spoken}) highlightColorsFor(
  ReaderTheme? theme,
) {
  final link = theme?.link ?? 0xFF1E66D0;
  final text = theme?.text ?? 0xFF1A1A1A;
  final hit = theme?.searchHighlight ?? ((0x66 << 24) | _rgb(link));
  final otherAlpha = (((hit >>> 24) & 0xFF) * 0.4).round();
  return (
    searchHit: hit,
    searchOther: (otherAlpha << 24) | _rgb(hit),
    spoken: theme?.speechHighlight ?? ((0x24 << 24) | _rgb(text)),
  );
}
