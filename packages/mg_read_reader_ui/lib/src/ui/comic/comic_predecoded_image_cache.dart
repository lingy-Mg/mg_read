/// Session-local predecoding of the current comic chapter. The download
/// workers hand off their buffers to one decoder. A refill only reads from
/// the byte cache after the chapter's initial preload has finished.
library;

import 'dart:async';
import 'dart:collection';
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
  final _images = SplayTreeMap<int, _PreparedComicImage>();
  final Map<int, int> _estimatedBytes = {};
  final Set<int> _failedDecodes = {};
  final _loadedImages = SplayTreeMap<int, _ComicPredecodeInput>();
  int _queuedBytes = 0;
  int _inFlightBytes = 0;
  int get _allocatedBytes => _byteCount + _queuedBytes + _inFlightBytes;
  ComicChapterContent? _preloadingChapter;
  ComicChapterContent? _chapter;
  ComicImageByteCache? _encodedCache;
  _ComicPredecodeInput? _activeInput;
  double _pixelWidth = 0;
  int? _maximumImagePixels;
  int _anchor = 0;
  int _generation = 0;
  bool _running = false;
  bool _needsScan = false;
  Completer<Null>? _stopWait;

  void beginChapterPreload(ComicChapterContent chapter) {
    _preloadingChapter = chapter;
    _interruptWait();
  }

  void finishChapterPreload(
    ComicChapterContent chapter, {
    bool cancelled = false,
  }) {
    if (!identical(_preloadingChapter, chapter)) return;
    _preloadingChapter = null;
    if (cancelled) {
      _discardLoadedImages();
    } else {
      _schedule();
    }
  }

  Future<void>? prepareLoadedImage(
    ComicChapterContent chapter,
    ComicImageInfo image,
    Uint8List bytes,
    int revision,
  ) {
    if (!identical(_chapter, chapter) ||
        !identical(_preloadingChapter, chapter)) {
      return null;
    }
    final active = _activeInput;
    final existing = active?.image == image && active?.revision == revision
        ? active
        : _loadedImages[image.index];
    if (existing != null) {
      return _shouldPaceDownloads ? existing.finished?.future : null;
    }
    final minimum = _rememberMinimum(image.index, bytes);
    if (!_canPrepare(image.index, minimum)) return null;
    _trimFor(bytes.lengthInBytes);
    _queuedBytes += bytes.lengthInBytes;
    final input = _ComicPredecodeInput(
      image,
      bytes,
      revision,
      finished: _shouldPaceDownloads ? Completer<void>() : null,
    );
    _loadedImages[image.index] = input;
    _schedule();
    return input.finished?.future;
  }

  // Let the encoded preload run ahead while the handoff fits in its cache.
  // Once it reaches that byte budget, the existing workers provide backpressure.
  bool get _shouldPaceDownloads => _queuedBytes >= _encodedCache!.maxBytes;

  void prepareChapter(
    ComicChapterContent chapter,
    ComicImageByteCache encodedCache, {
    required int imageIndex,
    required double pixelWidth,
    required int? maximumImagePixels,
  }) {
    if (chapter.images.isEmpty || pixelWidth <= 0) return;
    final sameContent =
        identical(_chapter, chapter) && identical(_encodedCache, encodedCache);
    final changed =
        !sameContent ||
        _pixelWidth != pixelWidth ||
        _maximumImagePixels != maximumImagePixels;
    if (!changed && _anchor == imageIndex) return;
    if (changed) {
      if (sameContent) {
        _invalidate();
        _releaseImages();
      } else {
        clear();
      }
      _chapter = chapter;
      _encodedCache = encodedCache;
      _pixelWidth = pixelWidth;
      _maximumImagePixels = maximumImagePixels;
    } else {
      _interruptWait();
    }
    _anchor = imageIndex;
    if (sameContent || !identical(_preloadingChapter, chapter)) {
      _needsScan = true;
    }
    _schedule();
  }

  void updateByteLimit(int maxBytes) {
    if (maxBytes == _maxBytes) return;
    final grew = maxBytes > _maxBytes;
    _maxBytes = maxBytes;
    if (maxBytes == 0) {
      _invalidate();
      _discardLoadedImages();
    }
    _trimFor(0);
    if (grew) {
      _needsScan = true;
      _schedule();
    }
  }

  Uint8List? bytesFor(
    String chapterId,
    ComicImageInfo image, {
    bool includePending = false,
  }) =>
      _find(chapterId, image)?.bytes ??
      (includePending ? _inputFor(chapterId, image)?.bytes : null);

  ui.Image? cloneAnimationPreview(
    String chapterId,
    ComicImageInfo image,
    Uint8List bytes,
    int width,
  ) {
    final prepared = _find(chapterId, image);
    if (prepared?.width != width || !identical(prepared?.bytes, bytes)) {
      return null;
    }
    return prepared?.preview?.clone();
  }

  _PreparedComicImage? _find(String chapterId, ComicImageInfo image) {
    if (_chapter?.chapterId != chapterId) return null;
    final prepared = _images[image.index];
    return prepared?.image == image ? prepared : null;
  }

  _ComicPredecodeInput? _inputFor(String chapterId, ComicImageInfo image) {
    if (_chapter?.chapterId != chapterId) return null;
    final active = _activeInput;
    final input = active?.image == image ? active : _loadedImages[image.index];
    return input != null && input.image == image && _isFresh(input)
        ? input
        : null;
  }

  void remove(String chapterId, ComicImageInfo image) {
    if (_chapter?.chapterId != chapterId) return;
    _invalidate();
    _drop(image.index);
    _takeLoadedImage(image.index)?.finished?.complete();
    _estimatedBytes.remove(image.index);
    _failedDecodes.remove(image.index);
    _needsScan = true;
    _schedule();
  }

  void clear() {
    _invalidate();
    _discardLoadedImages();
    _releaseImages();
    _chapter = null;
    _encodedCache = null;
  }

  void _releaseImages() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _estimatedBytes.clear();
    _failedDecodes.clear();
    _byteCount = 0;
  }

  _ComicPredecodeInput? _takeLoadedImage(int index) {
    final input = _loadedImages.remove(index);
    if (input != null) _queuedBytes -= input.bytes.lengthInBytes;
    return input;
  }

  void _discardLoadedImages() {
    for (final input in _loadedImages.values) {
      input.finished?.complete();
    }
    _loadedImages.clear();
    _queuedBytes = 0;
  }

  void _invalidate() {
    _generation++;
    _needsScan = false;
    _activeInput = null;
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

  bool get _canScan {
    final chapter = _chapter;
    return _needsScan &&
        chapter != null &&
        !identical(_preloadingChapter, chapter) &&
        _maxBytes > 0 &&
        _images.length < chapter.images.length;
  }

  void _schedule() {
    if (_running || (_loadedImages.isEmpty && !_canScan)) return;
    _running = true;
    scheduleMicrotask(() => unawaited(_drain()));
  }

  Future<void> _drain() async {
    try {
      while (_loadedImages.isNotEmpty || _canScan) {
        if (_loadedImages.isEmpty) {
          _needsScan = false;
          await _scan();
        } else {
          final index = _loadedImages.containsKey(_anchor)
              ? _anchor
              : _loadedImages.firstKeyAfter(_anchor) ??
                    _loadedImages.firstKey()!;
          final input = _takeLoadedImage(index)!;
          try {
            await _prepareInput(input);
          } finally {
            input.finished?.complete();
          }
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _scan() async {
    final chapter = _chapter!;
    final cache = _encodedCache!;
    final start = _anchor;
    final generation = _generation;
    for (var offset = 0; offset < chapter.images.length; offset++) {
      if (generation != _generation ||
          start != _anchor ||
          identical(_preloadingChapter, chapter)) {
        return;
      }
      final image = chapter.images[(start + offset) % chapter.images.length];
      final index = image.index;
      final estimate = _estimatedBytes[index] ?? (image.byteLength ?? 1) + 4;
      if (_images.containsKey(index) ||
          _failedDecodes.contains(index) ||
          estimate > _maxBytes) {
        continue;
      }
      if (!_canFit(index, estimate)) return;
      try {
        final revision = cache.imageRevision(chapter.chapterId, image);
        final bytes = await _untilInterrupted(
          cache.load(chapter.chapterId, image, visiblePriority: false),
        );
        if (bytes == null || generation != _generation || start != _anchor) {
          return;
        }
        await _prepareInput(_ComicPredecodeInput(image, bytes, revision));
        if (generation != _generation || start != _anchor) return;
        final cost = _estimatedBytes[index];
        if (!_images.containsKey(index) &&
            cost != null &&
            cost <= _maxBytes &&
            !_canFit(index, cost)) {
          return;
        }
      } on Object {
        // Transport errors are reported by the normal reader and byte preload.
      }
    }
  }

  bool _isFresh(_ComicPredecodeInput input) {
    final chapter = _chapter;
    return chapter != null &&
        _encodedCache?.imageRevision(chapter.chapterId, input.image) ==
            input.revision;
  }

  int _rememberMinimum(int index, Uint8List bytes) => _estimatedBytes[index] =
      math.max(bytes.lengthInBytes + 4, _estimatedBytes[index] ?? 0);

  bool _canPrepare(int index, int minimum) =>
      !_images.containsKey(index) &&
      !_failedDecodes.contains(index) &&
      _canFit(index, math.max(minimum, _estimatedBytes[index] ?? 0));

  Future<void> _prepareInput(_ComicPredecodeInput input) async {
    final image = input.image;
    final index = image.index;
    if (!_isFresh(input)) return;
    final minimum = _rememberMinimum(index, input.bytes);
    if (!_canPrepare(index, minimum)) return;
    _trimFor(minimum);
    _inFlightBytes = minimum;
    final generation = _generation;
    final ratio = comicImageAspectRatio(
      image,
      _encodedCache!.aspectRatio(_chapter!.chapterId, image),
    );
    final width = comicImageDecodeWidth(
      _pixelWidth,
      ratio,
      comicImagePixelDemand(_pixelWidth, ratio, _maximumImagePixels),
    );
    _activeInput = input;
    try {
      await _prepare(input, width, generation);
    } on Object {
      // A corrupt image must not be decoded again on every scroll or probe.
      // An explicit image reload drops this entry.
      if (generation == _generation && _isFresh(input)) {
        _failedDecodes.add(index);
      }
    } finally {
      _activeInput = null;
      _inFlightBytes = 0;
    }
  }

  Future<void> _prepare(
    _ComicPredecodeInput input,
    int width,
    int generation,
  ) async {
    final image = input.image;
    final bytes = input.bytes;
    bool isCurrent() => generation == _generation && _isFresh(input);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      if (!isCurrent()) return;
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (!isCurrent()) return;
      _encodedCache!.recordIntrinsicSize(
        _chapter!.chapterId,
        image,
        bytes,
        input.revision,
        descriptor.width,
        descriptor.height,
      );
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
      if (!_canFit(image.index, minimum - _inFlightBytes)) return;
      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      if (!isCurrent()) return;
      // Animated codecs may retain native-size reference frames even when
      // they deliver a resized frame to Flutter.
      final bool animated = codec.frameCount > 1;
      final int residentFrames = animated ? 3 : 1;
      var residentFrameBytes = frameBytes;
      if (animated) {
        final intrinsicPixels = descriptor.width * descriptor.height;
        final availablePixels =
            (_maxBytes - bytes.lengthInBytes) ~/
            bytesPerPixel ~/
            residentFrames;
        if (intrinsicPixels > availablePixels) {
          _estimatedBytes[image.index] = _maxBytes + 1;
          return;
        }
        residentFrameBytes = math.max(
          frameBytes,
          intrinsicPixels * bytesPerPixel,
        );
      }
      final estimate =
          bytes.lengthInBytes + residentFrameBytes * residentFrames;
      _estimatedBytes[image.index] = estimate;
      if (!_canFit(image.index, estimate - _inFlightBytes)) return;
      final provider = ResizeImage(MemoryImage(bytes), width: width);
      const configuration = ImageConfiguration.empty;
      final cacheKey = await provider.obtainKey(configuration);
      if (!isCurrent() || !_reserveInput(image.index, estimate)) return;
      // Join an existing decode of this size when the list already requested it.
      final cache = PaintingBinding.instance.imageCache;
      final existing = cache.statusForKey(cacheKey).tracked
          ? provider.resolve(configuration).completer
          : null;
      if (existing == null && animated) {
        // Prepare exactly one frame. The tile uses it while the usual
        // Image widget starts its animation on screen.
        final first = await codec.getNextFrame();
        if (!isCurrent() ||
            !_retainPreview(input, width, first.image, bytesPerPixel)) {
          first.image.dispose();
        }
        return;
      }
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
      if (!animated) {
        input.stream = stream;
        input.width = width;
      }
      final firstFrame = Completer<void>();
      ImageInfo? frame;
      final listener = ImageStreamListener(
        (info, _) {
          if (firstFrame.isCompleted) {
            info.dispose();
          } else {
            frame = info;
            firstFrame.complete();
          }
        },
        onError: (Object error, StackTrace? stack) {
          if (!firstFrame.isCompleted) firstFrame.completeError(error, stack);
        },
      );
      stream.addListener(listener);
      var retained = false;
      try {
        if (animated) {
          await _untilInterrupted(firstFrame.future.then((_) => true));
        } else {
          await firstFrame.future;
        }
        final info = frame;
        if (info == null || !isCurrent()) return;
        if (animated) {
          final preview = info.image.clone();
          if (!_retainPreview(input, width, preview, bytesPerPixel)) {
            preview.dispose();
          }
          return;
        }
        final int decodedBytes = math.max(frameBytes, info.sizeBytes);
        final cost = bytes.lengthInBytes + decodedBytes;
        _estimatedBytes[image.index] = cost;
        if (!_reserveInput(image.index, cost)) return;
        _retain(
          _PreparedComicImage(
            input.image,
            input.bytes,
            width,
            cost,
            stream: stream,
            handle: handle,
          ),
        );
        retained = true;
      } finally {
        stream.removeListener(listener);
        frame?.dispose();
        if (!retained) handle.dispose();
      }
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  bool _retainPreview(
    _ComicPredecodeInput input,
    int width,
    ui.Image preview,
    int bytesPerPixel,
  ) {
    final cost =
        input.bytes.lengthInBytes +
        preview.width * preview.height * bytesPerPixel;
    _estimatedBytes[input.image.index] = cost;
    if (!_reserveInput(input.image.index, cost)) return false;
    _retain(
      _PreparedComicImage(
        input.image,
        input.bytes,
        width,
        cost,
        preview: preview,
      ),
    );
    return true;
  }

  void _retain(_PreparedComicImage prepared) {
    _inFlightBytes = 0;
    _images[prepared.image.index] = prepared;
    _byteCount += prepared.cost;
  }

  bool _reserveInput(int index, int bytes) {
    final extra = bytes - _inFlightBytes;
    if (!_canFit(index, extra)) return false;
    _trimFor(extra);
    _inFlightBytes = bytes;
    return true;
  }

  int _priority(int index) => (index - _anchor) % _chapter!.images.length;

  bool _canFit(int index, int size) {
    if (_allocatedBytes + size <= _maxBytes) return true;
    if (_inFlightBytes + size > _maxBytes) return false;
    final priority = _priority(index);
    final farthestImage = _farthestIndex(_images);
    final farthestInput = _farthestIndex(_loadedImages);
    if ((farthestImage == null || priority >= _priority(farthestImage)) &&
        (farthestInput == null || priority >= _priority(farthestInput))) {
      return false;
    }
    var required = _inFlightBytes + size;
    for (final entry in _images.entries) {
      if (_priority(entry.key) <= priority) required += entry.value.cost;
    }
    for (final entry in _loadedImages.entries) {
      if (_priority(entry.key) <= priority) {
        required += entry.value.bytes.lengthInBytes;
      }
    }
    return required <= _maxBytes;
  }

  void _trimFor(int incoming) {
    while (_allocatedBytes + incoming > _maxBytes) {
      final image = _farthestIndex(_images);
      final input = _farthestIndex(_loadedImages);
      if (image == null && input == null) break;
      if (image == null ||
          (input != null && _priority(input) > _priority(image))) {
        _takeLoadedImage(input!)!.finished?.complete();
      } else {
        _drop(image);
      }
    }
  }

  int? _farthestIndex<T>(SplayTreeMap<int, T> entries) =>
      entries.lastKeyBefore(_anchor) ?? entries.lastKey();

  void _drop(int index) {
    final prepared = _images.remove(index);
    if (prepared == null) return;
    _byteCount -= prepared.cost;
    prepared.dispose();
  }
}

class _ComicPredecodeInput {
  _ComicPredecodeInput(this.image, this.bytes, this.revision, {this.finished});

  final ComicImageInfo image;
  final Uint8List bytes;
  final int revision;
  final Completer<void>? finished;
  ImageStreamCompleter? stream;
  int? width;
}

class _PreparedComicImage {
  const _PreparedComicImage(
    this.image,
    this.bytes,
    this.width,
    this.cost, {
    this.stream,
    this.handle,
    this.preview,
  });

  final ComicImageInfo image;
  final Uint8List bytes;
  final int width;
  final int cost;
  final ImageStreamCompleter? stream;
  final ImageStreamCompleterHandle? handle;
  final ui.Image? preview;

  void dispose() {
    handle?.dispose();
    preview?.dispose();
  }
}

class ComicResizeImage extends ResizeImage {
  ComicResizeImage({
    required this.cache,
    required this.predecoded,
    required this.chapterId,
    required this.image,
    required this.bytes,
    required int width,
  }) : revision = cache.imageRevision(chapterId, image),
       super(MemoryImage(bytes), width: width);

  final ComicImageByteCache cache;
  final ComicPredecodedImageCache? predecoded;
  final int revision;
  final String chapterId;
  final ComicImageInfo image;
  final Uint8List bytes;

  @override
  ImageStreamCompleter loadImage(
    ResizeImageKey key,
    ImageDecoderCallback decode,
  ) {
    final prepared = predecoded?._find(chapterId, image);
    final warmStream = prepared?.stream;
    if (warmStream != null &&
        prepared!.width == width &&
        identical(prepared.bytes, bytes)) {
      return warmStream;
    }
    final input = predecoded?._inputFor(chapterId, image);
    final stream = input?.stream;
    if (stream != null &&
        input!.width == width &&
        identical(input.bytes, bytes)) {
      return stream;
    }
    // A visible page may decode first, or without background predecoding.
    // Observe the codec's input size and leave ResizeImage's target intact.
    return super.loadImage(key, (buffer, {getTargetSize}) {
      if (getTargetSize == null) return decode(buffer);
      return decode(
        buffer,
        getTargetSize: (width, height) {
          cache.recordIntrinsicSize(
            chapterId,
            image,
            bytes,
            revision,
            width,
            height,
          );
          return getTargetSize(width, height);
        },
      );
    });
  }
}
