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
        expect(reference, hasLength(40));
        for (final (word, points) in reference) {
          expect(h.breakpoints(word), points, reason: word);
        }
      });

      test('$key: nenhum ponto fora dos mínimos', () {
        final h = HyphenationCatalog.forLanguage(key)!;
        // F-19(a): as referências têm 40 palavras cada; a asserção roda em
        // todas as palavras de todas as referências (200), no mínimo deste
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

  test('padrões embutidos: bytes UTF-8 com o SHA-1 do original', () {
    final sources = {
      kHyphPtUtf8: kHyphPtSha1,
      kHyphEnUsUtf8: kHyphEnUsSha1,
      kHyphEsUtf8: kHyphEsSha1,
      kHyphFrUtf8: kHyphFrSha1,
      kHyphDe1996Utf8: kHyphDe1996Sha1,
    };
    for (final MapEntry(key: source, value: digest) in sources.entries) {
      // Uma unidade de código por byte (0–255): fica em Latin-1 no AOT.
      expect(source.codeUnits.every((u) => u <= 0xFF), isTrue);
      expect(_hex(sha1(source.codeUnits)), digest);
      // UTF-8 válido, com o cabeçalho de licença do hyph-utf8.
      expect(utf8.decode(source.codeUnits), contains('% title: '));
    }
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

  group('desempenho', () {
    test('hifenizar 1 MiB de texto pt < 1 s', () {
      final pt = HyphenationCatalog.forLanguage('pt')!;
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
      final watch = Stopwatch()..start();
      final out = insertSoftHyphens(text, pt);
      watch.stop();
      expect(out.length, greaterThan(text.length));
      expect(watch.elapsedMilliseconds, lessThan(1000));
    });

    test('montar o hifenizador de-1996 < 200 ms', () {
      // Aquecimento com outro idioma (JIT), depois a medida.
      LiangHyphenator.fromTex(
        utf8.decode(kHyphFrUtf8.codeUnits),
        leftMin: kHyphFrLeftMin,
        rightMin: kHyphFrRightMin,
      );
      // Mede decodificação dos bytes + montagem, como no catálogo.
      final watch = Stopwatch()..start();
      final h = LiangHyphenator.fromTex(
        utf8.decode(kHyphDe1996Utf8.codeUnits),
        leftMin: kHyphDe1996LeftMin,
        rightMin: kHyphDe1996RightMin,
      );
      watch.stop();
      expect(h.breakpoints('Silbentrennung'), [3, 6, 10]);
      expect(watch.elapsedMilliseconds, lessThan(200));
    });
  });
}
