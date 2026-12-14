import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/licenses/third_party_notices.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_de_1996.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_en_us.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_es.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_fr.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_pt.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenation_catalog.dart';

/// Cabeçalho de comentário (linhas `%` iniciais) do `.tex` embutido
/// (comprimido em deflate).
String _header(String deflate) {
  final text = patternText(deflate);
  final lines = text.split('\n');
  final end = lines.indexWhere((l) => !l.startsWith('%'));
  return lines.take(end).join('\n');
}

void main() {
  test('NOTICE na raiz é o renderNoticeFile()', () {
    expect(File('NOTICE').readAsStringSync(), renderNoticeFile());
  });

  test('7 avisos, nenhum vazio', () {
    expect(kThirdPartyNotices, hasLength(7));
    for (final n in kThirdPartyNotices) {
      expect(n.title.trim(), isNotEmpty);
      expect(n.text.trim(), isNotEmpty, reason: n.title);
    }
  });

  test('os textos citam os autores e as licenças esperadas', () {
    final all = kThirdPartyNotices.map((n) => n.text).join('\n');
    expect(all, contains('Pedro J. de Rezende'));
    expect(all, contains('Unicode'));
    expect(all, contains('WHATWG'));
    expect(all, contains('CC BY 4.0'));
  });

  test('o NOTICE cita o commit fixo do hyph-utf8', () {
    expect(
      renderNoticeFile(),
      contains('5684c0f51c0b81133db2efbe60a408b4155a3ff5'),
    );
  });

  test('textos de hifenização são trechos do cabeçalho embutido, sem '
      'alteração', () {
    final headers = [
      _header(kHyphPtDeflate),
      _header(kHyphEnUsDeflate),
      _header(kHyphEsDeflate),
      _header(kHyphFrDeflate),
      _header(kHyphDe1996Deflate),
    ];
    for (var i = 0; i < headers.length; i++) {
      final text = kThirdPartyNotices[i].text;
      expect(
        headers[i].contains(text),
        isTrue,
        reason: kThirdPartyNotices[i].title,
      );
      expect(text, contains('licence:'), reason: kThirdPartyNotices[i].title);
      expect(text, contains('Copyright'), reason: kThirdPartyNotices[i].title);
    }
  });
}
