import 'package:meta/meta.dart';

/// Política de uma preferência do leitor (spec §8.7).
enum PreferencePolicy {
  /// "Editora": a preferência não age; vale o livro.
  publisher,

  /// "Ajustar" (padrão): opera sobre o valor da editora, em geral só no
  /// texto corrido.
  adjust,

  /// "Forçar": substitui o valor da editora em tudo.
  force,
}

/// Valor escolhido pelo leitor com a sua [policy].
@immutable
final class Preference<T> {
  /// Cria a preferência.
  const Preference(this.value, {this.policy = PreferencePolicy.adjust});

  /// O valor (o significado depende da preferência e da política).
  final T value;

  /// Como o valor é aplicado.
  final PreferencePolicy policy;

  @override
  bool operator ==(Object other) =>
      other is Preference<T> && other.value == value && other.policy == policy;

  @override
  int get hashCode => Object.hash(value, policy);

  @override
  String toString() => 'Preference($value, $policy)';
}

/// Tema do leitor: cores ARGB (`0xAARRGGBB`) de fundo, texto e links.
@immutable
final class ReaderTheme {
  /// Cria o tema.
  const ReaderTheme({
    required this.background,
    required this.text,
    required this.link,
    this.searchHighlight,
    this.speechHighlight,
  });

  /// Cor do fundo da página.
  final int background;

  /// Cor do texto.
  final int text;

  /// Cor dos links.
  final int link;

  /// Cor ARGB do resultado de busca escolhido; `null` = derivada.
  final int? searchHighlight;

  /// Cor ARGB da frase falada; `null` = derivada.
  final int? speechHighlight;

  @override
  bool operator ==(Object other) =>
      other is ReaderTheme &&
      other.background == background &&
      other.text == text &&
      other.link == link &&
      other.searchHighlight == searchHighlight &&
      other.speechHighlight == speechHighlight;

  @override
  int get hashCode =>
      Object.hash(background, text, link, searchHighlight, speechHighlight);
}

/// Alinhamento escolhido pelo leitor.
enum ReaderTextAlign {
  /// Início da linha.
  start,

  /// Fim da linha.
  end,

  /// À esquerda.
  left,

  /// À direita.
  right,

  /// Centralizado.
  center,

  /// Justificado.
  justify,
}

/// Campos de [ReaderPreferences] que `copyWith(clear: ...)` pode limpar.
enum ReaderPreferenceField {
  /// [ReaderPreferences.fontFamily].
  fontFamily,

  /// [ReaderPreferences.fontSize].
  fontSize,

  /// [ReaderPreferences.lineHeight].
  lineHeight,

  /// [ReaderPreferences.paragraphSpacing].
  paragraphSpacing,

  /// [ReaderPreferences.textIndent].
  textIndent,

  /// [ReaderPreferences.textAlign].
  textAlign,

  /// [ReaderPreferences.hyphenation].
  hyphenation,

  /// [ReaderPreferences.wordSpacing].
  wordSpacing,

  /// [ReaderPreferences.letterSpacing].
  letterSpacing,

  /// [ReaderPreferences.theme].
  theme,
}

/// Preferências do leitor (spec §8.7). Cada uma é opcional: `null` = vale a
/// editora. Sem preferência alguma ([none]), o resultado é idêntico ao do
/// livro.
///
/// Só o modelo: a passada que aplica as preferências é feita no `restyle`.
/// Ela ignora valores numéricos não finitos (NaN, ±∞), fator de fonte e
/// entrelinha ≤ 0, e limita os demais a ±1e9 (ver `PreferencePass`).
@immutable
final class ReaderPreferences {
  /// Cria as preferências.
  const ReaderPreferences({
    this.fontFamily,
    this.preserveHeadingFonts = false,
    this.fontSize,
    this.lineHeight,
    this.paragraphSpacing,
    this.textIndent,
    this.textAlign,
    this.hyphenation,
    this.wordSpacing,
    this.letterSpacing,
    this.theme,
    this.genericFamilies = const {},
  });

  /// Nenhuma preferência: vale o livro.
  static const ReaderPreferences none = ReaderPreferences();

  /// Família da fonte (nome já registrado no Flutter).
  final Preference<String>? fontFamily;

  /// Se os títulos mantêm a fonte da editora quando [fontFamily] age.
  final bool preserveHeadingFonts;

  /// Tamanho da fonte: fator em "ajustar", px do texto corrido em "forçar".
  final Preference<double>? fontSize;

  /// Espaçamento entre linhas (multiplicador em "ajustar").
  final Preference<double>? lineHeight;

  /// Espaçamento entre parágrafos, em `em`.
  final Preference<double>? paragraphSpacing;

  /// Recuo da primeira linha, em `em`.
  final Preference<double>? textIndent;

  /// Alinhamento.
  final Preference<ReaderTextAlign>? textAlign;

  /// Hifenização ligada ou desligada.
  final Preference<bool>? hyphenation;

  /// Acréscimo relativo de espaço entre palavras.
  final Preference<double>? wordSpacing;

  /// Acréscimo relativo de espaço entre letras.
  final Preference<double>? letterSpacing;

  /// Tema de cores.
  final Preference<ReaderTheme>? theme;

  /// Mapeamento das famílias genéricas (`serif`, `monospace`...) para
  /// famílias registradas no app.
  final Map<String, String> genericFamilies;

  /// Cópia com os campos dados trocados; os de [clear] voltam a `null`
  /// (vale a editora). [clear] vence um valor novo do mesmo campo.
  ReaderPreferences copyWith({
    Preference<String>? fontFamily,
    bool? preserveHeadingFonts,
    Preference<double>? fontSize,
    Preference<double>? lineHeight,
    Preference<double>? paragraphSpacing,
    Preference<double>? textIndent,
    Preference<ReaderTextAlign>? textAlign,
    Preference<bool>? hyphenation,
    Preference<double>? wordSpacing,
    Preference<double>? letterSpacing,
    Preference<ReaderTheme>? theme,
    Map<String, String>? genericFamilies,
    Set<ReaderPreferenceField> clear = const {},
  }) {
    bool c(ReaderPreferenceField f) => clear.contains(f);
    return ReaderPreferences(
      fontFamily: c(ReaderPreferenceField.fontFamily)
          ? null
          : fontFamily ?? this.fontFamily,
      preserveHeadingFonts: preserveHeadingFonts ?? this.preserveHeadingFonts,
      fontSize: c(ReaderPreferenceField.fontSize)
          ? null
          : fontSize ?? this.fontSize,
      lineHeight: c(ReaderPreferenceField.lineHeight)
          ? null
          : lineHeight ?? this.lineHeight,
      paragraphSpacing: c(ReaderPreferenceField.paragraphSpacing)
          ? null
          : paragraphSpacing ?? this.paragraphSpacing,
      textIndent: c(ReaderPreferenceField.textIndent)
          ? null
          : textIndent ?? this.textIndent,
      textAlign: c(ReaderPreferenceField.textAlign)
          ? null
          : textAlign ?? this.textAlign,
      hyphenation: c(ReaderPreferenceField.hyphenation)
          ? null
          : hyphenation ?? this.hyphenation,
      wordSpacing: c(ReaderPreferenceField.wordSpacing)
          ? null
          : wordSpacing ?? this.wordSpacing,
      letterSpacing: c(ReaderPreferenceField.letterSpacing)
          ? null
          : letterSpacing ?? this.letterSpacing,
      theme: c(ReaderPreferenceField.theme) ? null : theme ?? this.theme,
      genericFamilies: genericFamilies ?? this.genericFamilies,
    );
  }

  /// `true` se a única diferença para [other] é o [theme] (só as cores
  /// mudam; a geometria não precisa ser refeita).
  bool onlyColorsDiffer(ReaderPreferences other) =>
      theme != other.theme &&
      copyWith(clear: {ReaderPreferenceField.theme}) ==
          other.copyWith(clear: {ReaderPreferenceField.theme});

  @override
  bool operator ==(Object other) =>
      other is ReaderPreferences &&
      other.fontFamily == fontFamily &&
      other.preserveHeadingFonts == preserveHeadingFonts &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.paragraphSpacing == paragraphSpacing &&
      other.textIndent == textIndent &&
      other.textAlign == textAlign &&
      other.hyphenation == hyphenation &&
      other.wordSpacing == wordSpacing &&
      other.letterSpacing == letterSpacing &&
      other.theme == theme &&
      _mapEquals(other.genericFamilies, genericFamilies);

  @override
  int get hashCode => Object.hash(
    fontFamily,
    preserveHeadingFonts,
    fontSize,
    lineHeight,
    paragraphSpacing,
    textIndent,
    textAlign,
    hyphenation,
    wordSpacing,
    letterSpacing,
    theme,
    // Independe da ordem de inserção: soma dos hashes das entradas.
    genericFamilies.entries.fold<int>(
      0,
      (h, e) => h + Object.hash(e.key, e.value),
    ),
  );
}

bool _mapEquals(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
  }
  return true;
}
