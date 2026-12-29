/// Publishes a complete desktop export with a single same-volume rename.
/// An interrupted writer owns only its uniquely allocated staging directory.
library;

import 'dart:io';

Future<void> writeExportFile(String path, Stream<List<int>> bytes) async {
  final staging = await File(path).parent.createTemp('.mgread-export-');
  final temporary = File.fromUri(staging.uri.resolve('export.partial'));
  IOSink? sink;
  try {
    sink = temporary.openWrite(mode: FileMode.writeOnly);
    await sink.addStream(bytes);
    await sink.flush();
    await sink.close();
    sink = null;
    await temporary.rename(path);
  } finally {
    try {
      await sink?.close();
    } on Object {
      // Preserve the original write failure if closing the failed sink also fails.
    }
    try {
      if (await temporary.exists()) await temporary.delete();
      await staging.delete();
    } on FileSystemException {
      // Cleanup cannot undo publication or touch another writer's files.
    }
  }
}
