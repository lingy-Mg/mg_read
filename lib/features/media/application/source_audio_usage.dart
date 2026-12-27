/// A session owns one consent scope. Only attached, actually playing tracks
/// accumulate monotonic time. Position changes, buffering and prefetch do not.
library;

import 'dart:async';
import 'dart:math';

import 'package:mg_read_audio_player/mg_read_audio_player.dart';
import 'package:mgread_plugin_runtime/mgread_plugin_runtime.dart';

import 'package:mg_read/features/discovery/application/source_content_gateway.dart';

final class SourceAudioUsage {
  SourceAudioUsage({
    required this.pluginId,
    required this.controller,
    required this.gateway,
    required this.confirm,
    required this.onStop,
    Duration Function()? elapsed,
  }) : _elapsed = elapsed ?? _clock();

  final String pluginId;
  final AudioPlayerController controller;
  final SourceAudioUsageGateway gateway;
  final Future<bool> Function(String, PluginInvocationCancellation) confirm;
  final void Function(String) onStop;
  final Duration Function() _elapsed;
  static Duration Function() _clock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  final String session = _sessionId();
  static String _sessionId() {
    final rng = Random.secure();
    return List.generate(16, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  final _metered = Expando<bool>();
  static const declined = AudioPlayerLoadException(code: 'audio_usage_declined', location: '听时播放', message: '已取消使用听时。');
  bool _declinedContinuation = false;
  String? _scope;
  bool _closed = false, _stopped = false;
  bool _pausing = false;
  bool _playing = false;
  bool _unsettled = false;
  double _rate = 1, _played = 0;
  int? _limit;
  int _lastUs = 0, _saveUs = 0, _settleUs = 0;
  AudioTrack? _track;
  Timer? _timer;
  Future<void> _work = Future.value();
  bool get active => _scope != null;

  Future<void> _waitForEnd(PluginInvocationCancellation cancellation) async {
    if (controller.snapshot.completed || cancellation.isCancelled) return;
    final end = Completer<void>();
    void finish() {
      if (!end.isCompleted) end.complete();
    }

    void observe() {
      if (controller.snapshot.completed) finish();
    }

    controller.addListener(observe);
    final remove = cancellation.onCancel(finish);
    try {
      await end.future;
    } finally {
      remove();
      controller.removeListener(observe);
    }
  }

  /// A speculative next URL must never cause a consent prompt. A pending
  /// continuation can join the normal EOF recovery once the user accepts.
  Future<void> authorize(
    PluginAudioUsageOffer offer,
    AudioTrack track,
    PluginInvocationCancellation cancellation, {
    required bool following,
  }) async {
    if (following && !active) {
      if (_declinedContinuation) throw declined;
      await _waitForEnd(cancellation);
    }
    if (_closed || _stopped || cancellation.isCancelled) throw _failure('听时播放已取消。');
    if (!active) {
      final accepted = await confirm(offer.notice, cancellation);
      if (_closed || cancellation.isCancelled) throw _failure('听时播放已取消。');
      if (!accepted) {
        _declinedContinuation = true;
        throw declined;
      }
      if (active) throw _failure('播放会话已改变，请重新打开。');
      _scope = offer.scope;
      _limit = offer.remainingMs;
      await _send(PluginAudioUsageAction.open);
      if (!_closed && !_stopped) {
        _lastUs = _saveUs = _settleUs = _elapsed().inMicroseconds;
        controller.addListener(sample);
        _timer = Timer.periodic(const Duration(milliseconds: 200), (_) => sample());
      }
    }
    if (_timer == null || _closed || _stopped || cancellation.isCancelled || _scope != offer.scope) throw _failure('听时会话不可用，请重新打开专辑。');
    _metered[track] = true;
  }

  AudioPlayerLoadException _failure(String message) =>
      AudioPlayerLoadException(code: 'audio_usage_unavailable', location: '听时播放', message: message);

  void sample() {
    if (_closed || !active) return;
    final snapshot = controller.snapshot;
    if (_stopped) {
      if (snapshot.playing) _pause();
      return;
    }
    final now = _elapsed().inMicroseconds;
    if (_playing && now > _lastUs) {
      _played += (now - _lastUs) * _rate / 1000;
      _unsettled = true;
    }
    _lastUs = now;
    final next = snapshot.currentTrack;
    final metered = next != null && _metered[next] == true;
    final playing = metered && snapshot.playing && !snapshot.buffering && !snapshot.completed && snapshot.failure == null;
    final changed = _track != next;
    // Pausing during a stall still settles the time played before buffering.
    final settle =
        _unsettled && (!snapshot.playing || changed || snapshot.completed || snapshot.failure != null || now - _settleUs >= 120000000);
    final save = _playing && (!playing || now - _saveUs >= 5000000);
    _track = next;
    _playing = playing;
    _rate = snapshot.rate.isFinite && snapshot.rate > 0 ? snapshot.rate : 1;
    if (_limit != null && _played >= _limit!) {
      _played = _limit!.toDouble();
      _halt('可用听时已用完，请检查余额。');
      unawaited(_send(PluginAudioUsageAction.settle));
    } else if (settle || save) {
      if (settle) {
        _unsettled = false;
        _settleUs = now;
      }
      _saveUs = now;
      unawaited(_send(settle ? PluginAudioUsageAction.settle : PluginAudioUsageAction.sample));
    }
  }

  void _halt(String message) {
    if (_stopped || _closed) return;
    _stopped = true;
    _playing = false;
    _timer?.cancel();
    _pause();
    onStop(message);
  }

  void _pause() {
    if (_pausing) return;
    _pausing = true;
    unawaited(controller.pause().whenComplete(() => _pausing = false));
  }

  Future<void> _send(PluginAudioUsageAction action) {
    final value = _played.floor();
    final scope = _scope!;
    return _work = _work.then((_) async {
      try {
        final reply = await gateway.audioUsage(
          SourceAudioUsageInvocation(pluginId: pluginId, session: session, scope: scope, action: action, playedMs: value),
        );
        if (reply.stop) {
          _halt(reply.message ?? '听时结算失败，请检查余额。');
        } else {
          _limit = reply.remainingMs == null ? null : value + reply.remainingMs!;
          if (_limit != null && _played >= _limit!) _halt('可用听时已用完，请检查余额。');
        }
      } on Object {
        _halt('听时校验未完成，播放已暂停。请检查网络和余额。');
      }
    });
  }

  Future<void> close() async {
    if (_closed) return _work;
    if (active) {
      sample();
      controller.removeListener(sample);
    }
    _closed = true;
    _timer?.cancel();
    if (active) await _send(PluginAudioUsageAction.close);
  }
}
