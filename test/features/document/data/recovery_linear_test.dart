// Custo linear do modo tolerante dos capítulos em entrada forjada: o
// capítulo é entrada não confiável, e um caso quadrático trava a leitura.
// Mesmos padrões do `tolerant_xml_test` do container (#91).
//
// O teste principal conta trabalho, não tempo: o `EventAdapter.debugWork`
// soma o que o `XmlTokenizer` reexamina em cada tentativa que falha e o que
// as buscas do preparo varrem. É determinístico e não depende da carga da
// máquina, mas só vê esse modelo: não conta o caminho de sucesso (montador,
// política, decodificação de entidades) nem a alternativa que falha antes
// de outra dar certo. Um custo quadrático aí (por exemplo, a política
// varrendo a pilha a cada abertura, com `<span>`×n + `<div>`×n) ou nas
// entidades (`&` sem `;`) passa no teste de trabalho; quem o pega é o de
// tempo, na tag `timing` (job `timing` do CI, fora da execução padrão).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_exception.dart';
import 'package:galley/src/features/document/data/event_adapter.dart';
import 'package:galley/src/features/document/data/parse_document.dart';
import 'package:galley/src/features/document/data/recovery.dart';

import '../../../support/time_guard.dart';

/// O capítulo com [body] no fim (sem os fechamentos, que poriam um `>`
/// depois de tudo).
String _chapter(String body) =>
    '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>$body';

/// Entradas patológicas de tamanho n.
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
  'instrução com alvo inválido e comentários dentro': (n) =>
      '<?!${'<!--' * n}?>',
  'instruções com alvo inválido': (n) => '<?!x?>' * n,
  'tag com caractere fora da gramática de nomes': (n) =>
      '<b \u00D7="${'<!--' * n}">',
  'tag com espaço Unicode, pulada até um "-->" adiante': (n) =>
      '<b\u00A0x="<!--">${'<![CDATA[' * n}-->',
  'doctypes com espaço Unicode': (n) => '<!DOCTYPE\u00A0x [' * n,
  'script com CDATA sem fim': (n) => '<script>${'<![CDATA[' * n}',
  'declaração com "?>" no valor': (n) =>
      '<?xml a="?><!--" ?>${'<![CDATA[' * n}-->',
  "declaração com '?>' no valor": (n) =>
      "<?xml a='?><!--' ?>${'<![CDATA[' * n}-->",
  'declarações com aspas sem fim': (n) => '<?xml a="?>' * n,
  '"&" sem ";"': (n) => 'a & b &amp c ' * n,
  '"&" sem ";" em valor': (n) => '<b x="${'&amp' * n}">',
  'tag sem ">" com muitos atributos': (n) => '<b${' a="1"' * n}',
  // Custo da política, fora do modelo do teste de trabalho: só o de tempo.
  'blocos que fecham <p> sob pilha funda': (n) =>
      '${'<span>' * n}${'<div>' * n}',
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
    'declaração com "?>" no valor': ('<?xml a="?><!--" ?>', '-->'),
  };
  for (final MapEntry(key: where, value: (open, close)) in wrappers.entries) {
    for (final opening in openings) {
      yield MapEntry('$opening em $where', '$open${opening * n}$close');
    }
  }
}

/// Todos os casos, por nome, com o miolo de tamanho n.
final Map<String, String Function(int)> _cases = {
  ..._pathological,
  for (final MapEntry(key: name) in _crossProduct(1))
    name: (n) => _crossProduct(n).firstWhere((e) => e.key == name).value,
};

/// O trabalho da leitura tolerante de [text] (ver `EventAdapter.debugWork`).
int _work(String text) {
  final adapter = EventAdapter(
    path: 'OEBPS/ch1.xhtml',
    policy: TolerantRepairPolicy(),
  );
  adapter.run(text);
  return adapter.debugWork;
}

/// Doctypes com muitas declarações, de tamanho n, bem formados ou não. Com o
/// `package:xml`, 80 KB de `<!ENTITY` levaram 19,5 s (até a 0.3.0).
final Map<String, String Function(int)> _declarations = {
  'sem fim': (n) => '<!DOCTYPE x [${'<!ENTITY' * n}',
  'com um ">" e sem "]"': (n) => '<!DOCTYPE x [${'<!ENTITY' * n}>',
  'com fim': (n) => '<!DOCTYPE x [${'<!ENTITY' * n}>]><html><body/></html>',
  'completas': (n) =>
      '<!DOCTYPE x [${'<!ENTITY a "b">' * n}]><html><body/></html>',
  'em muitos doctypes': (n) => '${'<!DOCTYPE x [' * n}${'<!ENTITY' * n}</html>',
  'com aspas sem par': (n) => '<!DOCTYPE x [${'<!ENTITY a "' * n}',
  'de outros tipos': (n) =>
      '<!DOCTYPE x [${'<!ELEMENT<!ATTLIST<!NOTATION' * n}',
};

/// O que o leitor examina em [text], na leitura estrita e na tolerante.
int _tokenSteps(String text) {
  var steps = 0;
  for (final policy in [const StrictRepairPolicy(), TolerantRepairPolicy()]) {
    final adapter = EventAdapter(path: 'x', policy: policy);
    try {
      adapter.run(text);
    } on XmlException {
      // O custo é o que interessa.
    }
    steps += adapter.debugTokenSteps;
  }
  return steps;
}

void main() {
  group('declarações no doctype: trabalho proporcional ao tamanho', () {
    for (final MapEntry(key: name, value: build) in _declarations.entries) {
      test(name, () {
        final (small, large) = (build(500), build(8000));
        final before = _tokenSteps(small) / small.length;
        final after = _tokenSteps(large) / large.length;
        // Quadrático, o custo por unidade cresceria 16 vezes.
        expect(before, isPositive);
        expect(after, lessThan(before * 1.5));
        expect(after, lessThan(24)); // até 12 em cada leitura
      });
      test(
        '$name, tempo',
        () => expectSixteenfoldLinear(
          build,
          (text) => parseDocumentBytes(utf8.encode(text), path: 'x'),
        ),
        timeout: const Timeout(Duration(minutes: 3)),
        tags: ['timing'],
      );
    }
  });

  group('trabalho linear: debugWork ≤ 16 × tamanho', () {
    // Linear, o trabalho fica abaixo de 7 unidades por unidade do texto em
    // todos os casos (as buscas do preparo varrem o texto algumas vezes);
    // quadrático, cresce com n (~250 por unidade com n = 500, ~2.000 com
    // n = 4.000). A cota vale nos dois tamanhos.
    for (final MapEntry(key: name, value: build) in _cases.entries) {
      test(name, () {
        for (final n in [500, 4000]) {
          final text = _chapter(build(n));
          final work = _work(text);
          expect(
            work,
            lessThanOrEqualTo(16 * text.length),
            reason: 'n=$n, tamanho ${text.length}, trabalho $work',
          );
        }
      });
    }
  });

  group('tempo linear: t(16n)/t(n) < 64', () {
    for (final MapEntry(key: name, value: build) in _cases.entries) {
      test(
        name,
        () {
          expectSixteenfoldLinear(
            build,
            (body) => parseDocumentBytes(
              Uint8List.fromList(utf8.encode(_chapter(body))),
              path: 'OEBPS/ch1.xhtml',
            ),
          );
        },
        timeout: const Timeout(Duration(minutes: 3)),
        tags: ['timing'],
      );
    }
  });
}
