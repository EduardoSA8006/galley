import 'package:flutter/services.dart';
import 'package:galley/galley.dart';

/// Origem dos livros do app: por ora, só o EPUB embutido nos assets.
class BookRepository {
  /// Cria o repositório; [bundle] permite trocar os assets nos testes (`bundle:`).
  const BookRepository({this._bundle});

  final AssetBundle? _bundle;

  /// Identificador do livro embutido (chave da posição salva).
  static const String sampleId = 'sample';

  /// Caminho do EPUB embutido.
  static const String samplePath = 'assets/sample.epub';

  /// Abre o livro embutido. Quem recebe o livro é quem o fecha.
  Future<EpubBook> openSample() async {
    final data = await (_bundle ?? rootBundle).load(samplePath);
    return EpubBook.fromBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }
}
