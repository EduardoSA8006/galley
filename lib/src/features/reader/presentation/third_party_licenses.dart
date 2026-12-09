/// Registro dos avisos de terceiros na tela de licenças do Flutter
/// (`showLicensePage`), feito pelo primeiro `GalleyController`.
library;

import 'package:flutter/foundation.dart';
import 'package:galley/src/core/licenses/third_party_notices.dart';

/// Se os avisos já foram registrados neste isolate. Um hot restart zera
/// esta guarda junto com o próprio `LicenseRegistry` (ambos estáticos).
bool _registered = false;

/// Registra uma `LicenseEntryWithLineBreaks(['galley'], …)` por aviso de
/// [kThirdPartyNotices]. Só a primeira chamada tem efeito.
void registerThirdPartyLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(
    () => Stream<LicenseEntry>.fromIterable([
      for (final notice in kThirdPartyNotices)
        LicenseEntryWithLineBreaks(const ['galley'], notice.text),
    ]),
  );
}

/// Esquece o registro, para que testes (depois de `LicenseRegistry.reset()`)
/// possam registrar de novo.
@visibleForTesting
void debugResetThirdPartyLicenses() {
  _registered = false;
}
