import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/xml_tokenizer.dart';

import '../../support/xml_fragments.dart';
import '../../support/xml_galley_reader.dart';

// Conta os passos do leitor (unidades examinadas, incluídas as das buscas e
// das cópias), não o tempo: o resultado não depende da máquina nem da carga.

/// Passos para ler [xml] até o fim, com a retomada depois de cada erro.
int _steps(String xml) {
  final t = XmlTokenizer(xml);
  drain(t);
  return t.debugSteps;
}

/// O maior custo por unidade de texto visto num leitor linear, com folga. A
/// busca binária do índice soma um termo de log n, já incluído.
const _maxPerUnit = 30;

/// Confere que [build] custa o mesmo por unidade de texto em n e em 8n. Um
/// termo quadrático multiplicaria o custo por unidade por quase 8.
void _expectLinear(String Function(int n) build, {String? reason}) {
  final small = build(500);
  final big = build(4000);
  final perSmall = _steps(small) / small.length;
  final perBig = _steps(big) / big.length;
  final why = '${reason ?? ''} por unidade: $perSmall → $perBig';
  expect(perBig, lessThan(1.5 * perSmall + 1), reason: why);
  expect(perBig, lessThan(_maxPerUnit), reason: why);
}

void main() {
  test('o contador vê o texto inteiro', () {
    for (final xml in [
      'x' * 1000,
      '<a b="${'x' * 1000}"/>',
      '<a ${' ' * 1000}/>',
      '<${'x' * 1000}/>',
      '<!--${'x' * 1000}-->',
      '<!DOCTYPE a [${'x' * 1000}]>',
    ]) {
      expect(_steps(xml), greaterThanOrEqualTo(1000));
    }
  });

  group('subconjunto do doctype sem fim:', () {
    for (final x in [
      '<!ELEMENT ',
      '<!ELEMENT "',
      '<!ENTITY \'"',
      '<!--',
      '<?x ',
      '%a',
    ]) {
      test(x, () => _expectLinear((n) => '<!DOCTYPE a [${x * n}]'));
    }
    test('uma aspa só, no fim', () {
      _expectLinear((n) => '<!DOCTYPE a [${'<!ELEMENT ' * n}"]');
    });
  });

  group('um erro por doctype, com a retomada dentro do anterior:', () {
    for (final x in [
      '<!DOCTYPE x [',
      '<!DOCTYPE x [<!ELEMENT "',
      '<!DOCTYPE x [<!--',
      '<!DOCTYPE x [<!ENTITY \'"',
      '<!DOCTYPE x [<?x ',
      // A tag válida esconde a abertura da retomada, mas não do subconjunto:
      // cada doctype busca o mesmo fim distante a partir de outra posição.
      '<!DOCTYPE x [<b c="<!--"/>',
      '<!DOCTYPE x [<b c="<?x "/>',
    ]) {
      // Os finais fazem cada doctype chegar longe antes de falhar.
      for (final tail in [']', '-->]', '?>]', '>]', '"]', "'>\"]"]) {
        test('$x … $tail', () => _expectLinear((n) => '<a>${x * n}$tail'));
      }
    }
    test('espaços depois do ]', () {
      _expectLinear((n) => '<a>${'<!DOCTYPE x [' * n}]${' ' * (13 * n)}');
    });
    test('espaços depois de dois ], em doctypes alternados', () {
      // A aspa sem par faz um doctype sim, outro não, parar noutro `]`.
      _expectLinear(
        (n) =>
            '<a>${'<!DOCTYPE x [<!ENTITY "' * n}>]${' ' * (13 * n)}'
            '">]${' ' * (13 * n)}',
      );
    });
  });

  group('fora do doctype:', () {
    for (final x in [
      '<!--',
      '<![CDATA[',
      '<?x ',
      '<?xml ',
      '<?xml a="',
      '<!DOCTYPE x [',
      '<!DOCTYPE x SYSTEM "',
      '<!DOCTYPE x PUBLIC "\' \'',
      '<b c="',
      '<b c="\' d=\'',
      '<b c=" d ',
      '</b ',
      '&',
      '&#',
      '<',
    ]) {
      test(x, () => _expectLinear((n) => '<a>${x * n}'));
    }
  });

  test('períodos sorteados, com começo e fim sorteados', () {
    final random = Random(1);
    for (var i = 0; i < 1500; i++) {
      final head = randomMarkup(random, max: 4);
      final period = randomMarkup(random, max: 5);
      final middle = randomMarkup(random, max: 4);
      final second = randomMarkup(random, max: 3);
      final tail = randomMarkup(random, max: 4);
      _expectLinear(
        (n) => '$head${period * (n ~/ 5)}$middle${second * (n ~/ 5)}$tail',
        reason: jsonEncode([head, period, middle, second, tail]),
      );
    }
  });
}
