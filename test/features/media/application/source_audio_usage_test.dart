/// The backend emits position changes on seeks. Billing follows the clock only.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';
import 'package:mg_read/features/discovery/application/source_content_gateway.dart';
import 'package:mg_read/features/media/application/source_audio_usage.dart';

class _Controller extends AudioPlayerController {
  AudioPlayerSnapshot _state = AudioPlayerSnapshot.initial();
  int pauses = 0;
  @override
  AudioPlayerSnapshot get snapshot => _state;
  @override
  Future<void> pause() async {
    pauses++;
  }

  void change(AudioTrack track, {bool playing = true, bool buffering = false, bool completed = false, double rate = 1, int position = 0}) {
    _state = AudioPlayerSnapshot(
      status: AudioPlayerStatus.ready,
      queue: [track],
      playing: playing,
      buffering: buffering,
      rate: rate,
      completed: completed,
      position: Duration(seconds: position),
    );
    notifyListeners();
  }
}

class _Gateway implements SourceAudioUsageGateway {
  final calls = <SourceAudioUsageInvocation>[];
  int? balance;
  bool fail = false;
  @override
  Future<PluginAudioUsageReply> audioUsage(SourceAudioUsageInvocation event) async {
    calls.add(event);
    if (fail) throw Exception();
    return PluginAudioUsageReply(stop: false, remainingMs: balance == null ? null : balance! - event.playedMs);
  }

  @override
  Future<PluginChapterContent> getContent({
    required String pluginId,
    required String id,
    required String chapterId,
    String? playbackSession,
  }) => throw UnimplementedError();
}

void main() {
  const offer = PluginAudioUsageOffer(scope: 'test_session_0001', notice: '确认听时', remainingMs: 10000);
  late _Controller controller;
  late _Gateway gateway;
  late SourceAudioUsage usage;
  late AudioTrack paid, free;
  late int clock, asks;
  late List<String> stops;

  setUp(() {
    clock = asks = 0;
    controller = _Controller();
    gateway = _Gateway();
    stops = [];
    paid = AudioTrack(id: 'paid', title: 'P', resource: Uri.parse('https://example.org/p'));
    free = AudioTrack(id: 'free', title: 'F', resource: Uri.parse('https://example.org/f'));
    usage = SourceAudioUsage(
      pluginId: 'audio',
      controller: controller,
      gateway: gateway,
      elapsed: () => Duration(milliseconds: clock),
      confirm: (text, cancel) async {
        asks++;
        return true;
      },
      onStop: stops.add,
    );
  });
  tearDown(() async {
    await usage.close();
    controller.dispose();
  });

  test('buffering, seek, rate change, pause, track change and 120 second settlements', () async {
    await usage.authorize(offer, paid, PluginInvocationCancellation(), following: false);
    controller.change(paid);
    clock = 1000;
    controller.change(paid, position: 750, rate: 2);
    clock = 3000;
    controller.change(paid, buffering: true, rate: 2);
    clock = 6000;
    controller.change(paid, playing: false);
    clock = 7000;
    controller.change(paid);
    clock = 9000;
    controller.change(free);
    clock = 22000;
    controller.change(paid);
    clock = 28000;
    usage.sample();
    clock = 142000;
    usage.sample();
    clock = 143000;
    controller.change(paid, playing: false);
    clock = 147000;
    await usage.close();
    expect(gateway.calls.where((e) => e.action == PluginAudioUsageAction.sample).map((e) => e.playedMs), contains(13000));
    expect(gateway.calls.where((e) => e.action == PluginAudioUsageAction.settle).map((e) => e.playedMs), [5000, 7000, 127000, 128000]);
    expect(gateway.calls.last.playedMs, 128000);
    expect(stops, isEmpty);
  });

  test('speculative loading never opens a metered session and cancelling prefetch is silent', () async {
    controller.change(free);
    final cancel = PluginInvocationCancellation();
    final future = usage.authorize(offer, paid, cancel, following: true);
    expect(asks, 0);
    cancel.cancel();
    await expectLater(future, throwsA(isA<AudioPlayerLoadException>()));
    expect(gateway.calls, isEmpty);
    final next = usage.authorize(offer, paid, PluginInvocationCancellation(), following: true);
    controller.change(free, playing: false, completed: true);
    await next;
    expect(asks, 1);
    expect(gateway.calls.single.playedMs, 0);
  });

  test('cap elapsed time at the last known balance and pause immediately', () async {
    gateway.balance = 1000;
    await usage.authorize(offer, paid, PluginInvocationCancellation(), following: false);
    controller.change(paid, rate: 2);
    clock = 550;
    usage.sample();
    expect(controller.pauses, 1);
    expect(stops.single, contains('用完'));
    await usage.close();
    expect(gateway.calls.last.playedMs, 1000);
  });

  test('a failed checkpoint pauses playback', () async {
    await usage.authorize(offer, paid, PluginInvocationCancellation(), following: false);
    controller.change(paid);
    gateway.fail = true;
    clock = 6000;
    usage.sample();
    await Future<void>.delayed(Duration.zero);
    expect(controller.pauses, 1);
    expect(stops.single, contains('暂停'));
  });
}
