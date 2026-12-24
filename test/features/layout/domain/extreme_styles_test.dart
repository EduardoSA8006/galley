// Estilos extremos que perdiam conteúdo no fuzz da Task 17 (Ruling T17b):
// um teste por categoria, com o caso mínimo reduzido do fuzz. Cada um
// confere a conservação de elementos (nada visível some) e o princípio da
// categoria (nenhum avanço negativo, nada acima do topo da página…).
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/features/document/domain/document_tree.dart';
import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/image_size.dart';
import 'package:galley/src/features/layout/domain/node_location.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';

import '../../../support/conservation.dart';
import '../../../support/layout_fixture.dart';

/// Pagina [body] em [w] × [h] e confere a conservação.
({TestChapter c, PaginatedChapter r}) _check(
  String body, {
  required double w,
  required double h,
  Map<String, ImageSize?>? sizes,
}) {
  final c = chapter(body);
  final r = paginate(
    c.document,
    c.styled,
    width: w,
    height: h,
    imageSizes: sizes,
  );
  expectConserved(conservationOf(c, r.pages, r.diagnostics), context: body);
  return (c: c, r: r);
}

bool _limited(PaginatedChapter r) =>
    r.diagnostics.any((d) => d.code == DiagnosticCodes.layoutContentLimited);

/// Linhas pintadas de [r] com largura natural negativa.
List<String> _negativeLines(PaginatedChapter r) => [
  for (final p in r.pages)
    for (final t in p.items.whereType<TextLinesItem>())
      for (var i = t.firstLine; i < t.firstLine + t.lineCount; i++)
        if (p.paragraphs[t.paragraph].lineAt(i).width < 0)
          '${p.paragraphs[t.paragraph].lineAt(i)}',
];

void main() {
  group('atributos do HTML com valores extremos', () {
    String table(String attributes, String cell, {String inner = 'fim'}) =>
        '<p>antes</p><table $attributes><tr><td $cell>uma palavra</td>'
        '<td>$inner</td></tr><tr><td colspan="1000" $cell>outra linha</td>'
        '</tr></table><p>depois</p>';

    test('tabela: nada some e nada sai da página', () {
      for (final attributes in [
        'border="1" cellpadding="4" cellspacing="0" width="50%"',
        'border="99999999"',
        'cellpadding="99999999"',
        'cellspacing="99999999"',
        'width="99999999999"',
        'border="99999999" cellpadding="99999999" cellspacing="99999999"',
        'align="right" border="99999999" width="99999999999"',
        'align="left" cellpadding="99999999"',
        'align="center" width="1"',
      ]) {
        for (final cell in ['', 'width="99999999999"', 'width="100%"']) {
          final body = table(attributes, cell, inner: table(attributes, cell));
          final (:r, c: _) = _check(body, w: 250, h: 320);
          // Bordas enormes gastam páginas até o teto, como as do CSS.
          expect(r.pages.length, lessThan(400), reason: '$attributes $cell');
        }
      }
    });

    test('imagem legível e ilegível de qualquer tamanho cabe na página', () {
      for (final size in [
        'width="99999999999" height="99999999999"',
        'width="99999999999" height="1"',
        'width="1" height="99999999999"',
        'width="0" height="0"',
        'width="100%" height="5000"',
      ]) {
        for (final src in ['a.png', 'x.png']) {
          final (:r, c: _) = _check(
            '<p>antes <img src="$src" $size/> depois</p>'
            '<div><img src="$src" $size style="display:block"/></div>',
            w: 250,
            h: 320,
            sizes: const {
              'OEBPS/text/a.png': ImageSize(600, 800),
              'OEBPS/text/x.png': null,
            },
          );
          expect(r.pages.length, lessThan(6), reason: '$src $size');
          for (final page in r.pages) {
            for (final i in page.items.whereType<ImageItem>()) {
              expect(i.rect.width, lessThanOrEqualTo(250.01), reason: size);
              expect(i.rect.height, lessThanOrEqualTo(320.01), reason: size);
            }
          }
        }
      }
    });
  });

  group('spacing negativo: nenhum avanço abaixo de 0', () {
    test('word-spacing: -500px', () {
      final x = _check(
        '<p style="word-spacing:-500px">  inconstitucionalissimamente pa</p>',
        w: 400,
        h: 576,
      );
      expect(_negativeLines(x.r), isEmpty);
      expect(_limited(x.r), isTrue);
    });

    test('letter-spacing: -100px', () {
      final x = _check(
        '<p style="letter-spacing:-100px;break-inside:avoid">'
        'responsabilidade o o o responsabilidade</p>',
        w: 250,
        h: 100,
      );
      expect(_negativeLines(x.r), isEmpty);
      expect(_limited(x.r), isTrue);
    });
  });

  group('padding e margin laterais de elemento em linha', () {
    test('enormes: limitados, com o texto inteiro dentro da página', () {
      for (final body in [
        '<p>aa <i style="padding:0 1e9px">bb</i> cc</p>',
        '<p dir="rtl">aa <i style="padding:0 1e9px;direction:rtl">bb</i> cc'
            '</p>',
        '<p>aa ${'<i style="margin:0 900%">' * 60}bb${'</i>' * 60} cc</p>',
        '<table><tr><td><i style="padding:0 99em">bb</i></td><td>c</td></tr>'
            '</table>',
      ]) {
        final x = _check(body, w: 250, h: 100);
        expect(_limited(x.r), isTrue, reason: body);
        expect(x.r.pages.length, lessThan(6), reason: body);
      }
    });

    test('letra quase nula com espaço no fim: a linha tem a altura do que '
        'desenha', () {
      _check(
        '<p>aa <i style="font-size:1e-9px;padding:0 1e9px">bb</i> cc</p>',
        w: 250,
        h: 100,
      );
    });

    test('valores ao acaso conservam o conteúdo', () {
      final random = math.Random(46711);
      T pick<T>(List<T> l) => l[random.nextInt(l.length)];
      const texts = ['aa', ' ', 'b b', 'inconstitucional', '漢字。', 'سلام', '-'];
      const sizes = ['3px', '1em', '20%', '300px', '-4px', '1e7px', '0'];
      String inline(int depth) {
        if (depth == 0 || random.nextInt(3) == 0) return pick(texts);
        final tag = pick(['span', 'a', 'sup', 'code', 'b', 'ruby']);
        final style =
            'padding:0 ${pick(sizes)} 0 ${pick(sizes)};'
            'margin:0 ${pick(sizes)}';
        final block = random.nextInt(8) == 0 ? '<div>dd</div>' : '';
        final inner = [
          for (var i = random.nextInt(4); i > 0; i--) inline(depth - 1),
        ].join();
        return '<$tag style="$style">$inner$block</$tag>'
            '${random.nextInt(6) == 0 ? '<br/>' : ''}';
      }

      for (var i = 0; i < 300; i++) {
        final body = [for (var k = 0; k < 5; k++) inline(3)].join(' ');
        final open = pick([
          ('<div>', '</div>'),
          ('<div style="direction:rtl;text-align:justify">', '</div>'),
          ('<table><tr><td>', '</td><td>x</td></tr></table>'),
          ('<pre>', '</pre>'),
        ]);
        _check('${open.$1}$body${open.$2}<p>fim</p>', w: 120, h: 100);
      }
    });
  });

  group('trava vertical: nada acima do topo da página', () {
    test('margem de cima de -5000px', () {
      final x = _check(
        '<p style="margin-top:-5000px;border:1px solid black">e e</p>',
        w: 250,
        h: 100,
      );
      for (final p in x.r.pages) {
        for (final s in p.positions) {
          expect(s.rect.top, greaterThanOrEqualTo(p.clip.top - 0.01));
        }
      }
      expect(_limited(x.r), isTrue);
    });

    test('margem negativa moderada ainda sobrepõe o irmão anterior', () {
      final x = _check(
        '<p>a</p><p style="margin-top:-10px">b</p>',
        w: 400,
        h: 576,
      );
      final tops = [for (final s in x.r.pages.first.positions) s.rect.top];
      expect(tops.last, closeTo(19.2 - 10, 0.01));
      expect(_limited(x.r), isFalse);
    });
  });

  group('imagens na trava horizontal', () {
    const sizes = {
      'OEBPS/text/big.png': ImageSize(10000, 10000),
      'OEBPS/text/w.png': ImageSize(4000, 20),
    };
    for (final src in ['big.png', 'w.png']) {
      test('<img src="$src"> com margin-left:-5000px em 30×40', () {
        final x = _check(
          '<img src="$src" style="margin-left:-5000px"/>',
          w: 30,
          h: 40,
          sizes: sizes,
        );
        for (final p in x.r.pages) {
          for (final i in p.items.whereType<ImageItem>()) {
            expect(i.rect.right, greaterThan(p.clip.left));
            expect(i.rect.left, lessThan(p.clip.right));
          }
        }
      });
      test('<p><img src="$src"> em linha com margin-left:-5000px', () {
        _check(
          '<p><img src="$src" style="margin-left:-5000px"/></p>',
          w: 30,
          h: 40,
          sizes: sizes,
        );
      });
    }
  });

  group('floats além do teto de 64 páginas e aninhados', () {
    test('tabela em float com linhas de 1e6 px (400×576)', () {
      _check(
        '<table style="float:left"><tr><td style="line-height:1e6px">aaaa '
        'paralelepípedo de inconstitucionalissimamente e</td></tr></table>',
        w: 400,
        h: 576,
      );
    });
    test('floats aninhados com line-height:1e6 (30×40)', () {
      _check(
        '<div style="float:left"><ul style="float:left">'
        '<li style="line-height:1e6">de e de aaaa</li></ul></div>',
        w: 30,
        h: 40,
      );
    });
  });

  group('verificador: linha de altura ~0 na borda do recorte', () {
    test('float com linha de fonte 1e-9 px em página 1×1 (só uma página)', () {
      _check(
        '<div style="float:right"><ol><li style="font-size:1e-9px">o e o '
        'responsabilidade</li></ol></div>',
        w: 1,
        h: 1,
      );
    });
  });

  group('tabela com colspan enorme', () {
    test('<td colspan="1000"></td><td>e e http:</td> (250×100)', () {
      _check(
        '<table><tr><td rowspan="1" colspan="1000"></td><td>e  e http:</td>'
        '</tr></table>',
        w: 250,
        h: 100,
      );
    });
  });

  group('trava vertical em átomos e floats', () {
    test('imagem em linha com margin-top:-5000px (250×100)', () {
      final x = _check(
        '<img src="big.png" style="margin-top:-5000px"/><div><ul><li>e '
        'extraordinariamente paralelepípedo aaaa extraordinariamente aaaa '
        'http://exemplo.com/um/caminho/muito/longo/sem/espacos</li></ul>'
        '</div>',
        w: 250,
        h: 100,
        sizes: const {'OEBPS/text/big.png': ImageSize(10000, 10000)},
      );
      expect(_limited(x.r), isTrue);
    });
    test('float com margin-top:-5000px (30×40)', () {
      final x = _check(
        '<div style="float:left;margin-top:-5000px"><p>aaaa extraor</p></div>',
        w: 30,
        h: 40,
      );
      expect(_limited(x.r), isTrue);
    });
    test('float depois de margem negativa pendente (30×40)', () {
      const sizes = {'OEBPS/text/big.png': ImageSize(10000, 10000)};
      for (final body in const [
        '<p style="margin:-1e6px"></p><div style="float:left"><p>aaaa '
            'extraor</p></div>',
        '<p style="margin:-1e6px"></p><div style="float:left">'
            '<img src="big.png"/></div>',
        '<div style="margin-top:-5000px"><div><img src="big.png" '
            'style="float:left"/></div></div>',
      ]) {
        _check(body, w: 30, h: 40, sizes: sizes);
      }
    });
    test('float em linha com margin-top:-5000px (400×576)', () {
      _check(
        '<ol><li><span style="margin-top:-5000px;float:right">o e</span>'
        '</li></ol>',
        w: 400,
        h: 576,
      );
    });
  });

  group('bordas além do teto de 64 páginas', () {
    test('float com borda de 1e6 px (1×1 e 30×40)', () {
      for (final (w, h) in const [(1.0, 1.0), (30.0, 40.0)]) {
        _check(
          '<ul><li style="border:1e6px solid black;float:left"></li></ul>',
          w: w,
          h: h,
        );
      }
    });
    test('legenda vazia com borda de 1e6 px (400×576)', () {
      final x = _check(
        '<table><caption style="border:1e6px solid black"></caption></table>',
        w: 400,
        h: 576,
      );
      expect(
        x.r.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isNotEmpty,
      );
    });
    test('célula com borda de 1e6 px em tabela colapsada (250×100)', () {
      _check(
        '<table style="border-collapse:collapse"><tr><td></td>'
        '<td style="border:1e6px solid black"></td><td></td></tr></table>',
        w: 250,
        h: 100,
      );
    });
  });

  group('fonte de 1e-9 px', () {
    test('texto de largura 0 com text-indent negativo em célula fica na '
        'página (400×576)', () {
      _check(
        '<div style="font-size:1e-9px"><table><tr style="text-indent:'
        '-5000px"><td rowspan="1">de <span style="letter-spacing:1000px">'
        'extraordinariament</span></td></tr></table></div>',
        w: 400,
        h: 576,
      );
    });
  });

  group('margens negativas de floats e legendas', () {
    test('float mais alto que a página com margin-bottom/-1e6px (30×40)', () {
      for (final m in const ['margin-bottom:-1e6px', 'margin:-1e6px']) {
        _check(
          '<div style="float:left;$m"><p>paralelepípedo d</p></div>',
          w: 30,
          h: 40,
        );
      }
    });
    test('legenda com margin-top:-5000px (400×576)', () {
      final x = _check(
        '<table><caption style="margin-top:-5000px">de aaaa de</caption>'
        '</table>',
        w: 400,
        h: 576,
      );
      expect(_limited(x.r), isTrue);
    });
  });

  group('diagnóstico do float alto (onda final A, T21b)', () {
    String words(int n) => List.generate(n, (i) => 'palavra$i').join(' ');
    int floatNode(TestChapter c) {
      final t = c.document.tree;
      for (var n = 0; n < t.nodeCount; n++) {
        if (t.kindOf(n) == NodeKind.element && t.localNameOf(n) == 'div') {
          return n;
        }
      }
      throw StateError('sem div');
    }

    test('float partido entre páginas sem perda: contentLimited, sem '
        'oversizedContent de faixa vazia', () {
      final x = _check(
        '<div style="float:left;width:50%">'
        '${List.filled(30, '<p>${words(60)}</p>').join()}</div><p>x</p>',
        w: 400,
        h: 300,
      );
      expect(x.r.pages.length, greaterThan(2));
      expect(
        x.r.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isEmpty,
      );
      final node = floatNode(x.c);
      expect(
        x.r.diagnostics.where(
          (d) =>
              d.code == DiagnosticCodes.layoutContentLimited &&
              nodeOfLocation(d.location) == node,
        ),
        hasLength(1),
      );
    });

    test('float além do teto de 64 páginas: um diagnóstico só no float, '
        'dizendo que o resto não é mostrado', () {
      final x = _check(
        '<div style="float:left;width:50%">'
        '${List.filled(450, '<p>${words(10)}</p>').join()}</div><p>x</p>',
        w: 400,
        h: 100,
      );
      final node = floatNode(x.c);
      final own = [
        for (final d in x.r.diagnostics)
          if (d.code == DiagnosticCodes.layoutOversizedContent &&
              nodeOfLocation(d.location) == node)
            d,
      ];
      expect(own, hasLength(1), reason: own.map((d) => d.message).join('; '));
      expect(own.single.message, contains('not shown'));
      final range = rangeOfLocation(own.single.location);
      expect(range, isNotNull);
      expect(range!.fromNode, greaterThan(node));
    });
  });

  group('margem negativa interna em átomo, legenda e caixa (onda A2)', () {
    String words(int n) => List.generate(n, (i) => 'palavra$i').join(' ');
    String ib(int m, int n, {int w = 240}) =>
        '<span style="display:inline-block;width:${w}px"><span '
        'style="display:block;margin-top:-${m}px">${words(n)}</span></span>';
    String cap(int m, int n, {String style = 'width:240px'}) =>
        '<table style="$style"><caption><div style="margin-top:-${m}px">'
        '${words(n)}</div></caption><tr><td>celula</td></tr></table>';
    bool internal(PaginatedChapter r) =>
        r.diagnostics.any((d) => d.code == DiagnosticCodes.layoutInternalError);

    // C1: o conteúdo do átomo (ou da legenda) acima da caixa dele é
    // trazido para a página antes do corte, não ao montar a página.
    final c1 = {
      'átomo na raiz, no topo da página':
          '<p>${ib(40, 50)} fim</p><p>${words(80)}</p>',
      'átomo em float no topo da página':
          '<div style="float:left;width:100%"><p>${ib(40, 50)} fim</p>'
          '${words(80)}</div><p>depois</p>',
      'legenda em float no topo da página':
          '<div style="float:left;width:100%">${cap(40, 50)}${words(80)}'
          '</div><p>depois</p>',
      'átomo alto em float partido entre páginas':
          '<div style="float:left;width:90%"><p>${ib(60, 90, w: 150)} fim'
          '</p>${words(30)}</div><p>depois</p>',
      'átomo alto na segunda linha de um float':
          '<div style="float:left;width:90%"><p>${words(8)} '
          '${ib(80, 85, w: 150)} fim</p>${words(30)}</div><p>depois</p>',
      'legenda na raiz, no topo da página': '${cap(10, 50)}<p>depois</p>',
    };
    for (final MapEntry(key: name, value: body) in c1.entries) {
      test('C1: $name (250×320)', () {
        final x = _check(body, w: 250, h: 320);
        expect(internal(x.r), isFalse);
      });
    }

    // C2: a legenda mais alta que a página, que corre pelo fluxo, passa
    // pela trava vertical comum.
    for (final (name, body) in [
      ('margem −10 px, tabela de 240 px', '${cap(10, 55)}<p>depois</p>'),
      ('margem −40 px, tabela estreita', '${cap(40, 12, style: '')}<p>x</p>'),
    ]) {
      test('C2: legenda alta no topo da página, $name (250×320)', () {
        final x = _check(body, w: 250, h: 320);
        final first = x.r.pages.first;
        for (final s in first.positions) {
          if (s.end <= s.start) continue;
          expect(s.rect.top, greaterThanOrEqualTo(first.clip.top - 0.01));
        }
      });
    }

    // C3: a altura do conteúdo de uma caixa nunca é negativa — a borda de
    // um float, `flow-root` ou `inline-block` cujo primeiro filho sobe
    // mais que a altura do conteúdo continua visível.
    for (final (name, body) in [
      (
        'float',
        '<p>${words(30)}</p><div style="float:left;width:80%;border:1px '
            'solid"><p style="margin-top:-60px">${words(5)}</p></div>'
            '<p>depois</p>',
      ),
      (
        'flow-root',
        '<p>${words(30)}</p><div style="display:flow-root;border:1px solid">'
            '<p style="margin-top:-100px">${words(5)}</p></div><p>depois</p>',
      ),
      (
        'inline-block',
        '<p>${words(30)}</p><p><span style="display:inline-block;'
            'width:100px;border:1px solid"><span style="display:block;'
            'margin-top:-100px">${words(5)}</span></span></p><p>depois</p>',
      ),
    ]) {
      test('C3: borda de $name com conteúdo de altura negativa (250×320)', () {
        _check(body, w: 250, h: 320);
      });
    }
    test('C3/verificador: float com borda que desce até o pé (a página '
        'mostra 0,1 px dele) continua inteiro na seguinte (200×100)', () {
      _check(
        '<div style="float:left;width:72%;border:2px solid"><p '
        'style="margin-top:-101.9px">${words(18)}</p></div><p>depois</p>',
        w: 200,
        h: 100,
      );
    });

    // O float em célula com margem de mais de uma página acima dela passava
    // do pé ao ser trazido para a página, e o resto se perdia. Aberto nas
    // linhas dele (#127), continua na seguinte.
    test('float em célula com margem muito negativa, mais alto que a página: '
        'todo o texto aparece (250×320)', () {
      final x = _check(
        '<table><tr><td>x<div style="float:right;margin-top:-1e6px;'
        'width:80%">${words(40)}</div>y</td></tr></table><p>depois</p>',
        w: 250,
        h: 320,
      );
      expect(
        x.r.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isEmpty,
      );
      expect(x.r.pages, hasLength(3));
    });
  });

  group('corte dentro de linha já posta (onda final A, doc 589)', () {
    test('caso mínimo do 589: o corte não atravessa a linha sobreposta', () {
      final x = _check(
        '<div style="margin:-1e6px"></div><ul><li>paralelepípedo</li></ul>'
        '<div style="margin:-1e6px;"><ol style="display:inline-block">'
        '<li style="line-height:1e6px;">inconstitucionalissimamente</li></ol>'
        '<img src="w.png" style="float:right"/></div><div style=""><div '
        'style=""><div style=""></div></div></div>',
        w: 400,
        h: 576,
        sizes: const {'OEBPS/text/w.png': ImageSize(4000, 20)},
      );
      // Nenhuma posição de texto começa acima do topo da página.
      for (final p in x.r.pages) {
        for (final s in p.positions) {
          if (s.end <= s.start || s.rect.height > p.clip.height) continue;
          expect(s.rect.top, greaterThanOrEqualTo(p.clip.top - 0.01));
        }
      }
    });

    for (final (gap, n) in const [(10, 200), (18, 120), (1, 800)]) {
      test('linhas sobrepostas em cascata (margem −$gap px, $n parágrafos): '
          'termina, sem página vazia repetida', () {
        final body = [
          for (var i = 0; i < n; i++)
            '<p style="margin-top:-${gap}px">linha $i</p>',
        ].join();
        final x = _check(body, w: 250, h: 100);
        // Progresso: no máximo uma página por linha, e nenhuma página
        // sem posição de texto.
        expect(x.r.pages.length, lessThanOrEqualTo(n));
        for (final p in x.r.pages) {
          expect(p.positions.where((s) => s.end > s.start), isNotEmpty);
        }
      });
    }
  });

  group('isenção estreita do float além do teto (Ruling T17c)', () {
    test('caixa cortada no teto não isenta o conteúdo antes dele', () {
      final c = chapter(
        '<div style="float:left;width:50%;border:2px solid red"><p>primeiro '
        'paragrafo visivel</p><div style="height:100000px"></div><p>fim</p>'
        '</div><p>fluxo</p>',
      );
      final r = paginate(c.document, c.styled, width: 400, height: 576);
      // Perda simulada: as linhas do primeiro parágrafo somem da página 0.
      final p0 = r.pages.first;
      final tree = c.document.tree;
      final first = p0.positions
          .firstWhere(
            (s) =>
                tree.kindOf(s.node) == NodeKind.text &&
                tree.textOf(s.node).startsWith('primeiro'),
          )
          .node;
      final pages = [
        PageContent(
          paragraphs: p0.paragraphs,
          items: [
            for (final i in p0.items)
              if (i is! TextLinesItem) i,
          ],
          positions: [
            for (final s in p0.positions)
              if (s.node != first) s,
          ],
          clip: p0.clip,
          styleEpoch: p0.styleEpoch,
          start: p0.start,
        ),
        ...r.pages.skip(1),
      ];
      final v = conservationOf(c, pages, r.diagnostics);
      expect(
        v.violations.where((x) => x.node == first),
        isNotEmpty,
        reason: 'a perda do primeiro parágrafo tem de ser acusada',
      );
      // Sem a perda, nada falta.
      expectConserved(conservationOf(c, r.pages, r.diagnostics));
    });
  });

  group('resíduo T17b por princípio (Ruling T17c)', () {
    const sizes = {
      'OEBPS/text/a.png': ImageSize(100, 100),
      'OEBPS/text/big.png': ImageSize(10000, 10000),
    };
    test('P3: posição e pintura da imagem pela mesma trava (30×40)', () {
      _check(
        '<div><img src="a.png" style="margin-left:-5000px;'
        'padding-left:120%"/></div>',
        w: 30,
        h: 40,
        sizes: sizes,
      );
    });
    test(
      'P4: imagem com padding de 1e6 px (em linha, bloco, list-item; 1×1)',
      () {
        for (final d in const ['', 'display:block;', 'display:list-item;']) {
          _check(
            '<img src="big.png" style="${d}padding:1e6px"/>',
            w: 1,
            h: 1,
            sizes: sizes,
          );
        }
      },
    );
    test('P1: legenda de fonte 1e-9 px numa tabela partida (30×40)', () {
      _check(
        '<table><caption style="font-size:1e-9px">paralelepíp</caption><tr>'
        '<td>x</td></tr><tr><td style="padding:100px"></td></tr></table>',
        w: 30,
        h: 40,
      );
    });
  });

  group('P1: tamanho ~0 não é vazio', () {
    test('float de fonte 1e-9 px com margem de cima enorme (250×100)', () {
      _check(
        '<p style="margin-top:1e9px;font-size:1e-9px;float:left">casa de e '
        'aaaa</p>',
        w: 250,
        h: 100,
      );
    });
    test('tabela vazia só com borda lateral (400×576)', () {
      _check('<table style="border-left:50px solid"></table>', w: 400, h: 576);
    });
  });

  group('resíduo T17c por princípio (T17d)', () {
    const sizes = {
      'OEBPS/text/a.png': ImageSize(100, 100),
      'OEBPS/text/big.png': ImageSize(10000, 10000),
    };
    test('P1: linha de altura 0 exatamente no pé vai para a página seguinte '
        '(250×100)', () {
      final x = _check(
        '<img src="big.png"/><div><div><p><span style="font-size:1e-9px">'
        'o o</span></p></div></div>',
        w: 250,
        h: 100,
        sizes: sizes,
      );
      expect(x.r.pages, hasLength(2));
    });
    test('P1: borda de altura ~0 (fonte de 1e-9 px) é um ponto na página '
        '(250×100)', () {
      _check(
        '<ul style="font-size:1e-9px"><li><img src="a.png" '
        'style="border-left:5000px solid"/></li></ul>',
        w: 250,
        h: 100,
        sizes: sizes,
      );
    });
    for (final (w, h) in [(1.0, 1.0), (400.0, 576.0)]) {
      test('borda lateral de tabela maior que a página reduzida '
          '(${w.toInt()}×${h.toInt()})', () {
        final x = _check(
          '<table style="border-left:5000px solid"></table>',
          w: w,
          h: h,
        );
        expect(_limited(x.r), isTrue);
        for (final p in x.r.pages) {
          for (final d in p.items.whereType<BoxDecorationItem>()) {
            expect(d.rect.right, lessThanOrEqualTo(p.clip.right + 0.01));
          }
        }
      });
    }
    for (final body in [
      '<table><tr><td style="display:list-item;margin:-1e6px">paralelepípe'
          '</td></tr></table>',
      '<table><tr><td rowspan="1000"><span style="margin-top:-5000px;'
          'display:list-item">extraordina</span></td></tr></table>',
    ]) {
      test('margem negativa enorme dentro de célula: o conteúdo vem para a '
          'página ($body)', () {
        final x = _check(body, w: 400, h: 576);
        expect(_limited(x.r), isTrue);
        for (final p in x.r.pages) {
          for (final s in p.positions) {
            expect(s.rect.top, greaterThanOrEqualTo(p.clip.top - 0.01));
          }
        }
      });
    }
    test('P2: legenda de 2e6 px com margens de -1e6 px sai como bloco alto, '
        'com oversizedContent (400×576)', () {
      final x = _check(
        '<table><caption style="margin:-1e6px;border:1e6px solid black">'
        '</caption></table>',
        w: 400,
        h: 576,
      );
      expect(
        x.r.diagnostics.where(
          (d) => d.code == DiagnosticCodes.layoutOversizedContent,
        ),
        isNotEmpty,
      );
    });
    test('linhas largas de dois parágrafos anônimos do mesmo bloco relatadas '
        'cada uma (250×100)', () {
      _check(
        '<div style="letter-spacing:1000px"><ol><li>inconstitucion<span '
        'style="display:list-item"></span> paralelepípedo ca</li></ol></div>',
        w: 250,
        h: 100,
      );
    });
    test('P1: ponto no fim de um float exatamente no pé vai para a página '
        'seguinte (250×100)', () {
      final x = _check(
        '<div style="font-size:1e-9px"><ol style="float:left">'
        '<img src="a.png"/><li>c</li></ol></div>',
        w: 250,
        h: 100,
        sizes: sizes,
      );
      expect(x.r.pages, hasLength(2));
    });
    test('P1: ponto além do fim de um float (conteúdo cortado) não estende '
        'o fim dele para os cortes (250×100)', () {
      final x = _check(
        '<div style="float:left;height:10px"><p style="margin-top:1e6px;'
        'font-size:1e-9px">a</p></div><p>b</p>',
        w: 250,
        h: 100,
      );
      expect(x.r.pages.length, lessThanOrEqualTo(65));
    });
    test('verificador: bloco que só tem imagem ilegível sem alt fica vazio '
        '(250×100)', () {
      _check(
        '<div style="border-left:50px solid"><img src="z.png"/></div>',
        w: 250,
        h: 100,
        sizes: const {'OEBPS/text/z.png': ImageSize(0, 0)},
      );
    });
    for (final body in [
      '<td>e<span style="display:list-item;margin:-1e6px">e</span></td>',
      '<div style="float:left"><li style="margin:-1e6px">i</li>o</div>',
      '<table><tr><td><p style="margin-top:-5000px">'
          '${List.filled(600, 'aaaa').join(' ')}</p></td></tr></table>',
    ]) {
      test(
        'contexto local: margem negativa de mais de uma página acima da '
        'origem sai (${body.length > 80 ? body.substring(0, 80) : body})',
        () {
          final x = _check(body, w: 400, h: 576);
          expect(_limited(x.r), isTrue);
        },
      );
    }
    test('átomo com dono dentro de float se ajusta sozinho: o float não se '
        'move por ele (400×576)', () {
      final x = _check(
        '<li style="float:left">d<img src="big.png" style="margin:-1e6px"/>'
        '</li>',
        w: 400,
        h: 576,
        sizes: sizes,
      );
      final d = x.r.pages.first.positions.where((p) => p.end > p.start);
      expect(d.first.rect.top, lessThan(576));
    });
    test('float que termina entre o pé e um corte além dele (linha mais alta '
        'que a página) continua na página seguinte (400×576)', () {
      _check(
        '<div style="float:right;width:50%">'
        '${List.filled(200, 'aaaa').join(' ')}</div>'
        '<table><caption style="font-size:10000px">ca</caption></table>',
        w: 400,
        h: 576,
      );
    });
    test('verificador: float vazio sem fundo nem borda não é conteúdo do pai '
        '(250×100)', () {
      _check(
        '<div style="border-left:5000px solid"><div style="float:right"/>'
        '</div>',
        w: 250,
        h: 100,
      );
    });
    test('teto de 64 páginas só de fatias conta a página que sai, não a '
        'unidade passada adiante (400×576)', () {
      final x = _check(
        '<div style="border:1e6px solid black"><li style="margin:1e9px"/>'
        '<li></li><img src="w.png"/></div>',
        w: 400,
        h: 576,
        sizes: const {'OEBPS/text/w.png': ImageSize(4000, 20)},
      );
      expect(x.r.pages.length, lessThan(1000));
    });
    test('duas linhas largas que começam no mesmo ponto (a primeira só com o '
        'recuo) relatadas cada uma (400×576)', () {
      _check(
        '<ul style="text-indent:5000px;direction:rtl"><li '
        'style="letter-spacing:1000px">o</li></ul>',
        w: 400,
        h: 576,
      );
    });
    test('colspan enorme com rowspan deixa coluna para as células das linhas '
        'que atravessa (400×576)', () {
      _check('<td rowspan="3" colspan="1000"/><tr>r</tr>', w: 400, h: 576);
    });
    test('verificador: bloco só com floats colapsa e a borda dele não é '
        'cobrada (250×100)', () {
      _check(
        '<div style="border-left:5000px solid"><div style="float:right">e'
        '</div></div>',
        w: 250,
        h: 100,
      );
    });
    test('margem de cima negativa de bloco vazio com marcador: o fim do '
        'conteúdo não fica abaixo do topo (250×100)', () {
      _check(
        '<div style="min-height:1e7px"/><li style="margin-top:-5000px"></li>e',
        w: 250,
        h: 100,
      );
    });
    test('verificador: bloco só com floats e imagens ilegíveis sem alt '
        'colapsa (250×100)', () {
      _check(
        '<div style="border-left:5000px solid"><div style="float:right">e'
        '</div><img src="z.png"/></div>',
        w: 250,
        h: 100,
        sizes: const {'OEBPS/text/z.png': ImageSize(0, 0)},
      );
    });
    test('P1: ponto logo antes de um corte fica na página do topo dele, não '
        'acima da seguinte (400×576)', () {
      _check(
        '<table><tr/></table><div style="line-height:1e6"><p '
        'style="font-size:1e-9px">i</p>c</div>',
        w: 400,
        h: 576,
      );
    });
  });

  group('clearfix: o bloco contém os floats (Ruling T17e, I1)', () {
    const float =
        '<div style="float:left;width:50%">texto do float<br/>segunda '
        'linha</div>';
    const deco = 'background:#eee;border-left:5px solid red';
    final cases = <String, (String, String)>{
      'div com clear:both': (
        '',
        '<div style="$deco">$float<div style="clear:both"></div></div>',
      ),
      'br com clear:both': (
        '',
        '<div style="$deco">$float<br style="clear:both"/></div>',
      ),
      '::after com content:"" (micro-clearfix)': (
        '.cf::after{content:"";display:table;clear:both}',
        '<div class="cf" style="$deco">$float</div>',
      ),
      '::after com content:"." oculto': (
        '.cf::after{content:".";display:block;height:0;'
            'visibility:hidden;clear:both}',
        '<div class="cf" style="$deco">$float</div>',
      ),
    };
    for (final MapEntry(key: name, value: (css, body)) in cases.entries) {
      test(name, () {
        final c = chapter(
          '$body<p>depois</p>',
          css: 'body{margin:0} p{margin:0} $css',
        );
        final r = paginate(c.document, c.styled, width: 400, height: 576);
        expectConserved(conservationOf(c, r.pages, r.diagnostics));
        // O quadro cobre os floats (duas linhas: 38,4 px).
        final box = r.pages.first.items
            .whereType<BoxDecorationItem>()
            .where((d) => d.hasBackground)
            .single;
        expect(box.rect.height, closeTo(38.4, 0.01));
        // Perda simulada: sem o quadro, o verificador acusa.
        final lost = [
          for (final p in r.pages)
            PageContent(
              paragraphs: p.paragraphs,
              items: [
                for (final i in p.items)
                  if (!(i is BoxDecorationItem && i.node == box.node)) i,
              ],
              positions: p.positions,
              clip: p.clip,
              styleEpoch: p.styleEpoch,
              start: p.start,
            ),
        ];
        expect(conservationOf(c, lost, r.diagnostics).violations, isNotEmpty);
      });
    }
  });

  group('trava vertical ao posicionar float e linha de tabela (Ruling T17e, '
      'I2)', () {
    String words(int n) => List.generate(n, (i) => 'palavra$i').join(' ');

    /// Caracteres de texto sem ao menos metade da altura visível em alguma
    /// página (cobertura real, além do verificador — a célula alta tem
    /// `oversizedContent`).
    List<String> hidden(TestChapter c, PaginatedChapter r) {
      final tree = c.document.tree;
      final seen = <int, List<int>>{};
      for (final p in r.pages) {
        for (final s in p.positions) {
          if (s.end <= s.start) continue;
          final top = s.rect.top;
          final bottom = s.rect.top + s.rect.height;
          final vis =
              (bottom < p.clip.bottom ? bottom : p.clip.bottom) -
              (top > p.clip.top ? top : p.clip.top);
          if (vis < s.rect.height * 0.5) continue;
          final l = seen.putIfAbsent(
            s.node,
            () => List.filled(tree.textOf(s.node).length, 0),
          );
          for (var i = s.start; i < s.end && i < l.length; i++) {
            l[i]++;
          }
        }
      }
      return [
        for (final e in seen.entries)
          for (var i = 0; i < e.value.length; i++)
            if (e.value[i] == 0 && tree.textOf(e.key)[i].trim().isNotEmpty)
              'nó ${e.key}:$i',
      ];
    }

    final cases = <String, String>{
      'float com borda no topo da página':
          '<div style="float:left;width:60%;'
          'border:1px solid"><p style="margin-top:-1em">${words(40)}</p></div>'
          '<p>${words(30)}</p>',
      'float alto no topo da página':
          '<div style="float:left;width:60%">'
          '<p style="margin-top:-1em">${words(120)}</p></div>'
          '<p>${words(30)}</p>',
      'float no meio do capítulo':
          '<p>${words(70)}</p><div '
          'style="float:left;width:60%"><p style="margin-top:-2em">'
          '${words(120)}</p></div><p>depois</p>',
      'célula alta no topo da página':
          '<table><tr><td><p '
          'style="margin-top:-1em">${words(260)}</p></td></tr></table>'
          '<p>depois</p>',
      'célula alta no meio do capítulo':
          '<p>${words(70)}</p><table><tr><td>'
          '<p style="margin-top:-2em">${words(120)}</p></td></tr></table>'
          '<p>depois</p>',
    };
    for (final MapEntry(key: name, value: body) in cases.entries) {
      test(name, () {
        final x = _check(body, w: 250, h: 320);
        // A continuação de um float repete acima do recorte o que já saiu:
        // o que conta é cada trecho visível em alguma página.
        expect(hidden(x.c, x.r), isEmpty);
        expect(_limited(x.r), isTrue);
      });
    }

    test('célula no topo da página não cobre a linha seguinte', () {
      final x = _check(
        '<table><tr><td style="border:1px solid"><p style="margin-top:-1em">'
        '${words(12)}</p></td><td>b</td></tr><tr><td>linha dois</td><td>c'
        '</td></tr></table><p>depois</p>',
        w: 250,
        h: 320,
      );
      final page = x.r.pages.first;
      final box = page.items.whereType<BoxDecorationItem>().single;
      final first = [
        for (final s in page.positions)
          if (s.rect.top < box.rect.bottom && s.end > s.start) s.rect,
      ];
      final last = first.map((r) => r.bottom).reduce((a, b) => a > b ? a : b);
      expect(last, lessThanOrEqualTo(box.rect.bottom + 0.01));
      final two = _rectOf(x, 'linha dois');
      expect(two.top, greaterThanOrEqualTo(box.rect.bottom - 0.01));
    });

    // Onda final A (C1, C2): a trava de quem põe o contexto no fluxo
    // principal olha o conteúdo inteiro, aninhado inclusive.
    final nested = <String, String>{
      'float dentro de float, mais alto que a página, no topo (C1)':
          '<div style="float:left;width:90%"><div style="float:left;'
          'width:80%;border:1px solid"><p style="margin-top:-1em">'
          '${words(60)}</p></div>x</div><p>depois</p>',
      'float dentro de float, curto, no topo':
          '<div style="float:left;width:90%"><div style="float:left;'
          'width:80%;border:1px solid"><p style="margin-top:-1em">'
          '${words(14)}</p></div>x</div><p>${words(40)}</p>',
      'tabela dentro de float no topo':
          '<div style="float:left;width:90%"><table><tr><td>'
          '<p style="margin-top:-1em">${words(60)}</p></td></tr></table>'
          '</div><p>depois</p>',
      'tabela dentro de célula no topo (C2)':
          '<table><tr><td><table><tr><td><p style="margin-top:-1em">'
          '${words(6)}</p></td></tr></table></td></tr></table><p>depois</p>',
      'float dentro de célula no topo':
          '<table><tr><td><div style="float:left;width:60%;border:1px solid">'
          '<p style="margin-top:-1em">${words(6)}</p></div>texto da celula'
          '</td></tr></table><p>depois</p>',
      'float dentro de célula, partido':
          '<table><tr><td><div style="float:left;width:60%;border:1px solid">'
          '<p style="margin-top:-1em">${words(15)}</p></div>texto da celula'
          '</td></tr></table><p>${words(30)}</p>',
    };
    for (final MapEntry(key: name, value: body) in nested.entries) {
      test(name, () {
        final x = _check(body, w: 250, h: 320);
        expect(hidden(x.c, x.r), isEmpty);
        expect(_limited(x.r), isTrue);
        expect(
          x.r.diagnostics.where(
            (d) => d.code == DiagnosticCodes.layoutInternalError,
          ),
          isEmpty,
        );
        // Nada começa acima do topo da página (salvo a continuação de um
        // float cortado, que repete acima do recorte o que já saiu).
        final first = x.r.pages.first;
        for (final s in first.positions) {
          expect(s.rect.top, greaterThanOrEqualTo(first.clip.top - 0.01));
        }
      });
    }

    // Item de célula mais alto que a página (recortado, com
    // `layout.oversizedContent`): a perda é diagnosticada.
    for (final (name, body) in [
      (
        'float alto dentro de célula no topo',
        '<table><tr><td><div style="float:left;width:60%;border:1px solid">'
            '<p style="margin-top:-1em">${words(60)}</p></div>texto da celula'
            '</td></tr></table><p>depois</p>',
      ),
      (
        'tabela alta dentro de célula no topo',
        '<table><tr><td><table><tr><td><p style="margin-top:-1em">'
            '${words(60)}</p></td></tr></table></td></tr></table>'
            '<p>depois</p>',
      ),
    ]) {
      test(name, () {
        final x = _check(body, w: 250, h: 320);
        expect(_limited(x.r), isTrue);
      });
    }
  });
}

/// Retângulo da primeira posição do texto [text] em [x].
LayoutRect _rectOf(({TestChapter c, PaginatedChapter r}) x, String text) {
  final tree = x.c.document.tree;
  for (final p in x.r.pages) {
    for (final s in p.positions) {
      if (s.end > s.start && tree.textOf(s.node).startsWith(text)) {
        return s.rect;
      }
    }
  }
  throw StateError('sem $text');
}
