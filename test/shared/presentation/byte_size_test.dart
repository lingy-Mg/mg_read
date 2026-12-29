import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/shared/presentation/byte_size.dart';

void main() {
  test('cache, download and diagnostic values preserve binary thresholds and precision', () {
    expect(formatStorageBytes(1023), '1023 B');
    expect(formatStorageBytes(1536), '1.5 KB');
    expect(formatStorageBytes(1 << 20), '1.0 MB');
    expect(formatStorageBytes(1 << 30), '1.0 GB');
    expect(formatStorageBytes(1 << 30, gigabyteDigits: 2), '1.00 GB');
    expect(formatTransferBytes(1023), '1023 B');
    expect(formatTransferBytes(1536), '1.5 KiB');
    expect(formatTransferBytes(1 << 30), '1024.0 MiB');
  });
}
