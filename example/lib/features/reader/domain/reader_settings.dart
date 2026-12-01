import 'package:galley/galley.dart';

/// Tema de leitura escolhido no painel.
enum ReaderThemeKind {
  /// Fundo claro.
  light('Claro'),

  /// Fundo sépia.
  sepia('Sépia'),

  /// Fundo escuro.
  dark('Escuro'),

  /// Três cores escolhidas pelo usuário.
  custom('Personalizado');

  const ReaderThemeKind(this.label);

  /// Nome mostrado no painel.
  final String label;
}

/// Família de fonte do texto.
enum ReaderFontKind {
  /// A fonte padrão do sistema.
  system('Sistema'),

  /// Uma fonte com serifa.
  serif('Serifa');

  const ReaderFontKind(this.label);

  /// Nome mostrado no painel.
  final String label;
}

/// Cores (ARGB) de um tema.
typedef ThemeColors = ({int background, int text, int link});

/// Faixas dos controles do painel (as mesmas do leitor do readlivra).
abstract final class ReaderRanges {
  /// Tamanho da fonte, em px.
  static const (double, double) fontSize = (12, 28);

  /// Entrelinha (multiplicador).
  static const (double, double) lineHeight = (1.1, 2.2);

  /// Espaço entre letras, em px.
  static const (double, double) letterSpacing = (-0.5, 3);

  /// Espaço entre parágrafos, em px.
  static const (double, double) paragraphSpacing = (0, 36);

  /// Margem da página, em px.
  static const (double, double) margin = (8, 44);
}

/// Configurações de leitura do app (estado de UI, imutável).
///
/// O pacote não tem `copyWith` para `GalleyLayout`: o app guarda os valores
/// brutos aqui e constrói `ReaderPreferences` e `GalleyLayout` novos a cada
/// mudança.
class ReaderSettings {
  /// Configurações; o padrão é um leitor claro, de 18 px.
  const ReaderSettings({
    this.fontSize = 18,
    this.lineHeight = 1.5,
    this.letterSpacing = 0,
    this.paragraphSpacing = 8,
    this.margin = 24,
    this.textAlign = ReaderTextAlign.start,
    this.themeKind = ReaderThemeKind.light,
    this.custom = (background: 0xFF1E2A35, text: 0xFFE8E1D0, link: 0xFFF2A65A),
    this.fontKind = ReaderFontKind.system,
    this.mode = ReadingMode.singlePage,
  });

  /// Tamanho da fonte, em px (forçado sobre o livro).
  final double fontSize;

  /// Entrelinha (multiplicador).
  final double lineHeight;

  /// Espaço entre letras, em px.
  final double letterSpacing;

  /// Espaço entre parágrafos, em px.
  final double paragraphSpacing;

  /// Margem da página, em px.
  final double margin;

  /// Alinhamento do texto.
  final ReaderTextAlign textAlign;

  /// Tema escolhido.
  final ReaderThemeKind themeKind;

  /// Cores do tema personalizado.
  final ThemeColors custom;

  /// Família da fonte.
  final ReaderFontKind fontKind;

  /// Modo de leitura.
  final ReadingMode mode;

  /// Cores do tema em vigor.
  ThemeColors get colors => switch (themeKind) {
    ReaderThemeKind.light => (
      background: 0xFFFFFFFF,
      text: 0xFF1A1A1A,
      link: 0xFF1A5FB4,
    ),
    ReaderThemeKind.sepia => (
      background: 0xFFF4ECD8,
      text: 0xFF5B4636,
      link: 0xFF8A4B14,
    ),
    ReaderThemeKind.dark => (
      background: 0xFF121212,
      text: 0xFFD6D6D6,
      link: 0xFF8AB4F8,
    ),
    ReaderThemeKind.custom => custom,
  };

  /// Cópia com os campos trocados.
  ReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    double? letterSpacing,
    double? paragraphSpacing,
    double? margin,
    ReaderTextAlign? textAlign,
    ReaderThemeKind? themeKind,
    ThemeColors? custom,
    ReaderFontKind? fontKind,
    ReadingMode? mode,
  }) => ReaderSettings(
    fontSize: fontSize ?? this.fontSize,
    lineHeight: lineHeight ?? this.lineHeight,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    paragraphSpacing: paragraphSpacing ?? this.paragraphSpacing,
    margin: margin ?? this.margin,
    textAlign: textAlign ?? this.textAlign,
    themeKind: themeKind ?? this.themeKind,
    custom: custom ?? this.custom,
    fontKind: fontKind ?? this.fontKind,
    mode: mode ?? this.mode,
  );

  /// As preferências do Galley: tudo forçado sobre o estilo do livro.
  ///
  /// Espaço entre parágrafos e entre letras são `em` no pacote; o painel
  /// trabalha em px, então divide pelo tamanho da fonte.
  ReaderPreferences toPreferences() {
    const force = PreferencePolicy.force;
    final c = colors;
    return ReaderPreferences(
      fontFamily: fontKind == ReaderFontKind.serif
          ? const Preference('serif', policy: force)
          : null,
      fontSize: Preference(fontSize, policy: force),
      lineHeight: Preference(lineHeight, policy: force),
      paragraphSpacing: Preference(paragraphSpacing / fontSize, policy: force),
      letterSpacing: Preference(letterSpacing / fontSize, policy: force),
      textAlign: Preference(textAlign, policy: force),
      theme: Preference(
        ReaderTheme(background: c.background, text: c.text, link: c.link),
        policy: force,
      ),
    );
  }

  /// O layout do Galley para estas configurações.
  GalleyLayout toLayout() =>
      GalleyLayout(mode: mode, margins: PageInsets.all(margin));
}
