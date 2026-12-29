/// Imperative controller for a mounted [VideoPlayerView].
///
/// Responsibilities:
/// - Expose explicit playback, episode, fit, fullscreen and exit commands.
/// - Publish immutable view snapshots without owning backend resources.
///
/// Notes:
/// - Commands fail when no view is attached instead of silently mutating state.
/// - A controller may be rebound after its previous view detaches.
library;

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Package-internal command surface implemented by the mounted view state.
abstract interface class VideoPlayerControllerDelegate {
  /// Starts playback.
  Future<void> play();

  /// Pauses playback and flushes progress.
  Future<void> pause();

  /// Toggles playback.
  Future<void> playOrPause();

  /// Seeks to an absolute position.
  Future<void> seek(Duration position);

  /// Seeks relative to the current position.
  Future<void> skip(Duration delta);

  /// Changes playback speed.
  Future<void> setRate(double rate);

  /// Changes output volume.
  Future<void> setVolume(double volume);

  /// Changes the package-supported video enhancement profile.
  Future<void> setEnhancementMode(VideoEnhancementMode mode);

  /// Toggles mute while retaining the most recent audible volume.
  Future<void> toggleMute();

  /// Replays the active episode from the beginning.
  Future<void> replay();

  /// Opens the previous ordered episode, or restarts the current one.
  Future<void> playPreviousEpisode();

  /// Opens the next ordered episode when available.
  Future<void> playNextEpisode();

  /// Changes whether natural completion advances to the next episode.
  Future<void> setAutoAdvance(bool enabled);

  /// Locks or unlocks touch playback controls.
  Future<void> setControlsLocked(bool locked);

  /// Opens an episode within a host-defined group.
  Future<void> selectEpisode(String groupId, String episodeId);

  /// Advances to the next fit mode.
  Future<void> cycleFitMode();

  /// Toggles package-owned controls.
  Future<void> toggleControls();

  /// Requests a host-owned fullscreen state.
  Future<void> requestFullscreen(bool fullscreen);

  /// Flushes progress and requests route exit.
  Future<void> requestExit();

  /// Routes one discrete remote action through the view's TV controls.
  Future<void> handleRemoteKey(VideoRemoteKey key);
}

/// Discrete remote actions supported by [VideoPlayerController].
enum VideoRemoteKey {
  /// Reveals the TV controls.
  up,

  /// Reveals the TV controls.
  down,

  /// Seeks backward by the TV short-press interval.
  left,

  /// Seeks forward by the TV short-press interval.
  right,

  /// Toggles playback.
  confirm,

  /// Hides controls, then exits through the normal host path.
  back,
}

/// Imperative command and snapshot bridge for [VideoPlayerView].
final class VideoPlayerController extends ChangeNotifier {
  /// Creates an initially unbound controller.
  VideoPlayerController() : _snapshot = VideoPlayerSnapshot.initial();

  VideoPlayerSnapshot _snapshot;
  VideoPlayerControllerDelegate? _delegate;
  Object? _owner;
  bool _disposed = false;

  /// Latest immutable state published by the mounted view.
  VideoPlayerSnapshot get snapshot => _snapshot;

  final _downloadRate = ValueNotifier<int?>(null);

  /// Recent direct HTTP(S) cache reads in bytes/s, or null without a sample.
  /// Loopback producers report their own network statistics separately.
  ValueListenable<int?> get downloadBytesPerSecond => _downloadRate;

  /// Starts playback.
  Future<void> play() => _requireDelegate().play();

  /// Pauses playback and flushes progress.
  Future<void> pause() => _requireDelegate().pause();

  /// Toggles playing state.
  Future<void> playOrPause() => _requireDelegate().playOrPause();

  /// Seeks to [position].
  Future<void> seek(Duration position) => _requireDelegate().seek(position);

  /// Seeks relative to the current position.
  Future<void> skip(Duration delta) => _requireDelegate().skip(delta);

  /// Sets playback speed.
  Future<void> setRate(double rate) => _requireDelegate().setRate(rate);

  /// Sets the video enhancement profile.
  Future<void> setEnhancementMode(VideoEnhancementMode mode) =>
      _requireDelegate().setEnhancementMode(mode);

  /// Sets volume in the 0–100 range.
  Future<void> setVolume(double volume) => _requireDelegate().setVolume(volume);

  /// Toggles mute while retaining the most recent audible volume.
  Future<void> toggleMute() => _requireDelegate().toggleMute();

  /// Replays the active episode from the beginning.
  Future<void> replay() => _requireDelegate().replay();

  /// Opens the previous episode, or restarts the current episode after 5 s.
  Future<void> playPreviousEpisode() =>
      _requireDelegate().playPreviousEpisode();

  /// Opens the next ordered episode when available.
  Future<void> playNextEpisode() => _requireDelegate().playNextEpisode();

  /// Enables or disables automatic episode advancement.
  Future<void> setAutoAdvance(bool enabled) =>
      _requireDelegate().setAutoAdvance(enabled);

  /// Locks or unlocks touch playback controls.
  Future<void> setControlsLocked(bool locked) =>
      _requireDelegate().setControlsLocked(locked);

  /// Switches to [episodeId] within [groupId].
  Future<void> selectEpisode(String groupId, String episodeId) =>
      _requireDelegate().selectEpisode(groupId, episodeId);

  /// Cycles through the package-owned video fit modes.
  Future<void> cycleFitMode() => _requireDelegate().cycleFitMode();

  /// Toggles package-owned controls.
  Future<void> toggleControls() => _requireDelegate().toggleControls();

  /// Requests a host-owned fullscreen transition.
  Future<void> requestFullscreen(bool fullscreen) =>
      _requireDelegate().requestFullscreen(fullscreen);

  /// In TV mode, explicitly exits playback after saving, even in fullscreen.
  /// Use [handleRemoteKey] with [VideoRemoteKey.back] for layered TV Back.
  /// In ordinary mode, a fullscreen request is dismissed before route exit.
  Future<void> requestExit() => _requireDelegate().requestExit();

  /// Routes one discrete key through the same actions as the TV key handler.
  Future<void> handleRemoteKey(VideoRemoteKey key) =>
      _requireDelegate().handleRemoteKey(key);

  /// Attaches package-owned commands to this controller.
  @internal
  void attach(Object owner, VideoPlayerControllerDelegate delegate) {
    if (_disposed) {
      throw StateError('Cannot attach a disposed VideoPlayerController.');
    }
    if (_owner != null && !identical(_owner, owner)) {
      throw StateError(
        'VideoPlayerController is already attached to another view.',
      );
    }
    _owner = owner;
    _delegate = delegate;
  }

  /// Detaches commands owned by [owner].
  @internal
  void detach(Object owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _delegate = null;
    _downloadRate.value = null;
  }

  /// Publishes state from the attached view.
  @internal
  void publish(
    Object owner,
    VideoPlayerSnapshot snapshot, {
    int? downloadBytesPerSecond,
  }) {
    if (_disposed || !identical(_owner, owner)) return;
    _snapshot = snapshot;
    _downloadRate.value = downloadBytesPerSecond;
    notifyListeners();
  }

  VideoPlayerControllerDelegate _requireDelegate() {
    final delegate = _delegate;
    if (_disposed) throw StateError('VideoPlayerController is disposed.');
    if (delegate == null) {
      throw StateError(
        'VideoPlayerController is not attached to a VideoPlayerView.',
      );
    }
    return delegate;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _downloadRate.dispose();
    _owner = null;
    _delegate = null;
    super.dispose();
  }
}
