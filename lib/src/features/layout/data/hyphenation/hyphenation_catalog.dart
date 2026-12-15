/// Catálogo dos padrões de hifenização embutidos (pt, en-us, es, fr,
/// de-1996), por etiqueta de idioma.
library;

import 'dart:convert';
import 'dart:io' show ZLibDecoder;

import 'package:meta/meta.dart';

import 'package:galley/src/features/layout/data/hyphenation/hyph_de_1996.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_en_us.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_es.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_fr.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_pt.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';

/// Bytes de um `.tex` embutido em deflate cru (`kHyph<Idioma>Deflate`, um
/// byte por unidade de código; ver ORIGEM.md).
List<int> inflatePatternBytes(String deflate) =>
    ZLibDecoder(raw: true).convert(deflate.codeUnits);

/// Texto de um `.tex` embutido em deflate cru: inflado e decodificado em
/// UTF-8. Custa ~2 ms no alemão (o maior); roda uma vez por idioma, na
/// montagem ([HyphenationCatalog.buildForKey]), em geral num isolate.
String patternText(String deflate) => utf8.decode(inflatePatternBytes(deflate));

/// Hifenizadores dos padrões embutidos; [forLanguage] serve de
/// [HyphenatorLookup] para o layout.
abstract final class HyphenationCatalog {
  static final Map<String, Hyphenator> _built = {};

  /// Hifenizador para a etiqueta BCP 47 [tag], ou `null` sem padrões.
  ///
  /// Cada idioma é montado uma vez, no primeiro pedido.
  static Hyphenator? forLanguage(String tag) {
    final key = patternKeyOf(tag);
    if (key == null) return null;
    return _built[key] ??= buildForKey(key);
  }

  /// Chave dos padrões para [tag], pela subetiqueta primária, sem distinção
  /// de maiúsculas: `pt*` → `pt`; `en*` → `en-us`; `es*` → `es`; `fr*` →
  /// `fr`; `de*` → `de-1996` (inclusive `de-1901` e `de-CH`, que usam os
  /// padrões da ortografia reformada); outros → `null`.
  static String? patternKeyOf(String tag) {
    final end = tag.indexOf(RegExp('[-_]'));
    final primary = (end < 0 ? tag : tag.substring(0, end)).toLowerCase();
    return switch (primary) {
      'pt' => 'pt',
      'en' => 'en-us',
      'es' => 'es',
      'fr' => 'fr',
      'de' => 'de-1996',
      _ => null,
    };
  }

  /// Hifenizador já montado para [key], ou `null` (não monta).
  static Hyphenator? peek(String key) => _built[key];

  /// Esvazia o cache do processo; só para testes.
  @visibleForTesting
  static void resetForTest() => _built.clear();

  /// Registra [h], já montado (ex.: num isolate), como o hifenizador de
  /// [key], se ainda não houver um; o existente prevalece.
  static void adopt(String key, Hyphenator h) {
    _built.putIfAbsent(key, () => h);
  }

  /// Monta o hifenizador de [key] (uma chave de [patternKeyOf]) sem usar o
  /// cache; pode rodar em qualquer isolate.
  static Hyphenator buildForKey(String key) => switch (key) {
    'pt' => LiangHyphenator.fromTex(
      patternText(kHyphPtDeflate),
      leftMin: kHyphPtLeftMin,
      rightMin: kHyphPtRightMin,
    ),
    'en-us' => LiangHyphenator.fromTex(
      patternText(kHyphEnUsDeflate),
      leftMin: kHyphEnUsLeftMin,
      rightMin: kHyphEnUsRightMin,
    ),
    'es' => LiangHyphenator.fromTex(
      patternText(kHyphEsDeflate),
      leftMin: kHyphEsLeftMin,
      rightMin: kHyphEsRightMin,
    ),
    'fr' => LiangHyphenator.fromTex(
      patternText(kHyphFrDeflate),
      leftMin: kHyphFrLeftMin,
      rightMin: kHyphFrRightMin,
    ),
    _ => LiangHyphenator.fromTex(
      patternText(kHyphDe1996Deflate),
      leftMin: kHyphDe1996LeftMin,
      rightMin: kHyphDe1996RightMin,
    ),
  };
}
