import 'dart:convert';
import 'dart:io';

/// Limites da catraca do `wide` (`corpus/pg-wide-limites.json`): o job
/// reprova quando um contador sobe acima do valor daqui. Ao corrigir um
/// defeito, baixe o número no arquivo (no mesmo PR da correção); nunca
/// suba sem entender o caso novo.
final class WideLimits {
  /// Cria os limites.
  const WideLimits({
    required this.conservationExceptions,
    required this.readingTextFailures,
  });

  /// Lê o arquivo [path] (`{"version":1,"conservationExceptions":N,
  /// "readingTextFailures":N}`); lança [FormatException] se malformado.
  factory WideLimits.load(String path) {
    final Object? json = jsonDecode(File(path).readAsStringSync());
    if (json is! Map<String, Object?> || json['version'] != 1) {
      throw FormatException('$path: formato inesperado');
    }
    int field(String name) {
      final v = json[name];
      if (v is! int || v < 0) {
        throw FormatException('$path: "$name" deve ser um inteiro >= 0');
      }
      return v;
    }

    return WideLimits(
      conservationExceptions: field('conservationExceptions'),
      readingTextFailures: field('readingTextFailures'),
    );
  }

  /// Máximo de exceções de conservação (faltas aceitas por corte de
  /// último recurso).
  final int conservationExceptions;

  /// Máximo de capítulos com o texto de leitura fora das páginas.
  final int readingTextFailures;
}
