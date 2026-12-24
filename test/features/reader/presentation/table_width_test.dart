import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reader/presentation/table/table_width.dart';

void main() {
  test('tableViewWidth: da área de texto até 2,5 páginas, sem partir '
      'palavra', () {
    double width(double min, double max, {double limit = double.infinity}) =>
        tableViewWidth(
          page: 340,
          area: 300,
          min: min,
          max: max,
          maxConstraint: limit,
        );

    expect(width(100, 200), 300);
    expect(width(100, 320), 320);
    expect(width(100, 600), 600);
    expect(width(100, 8010), 850);
    expect(width(1000, 8010), 1000);
    expect(width(100, 600, limit: 500), 500);
    expect(width(100, 200, limit: 200), 200);
  });
}
