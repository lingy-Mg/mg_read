/// Local-only positions for torrent video files. The record ID binds the task
/// and original file index. No names, URLs or tracker data enter the database
/// or the plugin video history that can be shared with companion devices.
part of 'content_library.dart';

const _torrentProgressScope = ScopeKey(kind: 'torrent_video', id: 'local');
const _torrentProgressKind = 'torrent-video-progress';
final _torrentProgressCodec = RecordDocumentCodec(
  recordKind: _torrentProgressKind,
  scopeKind: _torrentProgressScope.kind,
  currentVersion: 1,
  validators: {
    1: (json) {
      if (json.length != 2 ||
          json['positionMs'] is! int ||
          json['durationMs'] is! int ||
          json.values.cast<int>().any((ms) => ms < 0 || ms > 9007199254740991)) {
        throw const FormatException('torrent_video_progress');
      }
    },
  },
  inlinePreparationPolicy: const JsonInlinePreparationPolicy(),
);

String _torrentProgressId(String taskId, int fileIndex) {
  if (taskId.isEmpty || fileIndex < 0) throw ArgumentError('Invalid torrent video identity');
  final digest = document_crypto.sha256.convert(utf8.encode('$taskId\u0000$fileIndex'));
  return 'torrent-position:$digest';
}

extension TorrentVideoProgress on ContentLibrary {
  Future<({Duration position, Duration duration})?> loadTorrentVideoProgress(String taskId, int fileIndex) async {
    final record = await _persistence.metadataRecords.read(id: _torrentProgressId(taskId, fileIndex), scope: _torrentProgressScope);
    if (record == null) return null;
    return (
      position: Duration(milliseconds: record.document['positionMs']! as int),
      duration: Duration(milliseconds: record.document['durationMs']! as int),
    );
  }

  Future<void> saveTorrentVideoProgress(String taskId, int fileIndex, {required Duration position, required Duration duration}) async {
    final id = _torrentProgressId(taskId, fileIndex);
    final records = _persistence.metadataRecords;
    final document = {'positionMs': position.inMilliseconds, 'durationMs': duration.inMilliseconds};
    final previous = await records.read(id: id, scope: _torrentProgressScope);
    if (previous != null) {
      if (document.entries.every((e) => previous.document[e.key] == e.value)) return;
      await records.update(previous: previous, document: document);
      return;
    }
    await records.create(RecordDraft(id: id, recordKind: _torrentProgressKind, scope: _torrentProgressScope, document: document));

    // Only a new file can grow the set. Keep ordinary playback checkpoints
    // independent of the number of other files the user has watched.
    const query = RecordQuery(recordKind: _torrentProgressKind, scope: _torrentProgressScope, limit: 1000);
    if (await records.count(query) <= _videoHistoryMaxRecords) return;
    final page = await records.list(query);
    final oldest = page.records.where((record) => record.id != id).toList()..sort((a, b) => a.updatedAtUtc.compareTo(b.updatedAtUtc));
    final excess = page.records.length - _videoHistoryMaxRecords;
    if (excess <= 0) return;
    try {
      await records.deleteBatch(oldest.take(min(excess, PersistenceRecordStore.maxWriteBatchSize)).toList());
    } on PersistenceConflictError {
      // A concurrent player updated an eviction candidate. Retry on the next insert.
    }
  }
}
