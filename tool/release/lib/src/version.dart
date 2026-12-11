// Versão `x.y.z` e leitura da `version:` do pubspec.

final RegExp _versionRe = RegExp(r'^(\d+)\.(\d+)\.(\d+)$');
final RegExp _tagRe = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');

/// Versão semântica sem sufixo. A ordem é numérica, não lexical
/// (`0.10.0 > 0.9.0`).
final class Version implements Comparable<Version> {
  const Version(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  /// Aceita só `\d+.\d+.\d+`; qualquer sufixo ou prefixo devolve null.
  static Version? parse(String text) => _from(_versionRe.firstMatch(text));

  /// Aceita só `v\d+.\d+.\d+` (tag de lançamento).
  static Version? fromTag(String tag) => _from(_tagRe.firstMatch(tag));

  static Version? _from(RegExpMatch? m) {
    if (m == null) return null;
    final parts = [for (var i = 1; i <= 3; i++) int.tryParse(m[i]!)];
    if (parts.contains(null)) return null;
    return Version(parts[0]!, parts[1]!, parts[2]!);
  }

  @override
  int compareTo(Version other) {
    final c = major.compareTo(other.major);
    if (c != 0) return c;
    final m = minor.compareTo(other.minor);
    return m != 0 ? m : patch.compareTo(other.patch);
  }

  @override
  bool operator ==(Object other) =>
      other is Version &&
      major == other.major &&
      minor == other.minor &&
      patch == other.patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}

/// Valor da linha `version:` (sem indentação) do pubspec, ou null.
String? pubspecVersion(String pubspecText) {
  final m = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(pubspecText);
  final raw = m?[1];
  if (raw == null) return null;
  final quoted = RegExp(r'''^(["'])(.*)\1$''').firstMatch(raw);
  return quoted == null ? raw : quoted[2];
}
