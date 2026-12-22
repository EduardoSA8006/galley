import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/description_text.dart';

import '../../../../support/time_guard.dart';

void main() {
  group('descriptionToText', () {
    test('casos da auditoria', () {
      expect(descriptionToText('Caf&eacute; &nbsp;x'), 'Café x');
      expect(descriptionToText('<p>Um.</p><p>Dois.</p>'), 'Um.\n\nDois.');
      expect(descriptionToText('<p>A &amp; B</p>'), 'A & B');
      expect(descriptionToText('<p>A &amp;amp; B</p>'), 'A & B');
      expect(descriptionToText('Um.\n\nDois.'), 'Um.\n\nDois.');
      expect(descriptionToText('linha um\nlinha dois'), 'linha um linha dois');
    });

    test('quebras e remoções', () {
      expect(descriptionToText('<p>a<br>b</p>'), 'a\nb');
      expect(descriptionToText('<ul><li>x</li><li>y</li></ul>'), 'x\n\ny');
      expect(descriptionToText("<p>a</p><script>var p='</p>';</script>"), 'a');
    });

    test('HTML escapado é tratado como marcação', () {
      expect(
        descriptionToText('&lt;p&gt;Um&lt;/p&gt;&lt;p&gt;Dois&lt;/p&gt;'),
        'Um\n\nDois',
      );
    });

    test('malformado cai na varredura por regex', () {
      expect(descriptionToText('<p>Um<p>Dois</b>'), 'Um\n\nDois');
    });

    test('entidades numéricas', () {
      expect(descriptionToText('&#8217;'), '’');
      expect(descriptionToText('&#x2019;'), '’');
    });

    test('vazios viram null', () {
      expect(descriptionToText(null), isNull);
      expect(descriptionToText(''), isNull);
      expect(descriptionToText('  '), isNull);
      expect(descriptionToText('<p> </p>'), isNull);
    });

    test('aninhamento profundo não estoura a pilha', () {
      final input = '${'<div>' * 500}x${'</div>' * 500}';
      expect(descriptionToText(input), 'x');
    });

    test('20.000 níveis não estouram a pilha', () {
      final input = '${'<b>' * 20000}x${'</b>' * 20000}';
      expect(descriptionToText(input), 'x');
    });

    test('CDATA, instrução, prefixo e quebra de linha do Windows', () {
      expect(descriptionToText('<p><![CDATA[a < b]]><?pi x?></p>'), 'a < b');
      expect(descriptionToText('<x:p>Um</x:p><x:p>Dois</x:p>'), 'Um\n\nDois');
      expect(descriptionToText('<p>a\r\nb</p>\r\n<p>c</p>'), 'a b\n\nc');
    });

    test('script e style com prefixo somem', () {
      expect(
        descriptionToText(
          '<p>a<x:script>b</x:script><X:STYLE>c</X:STYLE>d</p>',
        ),
        'ad',
      );
    });

    test('200 KiB de parágrafos converte rápido e sem marcação', () {
      const unit = '<p>texto &eacute;</p>';
      final inputs = {
        for (final kib in const [25, 200])
          kib: unit * (kib * 1024 ~/ unit.length),
      };
      final out = descriptionToText(inputs[200]!)!;
      // Razão entre 25 e 200 KiB (antes: teto de 300 ms na mediana de 5, que
      // falhava com a CPU disputada sem regressão nenhuma).
      expectScalesLinearly(
        (kib) => descriptionToText(inputs[kib]!),
        small: 25,
        big: 200,
      );
      expect(out.contains('<'), isFalse);
      expect(out.startsWith('texto é\n\ntexto é'), isTrue);
    });

    // Sinopses grandes e quebradas caem no fallback por varredura; ele tem de
    // ser linear (antes: até dezenas de segundos para 240 KB).
    const malformed = {
      'HTML escapado': '&lt;p&gt;a &amp; b&lt;/p&gt;',
      'HTML escapado malformado': '&lt;p&gt;a &amp; b&lt;/b&gt;',
      'escapado sem fechamento': '&lt;p&gt;a &amp; b ',
      'cru malformado': '<p>a &amp; b</b>',
      '< solto': '<p>a < b ',
      '& solto num só nó': 'a & b ',
      'br sem fechar': '<p>a<br b ',
      'comentário sem fechar': '<p>a<!-- b ',
      'script sem fechar': '<p>a<script>b ',
      'entidade escapada sem ;': '&lt;p&gt;a &amp;amp b ',
    };
    for (final entry in malformed.entries) {
      test('240 KB malformado (${entry.key}) converte em tempo linear', () {
        final unit = entry.value;
        String input(int kib) => entry.key == '& solto num só nó'
            ? '<p>${unit * (kib * 1024 ~/ unit.length)}</p>'
            : unit * (kib * 1024 ~/ unit.length);
        final inputs = {30: input(30), 240: input(240)};
        expectScalesLinearly(
          (kib) => descriptionToText(inputs[kib]!),
          small: 30,
          big: 240,
        );
      });
    }
  });
}
