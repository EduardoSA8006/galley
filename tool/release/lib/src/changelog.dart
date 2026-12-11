// Regras da seção do CHANGELOG.md: um título `## <versão>` (o primeiro token
// é exatamente a versão; o resto da linha é livre) que vai até o próximo
// `## `. O `###` não conta como fim de seção.

/// Uma seção `## <versão> ...` do changelog.
final class ChangelogSection {
  ChangelogSection({
    required this.version,
    required this.heading,
    required this.body,
  });

  /// Primeiro token do título.
  final String version;

  /// Linha do título, sem o `## `.
  final String heading;

  /// Corpo sem linhas vazias nas pontas e sem `\r`.
  final String body;

  /// O resto do título contém `unreleased` (sem distinguir maiúsculas).
  bool get unreleased =>
      heading.substring(version.length).toLowerCase().contains('unreleased');
}

final RegExp _h2 = RegExp(r'^## (\S+)(.*)$');

/// As seções cujo título começa exatamente por [version].
List<ChangelogSection> sectionsFor(String changelog, String version) {
  final lines = changelog.replaceAll('\r\n', '\n').split('\n');
  final found = <ChangelogSection>[];
  String? heading;
  var body = <String>[];

  void close() {
    if (heading == null) return;
    found.add(
      ChangelogSection(
        version: version,
        heading: heading!,
        body: body.join('\n').trim(),
      ),
    );
    heading = null;
    body = [];
  }

  for (final line in lines) {
    if (line.startsWith('## ')) {
      close();
      final m = _h2.firstMatch(line);
      if (m != null && m[1] == version) heading = line.substring(3);
    } else if (heading != null) {
      body.add(line);
    }
  }
  close();
  return found;
}

/// Problemas (em português) da seção de [version]; vazia quando está ok.
List<String> checkChangelog(String changelog, String version) {
  final sections = sectionsFor(changelog, version);
  if (sections.isEmpty) {
    return ['seção "## $version" ausente no CHANGELOG.md'];
  }
  final problems = <String>[];
  if (sections.length > 1) {
    problems.add(
      'seção "## $version" duplicada no CHANGELOG.md '
      '(${sections.length} vezes)',
    );
  }
  final s = sections.first;
  if (s.unreleased) {
    problems.add(
      'a seção "## ${s.heading}" do CHANGELOG.md ainda está marcada como '
      'unreleased',
    );
  }
  if (s.body.isEmpty) {
    problems.add('a seção "## $version" do CHANGELOG.md está vazia');
  }
  return problems;
}
