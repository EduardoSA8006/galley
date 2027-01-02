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

  group('ci.yml: concorrência', () {
    final c = workflow('ci')['concurrency'] as Map?;

    test('só corrida de PR é cancelada por outra mais nova', () {
      expect(
        c?['cancel-in-progress'],
        r"${{ github.event_name == 'pull_request' }}",
      );
    });

    // Na fila de um grupo, o GitHub guarda uma corrida só e cancela a que
    // esperava, mesmo sem `cancel-in-progress`. Por isso a corrida da `main`
    // (que o `release.yml` exige verde) tem um grupo só dela, o `run_id`.
    test('grupo por PR; fora de PR, um grupo por corrida', () {
      expect(
        c?['group'],
        r'ci-${{ github.event.pull_request.number || github.run_id }}',
      );
    });

    test('grupo diferente do de todos os outros workflows', () {
      final grupos = [
        for (final f in _yamlFiles())
          if (f.path.contains('/workflows/'))
            if ((loadYaml(f.readAsStringSync()) as YamlMap)['concurrency']
                case final YamlMap m)
              '${m['group']}'.split(r'${{').first,
      ];
      expect(grupos, contains('ci-'));
      expect(grupos.toSet(), hasLength(grupos.length));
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

    test(
      'permissões: só contents: read no topo; pages e id-token só no deploy',
      () {
        expect(wf['permissions'], {'contents': 'read'});
        final jobs = wf['jobs']! as Map;
        final build = jobs['build']! as Map;
        final perms =
            (build["permissions"] ?? const <String, Object?>{}) as Map;
        expect(perms.containsKey('pages'), isFalse);
        expect(perms.containsKey('id-token'), isFalse);
        expect((jobs['deploy']! as Map)['permissions'], {
          'pages': 'write',
          'id-token': 'write',
        });
      },
    );

    test('build confere que o commit está na main antes de rodar código', () {
      final build = (wf['jobs']! as Map)['build']! as Map<String, Object?>;
      final passos = _steps(build);
      final checkout = passos.indexWhere(
        (s) => '${s['uses']}'.startsWith('actions/checkout@'),
      );
      expect((passos[checkout]['with']! as Map)['fetch-depth'], 0);
      final conferir = passos.indexWhere(
        (s) => '${s['run']}'.contains('merge-base --is-ancestor'),
      );
      expect(conferir, greaterThan(checkout));
      final run = '${passos[conferir]['run']}';
      expect(
        run,
        contains(r'git fetch --no-tags origin "+refs/heads/main:$MAIN_REF"'),
      );
      expect(run, contains(r'merge-base --is-ancestor "$sha" "$MAIN_REF"'));
      expect(
        (passos[conferir]['env']! as Map)['MAIN_REF'],
        'refs/remotes/origin/main',
      );
      expect(run, isNot(contains('origin/main')));
      expect(run, contains('::error::'));
      expect(run, contains('exit 1'));
      expect(run, isNot(contains(r'${{')));
      final primeiroCodigo = passos.indexWhere((s) {
        final r = '${s['run']}';
        return r.contains('dart ') ||
            r.contains('flutter ') ||
            '${s['uses']}'.startsWith('subosito/flutter-action@');
      });
      expect(conferir, lessThan(primeiroCodigo));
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
  group('Node do realce do site (Shiki)', () {
    /// Passos do job que gera o site: `build` do `site.yml` e `docs` do
    /// `ci.yml`.
    final jobs = {
      'site.yml build': _steps(
        (workflow('site')['jobs']! as Map)['build']! as Map<String, Object?>,
      ),
      'ci.yml docs': _steps(
        (workflow('ci')['jobs']! as Map)['docs']! as Map<String, Object?>,
      ),
    };

    for (final MapEntry(key: nome, value: passos) in jobs.entries) {
      test('$nome: setup-node fixado, node exato, npm ci antes do site', () {
        final node = passos.indexWhere(
          (s) => '${s['uses']}'.startsWith('actions/setup-node@'),
        );
        expect(node, isNot(-1), reason: nome);
        expect(
          '${passos[node]['uses']}',
          matches(RegExp(r'^actions/setup-node@[0-9a-f]{40}$')),
        );
        final versao = '${(passos[node]['with']! as Map)['node-version']}';
        expect(versao, matches(RegExp(r'^\d+\.\d+\.\d+$')), reason: nome);

        final ci = passos.indexWhere(
          (s) => '${s['run']}'.contains('npm ci --ignore-scripts'),
        );
        expect(ci, greaterThan(node), reason: nome);
        final run = '${passos[ci]['run']}';
        expect(
          run.contains('--prefix tool/site/highlight') ||
              passos[ci]['working-directory'] == 'tool/site/highlight',
          isTrue,
          reason: nome,
        );
        expect(run, isNot(contains(r'${{')), reason: nome);
        // `npm install` resolveria versões fora do lockfile.
        expect(
          passos.any((s) => '${s['run']}'.contains('npm install')),
          isFalse,
        );

        final site = passos.indexWhere(
          (s) => '${s['run']}'.contains('dart run site --commit'),
        );
        expect(ci, lessThan(site), reason: nome);
      });
    }

    test('site.yml: Node só depois de conferir que o commit está na main', () {
      final passos = jobs['site.yml build']!;
      final conferir = passos.indexWhere(
        (s) => '${s['run']}'.contains('merge-base --is-ancestor'),
      );
      final node = passos.indexWhere(
        (s) =>
            '${s['uses']}'.startsWith('actions/setup-node@') ||
            '${s['run']}'.contains('npm '),
      );
      expect(conferir, lessThan(node));
    });

    test('a mesma versão de Node nos dois jobs', () {
      final versoes = {
        for (final passos in jobs.values)
          for (final s in passos)
            if ('${s['uses']}'.startsWith('actions/setup-node@'))
              '${(s['with']! as Map)['node-version']}',
      };
      expect(versoes, hasLength(1));
    });

    test('lockfile commitado e shiki com versão exata', () {
      final pkg = File('../site/highlight/package.json').readAsStringSync();
      expect(pkg, matches(RegExp(r'"shiki":\s*"\d+\.\d+\.\d+"')));
      expect(File('../site/highlight/package-lock.json').existsSync(), isTrue);
      expect(
        File('../site/highlight/.gitignore').readAsStringSync(),
        contains('node_modules/'),
      );
    });
  });

  group('release.yml', () {
    late Map<String, Object?> wf;
    late Map<String, Map<String, Object?>> jobs;
    setUpAll(() {
      wf = workflow('release');
      jobs = {
        for (final e in (wf['jobs']! as Map).entries)
          e.key.toString(): e.value as Map<String, Object?>,
      };
    });

    Map<String, Object?> job(String nome) => jobs[nome]!;
    Map<String, Object?> perms(String nome) =>
        (job(nome)['permissions'] as Map?)?.cast<String, Object?>() ?? {};
    List<String> needs(String nome) => switch (job(nome)['needs']) {
      final String s => [s],
      final List<Object?> l => l.cast<String>(),
      _ => const [],
    };
    String runs(String nome) => [
      for (final s in _steps(job(nome)))
        if (s['run'] != null) '${s['run']}',
    ].join('\n');

    /// Índice do primeiro passo que satisfaz [teste] (ou -1).
    int indice(String nome, bool Function(Map<String, Object?>) teste) =>
        _steps(job(nome)).indexWhere(teste);

    test('gatilho: push só de tags vX.Y.Z; ensaio com tag obrigatória', () {
      final on = wf['on']! as Map<String, Object?>;
      final push = on['push']! as Map;
      expect(push['tags'], ['v[0-9]+.[0-9]+.[0-9]+']);
      expect(push.containsKey('branches'), isFalse);
      final tag =
          ((on['workflow_dispatch']! as Map)['inputs']! as Map)['tag']! as Map;
      expect(tag['required'], isTrue);
      expect(tag.containsKey('default'), isFalse);
    });

    test('permissões no topo só leitura; concorrência por tag', () {
      expect(wf['permissions'], {'contents': 'read'});
      final c = wf['concurrency']! as Map;
      expect('${c['group']}', contains('github.ref_name'));
      expect('${c['group']}', contains('inputs.tag'));
      expect(c['cancel-in-progress'], isFalse);
    });

    test('verify: confere tag, CI e prontidão a partir do ref da tag', () {
      expect(perms('verify'), {'contents': 'read', 'actions': 'read'});
      final passos = _steps(job('verify'));
      final pacote = passos.firstWhere(
        (s) =>
            '${s['uses']}'.startsWith('actions/checkout@') &&
            (s['with']! as Map)['path'] == 'pacote',
      );
      final w = pacote['with']! as Map;
      expect('${w['ref']}', startsWith('refs/tags/'));
      expect(w['fetch-depth'], 0);
      expect(
        passos.any(
          (s) =>
              s['uses'] == './.github/actions/publish-check' &&
              (s['with']! as Map)['directory'] == 'pacote',
        ),
        isTrue,
      );
      expect(
        passos.any((s) => '${s['run']}'.contains('release verify')),
        isTrue,
      );
      expect(
        passos.any(
          (s) =>
              '${s['run']}'.contains('gh api') &&
              '${s['run']}'.contains('release ci-status'),
        ),
        isTrue,
      );
      final saidas = job('verify')['outputs']! as Map;
      expect(saidas.keys, containsAll(['tag', 'versao', 'commit', 'ultima']));
    });

    test('verify: main por ref totalmente qualificada, buscada antes', () {
      final passo = _steps(job('verify'))
          .firstWhere((s) => '${s['run']}'.contains('release verify'));
      final r = '${passo['run']}';
      expect((passo['env']! as Map)['MAIN_REF'], 'refs/remotes/origin/main');
      expect(
        r,
        contains(r'fetch --no-tags origin "+refs/heads/main:$MAIN_REF"'),
      );
      expect(r, contains(r'--main "$MAIN_REF"'));
      expect(r.indexOf('fetch'), lessThan(r.indexOf('release verify')));
      expect(r, isNot(contains(RegExp(r'(?<!remotes/)origin/main'))));
    });

    test('verify: saídas lidas do arquivo --output, não do stdout', () {
      final r = runs('verify');
      expect(r, contains('release verify'));
      expect(r, contains('--output'));
      expect(r, contains('release notes'));
      expect(r, contains('actions/workflows/ci.yml/runs?head_sha='));
      expect(r, contains('event=push'));
      expect(r, contains('per_page=100'));
    });

    test('publish: só em push, ambiente pub.dev, OIDC, passos em ordem', () {
      expect(needs('publish'), contains('verify'));
      // Igualdade exata: um `||` a mais abriria a publicação a outro evento.
      expect(job('publish')['if'], "github.event_name == 'push'");
      expect(job('publish')['environment'], 'pub.dev');
      expect(perms('publish')['id-token'], 'write');
      expect(
        perms('publish').containsKey('contents') &&
            perms('publish')['contents'] == 'write',
        isFalse,
      );

      final flutter = indice(
        'publish',
        (s) => '${s['uses']}'.startsWith('subosito/flutter-action@'),
      );
      final get = indice(
        'publish',
        (s) => '${s['run']}'.contains('flutter pub get'),
      );
      final dart = indice(
        'publish',
        (s) => '${s['uses']}'.startsWith('dart-lang/setup-dart@'),
      );
      final token = indice(
        'publish',
        (s) => '${s['run']}'.contains(
          'flutter pub token add https://pub.dev --env-var PUB_TOKEN',
        ),
      );
      final publica = indice(
        'publish',
        (s) => '${s['run']}'.contains('flutter pub publish --force'),
      );
      expect([flutter, get, dart, token, publica], everyElement(isNot(-1)));
      expect(
        flutter < get && get < dart && dart < token && token < publica,
        isTrue,
        reason: 'ordem: $flutter $get $dart $token $publica',
      );
    });

    test('publish: checkout do commit conferido no verify', () {
      final checkout = _steps(job('publish'))
          .firstWhere((s) => '${s['uses']}'.startsWith('actions/checkout@'));
      expect(
        (checkout['with']! as Map)['ref'],
        r'${{ needs.verify.outputs.commit }}',
      );
    });

    test('publish: versão já no pub.dev pula token e publicação', () {
      final passos = _steps(job('publish'));
      final i = passos.indexWhere((s) => s['id'] == 'pubdev');
      expect(i, isNot(-1));
      final consulta = passos[i];
      final r = '${consulta['run']}';
      expect(
        r,
        contains(r'https://pub.dev/api/packages/galley/versions/$VERSAO'),
      );
      expect(r, contains('200)'));
      expect(r, contains('404)'));
      expect(r, contains('exit 1'));
      // Versão vazia falha antes de consultar; tempo limite; sem seguir
      // redirecionamento e sem engolir falha do curl.
      expect(r, contains(r'if [ -z "$VERSAO" ]; then'));
      expect(r.indexOf(r'[ -z "$VERSAO" ]'), lessThan(r.indexOf('curl')));
      expect(r, contains('curl --max-time 30'));
      expect(r, isNot(contains(' -L')));
      expect(r, isNot(contains('--location')));
      expect(r, isNot(contains('|| true')));
      expect(
        (consulta['env']! as Map)['VERSAO'],
        r'${{ needs.verify.outputs.versao }}',
      );
      final dart = passos.indexWhere(
        (s) => '${s['uses']}'.startsWith('dart-lang/setup-dart@'),
      );
      expect(
        i < dart,
        isTrue,
        reason: 'a consulta vem antes de cunhar o token',
      );
      final depois = passos.sublist(i + 1);
      expect(depois, isNotEmpty);
      for (final s in depois) {
        expect(
          s['if'],
          "steps.pubdev.outputs.publicada == 'false'",
          reason: '${s['name'] ?? s['uses']}',
        );
      }
    });

    test('publish-ensaio: só no disparo manual, sem ambiente nem token', () {
      expect(needs('publish-ensaio'), contains('verify'));
      expect(
        job('publish-ensaio')['if'],
        "github.event_name == 'workflow_dispatch'",
      );
      expect(job('publish-ensaio').containsKey('environment'), isFalse);
      expect(perms('publish-ensaio').containsKey('id-token'), isFalse);
      final ultimo = _steps(job('publish-ensaio')).last;
      expect('${ultimo['run']}', contains('flutter pub publish --dry-run'));
      expect(runs('publish-ensaio'), isNot(contains('--force')));
    });

    test('github-release: depois do publish, só push, contents: write', () {
      expect(needs('github-release'), containsAll(['verify', 'publish']));
      expect(
        '${job('github-release')['if']}',
        contains("github.event_name == 'push'"),
      );
      expect(perms('github-release'), {'contents': 'write'});
      final r = runs('github-release');
      expect(r, contains('release notes'));
      expect(r, contains('gh release view'));
      expect(r, contains('--latest='));
      expect(r, contains('--verify-tag'));
      expect(r, contains('--notes-file'));
    });

    test('site: só na última versão, do ref da tag, pelo site.yml', () {
      expect(needs('site'), containsAll(['verify', 'github-release']));
      final cond = '${job('site')['if']}';
      expect(cond, contains("github.event_name == 'push'"));
      expect(cond, contains("needs.verify.outputs.ultima == 'true'"));
      expect(job('site')['uses'], './.github/workflows/site.yml');
      expect(
        (job('site')['with']! as Map)['ref'],
        r'refs/tags/${{ needs.verify.outputs.tag }}',
      );
      expect(perms('site'), {
        'contents': 'read',
        'pages': 'write',
        'id-token': 'write',
      });
    });

    test('só publish e site pedem id-token: write', () {
      final comToken = [
        for (final nome in jobs.keys)
          if (perms(nome)['id-token'] == 'write') nome,
      ];
      expect(comToken..sort(), ['publish', 'site']);
      expect(
        [
          for (final nome in jobs.keys)
            if (perms(nome)['contents'] == 'write') nome,
        ],
        ['github-release'],
      );
    });

    test('ambiente pub.dev só no publish', () {
      final comAmbiente = [
        for (final e in jobs.entries)
          if (e.value.containsKey('environment')) e.key,
      ];
      expect(comAmbiente, ['publish']);
    });

    test('checkouts sem credenciais persistidas', () {
      for (final nome in jobs.keys) {
        if (job(nome)['steps'] == null) continue;
        for (final s in _steps(job(nome))) {
          if ('${s['uses']}'.startsWith('actions/checkout@')) {
            expect(
              (s['with']! as Map)['persist-credentials'],
              isFalse,
              reason: '$nome',
            );
          }
        }
      }
    });

    test('nenhuma expressão de interpolação dentro de run:, só via env', () {
      for (final nome in jobs.keys) {
        if (job(nome)['steps'] == null) continue;
        expect(runs(nome), isNot(contains(r'${{')), reason: nome);
      }
    });
  });
}
