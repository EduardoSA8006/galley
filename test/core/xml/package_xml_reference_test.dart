// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/xml/linear_html5_entities.dart';
import 'package:galley/src/features/container/data/zip/byte_source.dart';
import 'package:galley/src/features/container/data/zip/zip_archive.dart';
import 'package:xml/xml.dart';

import '../../support/xml_cases.dart';
import '../../support/xml_oracle.dart';
import '../../support/xml_samples.dart';

// O comportamento do `package:xml` 6.6.1 que o leitor próprio tem de
// reproduzir, peculiaridades incluídas. Nada aqui testa o `lib/`: se um caso
// mudar, foi o `package:xml` que mudou.

XmlElement _root(String xml) =>
    XmlDocument.parse(xml, entityMapping: linearHtml5Entities).rootElement;

String _case(String name) => xmlCases.singleWhere((c) => c.$1 == name).$2;

void main() {
  group('casos', () {
    for (final (name, xml, error) in xmlCases) {
      test(name, () {
        final outcome = packageOutcome(xml);
        expect(outcome.accepted, error == null);
        expect(outcome.offset, error == -1 ? isNull : error);
        expect(outcome.line, outcome.offset == null ? isNull : isPositive);
      });
    }
  });

  test(r'linha e coluna: \r sozinho e \r\n contam uma quebra', () {
    for (final (name, line, column) in [
      ('fechamento trocado', 3, 1),
      ('fechamento trocado com CR', 3, 1),
      ('fechamento trocado com CR CR', 3, 4),
    ]) {
      final outcome = packageOutcome(_case(name));
      expect((outcome.line, outcome.column), (line, column), reason: name);
    }
  });

  test('innerXml do 6.6.1', () {
    expect(
      _root(_case('innerXml')).innerXml,
      '<i></i><br/><b x=\'"q"\' y="&#xD;&#xA;&#x9;\'&lt;">]]&gt;\u0085&#x7;'
      '&amp;</b><?p z ?><?q?><!--c--><![CDATA[<]]>',
    );
  });

  test('innerXml: entidades, controles e CRLF', () {
    for (final (name, inner) in [
      ('CRLF no texto', 'x\r\ny'),
      (
        'entidade e CRLF em CDATA, comentário e PI ficam literais',
        '<![CDATA[&amp;\r\n]]><!--&amp;--><?p &amp;?>',
      ),
      (
        'entidades e controles nos dois tipos de aspas',
        '<a b="&quot;&amp;&#x7F;&#xB;" c=\'"&apos;\'>&#x7F;&#xB;</a>',
      ),
    ]) {
      expect(_root(_case(name)).innerXml, inner, reason: name);
    }
  });

  test('namespace herdado por atributo sem prefixo; xml: dá null', () {
    final attributes = _root('<a xmlns="u" b="1" xml:lang="x"/>').attributes;
    expect(attributes.map((e) => e.name.namespaceUri), ['u', 'u', null]);
  });

  test('a árvore canônica distingue o que o diferencial compara', () {
    // Pares que diferem num só aspecto; se a forma canônica perdesse um deles,
    // o diferencial aceitaria a troca em silêncio.
    for (final (a, b) in [
      ('<a><b/><c/></a>', '<a><b><c/></b></a>'),
      ('<a>x</a>', '<a><![CDATA[x]]></a>'),
      ('<a><b/></a>', '<a><b></b></a>'),
      ('<a><b c="1"/></a>', "<a><b c='1'/></a>"),
      ('<a b="1"/>', '<a b="2"/>'),
      ('<a xmlns="u"/>', '<a xmlns="v"/>'),
      ('<a><!--x--></a>', '<a><!--y--></a>'),
      ('<a/>x', '<a/>y'),
    ]) {
      expect(packageOutcome(a), isNot(packageOutcome(b)), reason: '$a × $b');
    }
  });

  test('o fuzz gera aceitos e recusados e é reproduzível', () {
    final all = [
      for (final (i, s) in xmlSamples().values.indexed)
        ...mutateXml(s, seed: i, count: 40),
    ];
    final ok = all.where((x) => packageOutcome(x).accepted).length;
    expect(ok, inInclusiveRange(all.length * 0.1, all.length * 0.9));
    expect(
      mutateXml('<a b="1"/>', seed: 7, count: 5).toList(),
      mutateXml('<a b="1"/>', seed: 7, count: 5).toList(),
    );
    expect(
      mutateXml('<a b="1"/>', seed: 7, count: 5).toList(),
      isNot(mutateXml('<a b="1"/>', seed: 8, count: 5).toList()),
    );
  });

  test('as amostras são aceitas e saem do zip como pelo ZipArchive', () async {
    final samples = xmlSamples();
    for (final MapEntry(key: name, value: xml) in samples.entries) {
      expect(packageOutcome(xml).accepted, isTrue, reason: name);
    }
    final bytes = File('example/assets/sample.epub').readAsBytesSync();
    final sync = SyncZip(bytes);
    final archive = await ZipArchive.open(MemoryByteSource(bytes));
    expect(sync.names, archive.entries.map((e) => e.name));
    for (final e in archive.entries) {
      expect(sync.read(e.name), await archive.read(e), reason: e.name);
    }
  });

  group(
    'corpus real',
    skip: hasCorpus ? false : 'sem GALLEY_PUBLIC_CORPUS',
    () {
      test('cada arquivo é aceito ou recusado, sem outra exceção', () {
        var total = 0;
        var rejected = 0;
        for (final (name, xml) in corpusSamples()) {
          total++;
          try {
            if (!packageOutcome(xml).accepted) rejected++;
          } on Object catch (e) {
            fail('$name: ${e.runtimeType}');
          }
        }
        print('corpus real: $total arquivos, $rejected recusados');
        expect(total, isPositive);
      });
    },
  );
}
