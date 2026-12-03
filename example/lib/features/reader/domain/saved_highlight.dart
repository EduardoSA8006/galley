import 'package:galley/galley.dart';

/// Um destaque criado pelo leitor: o que o app guarda (aqui em memória; um
/// app real gravaria em disco) e converte em [Highlight] para o controller.
class SavedHighlight {
  /// Cria o destaque.
  const SavedHighlight({
    required this.id,
    required this.start,
    required this.end,
    required this.style,
    required this.text,
  });

  /// Identificador do destaque.
  final String id;

  /// Início, no livro.
  final DocumentPosition start;

  /// Fim, no livro.
  final DocumentPosition end;

  /// Fundo colorido ou sublinhado.
  final HighlightStyle style;

  /// O trecho marcado, para listar o destaque.
  final String text;

  /// A marcação que o `GalleyController` desenha.
  Highlight toHighlight() =>
      Highlight(id: id, start: start, end: end, style: style);
}
