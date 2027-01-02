// Cópia congelada de lib/src/core/xml/linear_html5_entities.dart,
// do commit f625ea9f, só para o teste diferencial dos capítulos: o leitor de
// lib/ tem de dar a mesma árvore e os mesmos diagnósticos. Não usar fora dos
// testes nem consertar aqui.
import 'package:xml/xml.dart';

/// Instância única do [LinearHtml5EntityMapping]. O `package:xml` guarda o
/// parser compilado por mapeamento, então todos os pontos que analisam
/// XHTML com entidades HTML5 usam esta mesma constante.
const XmlEntityMapping linearHtml5Entities = LinearHtml5EntityMapping();

/// [text] escapado como o `XmlWriter` do `package:xml` escreve um texto.
String encodeXmlText(String text) => linearHtml5Entities.encodeText(text);

/// [value] escapado e entre aspas, como o `XmlWriter` do `package:xml`
/// escreve o valor de um atributo.
String encodeXmlAttribute(String value, {required bool singleQuoted}) =>
    linearHtml5Entities.encodeAttributeValueWithQuotes(
      value,
      singleQuoted
          ? XmlAttributeType.SINGLE_QUOTE
          : XmlAttributeType.DOUBLE_QUOTE,
    );

/// Entidades HTML5 do `package:xml` com um `decode` linear.
///
/// O `decode` original procura, a partir de cada `&`, o próximo `;` do
/// texto e tenta decodificar o trecho entre eles; numa sequência de `&` sem
/// `;`, essas buscas se sobrepõem e o tempo fica quadrático. Este para a
/// busca também no próximo `&` e trata o `&` corrente como literal. A saída
/// é a mesma: um trecho com `&` nunca decodifica (não é nome de entidade, e
/// `int.tryParse` falha), então o original também o deixaria literal.
/// Cada caractere é visto um número constante de vezes (no máximo três:
/// a busca do terminador, a do próximo `&` e a cópia).
///
/// O `package:xml` só chama [decode] no texto e nos valores de atributo
/// (CDATA não passa por ele), então nenhuma adivinhação léxica é
/// necessária.
final class LinearHtml5EntityMapping extends XmlDefaultEntityMapping {
  /// Cria o mapeamento (use a instância `const`).
  const LinearHtml5EntityMapping() : super.html5();

  @override
  String decode(String input) {
    var start = input.indexOf('&');
    if (start < 0) return input;
    final length = input.length;
    final buffer = StringBuffer(input.substring(0, start));
    while (true) {
      // Próximo `;` ou `&` depois do `&` em `start`.
      var stop = start + 1;
      while (stop < length) {
        final c = input.codeUnitAt(stop);
        if (c == 0x3B || c == 0x26) break;
        stop++;
      }
      final value =
          stop < length && input.codeUnitAt(stop) == 0x3B && start + 1 < stop
          ? decodeEntity(input.substring(start + 1, stop))
          : null;
      if (value != null) {
        buffer.write(value);
        start = stop + 1;
      } else {
        buffer.write('&');
        start++;
      }
      final next = start < length ? input.indexOf('&', start) : -1;
      if (next < 0) {
        buffer.write(input.substring(start));
        break;
      }
      buffer.write(input.substring(start, next));
      start = next;
    }
    return buffer.toString();
  }
}
