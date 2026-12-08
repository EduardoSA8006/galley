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
      final out = descriptionToText(input)!;
      // Mediana de 5 execuções e teto de 300 ms (antes: uma execução, 200 ms):
      // com a CPU disputada por outros processos uma execução isolada passava
      // do teto sem regressão nenhuma. Leva ~0,1 s em máquina livre.
      expect(_medianMs(() => descriptionToText(input)), lessThan(300));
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
        final input = entry.key == '& solto num só nó'
            ? '<p>${unit * (240 * 1024 ~/ unit.length)}</p>'
            : unit * (240 * 1024 ~/ unit.length);
        expect(_medianMs(() => descriptionToText(input)), lessThan(300));
      });
    }
  });
}

/// Mediana, em ms, de [runs] execuções de [body]: menos sensível a uma
/// execução isolada atrasada pela CPU carregada.
int _medianMs(void Function() body, {int runs = 5}) {
  final times = <int>[];
  for (var i = 0; i < runs; i++) {
    final watch = Stopwatch()..start();
    body();
    times.add(watch.elapsedMilliseconds);
  }
  times.sort();
  return times[runs ~/ 2];
}
