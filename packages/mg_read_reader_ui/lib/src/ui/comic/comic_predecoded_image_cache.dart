/// Session-local predecoding of the current comic chapter. A single worker
/// shares the encoded cache's request limit. Retained streams keep their first
/// frame available across list-cell disposal without sizing Flutter's cache.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/painting.dart';

import '../../api/comic_models.dart';
import 'comic_image_cache.dart';
import 'comic_image_dimensions.dart';

class ComicPredecodedImageCache {
  ComicPredecodedImageCache(this._maxBytes);

  int _maxBytes;
  int get maxBytes => _maxBytes;
  int _byteCount = 0;
  int get byteCount => _byteCount;
  final Map<int, _PreparedComicImage> _images = {};
  final Map<int, int> _estimatedBytes = {};
  ComicChapterContent? _chapter;
  ComicImageByteCache? _encodedCache;
  double _pixelWidth = 0;
  int? _maximumImagePixels;
  int _anchor = 0;
  int _generation = 0;
  bool _running = false;
  bool _needsScan = false;
  Completer<Null>? _stopWait;

  void prepareChapter(
    ComicChapterContent chapter,
    ComicImageByteCache encodedCache, {
    required int imageIndex,
    required double pixelWidth,
    required int? maximumImagePixels,
  }) {
    if (chapter.images.isEmpty || pixelWidth <= 0) return;
    final changed =
        !identical(_chapter, chapter) ||
        !identical(_encodedCache, encodedCache) ||
        _pixelWidth != pixelWidth ||
        _maximumImagePixels != maximumImagePixels;
    if (!changed && _anchor == imageIndex) return;
    if (changed) {
      clear();
      _chapter = chapter;
      _encodedCache = encodedCache;
      _pixelWidth = pixelWidth;
      _maximumImagePixels = maximumImagePixels;
    } else {
      _interruptWait();
    }
    _anchor = imageIndex;
    _schedule();
  }

  void updateByteLimit(int maxBytes) {
    final grew = maxBytes > _maxBytes;
    _maxBytes = maxBytes;
    if (maxBytes == 0) _invalidate();
    _trimFor(0);
    if (grew) _schedule();
  }

  Uint8List? bytesFor(String chapterId, ComicImageInfo image) =>
      _find(chapterId, image)?.bytes;

  ImageProvider<Object> providerFor(
    String chapterId,
    ComicImageInfo image,
    Uint8List bytes,
    int width,
  ) => _ComicResizeImage(this, chapterId, image, bytes, width);

  _PreparedComicImage? _find(String chapterId, ComicImageInfo image) {
    if (_chapter?.chapterId != chapterId) return null;
    final prepared = _images[image.index];
    return prepared?.image == image ? prepared : null;
  }

  void remove(String chapterId, ComicImageInfo image) {
    if (_chapter?.chapterId != chapterId) return;
    _invalidate();
    _drop(image.index);
    _estimatedBytes.remove(image.index);
    _schedule();
  }

  void clear() {
    _invalidate();
    for (final image in _images.values) {
      image.handle.dispose();
    }
    _images.clear();
    _estimatedBytes.clear();
    _byteCount = 0;
    _chapter = null;
    _encodedCache = null;
  }

  void _invalidate() {
    _generation++;
    _needsScan = false;
    _interruptWait();
  }

  void _interruptWait() {
    final stop = _stopWait;
    if (stop != null && !stop.isCompleted) stop.complete(null);
  }

  Future<T?> _untilInterrupted<T>(Future<T> future) async {
    final stop = _stopWait = Completer<Null>();
    try {
      return await Future.any<T?>([future, stop.future]);
    } finally {
      _stopWait = null;
    }
  }

  void _schedule() {
    final chapter = _chapter;
    if (chapter == null ||
        _maxBytes == 0 ||
        _images.length == chapter.images.length) {
      return;
    }
    _needsScan = true;
    if (_running) return;
    _running = true;
    scheduleMicrotask(() => unawaited(_scan()));
  }

  Future<void> _scan() async {
    try {
      while (_needsScan) {
        _needsScan = false;
        final chapter = _chapter!;
        final cache = _encodedCache!;
        final start = _anchor;
        final generation = _generation;
        for (var offset = 0; offset < chapter.images.length; offset++) {
          if (generation != _generation || start != _anchor) break;
          final index = (start + offset) % chapter.images.length;
          if (_images.containsKey(index) ||
              !_canFit(index, _estimatedBytes[index] ?? 1)) {
            continue;
          }
          try {
            final image = chapter.images[index];
            final bytes = await _untilInterrupted(
              cache.load(chapter.chapterId, image, visiblePriority: false),
            );
            if (bytes == null ||
                generation != _generation ||
                start != _anchor) {
              break;
            }
            final ratio = comicImageAspectRatio(
              image,
              cache.aspectRatio(chapter.chapterId, image),
            );
            final width = comicImageDecodeWidth(
              _pixelWidth,
              ratio,
              comicImagePixelDemand(_pixelWidth, ratio, _maximumImagePixels),
            );
            await _prepare(image, bytes, width, generation);
          } on Object {
            // Predecoding is speculative. The tile reports genuine image
            // failures and its ordinary display path owns retry.
          }
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _prepare(
    ComicImageInfo image,
    Uint8List bytes,
    int width,
    int generation,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      if (generation != _generation) return;
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (generation != _generation) return;
      final targetWidth = math.min(width, descriptor.width);
      final targetHeight = math.max(
        1,
        (targetWidth * descriptor.height) ~/ descriptor.width,
      );
      final pixels = targetWidth * targetHeight;
      final int bytesPerPixel = math.max(4, descriptor.bytesPerPixel);
      final frameBytes = pixels * bytesPerPixel;
      final minimum = bytes.lengthInBytes + frameBytes;
      _estimatedBytes[image.index] = minimum;
      if (!_canFit(image.index, minimum)) return;
      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      if (generation != _generation) return;
      // A paused animation may retain its current, next and reference
      // frames in addition to the encoded bytes.
      final frameCount = codec.frameCount == 1 ? 1 : 3;
      final estimate = bytes.lengthInBytes + frameBytes * frameCount;
      _estimatedBytes[image.index] = estimate;
      if (!_canFit(image.index, estimate)) return;
      final provider = ResizeImage(MemoryImage(bytes), width: width);
      const configuration = ImageConfiguration.empty;
      final cacheKey = await provider.obtainKey(configuration);
      if (generation != _generation || !_canFit(image.index, estimate)) return;
      _trimFor(estimate);
      // Join an existing decode of this size when the list already requested it.
      final cache = PaintingBinding.instance.imageCache;
      final existing = cache.statusForKey(cacheKey).tracked
          ? provider.resolve(configuration).completer
          : null;
      final ImageStreamCompleter stream;
      if (existing == null) {
        stream = MultiFrameImageStreamCompleter(
          codec: SynchronousFuture(codec),
          scale: 1,
        );
      } else {
        codec.dispose();
        stream = existing;
      }
      codec = null;
      final handle = stream.keepAlive();
      final firstFrame = Completer<int>();
      final listener = ImageStreamListener(
        (info, _) {
          if (!firstFrame.isCompleted) firstFrame.complete(info.sizeBytes);
          info.dispose();
        },
        onError: (Object error, StackTrace? stack) {
          if (!firstFrame.isCompleted) firstFrame.completeError(error, stack);
        },
      );
      stream.addListener(listener);
      var retained = false;
      try {
        final actual = await (frameCount == 1
            ? firstFrame.future
            : _untilInterrupted(firstFrame.future));
        if (actual == null || generation != _generation) return;
        final int decodedBytes = math.max(frameBytes, actual);
        final cost = bytes.lengthInBytes + decodedBytes * frameCount;
        _estimatedBytes[image.index] = cost;
        if (!_canFit(image.index, cost)) return;
        _trimFor(cost);
        _images[image.index] = _PreparedComicImage(
          image,
          bytes,
          width,
          cost,
          stream,
          handle,
        );
        _byteCount += cost;
        retained = true;
      } finally {
        stream.removeListener(listener);
        if (!retained) handle.dispose();
      }
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  int _priority(int index) => (index - _anchor) % _chapter!.images.length;

  bool _canFit(int index, int size) {
    if (size > _maxBytes) return false;
    if (_byteCount + size <= _maxBytes) return true;
    final priority = _priority(index);
    var required = size;
    for (final entry in _images.entries) {
      if (_priority(entry.key) <= priority) required += entry.value.cost;
    }
    return required <= _maxBytes;
  }

  void _trimFor(int incoming) {
    if (_byteCount + incoming <= _maxBytes) return;
    final farthestFirst = _images.keys.toList()
      ..sort((left, right) => _priority(right).compareTo(_priority(left)));
    for (final index in farthestFirst) {
      _drop(index);
      if (_byteCount + incoming <= _maxBytes) return;
    }
  }

  void _drop(int index) {
    final prepared = _images.remove(index);
    if (prepared == null) return;
    _byteCount -= prepared.cost;
    prepared.handle.dispose();
  }
}

class _PreparedComicImage {
  const _PreparedComicImage(
    this.image,
    this.bytes,
    this.width,
    this.cost,
    this.stream,
    this.handle,
  );

  final ComicImageInfo image;
  final Uint8List bytes;
  final int width;
  final int cost;
  final ImageStreamCompleter stream;
  final ImageStreamCompleterHandle handle;
}

class _ComicResizeImage extends ResizeImage {
  _ComicResizeImage(
    this.cache,
    this.chapterId,
    this.image,
    this.bytes,
    int width,
  ) : super(MemoryImage(bytes), width: width);

  final ComicPredecodedImageCache cache;
  final String chapterId;
  final ComicImageInfo image;
  final Uint8List bytes;

  @override
  ImageStreamCompleter loadImage(
    ResizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    final prepared = cache._find(chapterId, image);
    if (prepared != null &&
        prepared.width == width &&
        identical(prepared.bytes, bytes)) {
      return prepared.stream;
    }
    return super.loadImage(key, decode);
  }
}
