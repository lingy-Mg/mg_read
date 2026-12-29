import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/core/persistence/export_file.dart';

void main() {
  test('failed original export preserves the destination and another writer’s files', () async {
    final root = await Directory.systemTemp.createTemp('mgread-export-');
    addTearDown(() => root.delete(recursive: true));
    final target = File.fromUri(root.uri.resolve('original.epub'));
    await target.writeAsString('previous');
    final sibling = await File('${target.path}.part').writeAsString('unrelated');
    Stream<List<int>> broken() async* {
      yield [1, 2, 3];
      throw StateError('source closed');
    }

    await expectLater(writeExportFile(target.path, broken()), throwsStateError);
    expect(await target.readAsString(), 'previous');
    expect(await sibling.readAsString(), 'unrelated');
    await writeExportFile(target.path, Stream.value([7, 8]));
    expect(await target.readAsBytes(), [7, 8]);
    expect(await root.list().length, 2);
  });
}
