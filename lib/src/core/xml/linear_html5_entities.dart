import 'html5_entity_table.dart';

/// As entidades HTML5, usadas em todo XML lido pelo pacote.
const Html5Entities linearHtml5Entities = Html5Entities();

/// Decodifica referências de caractere: as nomeadas do HTML5 com `;`, as
/// decimais e as hexadecimais, com o resultado do `package:xml` 6.6.1.
///
/// Uma referência desconhecida ou inválida fica no texto como está. Entidade
/// declarada no DTD não é expandida.
final class Html5Entities {
  /// Use a instância [linearHtml5Entities].
  const Html5Entities();

  /// [input] com as referências trocadas pelos caracteres.
  ///
  /// A busca pelo `;` de um `&` para no próximo `&`: um trecho com `&` nunca
  /// é uma referência. Assim cada caractere é visto no máximo três vezes, e
  /// uma sequência de `&` sem `;` não fica quadrática.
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

  /// O valor de [input], a referência sem `&` nem `;`, ou `null`.
  String? decodeEntity(String input) {
    if (input.length > 1 && input.codeUnitAt(0) == 0x23) {
      final x = input.codeUnitAt(1) | 0x20;
      final value = input.length > 2 && x == 0x78
          ? int.tryParse(input.substring(2), radix: 16)
          : int.tryParse(input.substring(1), radix: 10);
      if (value == null || value < 0 || value > 0x10FFFF) return null;
      return String.fromCharCode(value);
    }
    // As comuns não montam a tabela.
    return switch (input) {
      'amp' => '&',
      'lt' => '<',
      'gt' => '>',
      'quot' => '"',
      'apos' => "'",
      'nbsp' => '\u00A0',
      _ => _named[input],
    };
  }
}

/// Nome → caracteres, montada no primeiro nome incomum.
final Map<String, String> _named = _unpack(packedHtml5Entities);

/// O formato está no gerador, `tool/html5_entities`.
Map<String, String> _unpack(String packed) {
  final entities = <String, String>{};
  var previous = '';
  for (var i = 0; i < packed.length;) {
    final shared = packed.codeUnitAt(i) - 0x61;
    final nameEnd = packed.indexOf(' ', i);
    final name =
        previous.substring(0, shared) + packed.substring(i + 1, nameEnd);
    final units = <int>[];
    var unit = 0;
    for (i = nameEnd + 1; i < packed.length; i++) {
      final c = packed.codeUnitAt(i);
      if (c == 0x3B) break;
      if (c == 0x20) {
        units.add(unit);
        unit = 0;
      } else {
        unit = unit << 4 | (c < 0x3A ? c - 0x30 : c - 0x57);
      }
    }
    units.add(unit);
    entities[name] = String.fromCharCodes(units);
    previous = name;
    i++;
  }
  return entities;
}

/// [text] escapado como o `XmlWriter` do `package:xml` escreve um texto.
String encodeXmlText(String text) => _escaped(text, quote: -1);

/// [value] escapado e entre aspas, como o `XmlWriter` do `package:xml`
/// escreve o valor de um atributo.
String encodeXmlAttribute(String value, {required bool singleQuoted}) {
  final quote = singleQuoted ? "'" : '"';
  return '$quote${_escaped(value, quote: quote.codeUnitAt(0))}$quote';
}

/// [input] escapado para um atributo entre [quote] ou, com −1, para um texto.
String _escaped(String input, {required int quote}) {
  StringBuffer? out;
  var copied = 0;
  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);
    final String escape;
    if (c == 0x26) {
      escape = '&amp;';
    } else if (c == 0x3C) {
      escape = '&lt;';
    } else if (c == quote) {
      escape = c == 0x22 ? '&quot;' : '&apos;';
    } else if (c == 0x3E) {
      // Só o de `]]>`, que não pode aparecer num texto.
      if (quote >= 0 || i < 2 || !input.startsWith(']]', i - 2)) continue;
      escape = '&gt;';
    } else if (c == 0x09 || c == 0x0A || c == 0x0D) {
      if (quote < 0) continue;
      escape = '&#x${c.toRadixString(16).toUpperCase()};';
    } else if ((c > 0 && c < 0x20) || (c >= 0x7F && c <= 0x9F && c != 0x85)) {
      escape = '&#x${c.toRadixString(16).toUpperCase()};';
    } else {
      continue;
    }
    (out ??= StringBuffer())
      ..write(input.substring(copied, i))
      ..write(escape);
    copied = i + 1;
  }
  if (out == null) return input;
  out.write(input.substring(copied));
  return out.toString();
}
