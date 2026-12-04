import 'dart:io';

import 'package:galley_bench_readers/src/build/native_dependencies.dart';
import 'package:test/test.dart';

void main() {
  const readium = 'org.readium.kotlin-toolkit';

  test('saída real do Gradle (flutter_readium): um grupo, uma versão', () {
    final out = File(
      'test/fixtures/gradle/dependencies/flutter_readium_release_runtime.txt',
    ).readAsStringSync();
    expect(parseNativeDependencies(out, const [readium]), {readium: '3.4.0'});
  });

  test('versão resolvida é a depois da seta', () {
    const out = '''
releaseRuntimeClasspath - Runtime classpath of '/release'.
+--- org.jetbrains.kotlin:kotlin-stdlib:2.4.20
|    \\--- org.jetbrains:annotations:13.0 -> 23.0.0
\\--- androidx.core:core -> 1.19.0 (*)
''';
    expect(
      parseNativeDependencies(out, const ['org.jetbrains', 'androidx.core']),
      {'org.jetbrains': '23.0.0', 'androidx.core': '1.19.0'},
    );
  });

  test('módulos do grupo em versões diferentes: uma por módulo', () {
    const out = '''
+--- org.readium.kotlin-toolkit:readium-shared:3.4.0
+--- org.readium.kotlin-toolkit:readium-navigator:3.3.0 -> 3.4.1
|    \\--- org.readium.kotlin-toolkit:readium-shared:3.4.0 (*)
''';
    expect(parseNativeDependencies(out, const [readium]), {
      readium: {'readium-navigator': '3.4.1', 'readium-shared': '3.4.0'},
    });
  });

  test('restrições (c), não resolvidas (n) e falhas são ignoradas', () {
    const out = '''
+--- org.readium.kotlin-toolkit:readium-shared:3.4.0
|    +--- org.readium.kotlin-toolkit:readium-opds:9.9.9 (c)
|    +--- org.readium.kotlin-toolkit:readium-streamer:9.9.9 (n)
|    \\--- org.readium.kotlin-toolkit:readium-navigator:9.9.9 FAILED
''';
    expect(parseNativeDependencies(out, const [readium]), {readium: '3.4.0'});
  });

  test('grupo ausente fica nulo; prefixo de outro grupo não conta', () {
    const out = '''
+--- org.readium.kotlin-toolkit-extra:foo:1.0.0
\\--- org.jetbrains.kotlin:kotlin-stdlib:2.4.20
''';
    expect(parseNativeDependencies(out, const [readium]), {readium: null});
  });

  test('sem grupos, mapa vazio', () {
    expect(parseNativeDependencies('qualquer coisa', const []), isEmpty);
  });
}
