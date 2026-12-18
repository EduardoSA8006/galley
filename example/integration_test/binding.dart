import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Teto de cada teste de integração (o normal é menos de 30 s).
///
/// O binding de integração não tem teto (`Timeout.none`), e o
/// `flutter test --timeout` não vale contra ele: um teste parado só cai nos
/// 900 s do `timeout` do CI, que mata o processo sem dizer qual teste parou.
/// Com o teto, o teste parado falha com o nome dele e os seguintes rodam.
const integrationTestTimeout = Timeout(Duration(minutes: 3));

/// Inicializa o binding de integração com [integrationTestTimeout].
void ensureIntegrationBinding() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().defaultTestTimeout =
      integrationTestTimeout;
}
