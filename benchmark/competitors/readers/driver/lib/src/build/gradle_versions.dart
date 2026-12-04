/// Versões da cadeia Android de um host, lidas dos arquivos do projeto.
final class AndroidToolchain {
  const AndroidToolchain({
    required this.agp,
    required this.gradle,
    required this.kotlin,
    required this.compileSdk,
    required this.minSdk,
    required this.desugaring,
    required this.fragmentActivity,
  });

  /// Android Gradle Plugin (`com.android.application`).
  final String agp;
  final String gradle;

  /// Plugin Kotlin do `settings.gradle`; `null` se o projeto não o declara
  /// (AGP 9 traz Kotlin embutido).
  final String? kotlin;

  /// `null` quando vem do Flutter (`flutter.compileSdkVersion`).
  final int? compileSdk;

  /// `null` quando vem do Flutter (`flutter.minSdkVersion`).
  final int? minSdk;

  /// Core library desugaring ligado.
  final bool desugaring;

  /// `MainActivity` estende `FlutterFragmentActivity` (`false` também quando o
  /// `MainActivity.kt` não foi passado).
  final bool fragmentActivity;

  /// A "configuração Android única" da §7.2: AGP 9.1.1+, Gradle 9.3.1+,
  /// Kotlin 2.3+ (quando declarado), `compileSdk` 37+, desugaring e
  /// `FlutterFragmentActivity`.
  bool get isUnified =>
      _atLeast(agp, const [9, 1, 1]) &&
      _atLeast(gradle, const [9, 3, 1]) &&
      (kotlin == null || _atLeast(kotlin!, const [2, 3])) &&
      (compileSdk ?? 0) >= 37 &&
      desugaring &&
      fragmentActivity;

  Map<String, Object?> toJson() => {
    'agp': agp,
    'gradle': gradle,
    'kotlin': kotlin,
    'compileSdk': compileSdk,
    'minSdk': minSdk,
    'desugaring': desugaring,
    'fragmentActivity': fragmentActivity,
  };
}

bool _atLeast(String version, List<int> min) {
  final parts = RegExp(r'\d+').allMatches(version).map((m) => int.parse(m[0]!));
  final v = parts.toList();
  for (var i = 0; i < min.length; i++) {
    final a = i < v.length ? v[i] : 0;
    if (a != min[i]) return a > min[i];
  }
  return true;
}

/// Lê AGP, Gradle, Kotlin, `compileSdk`, `minSdk`, desugaring e a classe da
/// `MainActivity` dos textos dos arquivos do projeto Android.
///
/// Aceita a sintaxe Kotlin DSL e a Groovy. Lança `FormatException` se não
/// achar o AGP ou o Gradle.
AndroidToolchain parseAndroidToolchain({
  required String settingsGradle,
  required String wrapperProperties,
  required String appBuildGradle,
  String? mainActivity,
}) {
  final agp = RegExp(
    r'''com\.android\.application["']?\)?\s+version\s+["']([^"']+)["']''',
  ).firstMatch(settingsGradle)?[1];
  if (agp == null) {
    throw const FormatException(
      'settings.gradle: não achei a versão do com.android.application',
    );
  }
  final kotlin = RegExp(
    r'''org\.jetbrains\.kotlin\.android["']?\)?\s+version\s+["']([^"']+)["']''',
  ).firstMatch(settingsGradle)?[1];
  final gradle = RegExp(r'gradle-(\d+(?:\.\d+)*)-(?:all|bin)\.zip')
      .firstMatch(wrapperProperties)?[1];
  if (gradle == null) {
    throw const FormatException(
      'gradle-wrapper.properties: não achei distributionUrl',
    );
  }
  int? number(String key) {
    final m = RegExp('$key\\s*=?\\s*(\\d+)\\b').firstMatch(appBuildGradle);
    return m == null ? null : int.parse(m[1]!);
  }

  final desugaring = RegExp(
    r'(?:is)?[cC]oreLibraryDesugaringEnabled\s*=?\s*true',
  ).hasMatch(appBuildGradle);
  final fragment =
      mainActivity != null &&
      RegExp(r':\s*FlutterFragmentActivity\s*\(').hasMatch(mainActivity);

  return AndroidToolchain(
    agp: agp,
    gradle: gradle,
    kotlin: kotlin,
    compileSdk: number('compileSdk'),
    minSdk: number('minSdk'),
    desugaring: desugaring,
    fragmentActivity: fragment,
  );
}
