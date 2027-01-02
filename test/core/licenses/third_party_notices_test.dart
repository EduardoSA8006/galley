import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/core/licenses/third_party_notices.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_en_us.dart';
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

  test('8 avisos, nenhum vazio', () {
    expect(kThirdPartyNotices, hasLength(8));
    expect(
      kThirdPartyNotices.map((n) => n.title),
      contains(contains('named character references')),
    );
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

  test('textos de hifenização de pt e en-us são trechos do cabeçalho '
      'embutido, sem alteração', () {
    // es, fr e de-1996 vão sem comentários: o gerador
    // (tool/hyphenation/import_patterns.dart) confere os avisos deles
    // contra o cabeçalho do `.tex` original antes de cortar.
    final headers = [_header(kHyphPtDeflate), _header(kHyphEnUsDeflate)];
    for (var i = 0; i < headers.length; i++) {
      final text = kThirdPartyNotices[i].text;
      expect(
        headers[i].contains(text),
        isTrue,
        reason: kThirdPartyNotices[i].title,
      );
    }
  });

  test('os cinco avisos de hifenização: copyright e licença, na ordem do '
      'gerador', () {
    const files = ['pt', 'en-us', 'es', 'fr', 'de-1996'];
    for (var i = 0; i < files.length; i++) {
      final notice = kThirdPartyNotices[i];
      expect(notice.title, startsWith('hyph-${files[i]}.tex '));
      expect(notice.text, contains('licence:'), reason: notice.title);
      expect(notice.text, contains('Copyright'), reason: notice.title);
    }
  });
}
