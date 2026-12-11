import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';

EpubContributor _c(String name, {List<String> roles = const [], int? seq}) =>
    EpubContributor(name: name, rawRoles: roles, displaySeq: seq);

EpubMetaEntry _m(
  String property,
  String value, {
  EpubMetaKind kind = EpubMetaKind.property,
  String? refines,
}) => EpubMetaEntry(
  kind: kind,
  property: property,
  value: value,
  refines: refines,
);

void main() {
  test('padrões: listas vazias e escalares nulos', () {
    final m = EpubMetadata();
    expect(m.titles, isEmpty);
    expect(m.authors, isEmpty);
    expect(m.languages, isEmpty);
    expect(m.collections, isEmpty);
    expect(m.title, isNull);
    expect(m.language, isNull);
    expect(m.date, isNull);
    expect(m.series, isNull);
    expect(m.isbn, isNull);
    expect(m.descriptionText, isNull);
  });

  group('ordem', () {
    test('títulos: main, depois display-seq, depois a ordem recebida', () {
      final m = EpubMetadata(
        titles: [
          EpubTitle(text: 'sem seq'),
          EpubTitle(text: 'seq 2', displaySeq: 2),
          EpubTitle(text: 'principal', rawType: 'main', displaySeq: 9),
          EpubTitle(text: 'seq 1', displaySeq: 1),
          EpubTitle(text: 'sem seq 2'),
        ],
      );
      expect(m.titles.map((t) => t.text), [
        'principal',
        'seq 1',
        'seq 2',
        'sem seq',
        'sem seq 2',
      ]);
    });

    test('criadores: display-seq, depois a ordem recebida; idempotente', () {
      final m = EpubMetadata(
        creators: [_c('a'), _c('b', seq: 2), _c('c', seq: 1), _c('d')],
      );
      expect(m.creators.map((c) => c.name), ['c', 'b', 'a', 'd']);
      final again = EpubMetadata(creators: m.creators, titles: m.titles);
      expect(again.creators, m.creators);
      expect(again, EpubMetadata(creators: m.creators));
    });
  });

  group('authors', () {
    test('creators com aut (ou sem papel)', () {
      final m = EpubMetadata(
        creators: [
          _c('ilustra', roles: ['ill']),
          _c('autor', roles: ['aut']),
          _c('sem papel'),
        ],
      );
      expect(m.authors.map((c) => c.name), ['autor', 'sem papel']);
      expect(m.primaryAuthor?.name, 'autor');
    });

    test('nenhum creator autor: todos os creators', () {
      final m = EpubMetadata(
        creators: [
          _c('a', roles: ['ill']),
          _c('b', roles: ['edt']),
        ],
      );
      expect(m.authors.map((c) => c.name), ['a', 'b']);
    });

    test('sem creators: contributors com aut explícito', () {
      final m = EpubMetadata(
        contributors: [
          _c('sem papel'),
          _c('autor', roles: ['aut']),
        ],
      );
      expect(m.authors.map((c) => c.name), ['autor']);
    });

    test('sem creators e sem aut: vazio', () {
      final m = EpubMetadata(
        contributors: [
          _c('compilador', roles: ['com']),
        ],
      );
      expect(m.authors, isEmpty);
      expect(m.primaryAuthor, isNull);
    });
  });

  group('date', () {
    test('publication vence', () {
      final m = EpubMetadata(
        dates: [
          EpubDate(raw: '2001'),
          EpubDate(raw: '1990', event: 'Publication'),
        ],
      );
      expect(m.date?.raw, '1990');
    });

    test('sem publication: a primeira sem evento', () {
      final m = EpubMetadata(
        dates: [
          EpubDate(raw: '2001', event: 'creation'),
          EpubDate(raw: '2002'),
        ],
      );
      expect(m.date?.raw, '2002');
    });

    test('só eventos: a primeira que não é modification/conversion', () {
      final m = EpubMetadata(
        dates: [
          EpubDate(raw: '2003', event: 'modification'),
          EpubDate(raw: '2004', event: 'creation'),
        ],
      );
      expect(m.date?.raw, '2004');
    });

    test('só modification e conversion: nulo', () {
      final m = EpubMetadata(
        dates: [
          EpubDate(raw: '2003', event: 'modification'),
          EpubDate(raw: '2004', event: 'CONVERSION'),
        ],
      );
      expect(m.date, isNull);
    });
  });

  test('isbn: o primeiro ISBN válido, normalizado', () {
    final m = EpubMetadata(
      identifiers: [
        EpubIdentifier(value: 'urn:uuid:12345678-1234-1234-1234-123456789abc'),
        EpubIdentifier(value: '9788535902772', rawScheme: 'ISBN'),
        EpubIdentifier(value: '978-85-359-0277-8', rawScheme: 'ISBN'),
        EpubIdentifier(value: '0-306-40615-2', rawScheme: 'ISBN'),
      ],
    );
    expect(m.isbn, '9788535902778');
  });

  test('languages e language vêm dos crus', () {
    final m = EpubMetadata(
      rawLanguages: ['Português', 'por', 'pt'],
      packageLanguage: 'en',
    );
    expect(m.languages, ['pt']);
    expect(m.language, 'pt');
    expect(
      EpubMetadata(rawLanguages: ['xx_YY'], packageLanguage: 'en').language,
      'en',
    );
  });

  test('series e collections vêm de rawSeries', () {
    final m = EpubMetadata(
      rawSeries: const [
        EpubRawSeries(
          source: EpubSeriesSource.epub3,
          name: 'Box',
          rawType: 'set',
        ),
        EpubRawSeries(
          source: EpubSeriesSource.calibre,
          name: 'Saga',
          rawPosition: '1.0',
        ),
      ],
    );
    expect(m.collections, hasLength(2));
    expect(m.series?.name, 'Saga');
    expect(m.series?.positionLabel, '1');
  });

  group('metaValues', () {
    final m = EpubMetadata(
      meta: [
        _m('k', 'refinador', refines: 'x'),
        _m('k', 'link', kind: EpubMetaKind.link),
        _m('k', 'a'),
        _m('k', 'b', kind: EpubMetaKind.name),
        _m('k', 'c', kind: EpubMetaKind.dublinCore),
        _m('outra', 'z'),
      ],
    );

    test('só não refinadores e não link, na ordem', () {
      expect(m.metaValues('k'), ['a', 'b', 'c']);
      expect(m.metaValue('k'), 'a');
      expect(m.metaValue('nada'), isNull);
    });
  });

  test('sortTitle: file-as do main, senão calibre:title_sort', () {
    expect(
      EpubMetadata(
        titles: [EpubTitle(text: 'O Livro', rawType: 'main', fileAs: 'Livro')],
        meta: [_m('calibre:title_sort', 'X', kind: EpubMetaKind.name)],
      ).sortTitle,
      'Livro',
    );
    expect(
      EpubMetadata(
        titles: [EpubTitle(text: 'O Livro')],
        meta: [_m('calibre:title_sort', 'X', kind: EpubMetaKind.name)],
      ).sortTitle,
      'X',
    );
  });

  test('descriptionText calculado do description', () {
    expect(
      EpubMetadata(description: '<p>Um.</p><p>Dois.</p>').descriptionText,
      'Um.\n\nDois.',
    );
  });

  group('igualdade', () {
    EpubMetadata build({String publisher = 'Ed'}) => EpubMetadata(
      titles: [EpubTitle(text: 'T')],
      creators: [
        _c('A', roles: ['aut']),
      ],
      rawLanguages: ['pt-BR'],
      publishers: [publisher],
      dates: [EpubDate(raw: '2020')],
      meta: [_m('k', 'v')],
    );

    test('mesmos crus: iguais e mesmo hashCode', () {
      expect(build(), build());
      expect(build().hashCode, build().hashCode);
    });

    test('um campo diferente: desiguais', () {
      expect(build(), isNot(build(publisher: 'Outra')));
    });
  });

  test('listas não modificáveis', () {
    final m = EpubMetadata(titles: [EpubTitle(text: 'T')]);
    expect(() => m.titles.add(EpubTitle(text: 'x')), throwsUnsupportedError);
    expect(() => m.meta.add(_m('a', 'b')), throwsUnsupportedError);
    expect(() => m.languages.add('x'), throwsUnsupportedError);
    expect(() => m.collections.clear(), throwsUnsupportedError);
  });

  group('releaseIdentifier', () {
    test('espaços nas pontas saem', () {
      final m = EpubMetadata(
        uniqueIdentifier: ' id ',
        modified: EpubDate(raw: ' 2024-01-01T00:00:00Z '),
      );
      expect(m.releaseIdentifier, 'id@2024-01-01T00:00:00Z');
    });

    test('falta uid, falta modified ou raw em branco: null', () {
      final d = EpubDate(raw: '2024-01-01T00:00:00Z');
      expect(EpubMetadata(modified: d).releaseIdentifier, isNull);
      expect(EpubMetadata(uniqueIdentifier: 'id').releaseIdentifier, isNull);
      expect(
        EpubMetadata(
          uniqueIdentifier: 'id',
          modified: EpubDate(raw: '  '),
        ).releaseIdentifier,
        isNull,
      );
      expect(
        EpubMetadata(uniqueIdentifier: ' ', modified: d).releaseIdentifier,
        isNull,
      );
    });

    test('não entra no == nem no JSON', () {
      final m = EpubMetadata(
        uniqueIdentifier: 'id',
        modified: EpubDate(raw: '2024'),
      );
      expect(m.toJson().containsKey('releaseIdentifier'), isFalse);
      expect(EpubMetadata.fromJson(m.toJson()), m);
    });
  });
}
