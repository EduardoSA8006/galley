import 'chapter_links.dart';
import 'reading_text.dart';

/// O que a leitura precisa de um capítulo: o texto em ordem de leitura e
/// a tabela de links (com as notas tiradas do fluxo).
final class ChapterReading {
  /// Junta [text] e [links] do mesmo capítulo.
  const ChapterReading(this.text, this.links);

  /// O texto do capítulo.
  final ReadingText text;

  /// Os links e as notas ocultas do capítulo.
  final ChapterLinks links;

  /// O item do spine.
  int get spine => text.spine;
}
