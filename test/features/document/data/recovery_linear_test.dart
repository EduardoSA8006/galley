// Tempo linear do modo tolerante dos capítulos em entrada forjada: o
// capítulo é entrada não confiável, e um caso quadrático trava a leitura.
// Mesmos testes do `tolerant_xml_test` do container (#91), com o capítulo
// inteiro passando por `parseDocumentBytes` (estrito, que falha, e então
// o tolerante).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/document/data/parse_document.dart';

void _parse(String body) => parseDocumentBytes(
  Uint8List.fromList(
    utf8.encode('<html xmlns="http://www.w3.org/1999/xhtml"><body><p>$body'),
  ),
  path: 'OEBPS/ch1.xhtml',
);

/// Entradas patológicas de tamanho n, no fim do capítulo (sem os
/// fechamentos, que poriam um `>` depois de tudo).
final Map<String, String Function(int)> _pathological = {
  'comentários sem fim': (n) => '<!--x' * n,
  'CDATA sem fim': (n) => '<![CDATA[x' * n,
  'instruções sem fim': (n) => '<?x' * n,
  'doctypes sem fim': (n) => '<!DOCTYPE x ' * n,
  'doctypes com subconjunto sem fim': (n) => '<!DOCTYPE x [' * n,
  '"<" no texto': (n) => '1 < 2 ' * n,
  'tags sem aspas': (n) => '<b x=1>' * n,
  'aspas sem fechamento': (n) => '${'<b x="' * n}${"<b y='" * n}',
  '"<" no valor de tag sem fim': (n) => '<a x="<a" ' * n,
  'fechamentos sem par sob pilha funda': (n) => '${'<a>' * n}${'</z>' * n}',
  'fechamentos com caixa trocada sob pilha funda': (n) =>
      '${'<a>' * n}${'</A>' * n}',
  'doctypes com "]" e sem ">" depois': (n) =>
      '${'<!DOCTYPE [>' * n}]${'x' * n}',
  // A pendência do SP3: `<?` com alvo inválido e `?>` adiante.
  'instrução com alvo inválido e comentários dentro': (n) =>
      '<?!${'<!--' * n}?>',
  // O preparo e o `package:xml` discordam do que é uma tag.
  'tag com caractere fora da gramática de nomes': (n) =>
      '<b \u00D7="${'<!--' * n}">',
  'tag com espaço Unicode, pulada até um "-->" adiante': (n) =>
      '<b\u00A0x="<!--">${'<![CDATA[' * n}-->',
  'doctypes com espaço Unicode': (n) => '<!DOCTYPE\u00A0x [' * n,
  'script com CDATA sem fim': (n) => '<script>${'<![CDATA[' * n}',
};

/// Cada abertura repetida [n] vezes dentro de cada trecho que o preparo
/// trata como conteúdo (ou pula).
Iterable<MapEntry<String, String>> _crossProduct(int n) sync* {
  const openings = [
    '<!--',
    '<![CDATA[',
    '<?x ',
    '<!DOCTYPE x [',
    '<a b="',
    "<a b='",
    '</a',
    '<!DOCTYPE [>',
  ];
  const wrappers = {
    'instrução inválida': ('<?! ', ' ?>'),
    'valor de tag que não fecha': ('<a b="', '"<'),
    'comentário': ('<!--', '-->'),
    'CDATA': ('<![CDATA[', ']]>'),
    'doctype com "]" e sem ">" depois': ('<!DOCTYPE [', ']'),
    'tag com nome fora da gramática': ('<b \u00D7="', '">'),
    'tag com espaço Unicode': ('<b\u3000x="', '">'),
    'script': ('<script>', '</script>'),
  };
  for (final MapEntry(key: where, value: (open, close)) in wrappers.entries) {
    for (final opening in openings) {
      yield MapEntry('$opening em $where', '$open${opening * n}$close');
    }
  }
}

void main() {
  group('razão de tempo t(4n)/t(n) < 8 (linear ≈ 4, quadrático ≈ 16)', () {
    final cases = {
      ..._pathological,
      for (final MapEntry(key: name) in _crossProduct(1)) name: null,
    };
    for (final name in cases.keys) {
      test(name, () {
        String build(int n) =>
            _pathological[name]?.call(n) ??
            _crossProduct(n).firstWhere((e) => e.key == name).value;
        int best(String body) {
          var min = 1 << 62;
          for (var k = 0; k < 3; k++) {
            final sw = Stopwatch()..start();
            _parse(body);
            if (sw.elapsedMicroseconds < min) min = sw.elapsedMicroseconds;
          }
          return min;
        }

        // n dobra até t(n) passar de 10 ms: abaixo disso, o ruído domina a
        // razão, e um caso quadrático rápido passaria despercebido.
        var n = 1000;
        var small = build(n);
        _parse(small); // aquece
        var tn = best(small);
        while (tn < 10000 && n < 1280000) {
          n *= 2;
          small = build(n);
          tn = best(small);
        }
        final t4n = best(build(4 * n));
        expect(
          t4n / tn,
          lessThan(8),
          reason: 'n=$n, t(n)=$tn µs, t(4n)=$t4n µs',
        );
      }, timeout: const Timeout(Duration(seconds: 120)));
    }
  });
}
