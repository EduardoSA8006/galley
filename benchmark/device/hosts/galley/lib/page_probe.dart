/// Acha a página do Galley na árvore de desenho e diz se é a esperada.
///
/// O interno do pacote é lido pelo nome, sem importá-lo: assim o mesmo código
/// serve a todas as versões, e uma mudança de nome falha em vez de medir
/// errado.
library;

import 'package:flutter/rendering.dart';

/// O que a árvore mostra.
enum PageVerdict {
  /// Nenhuma página com texto.
  none,

  /// A página certa.
  ok,

  /// Outra posição ou outro texto.
  wrongPage,

  /// O aviso de capítulo indisponível.
  unavailable,
}

/// O veredito, com a página achada e o conteúdo dela.
typedef PageHit = ({PageVerdict verdict, RenderObject? page, Object? content});

/// Procura a página abaixo de [root]: ela tem de começar no item
/// [spineIndex] do spine com o texto [prefix].
PageHit inspectPage(
  RenderObject root, {
  required int spineIndex,
  required String prefix,
}) {
  final page = _findPage(root);
  if (page == null) {
    return (verdict: PageVerdict.none, page: null, content: null);
  }
  final content = contentOf(page)!;
  final PageVerdict verdict;
  if (_isUnavailable(content)) {
    verdict = PageVerdict.unavailable;
  } else {
    final text = _textOf(content);
    verdict = text.isEmpty
        ? PageVerdict.none
        : (content as dynamic).start.spineIndex == spineIndex &&
              text.startsWith(prefix)
        ? PageVerdict.ok
        : PageVerdict.wrongPage;
  }
  return (verdict: verdict, page: page, content: content);
}

/// O conteúdo que [page] mostra agora, ou `null` se ela está vazia.
Object? contentOf(RenderObject page) =>
    (page as dynamic).snapshot?.content as Object?;

RenderObject? _findPage(RenderObject o) {
  if (o.runtimeType.toString() == 'RenderGalleyPage') {
    final shown = o is RenderBox && o.hasSize && !o.size.isEmpty;
    return shown && contentOf(o) != null ? o : null;
  }
  RenderObject? found;
  o.visitChildren((child) => found ??= _findPage(child));
  return found;
}

/// `unavailable` só existe da 0.2.4 em diante; é o único nome que pode faltar.
bool _isUnavailable(Object content) {
  try {
    return (content as dynamic).unavailable as bool;
  } on NoSuchMethodError {
    return false;
  }
}

/// O texto da página, sem o U+FFFC que o leitor põe no lugar de cada imagem.
String _textOf(Object content) => [
  for (final p in (content as dynamic).paragraphs as Iterable<Object?>)
    (p as dynamic).spec.text as String,
].join().replaceAll('\uFFFC', '').replaceAll(RegExp(r'\s+'), ' ').trim();
