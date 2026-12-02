import '../../document/domain/document_tree.dart';
import '../../document/domain/names.dart';
import '../../document/domain/parsed_document.dart';

/// Idiomas declarados num documento: `lang` e `xml:lang` de todos os
/// elementos, o de `<html>` (já resolvido no `head`) e [bookLanguage].
///
/// Valores vazios (após aparar) são ignorados.
Set<String> documentLanguages(ParsedDocument d, {String? bookLanguage}) {
  final result = <String>{};
  void add(String? v) {
    final t = v?.trim();
    if (t != null && t.isNotEmpty) result.add(t);
  }

  add(d.head.lang);
  add(bookLanguage);
  final tree = d.tree;
  for (var n = 0; n < tree.nodeCount; n++) {
    if (tree.kindOf(n) != NodeKind.element) continue;
    for (final a in tree.attributesOf(n)) {
      if (tree.names.localNameOf(a.name) != 'lang') continue;
      final ns = tree.names.namespaceOf(a.name);
      if (ns == Namespaces.none || ns == Namespaces.xml) add(a.value);
    }
  }
  return result;
}
