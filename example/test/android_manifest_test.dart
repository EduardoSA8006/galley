import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Toda mudança de configuração fica com o Flutter: uma que falte aqui recria
/// a Activity, troca a engine e a leitura recomeça da biblioteca.
void main() {
  test('a MainActivity declara todos os configChanges', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final declared = RegExp(r'android:configChanges="([^"]*)"')
        .firstMatch(manifest)!
        .group(1)!
        .split('|')
        .toSet();

    expect(
      declared,
      containsAll(<String>[
        'mcc',
        'mnc',
        'locale',
        'touchscreen',
        'keyboard',
        'keyboardHidden',
        'navigation',
        'screenLayout',
        'fontScale',
        'uiMode',
        'orientation',
        'density',
        'screenSize',
        'smallestScreenSize',
        'layoutDirection',
        'colorMode',
        'grammaticalGender',
        'fontWeightAdjustment',
        // Overlays de recursos: cor do tema (papel de parede) e, logo após
        // instalar, o registro do pacote no gerenciador de overlays.
        'assetsPaths',
      ]),
    );
  });
}
