import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Falhas do sistema de arquivos sob comando, num arquivo de verdade (apenas
/// uso em testes): o disco que some depois da abertura.
final class FaultyFile {
  /// Falhas para o arquivo em [path].
  FaultyFile(this.path);

  /// Caminho do arquivo real.
  final String path;

  /// Lançado por `length()`, se não nulo.
  FileSystemException? lengthError;

  /// Lançado por `read()`, se não nulo.
  FileSystemException? readError;

  /// Se não nulo, só falha a leitura que começa neste deslocamento.
  int? failsAt;

  /// Lançado por `close()` depois de fechar, se não nulo.
  FileSystemException? closeError;

  /// Quantas vezes o arquivo aberto foi fechado.
  int closes = 0;

  /// Roda [body] com `File(path).open()` devolvendo o arquivo com falhas. As
  /// falhas seguem valendo depois de [body], enquanto ele estiver aberto.
  Future<T> run<T>(Future<T> Function() body) => IOOverrides.runZoned(
    body,
    createFile: (path) {
      final real = Zone.root.run(() => File(path));
      return path == this.path ? _File(real, this) : real;
    },
  );
}

final class _File implements File {
  _File(this._inner, this._faults);

  final File _inner;
  final FaultyFile _faults;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async =>
      _OpenFile(await _inner.open(mode: mode), _faults);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _OpenFile implements RandomAccessFile {
  _OpenFile(this._inner, this._faults);

  final RandomAccessFile _inner;
  final FaultyFile _faults;
  int _position = 0;

  @override
  Future<int> length() async {
    if (_faults.lengthError case final e?) throw e;
    return _inner.length();
  }

  @override
  Future<RandomAccessFile> setPosition(int position) async {
    await _inner.setPosition(position);
    _position = position;
    return this;
  }

  @override
  Future<Uint8List> read(int count) async {
    final at = _faults.failsAt;
    if (_faults.readError case final e? when at == null || at == _position) {
      throw e;
    }
    return _inner.read(count);
  }

  @override
  Future<void> close() async {
    _faults.closes++;
    await _inner.close();
    if (_faults.closeError case final e?) throw e;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
