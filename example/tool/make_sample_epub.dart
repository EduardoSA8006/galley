// Gera `assets/sample.epub`, um EPUB pequeno de autoria própria (PT-BR).
//
// Uso (a partir de `example/`): `dart run tool/make_sample_epub.dart`
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'sample_map.dart';

const _chapters = <(String, String)>[
  (
    'Primeiro capítulo',
    'Era uma vez uma biblioteca que cabia dentro de um bolso.',
  ),
  ('Segundo capítulo', 'A tipografia faz o texto respirar.'),
  ('Terceiro capítulo', 'Fim da amostra, mas não do assunto.'),
];

const _sentences = <String>[
  'Cada página chegava ao leitor sem navegador nenhum no caminho, apenas texto, '
      'imagem e a paciência de quem lê.',
  'Margens, entrelinhas e quebras de linha decidem se a leitura flui ou '
      'tropeça, e por isso o motor mede cada parágrafo antes de pintá-lo.',
  'O leitor virou a página devagar, sentindo o peso das palavras que ainda '
      'faltavam, e percebeu que a tarde já ia longe da janela.',
  'Há livros que se leem de uma vez e livros que se leem aos poucos; este '
      'existe apenas para exercitar o Galley em todos os modos.',
];

/// Parágrafos deterministas de um capítulo (texto suficiente para várias
/// páginas, para exercitar a virada de página e a rolagem).
String _paragraphs(int chapter, int section) {
  final out = StringBuffer();
  for (var p = 0; p < 6; p++) {
    final text = StringBuffer();
    for (var s = 0; s < 3; s++) {
      text.write(
        '${_sentences[(chapter + section + p + s) % _sentences.length]} ',
      );
    }
    out.write('<p>${text.toString().trim()}</p>');
  }
  return out.toString();
}

void main() {
  final zip = _Zip()
    ..add('mimetype', utf8.encode('application/epub+zip'))
    ..add('META-INF/container.xml', utf8.encode(_container))
    ..add('OEBPS/content.opf', utf8.encode(_opf()))
    ..add('OEBPS/nav.xhtml', utf8.encode(_nav()));
  for (var i = 0; i < _chapters.length; i++) {
    zip.add('OEBPS/cap${i + 1}.xhtml', utf8.encode(_chapter(i)));
  }
  zip.add('OEBPS/mapa.png', sampleMapPng());
  File('assets/sample.epub')
    ..createSync(recursive: true)
    ..writeAsBytesSync(zip.build());
  stdout.writeln('assets/sample.epub gerado.');
}

const _container =
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<container version="1.0" '
    'xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" '
    'media-type="application/oebps-package+xml"/></rootfiles></container>';

String _opf() {
  final manifest = StringBuffer(
    '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" '
    'properties="nav"/>'
    '<item id="mapa" href="mapa.png" media-type="image/png"/>',
  );
  final spine = StringBuffer();
  for (var i = 1; i <= _chapters.length; i++) {
    manifest.write(
      '<item id="c$i" href="cap$i.xhtml" media-type="application/xhtml+xml"/>',
    );
    spine.write('<itemref idref="c$i"/>');
  }
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
      'unique-identifier="bookid"><metadata '
      'xmlns:dc="http://purl.org/dc/elements/1.1/">'
      '<dc:identifier id="bookid">urn:uuid:6f1d2c3a-0000-4000-8000-00000000a001'
      '</dc:identifier><dc:title>Livro de Exemplo do Galley</dc:title>'
      '<dc:language>pt-BR</dc:language>'
      '<meta property="dcterms:modified">2026-11-24T00:00:00Z</meta>'
      '</metadata><manifest>$manifest</manifest>'
      '<spine>$spine</spine></package>';
}

String _nav() {
  final items = StringBuffer();
  for (var i = 0; i < _chapters.length; i++) {
    items.write(
      '<li><a href="cap${i + 1}.xhtml">${_chapters[i].$1}</a><ol>'
      '<li><a href="cap${i + 1}.xhtml#s1">Seção ${i + 1}.1</a></li>'
      '<li><a href="cap${i + 1}.xhtml#s2">Seção ${i + 1}.2</a></li>'
      '</ol></li>',
    );
  }
  return _xhtml(
    'Sumário',
    '<nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc">'
        '<ol>$items</ol></nav>',
  );
}

/// O segundo capítulo traz um mapa cheio de detalhes, para experimentar o
/// toque duplo que abre a imagem em tela cheia.
String _figure(int i) => i == 1
    ? '<figure style="margin:1em 0;text-align:center">'
          '<img src="mapa.png" style="display:block;margin:0 auto;max-width:100%;'
          'max-height:20em" '
          'alt="Mapa da Ilha Galley, com curvas de nível e nomes de lugares"/>'
          '<figcaption>Mapa da Ilha Galley. Toque duas vezes para '
          'ampliar.</figcaption></figure>'
    : '';

/// O terceiro capítulo traz uma tabela larga demais para a página, com uma
/// nota e um link, para experimentar o toque duplo que a abre em tela cheia.
String _table(int i) {
  if (i != 2) return '';
  const cell = 'style="border:1px solid;padding:0.4em;text-align:start"';
  String row(String tag, List<String> cells) =>
      '<tr>${[for (final c in cells) '<$tag $cell>$c</$tag>'].join()}</tr>';
  return '<table style="border-collapse:collapse;margin:1em 0">'
      '<caption>Modos de leitura. Toque duas vezes para ampliar.</caption>'
      '${row('th', const [
        'Modo', 'O que aparece', 'Como avançar', 'Onde fica melhor', 'O que muda', //
      ])}'
      '${row('td', const ['Página única<sup><a epub:type="noteref" href="#n2">2</a></sup>', 'Uma página inteira por vez', 'Arrastar para o lado ou tocar na borda', 'Celular na vertical', 'Nada se mexe enquanto se lê'])}'
      '${row('td', const ['Página dupla', 'Duas páginas lado a lado, como num livro aberto', 'Arrastar para o lado ou tocar na borda', 'Tablet na horizontal e computador', 'As linhas ficam curtas e fáceis de seguir'])}'
      '${row('td', const ['Rolagem', 'As <a href="cap2.xhtml">figuras do livro</a> inteiras, sem quebras '
          'de página', 'Arrastar para cima', 'Qualquer tela, com uma só mão', 'O texto corre sem parar'])}'
      '${row('td', const ['Leitura em voz alta', 'A frase falada, em destaque', 'Sozinha, ao fim de cada página', 'Longe da tela', 'O texto acompanha a voz'])}'
      '</table>';
}

/// Só o primeiro capítulo leva uma nota de rodapé e um link externo, para o
/// exemplo mostrar o popup de nota e o aviso de link. A do terceiro é a da
/// tabela.
String _intro(int i) => i == 0
    ? '<p>${_chapters[i].$2}'
          '<sup><a epub:type="noteref" id="r1" href="#n1">1</a></sup> '
          'Veja também o <a href="https://example.com/galley">site do '
          'projeto</a>.</p>'
    : '<p>${_chapters[i].$2}</p>';

String _notes(int i) => i == 0
    ? '<aside epub:type="footnote" id="n1"><p>Uma nota de rodapé: o texto '
          'que aparece no popup, com o mesmo tema do livro.</p></aside>'
    : i == 2
    ? '<aside epub:type="footnote" id="n2"><p>É o modo com que o livro '
          'abre.</p></aside>'
    : '';

String _chapter(int i) => _xhtml(
  _chapters[i].$1,
  '<h1>${_chapters[i].$1}</h1>${_intro(i)}${_figure(i)}${_table(i)}'
  '<h2 id="s1">Seção ${i + 1}.1</h2>${_paragraphs(i, 0)}'
  '<h2 id="s2">Seção ${i + 1}.2</h2>${_paragraphs(i, 1)}${_notes(i)}',
);

String _xhtml(String title, String body) =>
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml" '
    'xmlns:epub="http://www.idpf.org/2007/ops" lang="pt-BR">'
    '<head><title>$title</title></head><body>$body</body></html>';

/// Zip mínimo, sem compressão (método 0), suficiente para o exemplo.
class _Zip {
  final _entries = <(String, Uint8List, int)>[];

  void add(String name, List<int> data) {
    final bytes = Uint8List.fromList(data);
    _entries.add((name, bytes, crc32(bytes)));
  }

  Uint8List build() {
    final out = BytesBuilder();
    final central = BytesBuilder();
    for (final (name, data, crc) in _entries) {
      final nameBytes = utf8.encode(name);
      final offset = out.length;
      out
        ..add(_u32(0x04034b50))
        ..add(_u16(20))
        ..add(_u16(0x0800))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u16(0x21))
        ..add(_u32(crc))
        ..add(_u32(data.length))
        ..add(_u32(data.length))
        ..add(_u16(nameBytes.length))
        ..add(_u16(0))
        ..add(nameBytes)
        ..add(data);
      central
        ..add(_u32(0x02014b50))
        ..add(_u16(20))
        ..add(_u16(20))
        ..add(_u16(0x0800))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u16(0x21))
        ..add(_u32(crc))
        ..add(_u32(data.length))
        ..add(_u32(data.length))
        ..add(_u16(nameBytes.length))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u32(0))
        ..add(_u32(offset))
        ..add(nameBytes);
    }
    final cdOffset = out.length;
    final cd = central.takeBytes();
    out
      ..add(cd)
      ..add(_u32(0x06054b50))
      ..add(_u16(0))
      ..add(_u16(0))
      ..add(_u16(_entries.length))
      ..add(_u16(_entries.length))
      ..add(_u32(cd.length))
      ..add(_u32(cdOffset))
      ..add(_u16(0));
    return out.takeBytes();
  }
}

List<int> _u16(int v) => [v & 0xff, (v >> 8) & 0xff];
List<int> _u32(int v) => [
  v & 0xff,
  (v >> 8) & 0xff,
  (v >> 16) & 0xff,
  (v >> 24) & 0xff,
];
