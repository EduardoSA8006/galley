import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/description_text.dart';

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

    test('200 KiB de parágrafos converte rápido e sem marcação', () {
      const unit = '<p>texto &eacute;</p>';
      final input = unit * (200 * 1024 ~/ unit.length);
      final watch = Stopwatch()..start();
      final out = descriptionToText(input)!;
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(200));
      expect(out.contains('<'), isFalse);
      expect(out.startsWith('texto é\n\ntexto é'), isTrue);
    });
  });
}
