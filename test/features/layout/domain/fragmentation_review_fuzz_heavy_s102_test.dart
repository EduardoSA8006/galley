// Fuzz do revisor da Task 11, semente 102 (150 documentos), job `heavy`.
// Um arquivo por semente: o `flutter test` roda os arquivos em paralelo.
import '../../../support/review_fuzz.dart';

void main() => reviewFuzzHeavy(102);
