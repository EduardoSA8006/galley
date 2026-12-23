import 'dart:convert';

import 'package:galley/galley.dart';
import 'package:flutter_test/flutter_test.dart';

final _q = TextQuote('alvo', prefix: 'antes ', suffix: ' depois');

Map<String, Object?> _json({Map<String, Object?>? over}) => {
  ...TextAnchor.fromQuote(_q).toJson(),
  ...?over,
};

Matcher get _invalid => throwsA(isA<InvalidPositionException>());

void main() {
  test(
    'TextQuote: igualdade por exact, prefix e suffix; exact vazio lança',
    () {
      expect(TextQuote('a', prefix: 'p'), TextQuote('a', prefix: 'p'));
      expect(
        TextQuote('a', prefix: 'p').hashCode,
        TextQuote('a', prefix: 'p').hashCode,
      );
      expect(TextQuote('a'), isNot(TextQuote('b')));
      expect(TextQuote('a', prefix: 'p'), isNot(TextQuote('a')));
      expect(TextQuote('a', suffix: 's'), isNot(TextQuote('a')));
      expect(TextQuote('a').toString(), contains('a'));
      expect(() => TextQuote(''), throwsArgumentError);
    },
  );

  test('TextAnchor deriva spineIndex e href de start', () {
    final a = TextAnchor(
      start: const DocumentPosition(3, 10, 0, href: 'c3.xhtml'),
      end: const DocumentPosition(3, 12, 4),
      quote: _q,
    );
    expect(a.spineIndex, 3);
    expect(a.href, 'c3.xhtml');
    expect(a.progression, isNull);
    expect(a.start!.href, 'c3.xhtml');
  });

  test('TextAnchor: dicas explícitas prevalecem quando coerentes', () {
    final a = TextAnchor(
      start: const DocumentPosition(3, 10, 0, href: 'c3.xhtml'),
      end: const DocumentPosition(3, 12, 4),
      quote: _q,
      spineIndex: 3,
      href: 'outro.xhtml',
      progression: 0.5,
    );
    expect(a.href, 'outro.xhtml');
    expect(a.progression, 0.5);
  });

  test('TextAnchor: entradas inválidas lançam ArgumentError', () {
    const s = DocumentPosition(1, 2, 3);
    expect(
      () =>
          TextAnchor(start: s, end: const DocumentPosition(2, 0, 0), quote: _q),
      throwsArgumentError,
    );
    expect(
      () =>
          TextAnchor(start: const DocumentPosition(1, 2, 4), end: s, quote: _q),
      throwsArgumentError,
    );
    expect(
      () => TextAnchor(start: s, end: s, quote: _q, spineIndex: 2),
      throwsArgumentError,
    );
    for (final p in [1.5, -0.1, double.nan, double.infinity]) {
      expect(
        () => TextAnchor(start: s, end: s, quote: _q, progression: p),
        throwsArgumentError,
      );
      expect(
        () => TextAnchor.fromQuote(_q, progression: p),
        throwsArgumentError,
      );
    }
  });

  test('fromQuote não tem posições', () {
    final a = TextAnchor.fromQuote(
      _q,
      spineIndex: 4,
      href: 'c4.xhtml',
      progression: 0.25,
    );
    expect(a.start, isNull);
    expect(a.end, isNull);
    expect(a.quote, _q);
    expect(a.spineIndex, 4);
    expect(a.href, 'c4.xhtml');
    expect(a.progression, 0.25);
  });

  test('TextAnchor: igualdade inclui href e progression', () {
    final a = TextAnchor.fromQuote(_q, href: 'a', progression: 0.1);
    expect(a, TextAnchor.fromQuote(_q, href: 'a', progression: 0.1));
    expect(
      a.hashCode,
      TextAnchor.fromQuote(_q, href: 'a', progression: 0.1).hashCode,
    );
    expect(a, isNot(TextAnchor.fromQuote(_q, href: 'b', progression: 0.1)));
    expect(a, isNot(TextAnchor.fromQuote(_q, href: 'a', progression: 0.2)));
    expect(a, isNot(TextAnchor.fromQuote(_q, href: 'a')));
    expect(a.toString(), isNotEmpty);
  });

  test('JSON v1 ida e volta', () {
    final com = TextAnchor(
      start: const DocumentPosition(3, 10, 0, href: 'c3.xhtml'),
      end: const DocumentPosition(3, 12, 4, href: 'c3.xhtml'),
      quote: _q,
      progression: 0.4,
    );
    final sem = TextAnchor.fromQuote(
      _q,
      spineIndex: 2,
      href: 'c2.xhtml',
      progression: 1,
    );
    final vazia = TextAnchor.fromQuote(TextQuote('x'));
    for (final a in [com, sem, vazia]) {
      final back = TextAnchor.fromJson(jsonDecode(jsonEncode(a.toJson())));
      expect(back, a);
      expect(back.href, a.href);
      expect(back.spineIndex, a.spineIndex);
      expect(back.progression, a.progression);
      expect(back.start?.href, a.start?.href);
      expect(back.end?.href, a.end?.href);
    }
  });

  test('JSON v1 sem campo novo', () {
    final a = TextAnchor.fromQuote(_q);
    expect(a.toJson().keys.toSet(), {
      'v', 'quote', 'start', 'end', 'spine', 'href', 'progression', //
    });
    expect((a.toJson()['quote']! as Map).keys.toSet(), {
      'exact', 'prefix', 'suffix', //
    });
    expect(a.toJson()['v'], 1);
    expect(a.toJson()['start'], isNull);
    expect(TextAnchor.jsonVersion, 1);
  });

  test(
    'JSON v1 escrito à mão decodifica e volta idêntico (fixa o formato)',
    () {
      const literal =
          '{"v":1,'
          '"quote":{"exact":"alvo","prefix":"antes ","suffix":" depois"},'
          '"start":{"v":1,"spine":2,"href":"c2.xhtml","node":5,"offset":3},'
          '"end":{"v":1,"spine":2,"href":"c2.xhtml","node":5,"offset":7},'
          '"spine":2,"href":"c2.xhtml","progression":0.25}';
      final a = TextAnchor.fromJson(jsonDecode(literal));
      expect(a.quote, TextQuote('alvo', prefix: 'antes ', suffix: ' depois'));
      expect(a.start, const DocumentPosition(2, 5, 3, href: 'c2.xhtml'));
      expect(a.end, const DocumentPosition(2, 5, 7, href: 'c2.xhtml'));
      expect(a.spineIndex, 2);
      expect(a.href, 'c2.xhtml');
      expect(a.progression, 0.25);
      expect(jsonDecode(jsonEncode(a.toJson())), jsonDecode(literal));
    },
  );

  test('fromJson rejeita', () {
    const pos = {'v': 1, 'spine': 1, 'node': 2, 'offset': 3};
    expect(() => TextAnchor.fromJson(null), _invalid);
    expect(() => TextAnchor.fromJson('x'), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'v': 1.0})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'v': 2})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'quote': null})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'quote': 'x'})), _invalid);
    expect(
      () => TextAnchor.fromJson(
        _json(
          over: {
            'quote': {'exact': '', 'prefix': '', 'suffix': ''},
          },
        ),
      ),
      _invalid,
    );
    expect(
      () => TextAnchor.fromJson(
        _json(
          over: {
            'quote': {'exact': 3},
          },
        ),
      ),
      _invalid,
    );
    expect(
      () => TextAnchor.fromJson(
        _json(
          over: {
            'quote': {'exact': 'a', 'prefix': 1},
          },
        ),
      ),
      _invalid,
    );
    expect(() => TextAnchor.fromJson(_json(over: {'start': pos})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'end': pos})), _invalid);
    expect(
      () => TextAnchor.fromJson(
        _json(
          over: {
            'start': {...pos, 'v': 1.0},
            'end': pos,
          },
        ),
      ),
      _invalid,
    );
    expect(
      () => TextAnchor.fromJson(_json(over: {'progression': -0.1})),
      _invalid,
    );
    expect(
      () => TextAnchor.fromJson(_json(over: {'progression': 1.5})),
      _invalid,
    );
    expect(
      () => TextAnchor.fromJson(_json(over: {'progression': 'x'})),
      _invalid,
    );
    expect(() => TextAnchor.fromJson(_json(over: {'spine': -1})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'spine': 'x'})), _invalid);
    expect(() => TextAnchor.fromJson(_json(over: {'href': 3})), _invalid);
  });

  test(
    'fromJson não vaza ArgumentError do construtor (capítulos, ordem, spine)',
    () {
      const a = {'v': 1, 'spine': 1, 'node': 2, 'offset': 3};
      expect(
        () => TextAnchor.fromJson(
          _json(
            over: {
              'start': a,
              'end': {...a, 'spine': 2},
            },
          ),
        ),
        _invalid,
      );
      expect(
        () => TextAnchor.fromJson(
          _json(
            over: {
              'start': {...a, 'offset': 9},
              'end': a,
            },
          ),
        ),
        _invalid,
      );
      expect(
        () => TextAnchor.fromJson(
          _json(over: {'start': a, 'end': a, 'spine': 5}),
        ),
        _invalid,
      );
    },
  );

  test('AnchorResolution: igualdade e toString', () {
    final anchor = TextAnchor.fromQuote(_q);
    const s = DocumentPosition(0, 1, 2, href: 'a.xhtml');
    const e = DocumentPosition(0, 1, 5);
    final r = AnchorResolution(
      anchor: anchor,
      status: AnchorStatus.relocated,
      start: s,
      end: e,
    );
    expect(
      r,
      AnchorResolution(
        anchor: anchor,
        status: AnchorStatus.relocated,
        start: s,
        end: e,
      ),
    );
    expect(r.hashCode, isA<int>());
    expect(r.start!.href, 'a.xhtml');
    expect(
      r,
      isNot(
        AnchorResolution(
          anchor: anchor,
          status: AnchorStatus.exact,
          start: s,
          end: e,
        ),
      ),
    );
    expect(r.toString(), contains('relocated'));
    final nf = AnchorResolution(anchor: anchor, status: AnchorStatus.notFound);
    expect(nf.start, isNull);
    expect(nf.end, isNull);
    expect(AnchorStatus.values, [
      AnchorStatus.exact,
      AnchorStatus.relocated,
      AnchorStatus.ambiguous,
      AnchorStatus.notFound,
    ]);
  });

  test('AnchorResolution: skippedChapters por conteúdo em ==, hashCode e '
      'toString (#40)', () {
    final anchor = TextAnchor.fromQuote(_q);
    AnchorResolution r(List<int> chapters) => AnchorResolution(
      anchor: anchor,
      status: AnchorStatus.notFound,
      skippedChapters: chapters,
    );
    final plain = AnchorResolution(
      anchor: anchor,
      status: AnchorStatus.notFound,
    );
    expect(plain.skippedChapters, isEmpty);
    expect(plain, r([]));
    expect(r([2, 5]), r([2, 5]));
    expect(r([2, 5]).hashCode, r([2, 5]).hashCode);
    expect(r([2, 5]), isNot(plain));
    expect(r([2, 5]), isNot(r([2, 6])));
    expect(r([2, 5]).toString(), contains('skippedChapters: [2, 5]'));
  });

  test('AnchorResolution: start e end só juntos, e nulos só em notFound', () {
    final anchor = TextAnchor.fromQuote(_q);
    const p = DocumentPosition(0, 1, 2);
    expect(
      () => AnchorResolution(
        anchor: anchor,
        status: AnchorStatus.exact,
        start: p,
      ),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => AnchorResolution(anchor: anchor, status: AnchorStatus.exact),
      throwsA(isA<AssertionError>()),
    );
    expect(
      () => AnchorResolution(
        anchor: anchor,
        status: AnchorStatus.notFound,
        start: p,
        end: p,
      ),
      throwsA(isA<AssertionError>()),
    );
  });

  test('spineIndex negativo lança ArgumentError', () {
    expect(() => TextAnchor.fromQuote(_q, spineIndex: -1), throwsArgumentError);
    expect(TextAnchor.fromQuote(_q, spineIndex: 0).spineIndex, 0);
  });
}
