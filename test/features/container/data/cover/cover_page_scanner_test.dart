import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/cover/cover_page_scanner.dart';

import '../../../../support/time_guard.dart';

const String _page = 'OEBPS/Text/cover.xhtml';

String _xhtml(String body, {String head = '', String bodyAttrs = ''}) =>
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<!DOCTYPE html>\n'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops" '
    'xmlns:svg="http://www.w3.org/2000/svg" '
    'xmlns:xlink="http://www.w3.org/1999/xlink">'
    '<head><title>Capa</title>$head</head>'
    '<body$bodyAttrs>$body</body></html>';

CoverPageImage? _scan(
  String body, {
  String head = '',
  bool strict = false,
  bool guideTitlePage = false,
}) => scanCoverPage(
  _xhtml(body, head: head),
  pagePath: _page,
  strict: strict,
  guideTitlePage: guideTitlePage,
);

void main() {
  group('scanCoverPage aceita', () {
    test('uma imagem sem texto, resolvida contra a página', () {
      final r = _scan('<img src="../Images/Cover.jpg"/>')!;
      expect(r.paths, ['OEBPS/Images/Cover.jpg']);
    });

    test('Shadow Slave: imagem marcada seguida de 268 caracteres', () {
      final texto = 'Shadow Slave — Guiltythree. ${'a' * 240}';
      expect(texto.length, 268);
      final r = _scan(
        '<div><img alt="Capa" class="cover-image" '
        'src="../Images/cover_image"/></div><h1>$texto</h1>',
      )!;
      expect(r.paths, ['OEBPS/Images/cover_image']);
      expect(r.marked, isTrue);
    });

    test('svg image com xlink:href', () {
      final r = _scan(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">'
        '<image xlink:href="c.jpg"/></svg>',
      )!;
      expect(r.paths, ['OEBPS/Text/c.jpg']);
    });

    test('object de tipo imagem', () {
      final r = _scan('<object data="c.png" type="image/png">Capa</object>')!;
      expect(r.paths, ['OEBPS/Text/c.png']);
    });

    test('texto só em title, style, hidden e aria-hidden, ou só &nbsp;', () {
      final r = _scan(
        '<style>p { color: red }</style>'
        '<p hidden="hidden">escondido</p>'
        '<span aria-hidden="true">decorativo</span>'
        '<p>&nbsp; &#160;</p>'
        '<img src="c.jpg"/>',
        head: '<style>body { margin: 0 }</style>',
      )!;
      expect(r.paths, ['OEBPS/Text/c.jpg']);
      expect(r.marked, isFalse);
    });

    test('marca pelo epub:type do section que contém a imagem', () {
      final r = _scan(
        '<section epub:type="cover"><img src="a.jpg"/></section><p>Título</p>',
      )!;
      expect(r.marked, isTrue);
    });
  });

  group('leitura do XHTML', () {
    test('imagem dentro de 1.000 div é achada', () {
      final r = _scan('${'<div>' * 1000}<img src="c.jpg"/>${'</div>' * 1000}');
      expect(r?.paths, ['OEBPS/Text/c.jpg']);
    });

    test('200.000 níveis não estouram a pilha', () {
      // Em AOT a pilha acaba bem antes que em JIT: aqui a profundidade passa
      // do que um percurso recursivo aguenta nos dois.
      String page(String before, String after) => _xhtml(
        '$before${'<a>' * 200000}<img src="c.jpg"/>${'</a>' * 200000}$after',
      );
      expect(scanCoverPage(page('', ''), pagePath: _page)?.paths, [
        'OEBPS/Text/c.jpg',
      ]);
      expect(scanCoverPage(page('', 'Título'), pagePath: _page), isNull);
      expect(
        _scan(
          '${'<section>' * 200000}<img src="c.jpg"/>${'</section>' * 200000}',
        )?.paths,
        ['OEBPS/Text/c.jpg'],
      );
    });

    test('a marca do section vale só dentro dele', () {
      const text = '<p>Título</p>';
      expect(
        _scan(
          '<section epub:type="cover"><section><p/></section>'
          '<img src="a.jpg"/></section>$text',
        )?.marked,
        isTrue,
      );
      expect(
        _scan(
          '<section epub:type="cover"><p/></section><img src="a.jpg"/>$text',
        ),
        isNull,
      );
    });

    test('espaço antes da declaração, com e sem prefixo na imagem', () {
      String page(String img) =>
          ' \r\n<?xml version="1.0"?>\r\n'
          '<html xmlns:h="http://www.w3.org/1999/xhtml">'
          '<body>$img</body></html>';
      for (final img in ['<img src="c.jpg"/>', '<h:img src="c.jpg"/>']) {
        expect(scanCoverPage(page(img), pagePath: _page)?.paths, [
          'OEBPS/Text/c.jpg',
        ], reason: img);
      }
    });

    test('texto só em CDATA conta como texto visível', () {
      expect(_scan('<![CDATA[Título]]><img src="a.jpg"/>'), isNull);
      expect(_scan('<![CDATA[ \n ]]><img src="a.jpg"/>'), isNotNull);
    });

    test('comentário e instrução antes da imagem não contam como texto', () {
      final r = _scan('<!-- Título --><?pi Título?><img src="a.jpg"/>');
      expect(r?.paths, ['OEBPS/Text/a.jpg']);
    });

    test('atributo repetido: vale o primeiro', () {
      const text = '<p>Título</p>';
      expect(_scan('<img alt="x" alt="Capa" src="a.jpg"/>$text'), isNull);
      final r = _scan('<img alt="Capa" alt="x" src="a.jpg" src="b.jpg"/>$text');
      expect(r?.paths, ['OEBPS/Text/a.jpg']);
      expect(r?.marked, isTrue);
    });

    test('IMG sem fechamento cai no regex, com os mesmos caminhos', () {
      final closed = _scan('<IMG SRC="x.jpg" src="My%20Cover.jpg"/>');
      final open = _scan('<IMG src="My%20Cover.jpg">');
      expect(closed?.paths, [
        'OEBPS/Text/My Cover.jpg',
        'OEBPS/Text/My%20Cover.jpg',
      ]);
      expect(open?.paths, closed?.paths);
    });

    test('elementos com prefixo só são achados no XHTML bem formado', () {
      const page =
          '<h:html xmlns:h="http://www.w3.org/1999/xhtml">'
          '<h:body><h:img src="c.jpg"/></h:body></h:html>';
      expect(scanCoverPage(page, pagePath: _page)?.paths, ['OEBPS/Text/c.jpg']);
      expect(scanCoverPage('$page<x>', pagePath: _page), isNull);
    });

    test('epub:type por outro prefixo vale pelo namespace', () {
      String page(String uri) =>
          '<html xmlns:e="$uri"><body><section e:type="cover">'
          '<img src="a.jpg"/></section><p>Título</p></body></html>';
      expect(
        scanCoverPage(
          page('http://www.idpf.org/2007/ops'),
          pagePath: _page,
        )?.marked,
        isTrue,
      );
      expect(scanCoverPage(page('urn:x'), pagePath: _page), isNull);
    });

    test('entidade HTML no caminho e no texto', () {
      final r = _scan('&nbsp;<img src="capa&ccedil;&amp;.jpg"/>');
      expect(r?.paths, ['OEBPS/Text/capaç&.jpg']);
      expect(_scan('&eacute;<img src="a.jpg"/>'), isNull);
    });
  });

  group('scanCoverPage recusa', () {
    test('imagem + texto sem marca', () {
      expect(_scan('<img src="a.jpg"/><p>Título do livro</p>'), isNull);
    });

    test('texto antes da imagem marcada', () {
      expect(_scan('<p>Título</p><img src="cover.jpg"/>'), isNull);
    });

    test('duas imagens sem marca', () {
      expect(_scan('<img src="a.jpg"/><img src="b.jpg"/>'), isNull);
    });

    test('data:, esquema remoto e ../ além da raiz', () {
      expect(_scan('<img src="data:image/png;base64,iVBORw0KGgo="/>'), isNull);
      expect(_scan('<img src="https://x/c.jpg"/>'), isNull);
      expect(_scan('<img src="//x/c.jpg"/>'), isNull);
      expect(_scan('<img src="../../../c.jpg"/>'), isNull);
    });

    test('referência à própria página (só query ou fragmento)', () {
      expect(_scan('<img src="?x"/>'), isNull);
      expect(_scan('<img src="#capa"/>'), isNull);
      expect(_scan('<img src="cover.xhtml"/>'), isNull);
      expect(
        scanCoverPage('<body><img src="?x"></body>', pagePath: _page),
        isNull,
      );
    });

    test('página sem imagem', () {
      expect(_scan('<p>Só texto</p>'), isNull);
    });
  });

  group('mayHaveImageTagBytes', () {
    bool has(String s) => mayHaveImageTagBytes(utf8.encode(s));

    test('acha img, image e object, em qualquer caixa e com prefixo', () {
      for (final s in [
        '<img src="a.jpg"/>',
        '<IMG SRC="a.jpg">',
        '<Image/>',
        '<svg:image xlink:href="a.jpg"/>',
        '<h:img/>',
        '<object data="a.png">',
        '<img\nsrc="a.jpg"/>',
        '<img>',
        '<p>texto</p><img',
        'ação <img src="ç.jpg"/>',
      ]) {
        expect(has(s), isTrue, reason: s);
      }
    });

    test('o nome da tag termina em qualquer byte fora de [A-Za-z0-9_.-]', () {
      // O regex de reserva do scanCoverPage aceita estes separadores (NBSP
      // cru, vírgula): o filtro não pode ter falso negativo contra ele.
      final page = '<html><body><img\u00A0src="capa.jpg"></body></html>';
      expect(mayHaveImageTagBytes(utf8.encode(page)), isTrue, reason: 'utf8');
      expect(mayHaveImageTagBytes(latin1.encode(page)), isTrue, reason: 'l1');
      expect(has('<body><img,src="capa.jpg"></body>'), isTrue);
      expect(has('<body><x:img,src="a.jpg"></body>'), isTrue);
      expect(has('<body><imgx,src="a.jpg"></body>'), isFalse);
      // Mesmo resultado do scanCoverPage: acha a capa nesses casos.
      expect(scanCoverPage(page, pagePath: _page), isNotNull);
    });

    test('não acha nome parecido, texto nem tag escapada', () {
      for (final s in [
        '',
        '<',
        '<imgx/>',
        '<images/>',
        '<objects>',
        '<im/>',
        '<p>img image object</p>',
        '&lt;img src="a.jpg"/&gt;',
        '< img/>',
        '<x:imgx/>',
        '<p>ação</p>',
      ]) {
        expect(has(s), isFalse, reason: s);
      }
    });

    test('falso no filtro → scanCoverPage dá null (mesmo resultado)', () {
      // Páginas sem tag de imagem, inclusive malformadas (caminho do regex):
      // o filtro só pode poupar páginas que dariam null.
      for (final page in [
        _xhtml('<p>Só texto</p>'),
        _xhtml('<p>img</p><imgx src="a.jpg"/>'),
        '<body><p>malformado<imgs src="a.jpg"></body>',
        '<body><p>&lt;img src="a.jpg"&gt;</p>',
      ]) {
        expect(has(page), isFalse, reason: page);
        expect(scanCoverPage(page, pagePath: _page), isNull, reason: page);
      }
    });
  });

  group('caminhos', () {
    test('decodificado de % primeiro, depois o cru', () {
      final r = _scan('<img src="My%20Cover.jpg"/>')!;
      expect(r.paths, ['OEBPS/Text/My Cover.jpg', 'OEBPS/Text/My%20Cover.jpg']);
    });

    test('sem fragmento nem query', () {
      expect(_scan('<img src="c.jpg#x"/>')!.paths, ['OEBPS/Text/c.jpg']);
      expect(_scan('<img src="c.jpg?v=2"/>')!.paths, ['OEBPS/Text/c.jpg']);
    });
  });

  group('strict', () {
    const titlePage =
        '<section epub:type="titlepage"><img src="t.png"/></section>';

    test('titlepage sem marca → null; com id="cover" → aceita', () {
      expect(_scan(titlePage, strict: true), isNull);
      final r = _scan(
        '<section epub:type="titlepage"><img id="cover" src="t.png"/></section>',
        strict: true,
      )!;
      expect(r.paths, ['OEBPS/Text/t.png']);
      expect(r.marked, isTrue);
    });

    test('halftitlepage no body também exige marca', () {
      expect(
        scanCoverPage(
          _xhtml('<img src="t.png"/>', bodyAttrs: ' epub:type="halftitlepage"'),
          pagePath: _page,
          strict: true,
        ),
        isNull,
      );
    });

    test('sem strict, a titlepage vale', () {
      expect(_scan(titlePage)!.paths, ['OEBPS/Text/t.png']);
    });

    test('guideTitlePage com strict, sem marca → null', () {
      expect(
        _scan('<img src="t.png"/>', strict: true, guideTitlePage: true),
        isNull,
      );
      expect(_scan('<img src="t.png"/>', strict: true), isNotNull);
    });
  });

  group('malformado (fallback por regex)', () {
    test('texto antes da imagem, sem marca → null', () {
      expect(
        scanCoverPage(
          '<html><body><p>x<img src="c.jpg"></body></html>',
          pagePath: _page,
        ),
        isNull,
      );
    });

    test('imagem sozinha sem fechar → aceita', () {
      final r = scanCoverPage(
        '<html><head><title>Capa</title></head>'
        '<body><p>&nbsp;<img src="../Images/c%201.jpg"></body></html>',
        pagePath: _page,
      )!;
      expect(r.paths, ['OEBPS/Images/c 1.jpg', 'OEBPS/Images/c%201.jpg']);
    });

    test('imagem marcada antes do texto → aceita', () {
      final r = scanCoverPage(
        "<body><div><img alt='Capa' src='a.jpg'><br><p>Título</body>",
        pagePath: _page,
      )!;
      expect(r.marked, isTrue);
    });

    test('comentário sem fechar engole o resto, como no HTML', () {
      expect(
        scanCoverPage(
          '<body><img src="a.jpg"><!-- nota <p>Título</p>',
          pagePath: _page,
        ),
        isNotNull,
      );
      expect(
        scanCoverPage(
          '<body><!-- nota <img src="a.jpg"></body>',
          pagePath: _page,
        ),
        isNull,
      );
    });

    test('script autofechado antes da imagem não engole o resto', () {
      final r = scanCoverPage(
        '<body><script src="a.js"/><img src="c.jpg"></body>',
        pagePath: _page,
      );
      expect(r?.paths.first, 'OEBPS/Text/c.jpg');
    });

    test('svg com title autofechado antes da imagem → capa encontrada', () {
      final r = scanCoverPage(
        '<body><svg><title/><desc/>'
        '<image xlink:href="c.jpg"></image></svg><br></body>',
        pagePath: _page,
      );
      expect(r?.paths.first, 'OEBPS/Text/c.jpg');
    });

    // Cada malformação abaixo fazia o fallback varrer até o fim do texto a
    // partir de cada ocorrência (de 0,3 s a 29 s em 64 KiB); a página cabe
    // no teto de leitura do passo 5 da capa, que roda na abertura.
    const malformed = {
      'comentário sem fechar': '<p>a<!-- b ',
      'script sem fechar': '<p>a<script>b ',
      'script sem >': '<p>a<script b ',
      'section sem >': '<section a ',
      'img sem >': '<p>a<img b ',
      'aspas duplas sem fechar': '<img a="b ',
      'aspas simples sem fechar': "<img a='b c=\"d ",
    };
    for (final entry in malformed.entries) {
      test('malformado (${entry.key}) em tempo linear, 128 KiB e 1 MiB', () {
        final unit = entry.value;
        final pages = {
          for (final kib in const [128, 1024])
            kib: '<html><body>${unit * (kib * 1024 ~/ unit.length)}',
        };
        expectScalesLinearly(
          (kib) => scanCoverPage(pages[kib]!, pagePath: _page),
          small: 128,
          big: 1024,
          floor: _floor,
        );
      });
    }

    test('malformado (body sem >) em tempo linear, 128 KiB e 1 MiB', () {
      final pages = {
        for (final kib in const [128, 1024])
          kib: '<html>${'<body a ' * (kib * 1024 ~/ 8)}',
      };
      expectScalesLinearly(
        (kib) => scanCoverPage(pages[kib]!, pagePath: _page),
        small: 128,
        big: 1024,
        floor: _floor,
      );
    });

    test('nome de tag e de atributo de 128 KiB e 1 MiB em tempo linear', () {
      final names = {128: 'a' * (128 * 1024), 1024: 'a' * (1024 * 1024)};
      expectScalesLinearly(
        (kib) => scanCoverPage('<body><img ${names[kib]}>', pagePath: _page),
        small: 128,
        big: 1024,
        floor: _floor,
      );
      expectScalesLinearly(
        (kib) => scanCoverPage('<body><a${names[kib]} x', pagePath: _page),
        small: 128,
        big: 1024,
        floor: _floor,
      );
    });
  });
}

/// Piso das guardas de tempo deste arquivo. A razão é entre 128 KiB e
/// 1 MiB, acima do teto de leitura da página de capa (64 KiB), só para a
/// medida: assim t(128 KiB) fica na ordem do piso de 20 ms; com 8 e 64 KiB
/// o piso padrão de 100 ms dominava o limite e um quadrático de ~100 ms
/// passava.
const Duration _floor = Duration(milliseconds: 20);
