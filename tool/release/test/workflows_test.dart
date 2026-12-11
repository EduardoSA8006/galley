import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

/// Converte o YAML parseado em Map/List comuns.
Object? _plain(Object? v) {
  if (v is YamlMap) {
    return {for (final e in v.entries) e.key.toString(): _plain(e.value)};
  }
  if (v is YamlList) return [for (final e in v) _plain(e)];
  return v;
}

Directory get _github => Directory('../../.github');

String _text(String relative) =>
    File('${_github.path}/$relative').readAsStringSync();

Map<String, Object?> workflow(String name) =>
    _plain(loadYaml(_text('workflows/$name.yml')))! as Map<String, Object?>;

Map<String, Object?> action(String name) =>
    _plain(loadYaml(_text('actions/$name/action.yml')))!
        as Map<String, Object?>;

/// Arquivos de workflow e de action composta (texto).
List<File> _yamlFiles() => [
  ..._github
      .listSync(recursive: true)
      .whereType<File>()
      .where(
        (f) =>
            (f.path.contains('/workflows/') && f.path.endsWith('.yml')) ||
            (f.path.contains('/actions/') && f.path.endsWith('/action.yml')),
      ),
];

/// Linhas `uses:` externas (não começam por `./`): (arquivo, valor).
Iterable<(String, String)> _externalUses() sync* {
  final re = RegExp(r'^\s*(?:-\s+)?uses:\s*(\S.*)$');
  for (final f in _yamlFiles()) {
    for (final line in f.readAsLinesSync()) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final value = m.group(1)!;
      if (value.startsWith('./')) continue;
      yield (f.path, value);
    }
  }
}

List<Map<String, Object?>> _steps(Map<String, Object?> job) =>
    ((job['steps']! as List).cast<Map<String, Object?>>());

void main() {
  group('pins das actions externas', () {
    test('todo uses: externo é fixado por SHA com comentário de versão', () {
      final re = RegExp(r'^\S+@[0-9a-f]{40} # v\d');
      final ruins = [
        for (final (arquivo, valor) in _externalUses())
          if (!re.hasMatch(valor)) '$arquivo: $valor',
      ];
      expect(ruins, isEmpty);
      expect(_externalUses(), isNotEmpty);
    });

    test('mesmo pin para a mesma action em todos os arquivos', () {
      final porAction = <String, Set<String>>{};
      for (final (_, valor) in _externalUses()) {
        final nome = valor.split('@').first;
        porAction.putIfAbsent(nome, () => {}).add(valor);
      }
      final divergentes = {
        for (final e in porAction.entries)
          if (e.value.length > 1) e.key: e.value,
      };
      expect(divergentes, isEmpty);
    });
  });

  group('publish-check', () {
    test(
      'ci.yml: publish-check usa a action composta e roda release check',
      () {
        final job =
            (workflow('ci')['jobs']! as Map)['publish-check']!
                as Map<String, Object?>;
        final steps = _steps(job);
        expect(
          steps.any((s) => s['uses'] == './.github/actions/publish-check'),
          isTrue,
        );
        expect(
          steps.any(
            (s) =>
                s['working-directory'] == 'tool/release' &&
                '${s['run']}'.contains('dart test') &&
                '${s['run']}'.contains('dart run release check'),
          ),
          isTrue,
        );
      },
    );

    test('publish-check: pana 0.23.19 com limiar 10, só na action', () {
      final texto = _text('actions/publish-check/action.yml');
      expect(texto, contains('pana 0.23.19'));
      expect(texto, contains('--exit-code-threshold 10'));

      final ci = workflow('ci');
      final fora = [
        for (final job in (ci['jobs']! as Map).values)
          for (final s in _steps(job as Map<String, Object?>))
            if ('${s['run']}'.contains('pana') ||
                '${s['name']}'.contains('pana'))
              s,
      ];
      expect(fora, isEmpty);
    });

    test('action: passos em bash com working-directory da entrada', () {
      final a = action('publish-check');
      final inputs = a['inputs']! as Map;
      expect((inputs['directory']! as Map)['default'], '.');
      final steps = _steps({'steps': (a['runs']! as Map)['steps']});
      expect(steps, isNotEmpty);
      for (final s in steps) {
        expect(s['shell'], 'bash');
        expect(s['working-directory'], r'${{ inputs.directory }}');
      }
    });
  });

  group('site.yml', () {
    final wf = workflow('site');
    final texto = _text('workflows/site.yml');
    final on = wf['on']! as Map<String, Object?>;

    test('não publica em push; só workflow_call e workflow_dispatch', () {
      expect(on.containsKey('push'), isFalse);
      expect(on.keys, containsAll(['workflow_call', 'workflow_dispatch']));
    });

    for (final gatilho in ['workflow_call', 'workflow_dispatch']) {
      test('$gatilho.inputs.ref é obrigatório e sem default', () {
        final inputs = (on[gatilho]! as Map)['inputs']! as Map;
        final ref = inputs['ref']! as Map;
        expect(ref['required'], isTrue);
        expect(ref['type'], 'string');
        expect(ref.containsKey('default'), isFalse);
      });
    }

    test('o checkout do build usa o ref da entrada', () {
      final build = (wf['jobs']! as Map)['build']! as Map<String, Object?>;
      final checkout = _steps(build)
          .firstWhere((s) => '${s['uses']}'.startsWith('actions/checkout@'));
      expect((checkout['with']! as Map)['ref'], r'${{ inputs.ref }}');
      expect((checkout['with']! as Map)['persist-credentials'], isFalse);
    });

    test('site.yml não usa GITHUB_SHA e carimba git rev-parse HEAD', () {
      expect(texto, isNot(contains('GITHUB_SHA')));
      expect(texto, isNot(contains('github.sha')));
      final build = (wf['jobs']! as Map)['build']! as Map<String, Object?>;
      final passos = _steps(build);
      final commit = passos.firstWhere((s) => s['id'] == 'commit');
      expect('${commit['run']}', contains('git rev-parse HEAD'));
      final gerar = passos.firstWhere((s) => s['name'] == 'Gerar o site');
      expect('${gerar['run']}', contains(r'--commit "$COMMIT"'));
      expect(
        (gerar['env']! as Map)['COMMIT'],
        r'${{ steps.commit.outputs.sha }}',
      );
    });

    test('concorrência única do Pages e ambiente github-pages no deploy', () {
      final c = wf['concurrency']! as Map;
      expect(c['group'], 'pages');
      expect(c['cancel-in-progress'], isFalse);
      final deploy = (wf['jobs']! as Map)['deploy']! as Map;
      expect((deploy['environment']! as Map)['name'], 'github-pages');
    });

    test('nenhuma expressão de interpolação dentro de run:, só via env', () {
      final jobs = (wf['jobs']! as Map).values.cast<Map<String, Object?>>();
      for (final job in jobs) {
        if (job['steps'] == null) continue;
        for (final s in _steps(job)) {
          if (s['run'] != null) {
            expect('${s['run']}', isNot(contains(r'${{')));
          }
        }
      }
    });
  });
}
