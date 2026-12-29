/// Covers APK selection by ABI, update cadence, range recovery, file verification, and stage order.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read/features/app_update/application/github_apk_update.dart';
import 'package:mg_read/features/lan_sync/data/lan_sync_checksum.dart';
import 'package:mg_read/features/lan_sync/domain/app_update_models.dart';

GitHubApkRelease _release({required Uri apkUrl, required String apkName, required String sha256}) => GitHubApkRelease(
  version: const AppVersionInfo(platform: AppUpdatePlatform.android, version: '1.2.3', buildNumber: 4),
  apkUrl: apkUrl,
  apkName: apkName,
  sha256: sha256,
  repository: 'lingy-Mg/mg_read',
  title: 'MgRead v1.2.3+4',
  tag: 'v1.2.3+4',
  releaseUrl: Uri.https('github.com', '/lingy-Mg/mg_read/releases/tag/v1.2.3%2B4'),
  tagUrl: Uri.https('github.com', '/lingy-Mg/mg_read/tree/v1.2.3%2B4'),
  publishedAt: DateTime.utc(2026, 10, 23),
  author: 'release-bot',
  targetCommitish: 'main',
  releaseNotes: '',
  assets: const <GitHubApkReleaseAsset>[],
);

// Download writes are allowed on the caller isolate, but whole-file reads must
// happen in the verification worker, which does not inherit these IO overrides.
final class _DownloadOnlyIO extends IOOverrides {
  @override
  File createFile(String path) => _DownloadOnlyFile(super.createFile(path));
}

final class _DownloadOnlyFile implements File {
  _DownloadOnlyFile(this._file);

  final File _file;

  @override
  String get path => _file.path;

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) => _file.open(mode: mode);

  @override
  Stream<List<int>> openRead([int? start, int? end]) => throw StateError('APK verification ran on the caller isolate');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('malformed manifests fail explicitly and a forced retry finds an upgrade without installing', () async {
    final root = await Directory.systemTemp.createTemp('mgread-update-outcome-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var valid = false;
    var requests = 0;
    final gate = Completer<void>();
    final received = Completer<void>();
    final listener = server.listen((request) async {
      requests++;
      if (!received.isCompleted) received.complete();
      await gate.future;
      request.response.write(
        valid
            ? jsonEncode({
                'schema': 'mgread.android-update.v1',
                'repository': 'lingy-Mg/mg_read',
                'version': '1.2.3',
                'buildNumber': 4,
                'tag': 'v1.2.3+4',
                'publishedAt': '2026-10-28T00:00:00Z',
                'apk': {'name': 'MgRead-1.2.3+4-android-arm64.apk', 'sha256': List.filled(64, 'a').join()},
              })
            : '{}',
      );
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await listener.cancel();
      await root.delete(recursive: true);
    });
    final coordinator = GitHubApkUpdateCoordinator(
      currentVersion: () async => const AppVersionInfo(platform: AppUpdatePlatform.android, version: '1.0.0', buildNumber: 1),
      downloadAndInstall: (_, {onProgress}) async => fail('checks must not install'),
      supportDirectory: () async => root,
      manifestUri: Uri.parse('http://127.0.0.1:${server.port}/manifest'),
      isAndroid: true,
      processAbi: () => 'arm64-v8a',
    );
    final a = coordinator.checkForUpdate();
    await received.future;
    final b = coordinator.checkForUpdate(force: true);
    gate.complete();
    expect((await a).status, UpdateCheckStatus.failed);
    expect((await b).status, UpdateCheckStatus.failed);
    expect(requests, 1);
    valid = true;
    final upgraded = await coordinator.checkForUpdate(force: true);
    expect(upgraded.status, UpdateCheckStatus.available);
    expect(upgraded.value?.tag, 'v1.2.3+4');
    expect((await coordinator.checkForUpdate()).status, UpdateCheckStatus.skipped);
  });

  group('Android update ABI selection', () {
    late GitHubApkUpdateCoordinator coordinator;
    late Map<String, Object?> manifest;
    String? abi;
    setUp(() async {
      abi = null;
      manifest = {
        'schema': 'mgread.android-update.v1',
        'repository': 'lingy-Mg/mg_read',
        'version': '1.2.3',
        'buildNumber': 4,
        'tag': 'v1.2.3+4',
        'publishedAt': '2026-11-01T00:00:00Z',
        'apk': {'name': 'MgRead-1.2.3+4-android-arm64.apk', 'sha256': 'a' * 64, 'size': 95},
        'armv7Apk': {'name': 'MgRead-1.2.3+4-android-armv7.apk', 'sha256': 'B' * 64, 'size': 73},
        'universalApk': {'name': 'MgRead-1.2.3+4-android-universal.apk', 'sha256': 'c' * 64, 'size': 138},
      };
      final root = await Directory.systemTemp.createTemp('mgread-abi-update-');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final listener = server.listen((request) async {
        request.response.write(jsonEncode(manifest));
        await request.response.close();
      });
      addTearDown(() async {
        await server.close(force: true);
        await listener.cancel();
        await root.delete(recursive: true);
      });
      coordinator = GitHubApkUpdateCoordinator(
        currentVersion: () async => const AppVersionInfo(platform: AppUpdatePlatform.android, version: '1.0.0', buildNumber: 1),
        downloadAndInstall: (_, {onProgress}) async => fail('checks must not install'),
        supportDirectory: () async => root,
        manifestUri: Uri.parse('http://127.0.0.1:${server.port}/manifest'),
        isAndroid: true,
        processAbi: () => abi,
      );
    });

    Future<void> expectPackage(String variant, String hashDigit, int size) async {
      final result = await coordinator.checkForUpdate(force: true);
      expect(result.status, UpdateCheckStatus.available);
      final release = result.value!;
      final name = 'MgRead-1.2.3+4-android-$variant.apk';
      expect(release.apkName, name);
      expect(release.apkUrl.pathSegments.last, name);
      expect(release.sha256, hashDigit * 64);
      expect(release.assets.single.name, name);
      expect(release.assets.single.size, size);
    }

    test('keeps the filename, digest and size together for each process ABI', () async {
      abi = 'arm64-v8a';
      await expectPackage('arm64', 'a', 95);
      abi = 'armeabi-v7a';
      await expectPackage('armv7', 'b', 73);
      abi = null;
      await expectPackage('universal', 'c', 138);
    });

    test('an older manifest offers universal to ARMv7 and never ARM64 to an incompatible process', () async {
      manifest.remove('armv7Apk');
      abi = 'armeabi-v7a';
      await expectPackage('universal', 'c', 138);
      manifest.remove('universalApk');
      expect((await coordinator.checkForUpdate(force: true)).status, UpdateCheckStatus.failed);
      abi = null;
      expect((await coordinator.checkForUpdate(force: true)).status, UpdateCheckStatus.failed);
    });

    test('malformed advertised packages fail even when a valid alternative is present', () async {
      abi = 'armeabi-v7a';
      final apk = manifest['armv7Apk']! as Map<String, Object>;
      for (final invalid in [
        null,
        manifest['apk'],
        {...apk, 'sha256': 'bad'},
        for (final size in [0, -1, '73', null, appUpdateMaxPackageBytes + 1]) {...apk, 'size': size},
      ]) {
        manifest['armv7Apk'] = invalid;
        expect((await coordinator.checkForUpdate(force: true)).status, UpdateCheckStatus.failed);
      }
      manifest['armv7Apk'] = apk;
      manifest['universalApk'] = {'name': 'other.apk', 'sha256': 'c' * 64};
      expect((await coordinator.checkForUpdate(force: true)).status, UpdateCheckStatus.failed);
    });
  });

  test('startup checks become due at the 30 minute boundary', () {
    final checkedAt = DateTime.utc(2026, 10, 23, 10);

    expect(isGitHubApkUpdateCheckDue(null, checkedAt), isTrue);
    expect(isGitHubApkUpdateCheckDue(checkedAt, checkedAt.add(const Duration(minutes: 29, seconds: 59))), isFalse);
    expect(isGitHubApkUpdateCheckDue(checkedAt, checkedAt.add(const Duration(minutes: 30))), isTrue);
  });

  test('release APK asset name follows the GitHub workflow without the tag prefix', () {
    expect(
      githubAndroidApkAssetName(const AppVersionInfo(platform: AppUpdatePlatform.android, version: '0.10.23', buildNumber: 393)),
      'MgRead-0.10.23+393-android-arm64.apk',
    );
  });

  test('non-Android platforms never read app version or check GitHub', () async {
    var currentVersionRead = false;
    final coordinator = GitHubApkUpdateCoordinator(
      currentVersion: () async {
        currentVersionRead = true;
        return const AppVersionInfo(platform: AppUpdatePlatform.windows, version: '1.0.0', buildNumber: 1);
      },
      downloadAndInstall: (release, {onProgress}) async {},
      isAndroid: false,
    );

    expect((await coordinator.checkForUpdate()).status, UpdateCheckStatus.unsupported);
    expect(currentVersionRead, isFalse);
  });

  test('manual check bypasses interval and failed checks preserve the legacy success marker', () async {
    final support = await Directory.systemTemp.createTemp('mgread-update-marker-test-');
    final marker = File('${support.path}${Platform.pathSeparator}github-apk-update-check.txt');
    final now = DateTime.utc(2026, 10, 23, 10, 15);
    await marker.writeAsString(now.toIso8601String());
    var requests = 0;
    String? cacheBust;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final served = server.listen((request) async {
      requests++;
      cacheBust = request.uri.queryParameters['check'];
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
    });
    addTearDown(() async {
      await server.close(force: true);
      await served.cancel();
      if (await support.exists()) await support.delete(recursive: true);
    });
    final coordinator = GitHubApkUpdateCoordinator(
      currentVersion: () async => const AppVersionInfo(platform: AppUpdatePlatform.android, version: '1.0.0', buildNumber: 1),
      downloadAndInstall: (release, {onProgress}) async {},
      supportDirectory: () async => support,
      clock: () => now.add(const Duration(minutes: 5)),
      manifestUri: Uri.parse('http://${server.address.address}:${server.port}/manifest'),
      isAndroid: true,
    );

    expect((await coordinator.checkForUpdate()).status, UpdateCheckStatus.skipped);
    expect(requests, 0);
    expect((await coordinator.checkForUpdate(force: true)).status, UpdateCheckStatus.failed);
    expect(requests, 1);
    expect(cacheBust, now.add(const Duration(minutes: 5)).microsecondsSinceEpoch.toString());
    expect(await marker.readAsString(), now.toIso8601String());
    expect((await coordinator.checkForUpdate()).status, UpdateCheckStatus.skipped);
    expect(requests, 1);
    expect(await File('${support.path}${Platform.pathSeparator}github-apk-update-state.json').exists(), isTrue);
  });

  test('APK verification reads off the caller isolate and exposes a bounded installer package', () async {
    final bytes = <int>[1, 2, 3, 4, 5];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final served = server.forEach((request) async {
      request.response.headers.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
    final temporary = await Directory.systemTemp.createTemp('mgread-github-apk-test-');
    addTearDown(() async {
      await server.close(force: true);
      await served;
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final apkName = 'MgRead-1.2.3+4-android-arm64.apk';
    final release = _release(
      apkUrl: Uri.parse('http://${server.address.address}:${server.port}/apk'),
      apkName: apkName,
      sha256: sha256.convert(bytes).toString(),
    );

    final stages = <GitHubApkUpdateStage>[];
    final prepared = await IOOverrides.runWithIOOverrides(
      () => release.download(temporaryDirectory: () async => temporary, onProgress: (progress) => stages.add(progress.stage)),
      _DownloadOnlyIO(),
    );
    final downloadedFile = File(prepared.file.path);
    expect(await downloadedFile.readAsBytes(), bytes);
    expect(prepared.descriptor.version.buildNumber, 4);
    expect(prepared.descriptor.bytes, bytes.length);
    expect(prepared.descriptor.checksum, lanSyncChecksum(bytes));
    expect(stages.first, GitHubApkUpdateStage.downloading);
    expect(stages.last, GitHubApkUpdateStage.verifying);
    expect(stages.where((stage) => stage == GitHubApkUpdateStage.verifying), hasLength(1));
    final downloadDirectory = downloadedFile.parent;
    await prepared.close();
    expect(await downloadedFile.exists(), isFalse);
    expect(await downloadDirectory.exists(), isFalse);
  });

  test('APK download uses concurrent byte ranges and reports monotonic progress', () async {
    final bytes = List<int>.generate(129, (index) => index);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var inFlight = 0;
    var maxInFlight = 0;
    final ranges = <String>[];
    final served = server.listen((request) async {
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      try {
        final range = request.headers.value('range');
        if (range == null) {
          request.response.contentLength = bytes.length;
          request.response.add(bytes);
        } else {
          ranges.add(range);
          final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
          final start = int.parse(match.group(1)!);
          final end = int.parse(match.group(2)!);
          await Future<void>.delayed(const Duration(milliseconds: 30));
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set('content-range', 'bytes $start-$end/${bytes.length}');
          request.response.contentLength = end - start + 1;
          request.response.add(bytes.sublist(start, end + 1));
        }
        await request.response.close();
      } finally {
        inFlight--;
      }
    });
    final temporary = await Directory.systemTemp.createTemp('mgread-github-apk-ranges-');
    addTearDown(() async {
      await server.close(force: true);
      await served.cancel();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final release = _release(
      apkUrl: Uri.parse('http://${server.address.address}:${server.port}/apk'),
      apkName: 'MgRead-1.2.3+4-android-arm64.apk',
      sha256: sha256.convert(bytes).toString(),
    );
    final progress = <GitHubApkDownloadProgress>[];

    final prepared = await release.download(temporaryDirectory: () async => temporary, onProgress: progress.add);

    expect(await prepared.file.readAsBytes(), bytes);
    expect(maxInFlight, greaterThan(1));
    expect(ranges, hasLength(5));
    expect(progress, isNotEmpty);
    expect(progress.last.receivedBytes, bytes.length);
    expect(progress.last.stage, GitHubApkUpdateStage.verifying);
    expect(progress.take(progress.length - 1).every((item) => item.stage == GitHubApkUpdateStage.downloading), isTrue);
    expect(prepared.descriptor.checksum, lanSyncChecksum(bytes));
    expect(progress.every((item) => item.totalBytes == bytes.length), isTrue);
    expect(progress.map((item) => item.receivedBytes), orderedEquals(progress.map((item) => item.receivedBytes).toList()..sort()));
    await prepared.close();
  });

  test('idle APK workers split a stalled range and its retry starts after the saved bytes', () async {
    final bytes = Uint8List(17 * 1024 * 1024);
    for (var index = 0; index < bytes.length; index++) {
      bytes[index] = (index ^ (index >> 16)) & 0xff;
    }
    const savedBytes = 4096;
    final stalled = Completer<void>();
    final assetRanges = <({int start, int end})>[];
    final redirectedRanges = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final served = server.listen((request) async {
      final range = request.headers.value(HttpHeaders.rangeHeader)!;
      final response = request.response;
      if (request.uri.path == '/apk') {
        redirectedRanges.add(range);
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, '/asset');
        await response.close();
        return;
      }

      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!);
      assetRanges.add((start: start, end: end));
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/${bytes.length}');
      response.contentLength = end - start + 1;
      if (start == 1) {
        response.bufferOutput = false;
        response.add(Uint8List.sublistView(bytes, start, start + savedBytes));
        await response.flush();
        await stalled.future;
        return;
      }
      response.add(Uint8List.sublistView(bytes, start, end + 1));
      await response.close();
    });
    final temporary = await Directory.systemTemp.createTemp('mgread-github-apk-stall-');
    addTearDown(() async {
      stalled.complete();
      await server.close(force: true);
      await served.cancel();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final release = _release(
      apkUrl: Uri.parse('http://${server.address.address}:${server.port}/apk'),
      apkName: 'MgRead-1.2.3+4-android-arm64.apk',
      sha256: sha256.convert(bytes).toString(),
    );
    final progress = <int>[];

    final prepared = await release.download(
      temporaryDirectory: () async => temporary,
      onProgress: (update) => progress.add(update.receivedBytes),
    );
    addTearDown(prepared.close);

    final initial = assetRanges.singleWhere((range) => range.start == 1);
    final retry = assetRanges.singleWhere((range) => range.start == initial.start + savedBytes);
    final beforeRetry = assetRanges.take(assetRanges.indexOf(retry));
    expect(beforeRetry.any((range) => range.start > retry.end && range.end <= initial.end), isTrue);
    expect(redirectedRanges, ['bytes=0-0', 'bytes=${retry.start}-${retry.end}']);
    expect(prepared.descriptor.bytes, bytes.length);
    expect(progress, orderedEquals(progress.toList()..sort()));
    expect(progress.every((received) => received <= bytes.length), isTrue);
    expect(progress.last, bytes.length);
  });

  test('APK download rejects a mismatch with the release checksum', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentLength = 3;
      request.response.add(<int>[9, 8, 7]);
      await request.response.close();
    });
    final temporary = await Directory.systemTemp.createTemp('mgread-github-apk-bad-test-');
    addTearDown(() async {
      await server.close(force: true);
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final release = _release(
      apkUrl: Uri.parse('http://${server.address.address}:${server.port}/apk'),
      apkName: 'MgRead-1.2.3+4-android-arm64.apk',
      sha256: '0' * 64,
    );

    final stages = <GitHubApkUpdateStage>[];
    await expectLater(
      release.download(temporaryDirectory: () async => temporary, onProgress: (progress) => stages.add(progress.stage)),
      throwsA(isA<FormatException>().having((error) => error.message, 'reason', 'github_apk_hash_mismatch')),
    );
    expect(stages.last, GitHubApkUpdateStage.verifying);
    expect(await temporary.list().isEmpty, isTrue);
  });
}
