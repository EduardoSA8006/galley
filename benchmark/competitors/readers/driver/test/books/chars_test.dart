// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:galley_bench_readers/src/books/chars.dart';
import 'package:galley_benchmark/src/corpus/epub_writer.dart';
import 'package:test/test.dart';

import 'epub_fixture.dart';

/// EPUB mínimo com um capítulo `OEBPS/c1.xhtml` de corpo [body].
Uint8List _epub(String body) {
  final out = BytesBuilder(copy: false);
  ZipWriter(out.add)
    ..addBytes('mimetype', utf8.encode('application/epub+zip'), deflate: false)
    ..addBytes('OEBPS/content.opf', utf8.encode(fixtureOpf()))
    ..addBytes('OEBPS/c1.xhtml', utf8.encode(xhtml(body)))
    ..finish();
  return out.takeBytes();
}

void main() {
  group('charsBetween', () {
    test('conta os caracteres sem espaço, pontuação inclusa', () {
      expect(
        charsBetween('Era uma vez um gato. Fim.', 'Era uma', 'um gato.'),
        16,
      );
    });

    test('hífen suave e largura zero não contam', () {
      expect(
        charsBetween('Era uma vez um ga­to. Fim.', 'Era uma', 'um gato.'),
        16,
      );
      expect(
        charsBetween('Era uma​ vez um gato. Fim.', 'Era uma', 'um gato.'),
        16,
      );
    });

    test('quebra de linha e espaços múltiplos não contam', () {
      expect(charsBetween('Era  uma\nvez um\tgato.', 'Era uma', 'gato.'), 16);
    });

    test('trecho repetido é ambíguo', () {
      expect(
        () => charsBetween('Era uma vez. Era uma vez.', 'Era uma', 'vez.'),
        throwsArgumentError,
      );
    });

    test('trecho ausente', () {
      expect(
        () => charsBetween('Era uma vez.', 'Era duas', 'vez.'),
        throwsArgumentError,
      );
      expect(
        () => charsBetween('Era uma vez.', 'Era uma', 'gato.'),
        throwsArgumentError,
      );
    });

    test('fim repetido logo depois do começo é ambíguo', () {
      expect(
        () => charsBetween('Era uma vez, vez e vez.', 'Era uma', 'vez'),
        throwsArgumentError,
      );
    });
  });

  group('chapterText', () {
    test('junta o texto dos nós do corpo', () {
      final text = chapterText(
        _epub('<p>Era uma <i>vez</i></p><p>um gato.</p>'),
        'OEBPS/c1.xhtml',
      );
      expect(text, contains('Era uma vez'));
      expect(text, contains('um gato.'));
      // O <title> do <head> fica de fora.
      expect(text, isNot(startsWith('t')));
    });

    test('acha o capítulo pelo final do caminho', () {
      expect(
        chapterText(_epub('<p>Era uma <i>vez</i></p>'), 'c1.xhtml'),
        contains('Era uma vez'),
      );
    });

    test('capítulo ausente', () {
      expect(
        () => chapterText(_epub('<p>x</p>'), 'c9.xhtml'),
        throwsArgumentError,
      );
    });
  });
}
