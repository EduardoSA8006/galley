import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/models/epub_contributor.dart';
import 'package:galley/src/features/container/domain/models/epub_date.dart';
import 'package:galley/src/features/container/domain/models/epub_identifier.dart';
import 'package:galley/src/features/container/domain/models/epub_meta_entry.dart';
import 'package:galley/src/features/container/domain/models/epub_series.dart';
import 'package:galley/src/features/container/domain/models/epub_subject.dart';
import 'package:galley/src/features/container/domain/models/epub_title.dart';

void main() {
  group('vistas', () {
    test('EpubTitle.type vem de rawType, com trim e sem caixa', () {
      expect(
        EpubTitle(text: 'x', rawType: ' Subtitle ').type,
        EpubTitleType.subtitle,
      );
      expect(
        EpubTitle(text: 'x', rawType: 'foo').type,
        EpubTitleType.unspecified,
      );
      expect(EpubTitle(text: 'x').type, EpubTitleType.unspecified);
      expect(EpubTitle(text: 'x', rawType: 'main').type, EpubTitleType.main);
    });

    test(
      'EpubContributor.roles: trim, minúsculas, sem vazios nem repetidos',
      () {
        final c = EpubContributor(
          name: 'a',
          rawRoles: [' AUT ', 'aut', 'ill', '  '],
        );
        expect(c.roles, ['aut', 'ill']);
        expect(c.rawRoles, [' AUT ', 'aut', 'ill', '  ']);
        expect(c.isAuthor, isTrue);
      },
    );

    test('EpubContributor.isAuthor', () {
      expect(EpubContributor(name: 'a', rawRoles: ['ill']).isAuthor, isFalse);
      expect(EpubContributor(name: 'a', rawRoles: []).isAuthor, isTrue);
      expect(EpubContributor(name: 'a').isAuthor, isTrue);
    });

    test('EpubIdentifier usa identifierView', () {
      final id = EpubIdentifier(value: 'urn:isbn:9788535902778');
      expect(id.isValidIsbn, isTrue);
      expect(id.scheme, EpubIdentifierScheme.isbn);
      expect(id.normalized, '9788535902778');
      expect(EpubIdentifier(value: '9788535902772').isValidIsbn, isFalse);
    });

    test('EpubDate usa parseW3cdtf', () {
      final d = EpubDate(raw: '2001-05-03', event: ' publication ');
      expect(d.value, DateTime.utc(2001, 5, 3));
      expect(d.precision, EpubDatePrecision.day);
      expect(d.event, 'publication');
    });

    test('EpubDate sentinela ou lixo: value e precision nulos', () {
      final sentinel = EpubDate(raw: '0101-01-01T00:00:00+00:00');
      expect(sentinel.value, isNull);
      expect(sentinel.precision, isNull);
      expect(EpubDate(raw: 'ontem').value, isNull);
    });
  });

  group('imutabilidade', () {
    test('listas e mapas não são modificáveis, mesmo a partir de mutáveis', () {
      final scripts = [const EpubAlternateScript(text: 'x')];
      final title = EpubTitle(text: 't', alternateScripts: scripts);
      expect(
        () => title.alternateScripts.add(const EpubAlternateScript(text: 'y')),
        throwsUnsupportedError,
      );
      scripts.clear();
      expect(title.alternateScripts, hasLength(1));

      final roles = ['aut'];
      final c = EpubContributor(name: 'a', rawRoles: roles);
      expect(() => c.rawRoles.add('x'), throwsUnsupportedError);
      expect(() => c.roles.add('x'), throwsUnsupportedError);
      expect(
        () => c.alternateScripts.add(const EpubAlternateScript(text: 'y')),
        throwsUnsupportedError,
      );

      final attrs = {'media-type': 'text/css'};
      final m = EpubMetaEntry(
        kind: EpubMetaKind.link,
        property: 'stylesheet',
        value: 'a.css',
        attributes: attrs,
      );
      expect(() => m.attributes['a'] = 'b', throwsUnsupportedError);
      attrs.clear();
      expect(m.attributes, hasLength(1));
    });
  });

  group('== e hashCode', () {
    void sameAndDifferent<T extends Object>(T Function() make, T different) {
      final a = make();
      final b = make();
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(different));
    }

    test('EpubTitle', () {
      sameAndDifferent(
        () => EpubTitle(
          text: 't',
          rawType: 'main',
          fileAs: 'f',
          displaySeq: 1,
          lang: 'pt',
          alternateScripts: [const EpubAlternateScript(text: 'x', lang: 'ja')],
        ),
        EpubTitle(
          text: 't',
          rawType: 'main',
          fileAs: 'f',
          displaySeq: 1,
          lang: 'pt',
          alternateScripts: [const EpubAlternateScript(text: 'z', lang: 'ja')],
        ),
      );
    });

    test('EpubContributor', () {
      sameAndDifferent(
        () => EpubContributor(
          name: 'a',
          rawRoles: ['aut'],
          alternateScripts: [const EpubAlternateScript(text: 'x')],
        ),
        EpubContributor(name: 'a', rawRoles: ['aut']),
      );
      expect(
        EpubContributor(name: 'a', rawRoles: ['aut']),
        isNot(EpubContributor(name: 'a', rawRoles: [' AUT '])),
        reason: 'a igualdade usa os campos crus',
      );
    });

    test('EpubIdentifier, EpubDate, EpubSubject', () {
      sameAndDifferent(
        () => EpubIdentifier(value: 'x', id: 'i', rawScheme: 'ISBN'),
        EpubIdentifier(value: 'x', id: 'i'),
      );
      sameAndDifferent(
        () => EpubDate(raw: '2001', event: 'publication'),
        EpubDate(raw: '2001'),
      );
      sameAndDifferent(
        () => const EpubSubject(label: 'l', authority: 'a', code: 'c'),
        const EpubSubject(label: 'l', authority: 'a'),
      );
    });

    test('EpubMetaEntry', () {
      sameAndDifferent(
        () => EpubMetaEntry(
          kind: EpubMetaKind.link,
          property: 'p',
          value: 'v',
          attributes: {'a': 'b', 'c': 'd'},
        ),
        EpubMetaEntry(
          kind: EpubMetaKind.link,
          property: 'p',
          value: 'v',
          attributes: {'a': 'b'},
        ),
      );
    });

    test('EpubSeries e EpubRawSeries', () {
      sameAndDifferent(
        () => const EpubSeries(
          name: 's',
          position: 1,
          positionLabel: '1',
          type: EpubCollectionType.series,
          source: EpubSeriesSource.epub3,
          id: 'i',
          parentId: 'p',
        ),
        const EpubSeries(name: 's', source: EpubSeriesSource.epub3),
      );
      sameAndDifferent(
        () => const EpubRawSeries(
          source: EpubSeriesSource.calibre,
          name: 's',
          rawPosition: '1.0',
        ),
        const EpubRawSeries(source: EpubSeriesSource.calibre, name: 's'),
      );
    });

    test('toString traz os campos', () {
      expect(EpubTitle(text: 'Olá').toString(), contains('Olá'));
      expect(EpubDate(raw: '2001').toString(), contains('2001'));
    });
  });
}
