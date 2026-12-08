/// Leitura tolerante do JSON versionado (spec §10), comum ao [EpubMetadata]
/// e ao [EpubInfo]: um só lugar para as regras do formato.
///
/// - aceita o que o `jsonDecode` devolve (`Map<String, dynamic>`,
///   `List<dynamic>`, inteiros como `2.0`);
/// - chave desconhecida é ignorada e `null` vale ausente;
/// - tipo errado, campo obrigatório ausente, enum desconhecido ou `v` fora
///   do suportado lançam [FormatException] com o caminho da chave a partir
///   da raiz do documento (`$.metadata.titles[0].text`), sem tipos internos
///   do Dart na mensagem.
///
/// Biblioteca interna: não é exportada pelo pacote.
///
/// @docImport '../models/epub_info.dart';
/// @docImport '../models/epub_metadata.dart';
library;

/// Versão atual do esquema JSON (metadados e info).
const int kMetadataJsonVersion = 1;

/// Objeto JSON em leitura, com o caminho até ele para as mensagens de erro.
final class JsonReader {
  JsonReader._(this._map, this._path, this._label);

  /// Exige que [json] seja um mapa (de qualquer tipo de chave e valor).
  ///
  /// [path] é o caminho deste objeto a partir da raiz do documento e
  /// [label] o prefixo das mensagens (os objetos filhos herdam os dois).
  factory JsonReader.of(
    Object? json, {
    String path = r'$',
    required String label,
  }) {
    if (json is! Map) {
      throw FormatException(
        '$label: $path deve ser um objeto, veio ${_kind(json)}',
      );
    }
    return JsonReader._(json, path, label);
  }

  final Map<Object?, Object?> _map;
  final String _path;
  final String _label;

  String _at(String key) => '$_path.$key';

  /// Erro com o caminho de [key].
  FormatException error(String key, String problem) =>
      FormatException('$_label: ${_at(key)} $problem');

  /// Exige `v` inteiro entre 1 e [kMetadataJsonVersion].
  void checkVersion() {
    final v = optInt('v');
    if (v == null) throw error('v', 'obrigatório ausente');
    if (v < 1 || v > kMetadataJsonVersion) {
      throw error(
        'v',
        'versão $v não suportada (máximo $kMetadataJsonVersion)',
      );
    }
  }

  /// Texto obrigatório.
  String string(String key) =>
      optString(key) ?? (throw error(key, 'obrigatório ausente'));

  /// Texto opcional.
  String? optString(String key) {
    final v = _map[key];
    if (v == null || v is String) return v as String?;
    throw error(key, 'deve ser texto, veio ${_kind(v)}');
  }

  /// Booleano obrigatório.
  bool boolean(String key) {
    final v = _map[key];
    if (v == null) throw error(key, 'obrigatório ausente');
    if (v is bool) return v;
    throw error(key, 'deve ser booleano, veio ${_kind(v)} ($v)');
  }

  /// Inteiro opcional; aceita `double` finito sem parte fracionária.
  int? optInt(String key) {
    final v = _map[key];
    if (v == null) return null;
    final n = _integral(v);
    if (n != null) return n;
    throw error(key, 'deve ser inteiro, veio ${_kind(v)} ($v)');
  }

  /// Número finito opcional.
  double? optDouble(String key) {
    final v = _map[key];
    if (v == null) return null;
    if (v is num && v.isFinite) return v.toDouble();
    throw error(key, 'deve ser número finito, veio ${_kind(v)} ($v)');
  }

  /// Objeto aninhado opcional.
  JsonReader? optObj(String key) {
    final v = _map[key];
    return v == null ? null : JsonReader.of(v, path: _at(key), label: _label);
  }

  /// Objeto aninhado obrigatório.
  JsonReader obj(String key) =>
      optObj(key) ?? (throw error(key, 'obrigatório ausente'));

  /// Valor de enum pelo nome de fio; desconhecido lança [FormatException].
  T? enumValue<T extends Enum>(
    String key,
    T? Function(String wire) parse, {
    bool required = true,
  }) {
    final wire = required ? string(key) : optString(key);
    if (wire == null) return null;
    return parse(wire) ?? (throw error(key, 'valor desconhecido "$wire"'));
  }

  List<Object?> _rawList(String key) {
    final v = _map[key];
    if (v == null) return const [];
    if (v is List) return v;
    throw error(key, 'deve ser lista, veio ${_kind(v)}');
  }

  /// Lista de textos; ausente vale vazia.
  List<String> strings(String key) {
    final raw = _rawList(key);
    return [
      for (var i = 0; i < raw.length; i++)
        if (raw[i] case final String s)
          s
        else
          throw error('$key[$i]', 'deve ser texto, veio ${_kind(raw[i])}'),
    ];
  }

  /// Lista de objetos decodificados por [decode]; ausente vale vazia.
  List<T> list<T>(String key, T Function(JsonReader) decode) {
    final raw = _rawList(key);
    return [
      for (var i = 0; i < raw.length; i++)
        decode(JsonReader.of(raw[i], path: '${_at(key)}[$i]', label: _label)),
    ];
  }

  /// Objeto de textos; ausente vale vazio.
  Map<String, String> stringMap(String key) {
    final v = _map[key];
    if (v == null) return const {};
    if (v is! Map) throw error(key, 'deve ser objeto, veio ${_kind(v)}');
    final out = <String, String>{};
    for (final MapEntry(key: k, value: s) in v.entries) {
      if (k is! String) {
        throw error(key, 'deve ter chaves de texto, veio ${_kind(k)}');
      }
      if (s is! String) {
        throw error('$key.$k', 'deve ser texto, veio ${_kind(s)}');
      }
      out[k] = s;
    }
    return out;
  }
}

/// [v] como inteiro, se for `int` ou `double` finito sem parte fracionária.
int? _integral(Object v) {
  if (v is int) return v;
  if (v is double && v.isFinite && v == v.truncateToDouble()) return v.toInt();
  return null;
}

/// Tipo JSON de [v] para as mensagens (nunca o `runtimeType`).
String _kind(Object? v) => switch (v) {
  null => 'null',
  String() => 'texto',
  bool() => 'booleano',
  num() => 'número',
  List() => 'lista',
  Map() => 'objeto',
  _ => 'valor não JSON',
};
