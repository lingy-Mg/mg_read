/// Storage and download surfaces retain their historical binary thresholds
/// and KB/MB/GB labels. Detailed statistics display an extra decimal for GB.
library;

const _kib = 1024;
const _mib = _kib * 1024;
const _gib = _mib * 1024;

String formatStorageBytes(int bytes, {int gigabyteDigits = 1}) {
  if (bytes < _kib) return '$bytes B';
  if (bytes < _mib) return '${(bytes / _kib).toStringAsFixed(1)} KB';
  if (bytes < _gib) return '${(bytes / _mib).toStringAsFixed(1)} MB';
  return '${(bytes / _gib).toStringAsFixed(gigabyteDigits)} GB';
}

/// Transfer and diagnostic limits are specified in MiB even for large files.
String formatTransferBytes(int bytes) {
  if (bytes < _kib) return '$bytes B';
  if (bytes < _mib) return '${(bytes / _kib).toStringAsFixed(1)} KiB';
  return '${(bytes / _mib).toStringAsFixed(1)} MiB';
}
