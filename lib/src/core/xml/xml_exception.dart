/// Erro de leitura de um XML.
final class XmlException implements Exception {
  /// Cria o erro [message] em [offset] de [source].
  XmlException(this.message, {this.source, this.offset});

  /// O que houve, em inglês.
  final String message;

  /// O texto lido.
  final String? source;

  /// Onde, em unidades de [source]; nulo num erro sem posição.
  final int? offset;

  late final (int, int)? _location = _locate();

  /// Linha do erro, a partir de 1; nula sem posição. Calculada só quando
  /// pedida.
  int? get line => _location?.$1;

  /// Coluna do erro, a partir de 1; nula sem posição.
  int? get column => _location?.$2;

  /// `\n`, `\r\n` e `\r` sozinho contam uma quebra, como no petitparser; o
  /// `\n` de um `\r\n` ainda é da linha que ele termina.
  (int, int)? _locate() {
    final source = this.source;
    final offset = this.offset;
    if (source == null || offset == null) return null;
    var line = 1;
    var lineStart = 0;
    for (var i = 0; i < offset; i++) {
      final c = source.codeUnitAt(i);
      if (c == 0x0A ||
          (c == 0x0D &&
              !(i + 1 < source.length && source.codeUnitAt(i + 1) == 0x0A))) {
        line++;
        lineStart = i + 1;
      }
    }
    return (line, offset - lineStart + 1);
  }

  @override
  String toString() =>
      'XmlException: $message${_location == null ? '' : ' at $line:$column'}';
}
