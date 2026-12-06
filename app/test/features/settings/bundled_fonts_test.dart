import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Inter and Plus Jakarta Sans are bundled', () async {
    for (final f in [
      'assets/fonts/Inter-Variable.ttf',
      'assets/fonts/PlusJakartaSans-Variable.ttf',
    ]) {
      final data = await rootBundle.load(f);
      expect(data.lengthInBytes, greaterThan(100000), reason: f);
    }
  });
}
