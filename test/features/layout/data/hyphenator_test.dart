import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/data/crypto/sha1.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_de_1996.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_en_us.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_es.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_fr.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_pt.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';

/// Referência do oráculo (`\showhyphens`): palavra → pontos (UTF-16).
typedef _Reference = List<(String, List<int>)>;

_Reference _readReference(String key) {
  final lines = File('test/fixtures/hyphenation/$key.txt').readAsLinesSync();
  final out = <(String, List<int>)>[];
  for (final line in lines) {
    if (line.isEmpty || line.startsWith('#')) continue;
    final [word, hyphenated] = line.split('\t');
    final points = <int>[];
    var index = 0;
    for (final unit in hyphenated.codeUnits) {
      if (unit == 0x2D) {
        points.add(index);
      } else {
        index++;
      }
    }
    expect(hyphenated.replaceAll('-', ''), word, reason: line);
    out.add((word, points));
  }
  return out;
}

const _keys = ['pt', 'en-us', 'es', 'fr', 'de-1996'];

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('referências do oráculo', () {
    for (final key in _keys) {
      test('$key: cada linha bate com breakpoints', () {
        final h = HyphenationCatalog.forLanguage(key)!;
        final reference = _readReference(key);
        // 40 palavras sem apóstrofo + as com apóstrofo (Fix round 1).
        expect(reference.length, greaterThanOrEqualTo(43));
        expect(
          reference.where((r) => r.$1.contains(RegExp("['\u2019]"))),
          hasLength(greaterThanOrEqualTo(3)),
        );
        for (final (word, points) in reference) {
          expect(h.breakpoints(word), points, reason: word);
        }
      });

      test('$key: nenhum ponto fora dos mínimos', () {
        final h = HyphenationCatalog.forLanguage(key)!;
        // F-19(a): as referências têm ~45 palavras cada; a asserção roda em
        // todas as palavras de todas as referências, no mínimo deste
        // idioma — mais restritivo que o de qualquer padrão cobrir.
        for (final other in _keys) {
          for (final (word, _) in _readReference(other)) {
            final letters = word.runes.length;
            for (final p in h.breakpoints(word)) {
              final runeIndex = word.substring(0, p).runes.length;
              expect(runeIndex, greaterThanOrEqualTo(h.leftMin), reason: word);
              expect(
                letters - runeIndex,
                greaterThanOrEqualTo(h.rightMin),
                reason: word,
              );
            }
          }
        }
      });
    }
  });

  group('fixos', () {
    test('en: hyphenation → hy-phen-ation', () {
      final h = HyphenationCatalog.forLanguage('en')!;
      expect(h.breakpoints('hyphenation'), [2, 6]);
    });

    test('palavra curta e palavra com dígito → []', () {
      for (final key in _keys) {
        final h = HyphenationCatalog.forLanguage(key)!;
        expect(h.breakpoints('a'), isEmpty);
        expect(h.breakpoints(''), isEmpty);
        expect(h.breakpoints('extraordin4rio'), isEmpty);
      }
    });

    test('maiúsculas: mesmos pontos da minúscula', () {
      final h = HyphenationCatalog.forLanguage('pt')!;
      expect(
        h.breakpoints('EXTRAORDINARIAMENTE'),
        h.breakpoints('extraordinariamente'),
      );
    });

    test('exceção de \\hyphenation{} vence os padrões', () {
      final h = HyphenationCatalog.forLanguage('en-US')!;
      expect(h.breakpoints('present'), isEmpty);
      expect(h.breakpoints('table'), [2]);
      expect(h.breakpoints('Table'), [2]);
    });

    test('apóstrofo: pedaços com mínimos próprios, exceto no fr', () {
      final en = HyphenationCatalog.forLanguage('en')!;
      expect(en.breakpoints("shouldn't"), isEmpty);
      expect(en.breakpoints("o'clock"), isEmpty);
      expect(en.breakpoints("rock'n'roll"), isEmpty);
      expect(en.breakpoints("Andrea's"), [2]);
      final pt = HyphenationCatalog.forLanguage('pt')!;
      expect(pt.breakpoints("d'água"), isEmpty);
      final de = HyphenationCatalog.forLanguage('de')!;
      expect(de.breakpoints("geht's"), isEmpty);
      // fr: o apóstrofo é letra dos padrões (`2'2`); U+2019 equivale a '.
      final fr = HyphenationCatalog.forLanguage('fr')!;
      expect(fr.breakpoints("aujourd'hui"), [2, 6]);
      expect(fr.breakpoints('aujourd\u2019hui'), [2, 6]);
    });

    test('fromTex lê \\patterns e \\hyphenation ignorando comentários', () {
      final h = LiangHyphenator.fromTex(
        '% comentário \\patterns{1x}\n'
        '\\message{ignorado (sim)}\n'
        '\\patterns{ % comentário dentro\n'
        'a1b\n'
        '}\n'
        '\\hyphenation{% nada\n'
        'ab-ab\n'
        '}\n'
        '\\endinput\n'
        '\\patterns{1a}\n',
        leftMin: 1,
        rightMin: 1,
      );
      expect(h.breakpoints('cabc'), [2]);
      expect(h.breakpoints('xax'), isEmpty);
      expect(h.breakpoints('abab'), [2]);
    });

    test('índices UTF-16 com par substituto', () {
      final h = LiangHyphenator.fromTex(
        '\\patterns{a1b}',
        leftMin: 1,
        rightMin: 1,
      );
      // 𝒶 (U+1D4B6) é letra fora do BMP: ocupa 2 unidades UTF-16.
      expect(h.breakpoints('\u{1D4B6}ab'), [3]);
    });
  });

  test('padrões embutidos: deflate que infla nos bytes com o SHA-1 do '
      'original (pt, en-us) ou do original sem comentários (es, fr, de)', () {
    // SHA-1 dos `.tex` do tex-hyphen 5684c0f (ORIGEM.md), fixos aqui para
    // que regenerar com outro arquivo não passe despercebido (o gerador
    // também recusa outro arquivo).
    expect(kHyphPtSourceSha1, '038fbf16822565de52c0cd0fb02e47cd2fb7a9a3');
    expect(kHyphEnUsSourceSha1, 'fe9db9b27d68e303c0a34fa48914d7dadf440bcb');
    expect(kHyphEsSourceSha1, '5a0f400eb938b887976ae7ccc90043f6265dada7');
    expect(kHyphFrSourceSha1, '9e50e1b61e3b225d0a1c80e71e5e46ffa9a1d645');
    expect(kHyphDe1996SourceSha1, '0054a31b17c8ade185b6d3c6d1f9093b41a13e2a');
    // pt e en-us: byte a byte o original, cabeçalho de licença incluído.
    expect(kHyphPtSha1, kHyphPtSourceSha1);
    expect(kHyphEnUsSha1, kHyphEnUsSourceSha1);
    // es, fr e de-1996 (MIT): o original sem os comentários TeX; a
    // licença vai no NOTICE (third_party_notices_test).
    expect(kHyphEsSha1, '0a549b4c3de4f78e7bae98b212b8551ea7f1615e');
    expect(kHyphFrSha1, '59f6433991a40d3dfd61a6de0b765d6e9496f308');
    expect(kHyphDe1996Sha1, 'dac9f27ca917eaa4cc02b6498253911e3905f3bd');
    final sources = {
      kHyphPtDeflate: (kHyphPtSha1, true),
      kHyphEnUsDeflate: (kHyphEnUsSha1, true),
      kHyphEsDeflate: (kHyphEsSha1, false),
      kHyphFrDeflate: (kHyphFrSha1, false),
      kHyphDe1996Deflate: (kHyphDe1996Sha1, false),
    };
    for (final MapEntry(key: source, value: (digest, header))
        in sources.entries) {
      // Uma unidade de código por byte (0–255): fica em Latin-1 no AOT.
      expect(source.codeUnits.every((u) => u <= 0xFF), isTrue);
      final bytes = inflatePatternBytes(source);
      expect(_hex(sha1(bytes)), digest);
      // UTF-8 válido; com o cabeçalho de licença do hyph-utf8 ou sem
      // nenhum comentário.
      final text = utf8.decode(bytes);
      expect(patternText(source), text);
      expect(text, contains(r'\patterns{'));
      if (header) {
        expect(text, startsWith('% title: '));
      } else {
        expect(text, isNot(contains('%')));
      }
    }
  });

  test('padrões embutidos: só a forma comprimida cabe no limite', () {
    // Os `.tex` somam 387.179 bytes; em deflate, 165.464 (159.381 sem os
    // comentários de es, fr e de). O limite só é atingível com os padrões
    // comprimidos (o que vai para o AOT).
    final embedded = [
      kHyphPtDeflate,
      kHyphEnUsDeflate,
      kHyphEsDeflate,
      kHyphFrDeflate,
      kHyphDe1996Deflate,
    ].fold<int>(0, (sum, s) => sum + s.length);
    expect(embedded, lessThan(200000));
  });

  test('mínimos dos metadados do hyph-utf8', () {
    expect((kHyphPtLeftMin, kHyphPtRightMin), (2, 3));
    expect((kHyphEnUsLeftMin, kHyphEnUsRightMin), (2, 3));
    expect((kHyphEsLeftMin, kHyphEsRightMin), (2, 2));
    expect((kHyphFrLeftMin, kHyphFrRightMin), (2, 2));
    expect((kHyphDe1996LeftMin, kHyphDe1996RightMin), (2, 2));
  });

  group('HyphenationCatalog', () {
    test('patternKeyOf', () {
      expect(HyphenationCatalog.patternKeyOf('pt-BR'), 'pt');
      expect(HyphenationCatalog.patternKeyOf('pt'), 'pt');
      expect(HyphenationCatalog.patternKeyOf('EN-gb'), 'en-us');
      expect(HyphenationCatalog.patternKeyOf('es-419'), 'es');
      expect(HyphenationCatalog.patternKeyOf('fr_CA'), 'fr');
      expect(HyphenationCatalog.patternKeyOf('de-1901'), 'de-1996');
      expect(HyphenationCatalog.patternKeyOf('de-CH'), 'de-1996');
      expect(HyphenationCatalog.patternKeyOf('it'), isNull);
      expect(HyphenationCatalog.patternKeyOf(''), isNull);
      expect(HyphenationCatalog.patternKeyOf('ptx'), isNull);
    });

    test('forLanguage monta uma vez e devolve null sem padrões', () {
      expect(
        identical(
          HyphenationCatalog.forLanguage('pt-BR'),
          HyphenationCatalog.forLanguage('pt-PT'),
        ),
        isTrue,
      );
      expect(HyphenationCatalog.forLanguage('it'), isNull);
      expect(HyphenationCatalog.forLanguage('ja'), isNull);
    });

    // Uma palavra por idioma (das referências do oráculo), montando direto
    // dos padrões embutidos, sem o cache, como o isolate do pool faz.
    for (final (key, word, points) in [
      ('pt', 'extraordinariamente', [2, 5, 7, 9, 11, 13, 14]),
      ('en-us', 'philanthropic', [4, 6]),
      ('es', 'extraordinario', [2, 5, 7, 9, 11]),
      ('fr', 'anticonstitutionnellement', [2, 4, 8, 10, 12, 16, 19, 21]),
      ('de-1996', 'Rechtschreibung', [5, 11]),
    ]) {
      test('buildForKey($key) hifeniza $word', () {
        final h = HyphenationCatalog.buildForKey(key);
        expect(h.breakpoints(word), points);
      });
    }

    test('é um HyphenatorLookup', () {
      const HyphenatorLookup lookup = HyphenationCatalog.forLanguage;
      expect(lookup('fr'), isNotNull);
    });
  });

  group('insertSoftHyphens', () {
    test('Era extraordinariamente (pt)', () {
      final pt = HyphenationCatalog.forLanguage('pt')!;
      final points = _readReference('pt')
          .firstWhere((r) => r.$1 == 'extraordinariamente')
          .$2;
      expect(points, contains(14)); // F-12: "mente" começa no 14
      final out = insertSoftHyphens('Era extraordinariamente', pt);
      final buf = StringBuffer('Era ');
      const word = 'extraordinariamente';
      var last = 0;
      for (final p in points) {
        buf
          ..write(word.substring(last, p))
          ..write('\u00AD');
        last = p;
      }
      buf.write(word.substring(last));
      expect(out, buf.toString());
      expect(out.split(' ').first, 'Era');
    });

    test('pula palavra com U+00AD, números e pontuação', () {
      final pt = HyphenationCatalog.forLanguage('pt')!;
      const manual = 'extra\u00ADordinariamente';
      expect(insertSoftHyphens(manual, pt), manual);
      expect(insertSoftHyphens('12345678 — !?', pt), '12345678 — !?');
      expect(insertSoftHyphens('', pt), '');
    });

    test('apóstrofo interno faz parte da palavra', () {
      final h = LiangHyphenator.fromTex(
        '\\patterns{a1b}',
        leftMin: 1,
        rightMin: 1,
      );
      expect(
        insertSoftHyphens("ab'ab ab’ab", h),
        "a\u00ADb'a\u00ADb a\u00ADb’a\u00ADb",
      );
      // Apóstrofo na borda não é interno.
      expect(insertSoftHyphens("'ab'", h), "'a\u00ADb'");
    });

    test('palavra mista (dígito ou _) não é hifenizada', () {
      final pt = HyphenationCatalog.forLanguage('pt')!;
      for (final text in [
        'COVID19abc',
        'extraordinariamente2',
        '3extraordinariamente',
        'extraordinariamente_extraordinariamente',
        'abc\u0663extraordinariamente', // dígito árabe-índico
      ]) {
        expect(insertSoftHyphens(text, pt), text);
      }
      // A vizinha na frase continua hifenizada.
      expect(
        insertSoftHyphens('COVID19 extraordinariamente', pt),
        contains('\u00AD'),
      );
    });

    test('URL e e-mail não são hifenizados', () {
      final en = HyphenationCatalog.forLanguage('en')!;
      for (final text in [
        'https://example.com/abcdefghijk',
        'see https://example.com/information.',
        'www.information.com',
        'WWW.INFORMATION.COM',
        'communication@information.org',
      ]) {
        expect(insertSoftHyphens(text, en), text);
      }
      expect(
        insertSoftHyphens('information, communication.', en),
        'in\u00ADfor\u00ADma\u00ADtion, '
        'com\u00ADmu\u00ADni\u00ADca\u00ADtion.',
      );
    });

    test('palavra com menos de leftMin + rightMin letras fica intacta', () {
      final h = LiangHyphenator.fromTex(
        '\\patterns{1a}',
        leftMin: 2,
        rightMin: 3,
      );
      expect(insertSoftHyphens('abab', h), 'abab');
      expect(insertSoftHyphens('ababa', h), 'ab\u00ADaba');
    });
  });

  // Revisão final (teste instável): contagens determinísticas em vez de
  // tempo de relógio; o tempo fica no benchmark.
  group('trabalho', () {
    test('hifenizar 1 MiB de texto pt: cada palavra vai ao hifenizador uma '
        'vez', () {
      final pt = _CountingHyphenator(HyphenationCatalog.forLanguage('pt')!);
      final words = _readReference('pt').map((r) => r.$1).toList();
      final buf = StringBuffer();
      var i = 0;
      while (buf.length < 1 << 20) {
        buf
          ..write(words[i % words.length])
          ..write(i % 11 == 10 ? '. ' : ' ');
        i++;
      }
      final text = buf.toString();
      final out = insertSoftHyphens(text, pt);
      expect(out.length, greaterThan(text.length));
      // Linear: no máximo uma consulta por palavra (i palavras escritas),
      // e as letras consultadas não passam do texto.
      expect(pt.calls, greaterThan(i ~/ 2));
      expect(pt.calls, lessThanOrEqualTo(i));
      expect(pt.letters, lessThanOrEqualTo(text.length));
    });

    test('montar o hifenizador de-1996: tamanho da trie fixo e proporcional '
        'aos padrões', () {
      final source = patternText(kHyphDe1996Deflate);
      final before = LiangHyphenator.buildSteps;
      final h = LiangHyphenator.fromTex(
        source,
        leftMin: kHyphDe1996LeftMin,
        rightMin: kHyphDe1996RightMin,
      );
      final steps = LiangHyphenator.buildSteps - before;
      expect(h.breakpoints('Silbentrennung'), [3, 6, 10]);
      // Rodada 2 (Minor 1): iterações dos laços da montagem, lineares no
      // tamanho dos padrões. Medido: 1.059.211 (3,9 × a fonte).
      expect(steps, lessThanOrEqualTo(4 * source.length));
      // Os padrões têm SHA-1 fixo (grupo acima): a trie também. Cada nó
      // novo vem de uma letra de padrão (nós ≤ letras + 1).
      expect(h.trieNodeCount, 57875);
      expect(h.trieEdgeCount, h.trieNodeCount - 1);
      expect(h.valuePoolSize, 219949);
      expect(h.trieNodeCount, lessThanOrEqualTo(source.length));
    });

    // Rodada 2 (Minor 1): o contador não vê custo escondido numa chamada de
    // biblioteca (ex.: `patterns.indexOf` dentro do laço deixa a montagem
    // quadrática, ~9 s). Guarda de tempo folgada (20× o pior medido, 98 ms
    // no JIT), na tag heavy, que roda no CI e não na suíte comum.
    test('montar o hifenizador de-1996 < 2 s', () {
      final watch = Stopwatch()..start();
      final h = LiangHyphenator.fromTex(
        patternText(kHyphDe1996Deflate),
        leftMin: kHyphDe1996LeftMin,
        rightMin: kHyphDe1996RightMin,
      );
      watch.stop();
      expect(h.breakpoints('Silbentrennung'), [3, 6, 10]);
      expect(watch.elapsedMilliseconds, lessThan(2000));
    }, tags: ['heavy']);
  });
}

/// Hifenizador que conta as consultas e as letras consultadas.
final class _CountingHyphenator implements Hyphenator {
  _CountingHyphenator(this._inner);

  final Hyphenator _inner;
  int calls = 0;
  int letters = 0;

  @override
  int get leftMin => _inner.leftMin;

  @override
  int get rightMin => _inner.rightMin;

  @override
  List<int> breakpoints(String word) {
    calls++;
    letters += word.length;
    return _inner.breakpoints(word);
  }
}
