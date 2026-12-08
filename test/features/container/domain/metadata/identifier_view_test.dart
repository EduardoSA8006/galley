import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/container/domain/metadata/identifier_view.dart';
import 'package:galley/src/features/container/domain/models/epub_identifier.dart';

void main() {
  const isbn13 = '9788535902778';
  const uuid = 'urn:uuid:6C1F0A52-3D4E-4B8A-9F27-0A1B2C3D4E5F';

  group('ISBN-13', () {
    test('com rótulo e hífens', () {
      final v = identifierView('978-85-359-0277-8', 'ISBN');
      expect(v.scheme, EpubIdentifierScheme.isbn);
      expect(v.normalized, isbn13);
      expect(v.isValidIsbn, isTrue);
      expect(v.labeledIsbn, isTrue);
    });

    test('prefixos urn:isbn: e isbn: sem rótulo', () {
      for (final raw in [
        'urn:isbn:$isbn13',
        'isbn:$isbn13',
        'URN:ISBN:$isbn13',
      ]) {
        final v = identifierView(raw, null);
        expect(v.scheme, EpubIdentifierScheme.isbn, reason: raw);
        expect(v.normalized, isbn13);
        expect(v.isValidIsbn, isTrue);
      }
    });

    test('sem rótulo, 13 dígitos válidos', () {
      final v = identifierView(isbn13, null);
      expect(v.scheme, EpubIdentifierScheme.isbn);
      expect(v.labeledIsbn, isFalse);
    });

    test('sem rótulo, 13 dígitos sem 978/979 ou inválidos são other', () {
      expect(
        identifierView('1234567890123', null).scheme,
        EpubIdentifierScheme.other,
      );
      expect(
        identifierView('9788535902772', null).scheme,
        EpubIdentifierScheme.other,
      );
    });
  });

  group('ISBN-10', () {
    test('converte para ISBN-13', () {
      final v = identifierView('0-306-40615-2', 'isbn');
      expect(v.scheme, EpubIdentifierScheme.isbn);
      expect(v.normalized, '9780306406157');
      expect(v.isValidIsbn, isTrue);
    });

    test('aceita X como dígito verificador', () {
      final v = identifierView('080442957X', 'ISBN');
      expect(v.isValidIsbn, isTrue);
      expect(v.scheme, EpubIdentifierScheme.isbn);
      expect(v.normalized, isbn13From('080442957X'));
      expect(v.normalized, hasLength(13));
    });
  });

  group('ONIX', () {
    test('códigos 15 e 02, puros e com prefixo onix', () {
      for (final code in ['15', '02', 'onix:codelist5:15']) {
        final v = identifierView(isbn13, code);
        expect(v.scheme, EpubIdentifierScheme.isbn, reason: code);
        expect(v.isValidIsbn, isTrue);
      }
    });

    test('onix:codelist5:15 (D5) rotula ISBN mesmo sem valor ISBN', () {
      final v = identifierView(uuid, 'onix:codelist5:15');
      expect(v.labeledIsbn, isTrue);
      expect(v.scheme, EpubIdentifierScheme.uuid);
      expect(
        identifierView('10.1000/182', 'onix:codelist5:06').scheme,
        EpubIdentifierScheme.doi,
      );
      expect(identifierView(uuid, 'x:codelist5:15').labeledIsbn, isFalse);
    });

    test('código 06 é DOI', () {
      final v = identifierView('10.1000/182', '06');
      expect(v.scheme, EpubIdentifierScheme.doi);
      expect(v.normalized, '10.1000/182');
    });
  });

  group('rótulo ISBN que não é ISBN', () {
    test('UUID marcado como 15', () {
      final v = identifierView(uuid, '15');
      expect(v.scheme, EpubIdentifierScheme.uuid);
      expect(v.isValidIsbn, isFalse);
      expect(v.labeledIsbn, isTrue);
      expect(v.normalized, '6c1f0a52-3d4e-4b8a-9f27-0a1b2c3d4e5f');
    });

    test('dígito verificador errado vira other', () {
      final v = identifierView('9788535902772', 'ISBN');
      expect(v.scheme, EpubIdentifierScheme.other);
      expect(v.isValidIsbn, isFalse);
      expect(v.labeledIsbn, isTrue);
    });
  });

  group('outros esquemas', () {
    test('calibre, amazon, uri, uuid, doi', () {
      expect(
        identifierView('abc', 'calibre').scheme,
        EpubIdentifierScheme.calibre,
      );
      for (final s in ['MOBI-ASIN', 'AMAZON', 'asin']) {
        expect(identifierView('B00X', s).scheme, EpubIdentifierScheme.amazon);
      }
      final u = identifierView('http://www.gutenberg.org/1', 'URI');
      expect(u.scheme, EpubIdentifierScheme.uri);
      expect(u.normalized, 'http://www.gutenberg.org/1');
      expect(identifierView(uuid, null).scheme, EpubIdentifierScheme.uuid);
      expect(
        identifierView('doi:10.1000/182', null).scheme,
        EpubIdentifierScheme.doi,
      );
      expect(
        identifierView('https://x.org/a', null).scheme,
        EpubIdentifierScheme.uri,
      );
    });

    test('desconhecido é other, com trim', () {
      final v = identifierView(' qualquer ', null);
      expect(v.normalized, 'qualquer');
      expect(v.scheme, EpubIdentifierScheme.other);
    });
  });

  group('isbn13From', () {
    test('normaliza ou devolve null', () {
      expect(isbn13From('978-85-359-0277-8'), isbn13);
      expect(isbn13From('urn:isbn:$isbn13'), isbn13);
      expect(isbn13From('0-306-40615-2'), '9780306406157');
      expect(isbn13From('9788535902772'), isNull);
      expect(isbn13From('abc'), isNull);
      expect(isbn13From(''), isNull);
    });
  });
}
