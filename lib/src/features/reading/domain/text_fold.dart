/// Dobra de caixa e de acentos por unidade de código, para a busca no
/// livro ("acao" acha "ação"), sem dependência de ICU: os dados vêm de
/// uma tabela gerada do UnicodeData por `tool/unicode_fold/`.
///
/// Esta camada (domain) define só a estrutura e a consulta; os dados e a
/// instância ficam em `data/fold_table_data.dart`, e quem usa injeta a
/// tabela.
library;

import 'dart:typed_data';

import '../../../core/text/windows_1252.dart';

/// `и` e `И`: com a breve combinante seguinte (NFD) são `й`/`Й`.
const int kCyrillicI = 0x0438;

/// Ver [kCyrillicI].
const int kCyrillicCapitalI = 0x0418;

/// `true` se [c] é branco Unicode (separadores `Zs`, `Zl`, `Zp` e os
/// controles de espaço).
bool isFoldSpace(int c) {
  if (c <= 0x20) return c == 0x20 || (c >= 0x09 && c <= 0x0D);
  if (c < 0x85) return false;
  return c == 0x85 ||
      c == 0xA0 ||
      c == 0x1680 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x202F ||
      c == 0x205F ||
      c == 0x3000;
}

/// `true` se [c] é controle (`Cc`) ou o hífen opcional U+00AD, que a
/// consulta descarta.
bool isFoldControl(int c) => c < 0x20 || (c >= 0x7F && c <= 0x9F) || c == 0xAD;

/// `ʼ` (letra apóstrofo), também o começo da dobra de caixa de `ŉ`.
const int kModifierApostrophe = 0x02BC;

/// `true` se [c] é invisível de largura zero sem valor de grafia, que a
/// busca ignora: U+200B, U+2060 e U+FEFF. U+200C e U+200D ficam de fora:
/// mudam a palavra (persa, línguas da Índia) ou o emoji.
bool isSearchIgnorable(int c) => c == 0x200B || c == 0x2060 || c == 0xFEFF;

/// A aspa ou o apóstrofo reto que [c] vale na busca (`’` → `'`, `“` →
/// `"`), ou o próprio [c]. Só para a busca: as citações salvas distinguem
/// o tipo de aspa.
int foldSearchQuote(int c) {
  if (c >= 0x2018 && c <= 0x201F) return c <= 0x201B ? 0x27 : 0x22;
  if (c == 0x2039 || c == 0x203A || c == kModifierApostrophe) return 0x27;
  return c == 0xAB || c == 0xBB ? 0x22 : c;
}

/// Tabela de dobra decodificada de três `String`s compactas.
///
/// **Formato.** Cada `String` é uma sequência de registros
/// `[unidade][n][n unidades]`: a unidade de código de origem, o número de
/// unidades da substituição como dígito ASCII (`'0'` a `'9'`) e a
/// substituição. `n = 0` é "removida". Só BMP.
///
/// - `caseData`: dobra de caixa completa (`CaseFolding.txt`, status `C` e
///   `F`), um U+0000 de separador e, depois dele, a seção **"sempre"**: as
///   ligaduras U+FB00–U+FB06, expandidas com qualquer opção (não são caixa
///   nem acento).
/// - `baseData`: a letra base (sem marcas) de cada caractere decomposto, e
///   `n = 0` para cada marca `Mn` das faixas cobertas.
/// - `decompositionData`: a decomposição canônica completa (1 a 4
///   unidades), para texto NFC e NFD se encontrarem.
///
/// A consulta é por arranjo direto para U+0000–U+1FFF e por mapa para
/// U+FB00–U+FB4F, montados na primeira chamada de cada combinação de
/// opções; o resto do BMP sai inalterado.
final class FoldTable {
  /// Tabela dos dados [caseData], [baseData] e [decompositionData] (formato
  /// na doc da classe). A decodificação fica para a primeira consulta.
  FoldTable.decode(String caseData, String baseData, String decompositionData)
    : _caseData = caseData,
      _baseData = baseData,
      _decompositionData = decompositionData;

  final String _caseData;
  final String _baseData;
  final String _decompositionData;

  /// Fim (exclusivo) da faixa de consulta direta.
  static const int _directEnd = 0x2000;
  static const int _presentationStart = 0xFB00;
  static const int _presentationEnd = 0xFB50;

  late final _Records _records = _Records.parse(
    _caseData,
    _baseData,
    _decompositionData,
  );

  /// Resultado pronto por combinação de opções (índice `caixa | acento<<1`).
  final List<_Resolved?> _resolved = List<_Resolved?>.filled(4, null);

  /// A dobra de [codeUnit]: `null` = inalterada, `''` = removida, senão a
  /// substituição (1 a 4 unidades).
  ///
  /// Com [foldDiacritics], a letra base, sem marcas; sem ele, a
  /// decomposição canônica completa (marcas mantidas). Depois, com
  /// [foldCase], a caixa de cada unidade (`Á` → `a`). As ligaduras da seção
  /// "sempre" expandem com qualquer opção.
  String? foldUnit(
    int codeUnit, {
    required bool foldCase,
    required bool foldDiacritics,
  }) {
    final index = (foldCase ? 1 : 0) | (foldDiacritics ? 2 : 0);
    final resolved = _resolved[index] ??= _resolve(foldCase, foldDiacritics);
    if (codeUnit >= 0 && codeUnit < _directEnd) {
      return resolved.direct[codeUnit];
    }
    if (codeUnit >= _presentationStart && codeUnit < _presentationEnd) {
      return resolved.presentation[codeUnit];
    }
    return null;
  }

  /// A tabela do laço quente da normalização, por unidade abaixo de
  /// U+2000, nas opções dadas: a própria unidade (inalterada), a substituta
  /// de uma unidade, ou 0xFFFF para as que o laço trata à parte: removida,
  /// expandida, branco ([isFoldSpace]), controle ([isFoldControl]) e, com
  /// [foldDiacritics], `и`/`И` (que podem juntar com a breve seguinte).
  ///
  /// Há uma tabela por modo. Na da busca, as aspas e o apóstrofo abaixo de
  /// U+2000 já saem retos ([foldSearchQuote]). Na das citações ([quote]), os
  /// controles U+0080–U+009F já saem como a dobra do caractere windows-1252
  /// deles ([windows1252OfControl]), se ela tem uma unidade.
  Uint16List singleUnitFolds({
    required bool foldCase,
    required bool foldDiacritics,
    required bool quote,
  }) {
    final index = (foldCase ? 1 : 0) | (foldDiacritics ? 2 : 0);
    final resolved = _resolved[index] ??= _resolve(foldCase, foldDiacritics);
    return quote ? resolved.quoteSingle : resolved.searchSingle;
  }

  _Resolved _resolve(bool foldCase, bool foldDiacritics) {
    final r = _records;
    final direct = List<String?>.filled(_directEnd, null);
    final presentation = <int, String>{};
    for (final unit in r.keys) {
      final folded = _fold(unit, foldCase, foldDiacritics);
      if (folded == null) continue;
      if (unit < _directEnd) {
        direct[unit] = folded;
      } else if (unit >= _presentationStart && unit < _presentationEnd) {
        presentation[unit] = folded;
      }
    }
    final single = Uint16List(_directEnd);
    for (var u = 0; u < _directEnd; u++) {
      if (isFoldSpace(u) ||
          isFoldControl(u) ||
          (foldDiacritics && (u == kCyrillicI || u == kCyrillicCapitalI))) {
        single[u] = 0xFFFF;
        continue;
      }
      final f = direct[u];
      single[u] = f == null ? u : (f.length == 1 ? f.codeUnitAt(0) : 0xFFFF);
    }
    return _Resolved(direct, presentation, single);
  }

  String? _fold(int unit, bool foldCase, bool foldDiacritics) {
    final r = _records;
    final self = String.fromCharCode(unit);
    var s = (foldDiacritics ? r.base[unit] : r.decomposition[unit]) ?? self;
    if (foldCase) s = _mapUnits(s, r.caseFold);
    s = _mapUnits(s, r.always);
    return s == self ? null : s;
  }

  static String _mapUnits(String s, Map<int, String> map) {
    if (s.isEmpty) return s;
    if (s.length == 1) return map[s.codeUnitAt(0)] ?? s;
    final out = StringBuffer();
    for (final unit in s.codeUnits) {
      final m = map[unit];
      if (m == null) {
        out.writeCharCode(unit);
      } else {
        out.write(m);
      }
    }
    return out.toString();
  }
}

final class _Resolved {
  _Resolved(this.direct, this.presentation, this.single);

  final List<String?> direct;
  final Map<int, String> presentation;
  final Uint16List single;

  /// [single] com as aspas e o apóstrofo retos, para a busca.
  late final Uint16List searchSingle = () {
    final out = Uint16List.fromList(single);
    for (final u in const [0xAB, 0xBB, kModifierApostrophe]) {
      out[u] = foldSearchQuote(u);
    }
    return out;
  }();

  /// [single] com os controles U+0080–U+009F lidos como windows-1252, para
  /// as citações.
  late final Uint16List quoteSingle = () {
    final out = Uint16List.fromList(single);
    for (var u = 0x80; u <= 0x9F; u++) {
      final c = windows1252OfControl(u);
      if (c == u) continue;
      final f = c < direct.length ? direct[c] : null;
      out[u] = f == null ? c : (f.length == 1 ? f.codeUnitAt(0) : 0xFFFF);
    }
    return out;
  }();
}

/// Os registros decodificados das três `String`s.
final class _Records {
  _Records(this.caseFold, this.always, this.base, this.decomposition);

  factory _Records.parse(String caseData, String baseData, String decomp) {
    final separator = caseData.indexOf('\u0000');
    final caseEnd = separator < 0 ? caseData.length : separator;
    return _Records(
      _parse(caseData, 0, caseEnd),
      separator < 0
          ? const <int, String>{}
          : _parse(caseData, separator + 1, caseData.length),
      _parse(baseData, 0, baseData.length),
      _parse(decomp, 0, decomp.length),
    );
  }

  final Map<int, String> caseFold;
  final Map<int, String> always;
  final Map<int, String> base;
  final Map<int, String> decomposition;

  /// Toda unidade com algum registro.
  Iterable<int> get keys => <int>{
    ...caseFold.keys,
    ...always.keys,
    ...base.keys,
    ...decomposition.keys,
  };

  static Map<int, String> _parse(String data, int start, int end) {
    final map = <int, String>{};
    var i = start;
    while (i < end) {
      if (i + 1 >= end) {
        throw FormatException('registro de dobra truncado', data, i);
      }
      final unit = data.codeUnitAt(i);
      final n = data.codeUnitAt(i + 1) - 0x30;
      if (n < 0 || n > 9 || i + 2 + n > end) {
        throw FormatException('registro de dobra inválido', data, i);
      }
      map[unit] = data.substring(i + 2, i + 2 + n);
      i += 2 + n;
    }
    return map;
  }
}
