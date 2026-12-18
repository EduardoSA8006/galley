// A gramática de nomes e espaços dos preparos tolerantes tem de ser a do
// `package:xml` caractere a caractere: um desencontro faz o preparo pular
// como tag o que a leitura lê como conteúdo (ou o contrário), e uma entrada
// forjada fica quadrática. Este teste compara todos os code points com os
// parsers do próprio `package:xml` e do petitparser; pega a mudança de
// gramática numa atualização de um dos dois.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_grammar.dart';
import 'package:petitparser/petitparser.dart';
import 'package:xml/xml.dart';

/// O `nameToken` do `XmlEventParser`.
final Parser<String> _name = seq2(
  pattern(XmlToken.nameStartChars, unicode: true),
  pattern(XmlToken.nameChars, unicode: true).star(),
).flatten();

/// O `space` do `XmlEventParser`.
final Parser<String> _space = whitespace().plusString();

int _expectedNameEnd(String s) => switch (_name.parse(s)) {
  Success(:final position) => position,
  _ => -1,
};

void main() {
  test('xmlNameEnd = nameToken do package:xml em todo code point, '
      'sozinho e depois de um nome', () {
    final wrong = <String>[];
    for (var cp = 0; cp <= 0x10FFFF; cp++) {
      final ch = String.fromCharCode(cp);
      for (final s in [ch, 'a$ch']) {
        final got = xmlNameEnd(s, 0);
        final expected = _expectedNameEnd(s);
        if (got != expected && wrong.length < 10) {
          wrong.add('U+${cp.toRadixString(16)} em "$s": $got ≠ $expected');
        }
      }
    }
    expect(wrong, isEmpty);
  });

  test('xmlNameEnd com substitutos soltos e pares', () {
    for (final s in [
      '\uD800',
      'a\uD800x',
      '\uDC00',
      'a\uDC00',
      '\uD800\uD800\uDC00',
      'a\u{10000}b',
      '\u{EFFFF}',
      '\u{F0000}',
    ]) {
      expect(
        xmlNameEnd(s, 0),
        _expectedNameEnd(s),
        reason: s.codeUnits.join(','),
      );
    }
  });

  test('xmlNameEnd a partir de uma posição', () {
    expect(xmlNameEnd('<abc def', 1), 4);
    expect(xmlNameEnd('<abc def', 4), -1);
    expect(xmlNameEnd('x', 1), -1);
  });

  test('isXmlSpace = whitespace() do petitparser em toda unidade UTF-16', () {
    final wrong = <String>[];
    for (var c = 0; c <= 0xFFFF; c++) {
      final expected = _space.parse(String.fromCharCode(c)) is Success;
      if (isXmlSpace(c) != expected && wrong.length < 10) {
        wrong.add('U+${c.toRadixString(16)}: ${isXmlSpace(c)}');
      }
    }
    expect(wrong, isEmpty);
  });
}
