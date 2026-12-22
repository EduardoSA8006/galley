/// Contrato da hifenização: o layout só fala com [Hyphenator] e com uma
/// [HyphenatorLookup]; o motor (Liang, padrões TeX) e o catálogo de padrões
/// ficam em `data/` e são injetados de fora.
library;

import 'package:galley/src/core/diagnostics/diagnostic.dart';
import 'package:galley/src/core/diagnostics/diagnostic_codes.dart';
import 'package:galley/src/core/diagnostics/diagnostic_sink.dart';

/// Hifenizador de um idioma.
abstract interface class Hyphenator {
  /// Mínimo de letras antes do primeiro ponto de quebra.
  int get leftMin;

  /// Mínimo de letras depois do último ponto de quebra.
  int get rightMin;

  /// Índices UTF-16 **dentro de [word]** onde cabe um hífen, em ordem
  /// crescente; o índice `i` quer dizer "entre `word[i - 1]` e `word[i]`".
  ///
  /// Comparação sem distinção de maiúsculas. Palavra com algo que não seja
  /// letra (ou apóstrofo interno) devolve `[]`; também nenhuma posição a
  /// menos de [leftMin] letras do início ou [rightMin] do fim.
  List<int> breakpoints(String word);
}

/// Hifenizador para uma etiqueta de idioma BCP 47 (`pt-BR`, `en`…), ou
/// `null` se não houver padrões para ela.
typedef HyphenatorLookup = Hyphenator? Function(String languageTag);

/// Hifenizadores de um livro: consulta a [HyphenatorLookup] injetada uma
/// vez por idioma e emite `layout.hyphenationUnavailable` **uma vez por
/// idioma** (subetiqueta primária, sem distinção de maiúsculas) para os que
/// não têm padrões. O paginador cria um por livro.
final class HyphenationContext {
  /// Contexto sobre [lookup] (em produção, `HyphenationCatalog.forLanguage`).
  HyphenationContext(this._lookup);

  final HyphenatorLookup _lookup;
  final Map<String, Hyphenator?> _byTag = {};
  final Set<String> _reported = {};

  /// Hifenizador de [languageTag], ou `null` sem padrões — nesse caso, na
  /// primeira vez do idioma, reporta o diagnóstico em [sink].
  Hyphenator? hyphenatorFor(
    String languageTag,
    DiagnosticSink sink, {
    String? location,
  }) {
    final tag = languageTag.toLowerCase();
    if (_byTag.containsKey(tag)) return _byTag[tag];
    final h = _lookup(languageTag);
    _byTag[tag] = h;
    if (h == null) {
      final dash = tag.indexOf(RegExp('[-_]'));
      final primary = dash < 0 ? tag : tag.substring(0, dash);
      if (_reported.add(primary)) {
        sink.report(
          Diagnostic(
            severity: DiagnosticSeverity.info,
            code: DiagnosticCodes.layoutHyphenationUnavailable,
            message:
                'sem padrões de hifenização para "$languageTag"; '
                'hyphens: auto vale como manual',
            location: location,
          ),
        );
      }
    }
    return h;
  }

  /// Hifenizador de [languageTag], ou `null` sem padrões, sem diagnóstico:
  /// para a palavra que não cabe na linha, onde ninguém pediu `hyphens: auto`.
  Hyphenator? peek(String languageTag) {
    final tag = languageTag.toLowerCase();
    return _byTag.containsKey(tag) ? _byTag[tag] : _lookup(languageTag);
  }
}

/// Hífen condicional (U+00AD, `&shy;`).
const int kSoftHyphen = 0x00AD;

/// Palavra candidata: letras (`\p{L}`) com apóstrofos (`'` ou U+2019) só
/// entre letras. O U+00AD entra no casamento para que a palavra que já o
/// tenha seja reconhecida inteira e pulada.
final RegExp _word = RegExp(
  "[\\p{L}\u00AD]+(?:['\u2019][\\p{L}\u00AD]+)*",
  unicode: true,
);

/// Trecho sem espaço: a unidade em que se decide se é endereço.
final RegExp _run = RegExp(r'\S+', unicode: true);

/// Dígito ou `_` colado à palavra: a palavra é "mista" (`COVID19abc`,
/// `nome_de_variavel`) e não se hifeniza.
final RegExp _mixedNeighbor = RegExp(r'[\p{N}_]', unicode: true);

/// Trecho com cara de URL ou e-mail: contém `://`, `www.` ou `@` e `.`.
bool _looksLikeAddress(String run) =>
    run.contains('://') ||
    run.contains('www.') ||
    run.contains('WWW.') ||
    (run.contains('@') && run.contains('.'));

/// Insere U+00AD em [text] nos pontos de quebra de [h].
///
/// Só em palavras de letras (com apóstrofos internos) que tenham pelo menos
/// `leftMin + rightMin` letras e nenhum U+00AD já presente (respeita a
/// hifenização manual do autor). Não hifeniza palavra colada a dígito ou
/// `_`, nem nada dentro de um trecho sem espaço que pareça URL ou e-mail.
/// Sem nenhuma inserção, devolve [text].
String insertSoftHyphens(String text, Hyphenator h) {
  final minLetters = h.leftMin + h.rightMin;
  StringBuffer? out;
  var copied = 0;
  for (final runMatch in _run.allMatches(text)) {
    if (runMatch.end - runMatch.start < minLetters) continue;
    final run = runMatch[0]!;
    if (_looksLikeAddress(run)) continue;
    final base = runMatch.start;
    for (final match in _word.allMatches(run)) {
      final start = match.start;
      final end = match.end;
      if (end - start < minLetters) continue;
      if (start > 0 && _mixedNeighbor.hasMatch(_charBefore(run, start))) {
        continue;
      }
      if (end < run.length && _mixedNeighbor.hasMatch(_charAt(run, end))) {
        continue;
      }
      final word = match[0]!;
      if (word.contains('­')) continue;
      final points = h.breakpoints(word);
      if (points.isEmpty) continue;
      out ??= StringBuffer();
      out.write(text.substring(copied, base + start));
      var last = 0;
      for (final p in points) {
        out
          ..write(word.substring(last, p))
          ..writeCharCode(kSoftHyphen);
        last = p;
      }
      out.write(word.substring(last));
      copied = base + end;
    }
  }
  if (out == null) return text;
  out.write(text.substring(copied));
  return out.toString();
}

/// Caractere (code point inteiro) que termina antes de [i].
String _charBefore(String s, int i) {
  final low = s.codeUnitAt(i - 1);
  if (i >= 2 && low >= 0xDC00 && low <= 0xDFFF) return s.substring(i - 2, i);
  return s.substring(i - 1, i);
}

/// Caractere (code point inteiro) que começa em [i].
String _charAt(String s, int i) {
  final high = s.codeUnitAt(i);
  if (i + 1 < s.length && high >= 0xD800 && high <= 0xDBFF) {
    return s.substring(i, i + 2);
  }
  return s.substring(i, i + 1);
}
