/// As cenas de vitrine da landing: cada uma vira um EPUB de um capítulo,
/// aberto pelo motor real do Galley e capturado como uma página.
library;

import 'package:galley/galley.dart';

/// Família da Noto Serif (regular, itálico e negrito) registrada pelo teste.
const String kSerifFamily = 'Noto Serif';

/// Família da Noto Naskh Arabic registrada pelo teste.
const String kArabicFamily = 'Noto Naskh Arabic';

/// Família da Noto Serif Hebrew registrada pelo teste.
const String kHebrewFamily = 'Noto Serif Hebrew';

/// Família da Noto Serif CJK JP (primeira fonte da coleção `.ttc`).
const String kCjkFamily = 'Noto Serif CJK JP';

/// Uma página de vitrine: o capítulo (corpo XHTML e CSS), a língua, as
/// preferências do leitor e as famílias de reserva do layout.
final class ShowcaseScene {
  /// Cria a cena.
  const ShowcaseScene({
    required this.name,
    required this.lang,
    required this.css,
    required this.xhtmlBody,
    required this.preferences,
    required this.fallbackFamilies,
  });

  /// Nome do arquivo de saída (sem extensão).
  final String name;

  /// Língua do livro (BCP 47), em `lang`/`xml:lang` e no OPF.
  final String lang;

  /// Folha de estilo do capítulo.
  final String css;

  /// Conteúdo do `<body>` do capítulo.
  final String xhtmlBody;

  /// Preferências do leitor.
  final ReaderPreferences preferences;

  /// `GalleyLayout.fallbackFamilies` da cena.
  final List<String> fallbackFamilies;
}

/// Destaque da cena `highlights`: o trecho (achado pela busca pública) e o
/// estilo.
typedef ShowcaseHighlight = ({String query, HighlightStyle style});

/// Os destaques da cena `highlights`, em dois estilos diferentes.
const List<ShowcaseHighlight> kHighlights = [
  (query: 'Call me Ishmael', style: HighlightStyle.background(0x66F2C14E)),
  (
    query: 'a damp, drizzly November in my soul',
    style: HighlightStyle.underline(0xFFC2410C),
  ),
];

// ------------------------------------------------------------- latina

const String _latinCss = '''
body {
  font-family: "Noto Serif", serif;
  font-size: 17px;
  line-height: 1.5;
  text-align: justify;
  hyphens: auto;
  margin: 0;
}
h1 {
  font-size: 0.8em;
  font-weight: bold;
  letter-spacing: 0.2em;
  text-align: center;
  margin: 1.5em 0 0.4em;
  hyphens: none;
}
h2 {
  font-size: 1.5em;
  font-style: italic;
  font-weight: normal;
  text-align: center;
  margin: 0 0 1.4em;
  hyphens: none;
}
p { margin: 0; text-indent: 1.4em; }
p.first { text-indent: 0; }
''';

// Herman Melville, *Moby-Dick; or, The Whale* (1851), início do capítulo 1
// ("Loomings"). Domínio público.
const String _latinBody = '''
<h1>CHAPTER 1</h1>
<h2>Loomings</h2>
<p class="first">Call me Ishmael. Some years ago—never mind how long precisely—having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world. It is a way I have of driving off the spleen and regulating the circulation. Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul; whenever I find myself involuntarily pausing before coffin warehouses, and bringing up the rear of every funeral I meet; and especially whenever my hypos get such an upper hand of me, that it requires a strong moral principle to prevent me from deliberately stepping into the street, and methodically knocking people’s hats off—then, I account it high time to get to sea as soon as I can. This is my substitute for pistol and ball. With a philosophical flourish Cato throws himself upon his sword; I quietly take to the ship. There is nothing surprising in this. If they but knew it, almost all men in their degree, some time or other, cherish very nearly the same feelings towards the ocean with me.</p>
<p>There now is your insular city of the Manhattoes, belted round by wharves as Indian isles by coral reefs—commerce surrounds it with her surf. Right and left, the streets take you waterward. Its extreme downtown is the battery, where that noble mole is washed by waves, and cooled by breezes, which a few hours previous were out of sight of land. Look at the crowds of water-gazers there.</p>
''';

const ReaderPreferences _latinPreferences = ReaderPreferences(
  hyphenation: Preference(true),
);

/// Tema escuro da cena `dark-theme`.
const ReaderTheme kDarkTheme = ReaderTheme(
  background: 0xFF17181C,
  text: 0xFFDAD5C8,
  link: 0xFF8AB4F8,
);

// ---------------------------------------------------------------- CJK

// Alinhado ao início: justificado, o motor 0.1.0 desencontra base e ruby
// em linha esticada (pendência em docs/PENDENCIAS.md).
const String _cjkCss = '''
body {
  font-family: "Noto Serif CJK JP", serif;
  font-size: 19px;
  line-height: 2;
  text-align: start;
  margin: 0;
}
h1 {
  font-size: 1.5em;
  font-weight: bold;
  text-align: center;
  margin: 1.2em 0 0.2em;
}
p.author { text-align: center; text-indent: 0; margin: 0 0 0.6em; }
h2 { font-size: 1.1em; text-align: center; margin: 0 0 0.6em; }
p { margin: 0; text-indent: 1em; }
''';

// 夏目漱石『吾輩は猫である』(1905)、冒頭。Natsume Sōseki, domínio público
// (texto do Aozora Bunko). Leituras em <ruby> postas pelo construtor.
const String _cjkBody = '''
<h1><ruby>吾輩<rt>わがはい</rt></ruby>は<ruby>猫<rt>ねこ</rt></ruby>である</h1>
<p class="author"><ruby>夏目<rt>なつめ</rt></ruby><ruby>漱石<rt>そうせき</rt></ruby></p>
<h2>一</h2>
<p><ruby>吾輩<rt>わがはい</rt></ruby>は猫である。名前はまだ無い。</p>
<p>どこで<ruby>生<rt>うま</rt></ruby>れたかとんと<ruby>見当<rt>けんとう</rt></ruby>がつかぬ。何でも<ruby>薄暗<rt>うすぐら</rt></ruby>いじめじめした所でニャーニャー泣いていた事だけは<ruby>記憶<rt>きおく</rt></ruby>している。吾輩はここで始めて人間というものを見た。しかもあとで聞くとそれは<ruby>書生<rt>しょせい</rt></ruby>という人間中で一番<ruby>獰悪<rt>どうあく</rt></ruby>な<ruby>種族<rt>しゅぞく</rt></ruby>であったそうだ。この書生というのは時々我々を<ruby>捕<rt>つかま</rt></ruby>えて<ruby>煮<rt>に</rt></ruby>て食うという話である。しかしその当時は何という考もなかったから別段恐しいとも思わなかった。ただ彼の<ruby>掌<rt>てのひら</rt></ruby>に載せられてスーと持ち上げられた時何だかフワフワした感じがあったばかりである。掌の上で少し落ちついて書生の顔を見たのがいわゆる人間というものの<ruby>見始<rt>みはじめ</rt></ruby>であろう。</p>
''';

// ------------------------------------------------------------ RTL

const String _arabicCss = '''
body {
  font-family: "Noto Naskh Arabic", "Noto Serif", serif;
  font-size: 19px;
  line-height: 1.8;
  text-align: start;
  margin: 0;
}
h1 {
  font-size: 1.5em;
  font-weight: normal;
  text-align: center;
  margin: 1.2em 0 0.8em;
}
p { margin: 0 0 0.5em; }
''';

// Texto escrito pelo construtor da vitrine (sem fonte externa); o título
// latino é o de uma obra em domínio público. O trecho latino fica inteiro
// numa linha: partido entre duas linhas, a continuação sai da esquerda para
// a direita no motor 0.1.0 (pendência em docs/PENDENCIAS.md).
const String _arabicBody = '''
<h1>مكتبة في آخر الشارع</h1>
<p>في آخر الشارع القديم مكتبةٌ صغيرة، رفوفها عالية ونوافذها واسعة، وأبوابها مفتوحة من الصباح حتى المساء. يدخلها الناس بهدوء، فيجلس بعضهم قرب النافذة، ويقف آخرون بين الرفوف يقلّبون الصفحات ببطء.</p>
<p>قالت أمينة المكتبة وهي تبتسم: «وصل هذا الكتاب أمس من لندن، وعنوانه The Arabian Nights بالإنجليزية، لكنّ حكاياته عربية الأصل». ثم وضعته على الطاولة بعناية، وفتحته على الصفحة الأولى.</p>
<p>كانت الحكاية الأولى عن تاجر خرج في سفر طويل، وعن جنّيّ ظهر له في الطريق. قرأ الصبيّ السطور الأولى بصوت منخفض، ثم رفع رأسه ونظر إلى النافذة، كأنه يرى البحر من بعيد.</p>
<p>القراءة سفرٌ لا يحتاج إلى حقيبة ولا إلى تذكرة؛ يكفي أن تفتح الكتاب، وأن تترك الكلمات تأخذك إلى حيث تشاء.</p>
''';

const String _hebrewCss = '''
body {
  font-family: "Noto Serif Hebrew", "Noto Serif", serif;
  font-size: 19px;
  line-height: 1.7;
  text-align: start;
  margin: 0;
}
h1 {
  font-size: 1.5em;
  font-weight: normal;
  text-align: center;
  margin: 1.2em 0 0.8em;
}
p { margin: 0 0 0.5em; }
''';

// Texto escrito pelo construtor da vitrine; o terceiro parágrafo resume a
// abertura de *Alice's Adventures in Wonderland* (Lewis Carroll, 1865,
// domínio público). Trecho latino inteiro numa linha, como no árabe.
const String _hebrewBody = '''
<h1>ספרייה בסוף הרחוב</h1>
<p>בסוף הרחוב הישן יש ספרייה קטנה. המדפים גבוהים, החלונות רחבים, והדלתות פתוחות מהבוקר ועד הערב. אנשים נכנסים בשקט; יש שיושבים ליד החלון, ויש שעומדים בין המדפים ומדפדפים לאט.</p>
<p>הספרנית חייכה והניחה על השולחן ספר שהגיע אתמול מלונדון. על הכריכה היה כתוב Alice in Wonderland באותיות זהב. "הספר ישן מאוד," אמרה, "אבל הסיפור עדיין צעיר".</p>
<p>הילדה קראה את השורות הראשונות בקול נמוך: עליסה ישבה ליד אחותה על הגדה והתחילה להשתעמם, ופתאום עבר לידה ארנב לבן עם עיניים ורודות.</p>
<p>קריאה היא מסע שלא צריך בשבילו מזוודה או כרטיס. מספיק לפתוח את הספר ולתת למילים לקחת אותך לאן שהן רוצות.</p>
''';

/// As seis cenas, na ordem da landing.
const List<ShowcaseScene> kScenes = [
  ShowcaseScene(
    name: 'latin-hyphenation',
    lang: 'en',
    css: _latinCss,
    xhtmlBody: _latinBody,
    preferences: _latinPreferences,
    fallbackFamilies: [kSerifFamily],
  ),
  ShowcaseScene(
    name: 'cjk-ruby',
    lang: 'ja',
    css: _cjkCss,
    xhtmlBody: _cjkBody,
    preferences: ReaderPreferences.none,
    fallbackFamilies: [kCjkFamily, kSerifFamily],
  ),
  ShowcaseScene(
    name: 'arabic-rtl',
    lang: 'ar',
    css: _arabicCss,
    xhtmlBody: _arabicBody,
    preferences: ReaderPreferences.none,
    fallbackFamilies: [kArabicFamily, kSerifFamily],
  ),
  ShowcaseScene(
    name: 'hebrew-rtl',
    lang: 'he',
    css: _hebrewCss,
    xhtmlBody: _hebrewBody,
    preferences: ReaderPreferences.none,
    fallbackFamilies: [kHebrewFamily, kSerifFamily],
  ),
  ShowcaseScene(
    name: 'dark-theme',
    lang: 'en',
    css: _latinCss,
    xhtmlBody: _latinBody,
    preferences: ReaderPreferences(
      hyphenation: Preference(true),
      theme: Preference(kDarkTheme),
    ),
    fallbackFamilies: [kSerifFamily],
  ),
  ShowcaseScene(
    name: 'highlights',
    lang: 'en',
    css: _latinCss,
    xhtmlBody: _latinBody,
    // Alinhado ao início pela preferência do leitor: em linha justificada
    // o destaque de várias palavras sai curto no fim (o retângulo não
    // conta o espaço que a justificação acrescenta; pendência em
    // docs/PENDENCIAS.md).
    preferences: ReaderPreferences(
      hyphenation: Preference(true),
      textAlign: Preference(ReaderTextAlign.start),
    ),
    fallbackFamilies: [kSerifFamily],
  ),
];
