import 'dart:io';

import 'package:path/path.dart' as p;

/// Pasta `readers/` (pai do pacote do driver).
///
/// Procura, a partir de `Platform.script` (e, se ele não for um arquivo, como
/// sob `dart test`, a partir do diretório atual), o primeiro ancestral que
/// tem `driver/pubspec.yaml` e `campaign.yaml`.
Directory readersRoot() {
  final starts = <String>[];
  final script = Platform.script;
  if (script.scheme == 'file') starts.add(p.dirname(script.toFilePath()));
  starts.add(Directory.current.path);
  for (final start in starts) {
    var dir = p.normalize(p.absolute(start));
    while (true) {
      if (File(p.join(dir, 'driver', 'pubspec.yaml')).existsSync() &&
          File(p.join(dir, 'campaign.yaml')).existsSync()) {
        return Directory(dir);
      }
      final parent = p.dirname(dir);
      if (parent == dir) break;
      dir = parent;
    }
  }
  throw StateError(
    'Não achei a pasta readers/ (com driver/pubspec.yaml e campaign.yaml) '
    'a partir de ${Platform.script} nem de ${Directory.current.path}.',
  );
}

/// `readers/hosts/<id>`.
String hostDir(String id) => p.join(readersRoot().path, 'hosts', id);

/// `readers/results/<campaign>`.
String resultsDir(String campaign) =>
    p.join(readersRoot().path, 'results', campaign);

/// `readers/campaign.yaml`.
String campaignYamlPath() => p.join(readersRoot().path, 'campaign.yaml');

/// `readers/builds` (o registro versionado dos builds).
String buildsDir() => p.join(readersRoot().path, 'builds');
