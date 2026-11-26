/// Catálogo dos padrões de hifenização embutidos (pt, en-us, es, fr,
/// de-1996), por etiqueta de idioma.
library;

import 'package:galley/src/features/layout/data/hyphenation/hyph_de_1996.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_en_us.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_es.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_fr.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyph_pt.dart';
import 'package:galley/src/features/layout/data/hyphenation/hyphenator.dart';
import 'package:galley/src/features/layout/domain/hyphenation.dart';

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
    return _built[key] ??= _build(key);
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

  static Hyphenator _build(String key) => switch (key) {
    'pt' => LiangHyphenator.fromTex(
      kHyphPtSource,
      leftMin: kHyphPtLeftMin,
      rightMin: kHyphPtRightMin,
    ),
    'en-us' => LiangHyphenator.fromTex(
      kHyphEnUsSource,
      leftMin: kHyphEnUsLeftMin,
      rightMin: kHyphEnUsRightMin,
    ),
    'es' => LiangHyphenator.fromTex(
      kHyphEsSource,
      leftMin: kHyphEsLeftMin,
      rightMin: kHyphEsRightMin,
    ),
    'fr' => LiangHyphenator.fromTex(
      kHyphFrSource,
      leftMin: kHyphFrLeftMin,
      rightMin: kHyphFrRightMin,
    ),
    _ => LiangHyphenator.fromTex(
      kHyphDe1996Source,
      leftMin: kHyphDe1996LeftMin,
      rightMin: kHyphDe1996RightMin,
    ),
  };
}
