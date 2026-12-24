import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';
import 'package:galley/src/features/container/data/parsers/nav_parser.dart';
import 'package:galley/src/features/container/domain/models/navigation.dart';

const _head =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops"><body>';
const _tail = '</body></html>';

EpubNavigation? _parse(String body, CollectingDiagnosticSink sink) =>
    parseNavDocument(
      '$_head$body$_tail',
      navPath: 'OEBPS/nav/nav.xhtml',
      sink: sink,
    );

void main() {
  test('toc aninhado em 3 níveis com href resolvido', () {
    final sink = CollectingDiagnosticSink();
    final nav = _parse(
      '<nav epub:type="toc"><ol>'
      '<li><a href="../Text/c%201.xhtml#x">Um</a><ol>'
      '<li><a href="../Text/c2.xhtml">Dois</a><ol>'
      '<li><a href="../Text/c3.xhtml">Três</a></li></ol></li></ol></li>'
      '<li><a href="../Text/c4.xhtml">Quatro</a></li>'
      '</ol></nav>',
      sink,
    )!;
    expect(nav.toc, hasLength(2));
    expect(nav.toc[0].label, 'Um');
    expect(nav.toc[0].path, 'OEBPS/Text/c 1.xhtml');
    expect(nav.toc[0].fragment, 'x');
    expect(nav.toc[0].children[0].children[0].label, 'Três');
    expect(nav.toc[0].children[0].children[0].path, 'OEBPS/Text/c3.xhtml');
    expect(nav.pageList, isEmpty);
    expect(sink.diagnostics, isEmpty);
  });

  test('&nbsp; e espaços colapsados no rótulo', () {
    final nav = _parse(
      '<nav epub:type="toc"><ol><li><a href="a.xhtml">  Capítulo&nbsp;1 \n'
      '  fim </a></li></ol></nav>',
      CollectingDiagnosticSink(),
    )!;
    expect(nav.toc.single.label, 'Capítulo 1 fim');
  });

  test('span sem link mantém filhos e path nulo', () {
    final nav = _parse(
      '<nav epub:type="toc"><ol><li><span>Parte I</span><ol>'
      '<li><a href="a.xhtml">A</a></li></ol></li></ol></nav>',
      CollectingDiagnosticSink(),
    )!;
    expect(nav.toc.single.label, 'Parte I');
    expect(nav.toc.single.path, isNull);
    expect(nav.toc.single.children.single.path, 'OEBPS/nav/a.xhtml');
  });

  test('href externo gera path nulo; rótulo vazio usa title', () {
    final nav = _parse(
      '<nav epub:type="toc"><ol>'
      '<li><a href="http://x.org/a">Ext</a></li>'
      '<li><a href="a.xhtml" title="Do título"></a></li>'
      '<li><a href="b.xhtml"></a></li>'
      '<li><span></span></li>'
      '</ol></nav>',
      CollectingDiagnosticSink(),
    )!;
    expect(nav.toc, hasLength(3));
    expect(nav.toc[0].path, isNull);
    expect(nav.toc[1].label, 'Do título');
    expect(nav.toc[2].label, '');
  });

  test('page-list e landmarks com type', () {
    final nav = _parse(
      '<nav epub:type="page-list"><ol>'
      '<li><a href="a.xhtml#p1">1</a></li></ol></nav>'
      '<nav epub:type="landmarks"><ol>'
      '<li><a epub:type="bodymatter x" href="a.xhtml">Início</a></li>'
      '</ol></nav>',
      CollectingDiagnosticSink(),
    )!;
    expect(nav.pageList.single.fragment, 'p1');
    expect(nav.landmarks.single.type, 'bodymatter');
    expect(nav.landmarks.single.label, 'Início');
  });

  test('aceita epub:type com vários tokens, role e sem namespace', () {
    final nav = parseNavDocument(
      '<html><body>'
      '<nav epub:type="foo toc"><ol><li><a href="a.xhtml">A</a></li></ol></nav>'
      '<nav role="doc-pagelist"><ol><li><a href="a.xhtml">1</a></li></ol></nav>'
      '</body></html>',
      navPath: 'nav.xhtml',
      sink: CollectingDiagnosticSink(),
    )!;
    expect(nav.toc.single.label, 'A');
    expect(nav.pageList, hasLength(1));
  });

  test('nav inválido devolve null e nav.invalid', () {
    final sink = CollectingDiagnosticSink();
    expect(
      parseNavDocument('<html><body>', navPath: 'n.xhtml', sink: sink),
      isNull,
    );
    expect(sink.diagnostics.single.code, DiagnosticCodes.navInvalid);
  });

  group('XML malformado: modo tolerante', () {
    void expectRecovered(CollectingDiagnosticSink sink, String location) {
      final d = sink.diagnostics.single;
      expect(d.code, DiagnosticCodes.recovered);
      expect(d.severity, DiagnosticSeverity.warning);
      expect(d.location, location);
    }

    test('li sem fechamento, vazios do HTML e href sem aspas', () {
      final sink = CollectingDiagnosticSink();
      final nav = parseNavDocument(
        '<html xmlns="http://www.w3.org/1999/xhtml" '
        'xmlns:epub="http://www.idpf.org/2007/ops">\n'
        '<head><meta charset="utf-8"><title>Nav</title></head>\n'
        '<body><nav epub:type="toc"><ol>\n'
        '<li><a href="a.xhtml">Cap<br>1</a>\n'
        '<li><a href=b.xhtml>Cap 2</a>\n'
        '</ol></nav></body></html>',
        navPath: 'OEBPS/nav.xhtml',
        sink: sink,
      );
      expect(nav, isNotNull);
      expect(nav!.toc.map((p) => '${p.label}|${p.path}'), [
        'Cap1|OEBPS/a.xhtml',
        'Cap 2|OEBPS/b.xhtml',
      ]);
      expect(nav.toc.first.children, isEmpty);
      expectRecovered(sink, 'OEBPS/nav.xhtml:2');
    });

    test('recuperado sem nav de toc → null e nav.invalid', () {
      final sink = CollectingDiagnosticSink();
      expect(
        parseNavDocument(
          '<html><body><p>x</body></html>',
          navPath: 'n.xhtml',
          sink: sink,
        ),
        isNull,
      );
      expect(sink.diagnostics.single.code, DiagnosticCodes.navInvalid);
    });
  });

  test('aninhamento patológico não estoura a pilha', () {
    final sink = CollectingDiagnosticSink();
    final open = '<li><a href="a.xhtml">x</a><ol>' * 200;
    final close = '</ol></li>' * 200;
    final nav = _parse('<nav epub:type="toc"><ol>$open$close</ol></nav>', sink);
    expect(nav, isNotNull);
    expect(
      sink.diagnostics.map((d) => d.code),
      contains(DiagnosticCodes.navTooDeep),
    );
  });

  group('atributo hidden (EPUB 3.3 §7.5)', () {
    // A entrada continua na lista: pela spec, `hidden` não muda a interface
    // de navegação do sistema de leitura; só marca o que não se mostra no
    // fluxo do conteúdo. O app decide se filtra por `NavPoint.hidden`.
    test('li hidden marca a entrada e os filhos', () {
      final nav = _parse(
        '<nav epub:type="toc"><ol>'
        '<li><a href="a.xhtml">A</a></li>'
        '<li hidden=""><a href="b.xhtml">B</a><ol>'
        '<li><a href="b.xhtml#1">B.1</a></li></ol></li>'
        '</ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      expect(nav.toc.map((p) => '${p.label}:${p.hidden}'), [
        'A:false',
        'B:true',
      ]);
      expect(nav.toc[1].children.single.hidden, isTrue);
    });

    test('ol hidden aninhado marca o ramo, não o pai', () {
      final nav = _parse(
        '<nav epub:type="toc"><ol>'
        '<li><a href="c1.xhtml">Cap 1</a><ol>'
        '<li><a href="c1.xhtml#s1">1.1</a><ol hidden="hidden">'
        '<li><a href="c1.xhtml#s11">1.1.1</a></li></ol></li></ol></li>'
        '</ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      final c1 = nav.toc.single;
      expect(c1.hidden, isFalse);
      expect(c1.children.single.hidden, isFalse);
      expect(c1.children.single.children.single.hidden, isTrue);
    });

    test('hidden só no a/span marca a entrada, não os filhos', () {
      final nav = _parse(
        '<nav epub:type="toc"><ol>'
        '<li><span hidden="">Parte</span><ol>'
        '<li><a href="a.xhtml">A</a></li></ol></li>'
        '<li><a hidden="" href="b.xhtml">B</a></li>'
        '</ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      expect(nav.toc[0].hidden, isTrue);
      expect(nav.toc[0].children.single.hidden, isFalse);
      expect(nav.toc[1].hidden, isTrue);
    });

    test('hidden no ol raiz vale como no nav: não marca', () {
      final nav = _parse(
        '<nav epub:type="toc"><ol hidden="">'
        '<li><a href="a.xhtml">A</a><ol hidden="">'
        '<li><a href="a.xhtml#1">A.1</a></li></ol></li></ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      expect(nav.toc.single.hidden, isFalse);
      expect(nav.toc.single.children.single.hidden, isTrue);
    });

    test('hidden no próprio nav não marca as entradas', () {
      final nav = _parse(
        '<nav epub:type="toc" hidden=""><ol>'
        '<li><a href="a.xhtml">A</a></li></ol></nav>'
        '<nav epub:type="page-list" hidden="hidden"><ol>'
        '<li><a href="a.xhtml#p1">1</a></li></ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      expect(nav.toc.single.hidden, isFalse);
      expect(nav.pageList.single.hidden, isFalse);
    });

    test('<li hidden> sem valor (HTML) pelo modo tolerante', () {
      final nav = parseNavDocument(
        '<html><body><nav epub:type="toc"><ol>'
        '<li><a href="a.xhtml">A</a>'
        '<li hidden><a href="b.xhtml">B</a>'
        '</ol></nav></body></html>',
        navPath: 'nav.xhtml',
        sink: CollectingDiagnosticSink(),
      )!;
      expect(nav.toc.map((p) => '${p.label}:${p.hidden}'), [
        'A:false',
        'B:true',
      ]);
    });

    test('sem hidden: false (regressão)', () {
      final nav = _parse(
        '<nav epub:type="toc"><ol><li><a href="a.xhtml">A</a><ol>'
        '<li><a href="b.xhtml">B</a></li></ol></li></ol></nav>',
        CollectingDiagnosticSink(),
      )!;
      expect(nav.toc.single.hidden, isFalse);
      expect(nav.toc.single.children.single.hidden, isFalse);
    });
  });

  test('EpubNavigation.empty', () {
    expect(EpubNavigation.empty.toc, isEmpty);
    expect(EpubNavigation.empty.pageList, isEmpty);
    expect(EpubNavigation.empty.landmarks, isEmpty);
  });

  group('prefixos', () {
    EpubNavigation parse(String xml, CollectingDiagnosticSink sink) =>
        parseNavDocument(xml, navPath: 'nav.xhtml', sink: sink)!;

    test('nav todo com prefixo e epub ligado a outro URI', () {
      final sink = CollectingDiagnosticSink();
      final nav = parse(
        '<h:nav xmlns:h="http://www.w3.org/1999/xhtml" '
        'xmlns:epub="http://outro/" epub:type="toc"><h:ol><h:li>'
        '<h:a href="a.xhtml">A</h:a></h:li></h:ol></h:nav>',
        sink,
      );
      expect(nav.toc.single.label, 'A');
      expect(nav.toc.single.path, 'a.xhtml');
      expect(sink.diagnostics, isEmpty);
    });

    test('outro prefixo ligado ao namespace do EPUB vale como epub', () {
      final nav = parse(
        '<html xmlns:ops="http://www.idpf.org/2007/ops" xmlns:z="http://z/">'
        '<nav z:type="landmarks" ops:type="toc"><ol><li>'
        '<a ops:type="bodymatter" href="a">A</a></li></ol></nav></html>',
        CollectingDiagnosticSink(),
      );
      expect(nav.toc.single.type, 'bodymatter');
      expect(nav.landmarks, isEmpty);
    });

    test('type sem prefixo herda o namespace padrão', () {
      final nav = parse(
        '<nav xmlns="http://www.idpf.org/2007/ops" type="toc"><ol><li>'
        '<a href="a">A</a></li></ol></nav>',
        CollectingDiagnosticSink(),
      );
      expect(nav.toc.single.label, 'A');
    });

    test('hidden com prefixo não esconde', () {
      final nav = parse(
        '<nav xmlns:epub="e" xmlns:x="x" epub:type="toc"><ol>'
        '<li x:hidden=""><a href="a">A</a></li>'
        '<li hidden=""><a href="b">B</a></li></ol></nav>',
        CollectingDiagnosticSink(),
      );
      expect(nav.toc.map((p) => p.hidden), [false, true]);
    });
  });

  test('XML malformado: <br> sem fechamento não engole o link', () {
    final sink = CollectingDiagnosticSink();
    final nav = parseNavDocument(
      '<nav xmlns:epub="e" epub:type="toc"><ol>'
      '<li><br><a href="a">A</a></li></ol></nav>',
      navPath: 'nav.xhtml',
      sink: sink,
    )!;
    expect(nav.toc.single.label, 'A');
    expect(nav.toc.single.path, 'a');
    expect(sink.diagnostics.single.code, DiagnosticCodes.recovered);
  });

  test('espaço é o do HTML: nem NBSP, nem tabulação vertical', () {
    expect(collapseNavText('a\u00A0 \fb'), 'a\u00A0 b');
    expect(collapseNavText('a\v\vb \u2003 c'), 'a\v\vb \u2003 c');
    expect(collapseNavText('\uFEFF \t'), '');
    EpubNavigation read(String type) => parseNavDocument(
      '<nav xmlns:epub="e" epub:type="$type"><ol><li><a href="a">A</a></li>'
      '</ol></nav>',
      navPath: 'n.xhtml',
      sink: CollectingDiagnosticSink(),
    )!;
    expect(read('x\f\ttoc').toc, hasLength(1));
    expect(read('toc\vx').toc, isEmpty);
    expect(read('toc\u00A0x').toc, isEmpty);
  });
}
