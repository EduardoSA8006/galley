import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/models/manifest.dart';
import 'package:galley/src/features/container/domain/spine_content.dart';

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  group('looksLikeXhtml', () {
    test('aceita prólogo com BOM, declaração, comentário e doctype', () {
      expect(
        looksLikeXhtml(
          Uint8List.fromList([
            0xEF,
            0xBB,
            0xBF,
            ..._b(
              ' <?xml version="1.0"?>\n<!-- c > d -->'
              '<!DOCTYPE html>\n<html xmlns="x">',
            ),
          ]),
          'a.dat',
        ),
        isTrue,
      );
      expect(looksLikeXhtml(_b('<HTML>'), 'a'), isTrue);
      expect(looksLikeXhtml(_b('<html/>'), 'a'), isTrue);
    });

    test('recusa outro elemento, prefixo parecido e texto', () {
      expect(looksLikeXhtml(_b('<htmlx>'), 'a.xml'), isFalse);
      expect(looksLikeXhtml(_b('<body><p>x</p></body>'), 'a.xml'), isFalse);
      expect(looksLikeXhtml(_b('texto <html>'), 'a.txt'), isFalse);
      expect(looksLikeXhtml(_b('<!-- sem fim <html>'), 'a'), isFalse);
      expect(looksLikeXhtml(Uint8List(0), 'a.html'), isFalse);
    });

    test('extensão de HTML basta para marcação, não para binário', () {
      expect(looksLikeXhtml(_b('<p>x</p>'), 'Text/A.HTM'), isTrue);
      expect(looksLikeXhtml(_b('<p>x</p>'), 'a.xhtml'), isTrue);
      expect(looksLikeXhtml(_b('GIF89a<html>'), 'a.html'), isFalse);
      expect(
        looksLikeXhtml(Uint8List.fromList([0x3C, 0x00, 0x68]), 'a.html'),
        isFalse,
      );
    });
  });

  test('sniffedMediaType: text/html só para .html/.htm sem <?xml', () {
    expect(sniffedMediaType(_b('<html>'), 'a.html'), 'text/html');
    expect(
      sniffedMediaType(_b(' <!DOCTYPE html><html>'), 'a.HTM'),
      'text/html',
    );
    expect(
      sniffedMediaType(_b('<?xml version="1.0"?><html>'), 'a.html'),
      'application/xhtml+xml',
    );
    expect(sniffedMediaType(_b('<html>'), 'a.xhtml'), 'application/xhtml+xml');
    expect(sniffedMediaType(_b('<html>'), 'a.bin'), 'application/xhtml+xml');
  });

  test('text/x-oeb1-document é documento do spine', () {
    final item = ManifestItem(
      id: 'd',
      path: 'a.htm',
      mediaType: 'text/x-oeb1-document',
    );
    final content = spineContentOf(item, {'d': item});
    expect(content?.item, same(item));
    expect(content?.image, isFalse);
  });
}
