import 'dart:convert';
import 'dart:io';

import 'package:galley_device_meter/src/features/versoes/variant.dart';
import 'package:galley_device_meter/src/features/versoes/variant_builder.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// `flutter` falso: anota as chamadas e cria os arquivos que o de verdade
/// criaria.
final class FakeFlutter {
  final List<List<String>> calls = [];
  int exitCode = 0;
  bool missing = false;
  String version = '3.47.5';
  int builds = 0;

  Future<ProcessResult> run(
    String exe,
    List<String> args, {
    String? workingDirectory,
  }) async {
    calls.add([exe, ...args]);
    if (missing) throw ProcessException(exe, args, 'não encontrado', 2);
    if (exitCode != 0) return ProcessResult(0, exitCode, 'saída', 'erro X');
    if (args.first == '--version') {
      return ProcessResult(0, 0, '{"frameworkVersion":"$version"}', '');
    }
    if (args.first == 'build') {
      File(
          p.join(
            workingDirectory!,
            'build/app/outputs/flutter-apk/app-release.apk',
          ),
        )
        ..createSync(recursive: true)
        ..writeAsStringSync('apk ${builds++}');
      File(p.join(workingDirectory, 'pubspec.lock')).writeAsStringSync(
        'packages:\n'
        '  galley:\n'
        '    dependency: "direct main"\n'
        '    description:\n'
        '      name: galley\n'
        '    source: hosted\n'
        '    version: "0.2.4"\n'
        '  xml:\n'
        '    source: hosted\n'
        '    version: "6.6.1"\n'
        'sdks:\n'
        '  dart: ">=3.13.0 <4.0.0"\n',
      );
    }
    if (args.first == 'create') {
      for (final f in ['lib/main.dart', 'test/widget_test.dart']) {
        File(p.join(args.last, f))
          ..createSync(recursive: true)
          ..writeAsStringSync('MyApp');
      }
    }
    return ProcessResult(0, 0, '', '');
  }
}

void main() {
  late Directory tmp;
  late FakeFlutter flutter;
  late VariantBuilder builder;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('medidor-variante');
    flutter = FakeFlutter();
    builder = VariantBuilder(
      runsDir: Directory(p.join(tmp.path, 'runs')),
      run: flutter.run,
      fetch: (b) async =>
          File(p.join(tmp.path, '${b.id}.fonte'))..writeAsStringSync(b.id),
    );
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  String read(Directory app, String path) =>
      File(p.join(app.path, path)).readAsStringSync();

  group('generate', () {
    test('cria o app com o molde, a origem e os livros', () async {
      final app = await builder.generate('b', const PublishedGalley('0.2.4'));

      expect(flutter.calls.single, [
        'flutter',
        'create',
        '--empty',
        '--no-pub',
        '--platforms=android',
        '--org',
        'online.eduardoalves.galleybench',
        '--project-name',
        'b',
        app.path,
      ]);
      final pubspec = read(app, 'pubspec.yaml');
      expect(pubspec, startsWith('name: b\n'));
      expect(pubspec, contains('\n  galley: 0.2.4\n'));
      expect(pubspec, contains('- assets/books/'));
      expect(read(app, 'assets/books/small.epub'), 'small');
      expect(read(app, 'assets/books/large.epub'), 'large');
      expect(
        read(
          app,
          'android/app/src/main/kotlin/online/eduardoalves/galleybench/b/'
          'MainActivity.kt',
        ),
        startsWith('package online.eduardoalves.galleybench.b\n'),
      );
      expect(read(app, 'lib/main.dart'), isNot(contains('MyApp')));
      expect(read(app, 'lib/config.g.dart'), contains('Frankenst'));
    });

    test('recomeça do zero, com pasta local e sem o teste do modelo', () async {
      final app = await builder.generate('a', const PublishedGalley('0.2.4'));
      final old = File(p.join(app.path, 'lib', 'velho.dart'))
        ..writeAsStringSync('');
      await builder.generate(
        'a',
        LocalGalley(Directory('/um/galley'), commit: 'abc', dirty: false),
      );
      expect(old.existsSync(), isFalse);
      expect(
        read(app, 'pubspec.yaml'),
        contains('  galley:\n    path: "/um/galley"\n'),
      );
      final tests = Directory(p.join(app.path, 'test')).listSync();
      expect(tests, isNotEmpty);
      expect([
        for (final t in tests) p.basename(t.path),
      ], isNot(contains('widget_test.dart')));
    });

    test('nunca apaga por dentro de um link', () async {
      final outside = Directory(p.join(tmp.path, 'fora', 'a'))
        ..createSync(recursive: true);
      final kept = File(p.join(outside.path, 'x'))..createSync();
      final runs = Directory(p.join(tmp.path, 'runs'))..createSync();
      final link = Link(p.join(runs.path, 'variantes'))
        ..createSync(outside.parent.path);
      await expectLater(
        builder.generate('a', const PublishedGalley('0.2.4')),
        throwsA(isA<VariantFailure>()),
      );
      expect(kept.existsSync(), isTrue);

      // A própria pasta da variante como link: sai o link, fica o alvo.
      link.deleteSync();
      Directory(link.path).createSync();
      Link(p.join(link.path, 'a')).createSync(outside.path);
      final app = await builder.generate('a', const PublishedGalley('0.2.4'));
      expect(FileSystemEntity.isLinkSync(app.path), isFalse);
      expect(outside.listSync().map((f) => f.path), [kept.path]);
    });

    test('slot desconhecido é recusado antes de qualquer comando', () async {
      for (final slot in ['', 'd', '../a', 'ab']) {
        await expectLater(
          builder.generate(slot, const PublishedGalley('0.2.4')),
          throwsArgumentError,
        );
      }
      expect(flutter.calls, isEmpty);
      // O `c` põe a mesma versão dos dois lados.
      await builder.generate('c', const PublishedGalley('0.2.4'));
    });

    test('flutter ausente e comando que falha viram VariantFailure', () async {
      flutter.missing = true;
      await expectLater(
        builder.generate('a', const PublishedGalley('0.2.4')),
        throwsA(
          isA<VariantFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains('`flutter`'), contains('PATH')),
          ),
        ),
      );
      flutter
        ..missing = false
        ..exitCode = 7;
      await expectLater(
        builder.generate('a', const PublishedGalley('0.2.4')),
        throwsA(
          isA<VariantFailure>()
              .having((e) => e.message, 'message', contains('saiu com 7'))
              .having(
                (e) => e.log!.readAsStringSync(),
                'log',
                allOf(contains('saída'), contains('erro X')),
              ),
        ),
      );
    });
  });

  group('build', () {
    const source = PublishedGalley('0.2.4');

    test('compila em release para a ABI e registra o resultado', () async {
      for (final (abi, platform) in [
        ('arm64-v8a', 'android-arm64'),
        ('armeabi-v7a', 'android-arm'),
        ('x86_64', 'android-x64'),
      ]) {
        final v = await builder.build('a', source, abi: abi);
        expect(flutter.calls.last, [
          'flutter',
          'build',
          'apk',
          '--release',
          '--target-platform',
          platform,
        ]);
        expect(v.apk.existsSync(), isTrue);
        expect(v.apkSha256, hasLength(64));
        expect(v.dependencies, {'galley': '0.2.4', 'xml': '6.6.1'});
        expect(v.flutterVersion, '3.47.5');
      }
      expect(flutter.builds, 3);
    });

    test('ABI sem suporte: erro em português, sem compilar', () async {
      await expectLater(
        builder.build('a', source, abi: 'x86'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('não compila'),
          ),
        ),
      );
      expect(flutter.calls, isEmpty);
    });

    test('só recompila quando algo muda', () async {
      final first = await builder.build('a', source, abi: 'arm64-v8a');
      final again = await builder.build('a', source, abi: 'arm64-v8a');
      expect(flutter.builds, 1);
      expect(again.apkSha256, first.apkSha256);
      expect(again.dependencies, first.dependencies);

      flutter.version = '3.50.1';
      await builder.build('a', source, abi: 'arm64-v8a');
      expect(flutter.builds, 2);
      await builder.build(
        'a',
        const PublishedGalley('0.2.5'),
        abi: 'arm64-v8a',
      );
      expect(flutter.builds, 3);

      again.apk.writeAsStringSync('estragado');
      await builder.build(
        'a',
        const PublishedGalley('0.2.5'),
        abi: 'arm64-v8a',
      );
      expect(flutter.builds, 4);
    });

    test('outro commit da pasta local ou outro molde recompila', () async {
      final template = Directory(p.join(tmp.path, 'molde'));
      for (final f in Directory(
        'hosts/galley',
      ).listSync(recursive: true).whereType<File>()) {
        final path = p.join(
          template.path,
          p.relative(f.path, from: 'hosts/galley'),
        );
        Directory(p.dirname(path)).createSync(recursive: true);
        f.copySync(path);
      }
      builder = VariantBuilder(
        runsDir: Directory(p.join(tmp.path, 'runs')),
        run: flutter.run,
        template: template,
        fetch: (b) async =>
            File(p.join(tmp.path, '${b.id}.fonte'))..writeAsStringSync(b.id),
      );
      Future<void> build(String commit) => builder.build(
        'a',
        LocalGalley(Directory('/um/galley'), commit: commit, dirty: false),
        abi: 'arm64-v8a',
      );
      await build('abc');
      await build('def');
      expect(flutter.builds, 2);
      File(p.join(template.path, 'lib', 'main.dart'))
          .writeAsStringSync('// outro', mode: FileMode.append);
      await build('def');
      expect(flutter.builds, 3);
    });

    test('pasta local: com mudança compila sempre; limpa, uma vez, '
        'sem aproveitar o app da pasta mudada', () async {
      for (final (dirty, builds) in [(false, 1), (true, 3), (false, 4)]) {
        final local = LocalGalley(
          Directory('/um/galley'),
          commit: 'abc',
          dirty: dirty,
        );
        await builder.build('a', local, abi: 'arm64-v8a');
        await builder.build('a', local, abi: 'arm64-v8a');
        expect(flutter.builds, builds);
      }
    });
  });

  test('o molde é igual nos slots, fora a linha package do Kotlin', () {
    Map<String, String> of(String slot) => {
      for (final MapEntry(:key, :value) in builder.templateFiles(slot).entries)
        key.replaceFirst('/$slot/', '/X/'): utf8.decode(value),
    };
    final a = of('a');
    final b = of('b');
    expect(a.keys, b.keys);
    var different = 0;
    for (final path in a.keys) {
      final la = const LineSplitter().convert(a[path]!);
      final lb = const LineSplitter().convert(b[path]!);
      expect(la.length, lb.length, reason: path);
      for (var i = 0; i < la.length; i++) {
        if (la[i] == lb[i]) continue;
        different++;
        expect(la[i], 'package online.eduardoalves.galleybench.a');
        expect(lb[i], 'package online.eduardoalves.galleybench.b');
      }
    }
    expect(different, 1);
  });
}
