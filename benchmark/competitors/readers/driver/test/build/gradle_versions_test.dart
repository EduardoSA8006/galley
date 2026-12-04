import 'dart:io';

import 'package:galley_bench_readers/src/build/gradle_versions.dart';
import 'package:test/test.dart';

AndroidToolchain parseFixture(String dir) {
  String read(String name) =>
      File('test/fixtures/gradle/$dir/$name').readAsStringSync();
  final activity = File('test/fixtures/gradle/$dir/MainActivity.kt');
  return parseAndroidToolchain(
    settingsGradle: read('settings.gradle.kts'),
    wrapperProperties: read('gradle-wrapper.properties'),
    appBuildGradle: read('app.build.gradle.kts'),
    mainActivity: activity.existsSync() ? activity.readAsStringSync() : null,
  );
}

void main() {
  test('size/with_galley: AGP 9.1.0, Gradle 9.3.1, Kotlin 2.4.0', () {
    final t = parseFixture('with_galley');
    expect(t.agp, '9.1.0');
    expect(t.gradle, '9.3.1');
    expect(t.kotlin, '2.4.0');
    expect(t.compileSdk, isNull); // vem do Flutter
    expect(t.minSdk, isNull);
    expect(t.desugaring, isFalse);
    expect(t.fragmentActivity, isFalse);
    expect(t.isUnified, isFalse);
  });

  test('configuração única: 9.1.1, compileSdk 37, desugaring, fragment', () {
    final t = parseFixture('unified');
    expect(t.agp, '9.1.1');
    expect(t.gradle, '9.3.1');
    expect(t.kotlin, '2.3.20');
    expect(t.compileSdk, 37);
    expect(t.minSdk, 24);
    expect(t.desugaring, isTrue);
    expect(t.fragmentActivity, isTrue);
    expect(t.isUnified, isTrue);
  });

  test('sintaxe Groovy também é lida', () {
    final t = parseAndroidToolchain(
      settingsGradle: '''
plugins {
    id "com.android.application" version "9.2.0" apply false
    id "org.jetbrains.kotlin.android" version "2.3.0" apply false
}''',
      wrapperProperties: r'distributionUrl=https\://services.gradle.org/distributions/gradle-9.4-bin.zip',
      appBuildGradle:
          'compileSdk 37\nminSdk 24\ncoreLibraryDesugaringEnabled true',
    );
    expect(t.agp, '9.2.0');
    expect(t.gradle, '9.4');
    expect(t.compileSdk, 37);
    expect(t.desugaring, isTrue);
  });

  test('sem AGP lança FormatException', () {
    expect(
      () => parseAndroidToolchain(
        settingsGradle: '',
        wrapperProperties: 'gradle-9.3.1-all.zip',
        appBuildGradle: '',
      ),
      throwsFormatException,
    );
  });
}
