/// 书架首页的展示数据。
///
/// 职责：
/// - 将书架概览投影为页面和列表组件需要的不可变数据。
/// - 为可解析的来源封面构造异步请求身份。
///
/// 注意：
/// - 页面构建不得在此处触发封面、Runtime 或持久化读取。
/// - 无来源身份的封面由组件使用本地降级插画。
/// - 未读数量表示当前位置之后的章节；进度位置未知时不把整本书误报为未读。
///
library;

import 'package:flutter/foundation.dart';

import 'package:mg_read/core/content_library/content_library.dart';
import 'package:mg_read/features/library/domain/library_overview.dart';
import 'package:mg_read/features/library/domain/library_item_summary.dart';
import 'package:mg_read/features/library/presentation/library_book_list_view_data.dart';
import 'package:mg_read/shared/presentation/app_navigation_destination.dart';
import 'package:mg_read/shared/presentation/widgets/async_book_cover_loader.dart';

/// 书架首页的不可变展示数据。
@immutable
final class LibraryHomeViewData {
  /// Creates one display-ready home projection.
  LibraryHomeViewData({
    required this.isPresentationFixture,
    required this.continueReading,
    required Iterable<LibraryBookListItemViewData> books,
    this.availableSourceCount,
  }) : books = List<LibraryBookListItemViewData>.unmodifiable(books);

  /// Maps the currently narrow local overview contract without inventing
  /// reading progress, chapter metadata, source availability, or timestamps.
  factory LibraryHomeViewData.fromLocalOverview(
    LibraryOverview overview, {
    Iterable<String> blurredBookIds = const <String>[],
    bool showUnreadBadges = true,
  }) {
    final blurredIds = blurredBookIds.toSet();
    final current = overview.continueReading;
    final currentIndex = current == null ? -1 : overview.items.indexOf(current);
    return LibraryHomeViewData(
      isPresentationFixture: false,
      continueReading: current == null
          ? null
          : LibraryContinueReadingViewData(
              bookId: current.id,
              contentKind: current.contentKind,
              title: current.title,
              author: current.author,
              description: current.description,
              chapter: switch (current.contentKind) {
                ContentKind.novel => '第${(current.readingChapterIndex ?? 0) + 1}章',
                ContentKind.manga => '第${(current.readingChapterIndex ?? 0) + 1}话',
                ContentKind.audio => '上次收听',
                ContentKind.video => '上次观看',
              },
              progress: current.readingProgress ?? 0,
              hasDeterminateProgress: current.readingProgress != null,
              lastReadLabel: switch (current.contentKind) {
                ContentKind.novel || ContentKind.manga => '上次阅读',
                ContentKind.audio => '上次收听',
                ContentKind.video => '上次观看',
              },
              coverVariant: LibraryCoverVariant.values[currentIndex % LibraryCoverVariant.values.length],
              coverOrientation: current.coverOrientation,
              coverUrl: current.coverUrl,
              coverBytes: current.coverBytes,
              coverRequest: _coverRequest(current),
              isCoverBlurred: blurredIds.contains(current.id),
            ),
      books: overview.items.asMap().entries.map(
        (entry) => LibraryBookListItemViewData(
          id: entry.value.id,
          title: entry.value.title,
          contentKind: entry.value.contentKind,
          readingProgress: entry.value.readingProgress,
          subtitle: _librarySubtitle(entry.value),
          coverUrl: entry.value.coverUrl,
          coverBytes: entry.value.coverBytes,
          coverRequest: _coverRequest(entry.value),
          coverVariant: LibraryCoverVariant.values[entry.key % LibraryCoverVariant.values.length],
          coverOrientation: entry.value.coverOrientation,
          status: entry.value.isLocalDocument ? LibraryBookStatus.local : LibraryBookStatus.ongoing,
          unreadChapterCount: showUnreadBadges ? _unreadChapterCount(entry.value) : 0,
          isCoverBlurred: blurredIds.contains(entry.value.id),
        ),
      ),
    );
  }

  /// Projects durable reader and media activity without requiring a book fraction.
  factory LibraryHomeViewData.fromReadingHistory(LibraryOverview overview, {Iterable<String> blurredBookIds = const []}) {
    final blurred = blurredBookIds.toSet();
    final items =
        overview.items
            .where(
              (item) =>
                  item.lastReadAtUtc != null &&
                  (item.readingProgress != null || item.contentKind == ContentKind.video || item.contentKind == ContentKind.audio),
            )
            .toList()
          ..sort((a, b) => b.lastReadAtUtc!.compareTo(a.lastReadAtUtc!));
    return LibraryHomeViewData(
      isPresentationFixture: false,
      continueReading: null,
      books: items.asMap().entries.map((entry) {
        final item = entry.value;
        return LibraryBookListItemViewData(
          id: item.id,
          title: item.title,
          contentKind: item.contentKind,
          readingProgress: item.readingProgress,
          isCoverBlurred: blurred.contains(item.id),
          subtitle: _librarySubtitle(item),
          activityLabel: _readingHistoryLabel(item.lastReadAtUtc!),
          coverUrl: item.coverUrl,
          coverBytes: item.coverBytes,
          coverRequest: _coverRequest(item),
          coverVariant: LibraryCoverVariant.values[entry.key % LibraryCoverVariant.values.length],
          coverOrientation: item.coverOrientation,
          status: item.isLocalDocument ? LibraryBookStatus.local : LibraryBookStatus.ongoing,
        );
      }),
    );
  }

  /// Creates the first-run state from a successfully read, empty bookshelf.
  factory LibraryHomeViewData.empty() =>
      LibraryHomeViewData(isPresentationFixture: false, continueReading: null, books: const <LibraryBookListItemViewData>[]);

  /// Whether the projection is an explicit UI fixture rather than user data.
  final bool isPresentationFixture;

  /// Current reading information, when a future local projection provides it.
  final LibraryContinueReadingViewData? continueReading;

  /// The display-ready book rows for each library-list presentation.
  final List<LibraryBookListItemViewData> books;

  /// Optional source count; a fixture may provide it, a local projection may
  /// leave it unknown until the source-management feature exists.
  final int? availableSourceCount;
}

int _unreadChapterCount(LibraryItemSummary item) {
  if (item.contentKind != ContentKind.novel && item.contentKind != ContentKind.manga) return 0;
  final count = item.chapterCount;
  if (count == null || count <= 0) return 0;
  final position = item.readingChapterIndex;
  if (position == null) {
    return item.lastReadAtUtc == null && item.readingProgress == null ? count : 0;
  }
  if (position < 0) return 0;
  return (count - (position + 1)).clamp(0, count);
}

BookCoverRequest? _coverRequest(LibraryItemSummary item) {
  if (item.isLocalDocument && item.localGeneration != null) {
    return BookCoverRequest.local(itemId: item.id, generation: item.localGeneration!);
  }
  final pluginId = item.coverPluginId;
  final pluginVersion = item.coverPluginVersion;
  final remoteContentId = item.coverRemoteContentId;
  final coverUrl = item.coverUrl;
  if (pluginId == null || pluginVersion == null || remoteContentId == null || coverUrl == null) {
    return null;
  }
  return BookCoverRequest(pluginId: pluginId, pluginVersion: pluginVersion, remoteContentId: remoteContentId, coverUrl: coverUrl);
}

String? _librarySubtitle(LibraryItemSummary item) {
  final parts = <String>[
    if (item.author != null && item.author!.isNotEmpty) item.author!,
    if (item.sourceName != null && item.sourceName!.isNotEmpty) item.sourceName!,
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String _readingHistoryLabel(DateTime timestamp) {
  final DateTime local = timestamp.toLocal();
  final DateTime now = DateTime.now();
  // 按本地日历分组，避免夏令时切换把相邻两天合成一天。
  final DateTime today = DateTime.utc(now.year, now.month, now.day);
  final DateTime date = DateTime.utc(local.year, local.month, local.day);
  final int dayDelta = today.difference(date).inDays;
  if (dayDelta == 0) return '今天';
  if (dayDelta == 1) return '昨天';
  if (dayDelta > 1 && dayDelta < 7) return '$dayDelta天前';
  if (local.year != now.year) return '${local.year}年${local.month}月${local.day}日';
  return '${local.month}月${local.day}日';
}

/// Immutable data for the prominent continue-reading card.
@immutable
final class LibraryContinueReadingViewData {
  /// Creates one continue-reading presentation model.
  const LibraryContinueReadingViewData({
    required this.bookId,
    required this.title,
    required this.chapter,
    required this.progress,
    required this.lastReadLabel,
    required this.coverVariant,
    this.contentKind = ContentKind.novel,
    this.coverOrientation = CoverOrientation.portrait,
    this.hasDeterminateProgress = true,
    this.author,
    this.description,
    this.coverUrl,
    this.coverBytes,
    this.coverRequest,
    this.coverAssetPath,
    this.isCoverBlurred = false,
  }) : assert(bookId != ''),
       assert(title != ''),
       assert(chapter != ''),
       assert(progress >= 0 && progress <= 1),
       assert(lastReadLabel != '');

  final String bookId;
  final ContentKind contentKind;
  final CoverOrientation coverOrientation;
  final String title;
  final String? author;
  final String? description;
  final String chapter;
  final double progress;
  final bool hasDeterminateProgress;
  final String lastReadLabel;
  final LibraryCoverVariant coverVariant;
  final Uri? coverUrl;
  final List<int>? coverBytes;
  final BookCoverRequest? coverRequest;
  final String? coverAssetPath;

  /// Whether the current reading cover should be visually hidden for privacy.
  final bool isCoverBlurred;

  /// Type-aware action shown by the shared continuation surface.
  String get actionLabel => switch (contentKind) {
    ContentKind.novel || ContentKind.manga => '继续阅读',
    ContentKind.audio => '继续收听',
    ContentKind.video => '继续观看',
  };

  /// Type-aware status announced while the destination is being prepared.
  String get preparingLabel => switch (contentKind) {
    ContentKind.novel || ContentKind.manga => '正在准备阅读内容',
    ContentKind.audio => '正在准备音频',
    ContentKind.video => '正在准备视频',
  };

  /// Type-aware progress noun for accessibility semantics.
  String get progressLabel => switch (contentKind) {
    ContentKind.novel || ContentKind.manga => '阅读进度',
    ContentKind.audio || ContentKind.video => '播放进度',
  };
}

/// The currently active non-persistent update-list filter.
enum LibraryStatusFilter { all, ongoing, completed, local }

/// The user-selected presentation used for the home bookshelf collection.
enum LibraryHomeLayoutMode {
  list,
  card;

  /// Stable value persisted by the app-owned settings manager.
  String get settingValue => name;

  /// Resolves an app setting while retaining the safe list fallback.
  static LibraryHomeLayoutMode fromSetting(String value) => value == card.name ? card : list;
}

/// Where card metadata is rendered when the bookshelf uses card mode.
enum LibraryHomeCoverMetadataMode {
  belowCover,
  insideCover;

  /// Stable value persisted by the app-owned settings manager.
  String get settingValue => name;

  /// Resolves an app setting while retaining the unobtrusive default.
  static LibraryHomeCoverMetadataMode fromSetting(String value) => value == insideCover.name ? insideCover : belowCover;
}

/// The two content sections available at the library landing page.
enum LibraryHomeSection { recentUpdates, shelf }

/// Explicit, replaceable callbacks for presentation-only user intentions.
@immutable
final class LibraryHomeCallbacks {
  /// Creates callbacks for visible home actions.
  const LibraryHomeCallbacks({
    this.onSearch,
    this.onReadingHistory,
    this.onContinueReading,
    this.onOpenBook,
    this.onBookDetail,
    this.onBookLongPress,
    this.onBookMore,
    this.onRefreshBook,
    this.onDeleteBook,
    this.onSetBookPrivate,
    this.onToggleBookCoverBlur,
    this.onPrivacyLibraryRequested,
    this.onManageSources,
    this.onDiscover,
    this.onImportLocal,
    this.onNavigationSelected,
    this.onProfileSelected,
  });

  final VoidCallback? onSearch;
  final VoidCallback? onReadingHistory;
  final VoidCallback? onContinueReading;
  final ValueChanged<LibraryBookListItemViewData>? onOpenBook;
  final ValueChanged<LibraryBookListItemViewData>? onBookDetail;
  final ValueChanged<LibraryBookListItemViewData>? onBookLongPress;
  final ValueChanged<LibraryBookListItemViewData>? onBookMore;
  final Future<void> Function(LibraryBookListItemViewData)? onRefreshBook;
  final Future<void> Function(LibraryBookListItemViewData)? onDeleteBook;
  final Future<void> Function(LibraryBookListItemViewData)? onSetBookPrivate;
  final Future<void> Function(LibraryBookListItemViewData)? onToggleBookCoverBlur;
  final VoidCallback? onPrivacyLibraryRequested;
  final VoidCallback? onManageSources;
  final VoidCallback? onDiscover;
  final VoidCallback? onImportLocal;
  final ValueChanged<AppNavigationDestination>? onNavigationSelected;

  /// Requests the profile route without making this feature own app routing.
  final VoidCallback? onProfileSelected;

  /// Copies this callback collection while replacing selected intentions.
  LibraryHomeCallbacks copyWith({
    VoidCallback? onSearch,
    VoidCallback? onReadingHistory,
    VoidCallback? onContinueReading,
    ValueChanged<LibraryBookListItemViewData>? onOpenBook,
    ValueChanged<LibraryBookListItemViewData>? onBookDetail,
    ValueChanged<LibraryBookListItemViewData>? onBookLongPress,
    ValueChanged<LibraryBookListItemViewData>? onBookMore,
    Future<void> Function(LibraryBookListItemViewData)? onRefreshBook,
    Future<void> Function(LibraryBookListItemViewData)? onDeleteBook,
    Future<void> Function(LibraryBookListItemViewData)? onSetBookPrivate,
    Future<void> Function(LibraryBookListItemViewData)? onToggleBookCoverBlur,
    VoidCallback? onPrivacyLibraryRequested,
    VoidCallback? onManageSources,
    VoidCallback? onDiscover,
    VoidCallback? onImportLocal,
    ValueChanged<AppNavigationDestination>? onNavigationSelected,
    VoidCallback? onProfileSelected,
  }) {
    return LibraryHomeCallbacks(
      onSearch: onSearch ?? this.onSearch,
      onReadingHistory: onReadingHistory ?? this.onReadingHistory,
      onContinueReading: onContinueReading ?? this.onContinueReading,
      onOpenBook: onOpenBook ?? this.onOpenBook,
      onBookDetail: onBookDetail ?? this.onBookDetail,
      onBookLongPress: onBookLongPress ?? this.onBookLongPress,
      onBookMore: onBookMore ?? this.onBookMore,
      onRefreshBook: onRefreshBook ?? this.onRefreshBook,
      onDeleteBook: onDeleteBook ?? this.onDeleteBook,
      onSetBookPrivate: onSetBookPrivate ?? this.onSetBookPrivate,
      onToggleBookCoverBlur: onToggleBookCoverBlur ?? this.onToggleBookCoverBlur,
      onPrivacyLibraryRequested: onPrivacyLibraryRequested ?? this.onPrivacyLibraryRequested,
      onManageSources: onManageSources ?? this.onManageSources,
      onDiscover: onDiscover ?? this.onDiscover,
      onImportLocal: onImportLocal ?? this.onImportLocal,
      onNavigationSelected: onNavigationSelected ?? this.onNavigationSelected,
      onProfileSelected: onProfileSelected ?? this.onProfileSelected,
    );
  }
}

/// Clearly disclosed fixture data used before a Runtime Facade projection exists.
abstract final class LibraryHomeFixtures {
  static final LibraryHomeViewData preview = LibraryHomeViewData(
    isPresentationFixture: true,
    availableSourceCount: 12,
    continueReading: const LibraryContinueReadingViewData(
      bookId: 'fixture-lord-of-mysteries',
      title: '诡秘之主',
      author: '爱潜水的乌贼',
      description: '在蒸汽与机械的时代，追寻隐藏在历史与迷雾中的非凡真相。',
      chapter: '第1268章 不可名状的低语',
      progress: 0.72,
      lastReadLabel: '继续阅读 · 1小时10分钟前',
      coverVariant: LibraryCoverVariant.dusk,
      coverAssetPath: 'assets/fixtures/home_covers/lord_of_mysteries.png',
    ),
    books: <LibraryBookListItemViewData>[
      LibraryBookListItemViewData(
        id: 'fixture-lord-of-mysteries',
        title: '诡秘之主',
        subtitle: '第1268章 不可名状的低语',
        activityLabel: '1小时前',
        coverVariant: LibraryCoverVariant.dusk,
        coverAssetPath: 'assets/fixtures/home_covers/lord_of_mysteries_small.png',
        status: LibraryBookStatus.ongoing,
        hasAttentionIndicator: true,
        tags: const <LibraryMetadataTagViewData>[
          LibraryMetadataTagViewData(label: '起点中文网', tone: LibraryMetadataTone.accent),
          LibraryMetadataTagViewData(label: '高质量', tone: LibraryMetadataTone.neutral),
          LibraryMetadataTagViewData(label: '稳定', tone: LibraryMetadataTone.neutral),
        ],
      ),
      LibraryBookListItemViewData(
        id: 'fixture-heavenly-path',
        title: '大道朝天',
        subtitle: '第980章 天道酬勤',
        activityLabel: '3小时前',
        coverVariant: LibraryCoverVariant.dawn,
        coverOrientation: CoverOrientation.square,
        coverAssetPath: 'assets/fixtures/home_covers/heavenly_path.png',
        status: LibraryBookStatus.ongoing,
        hasAttentionIndicator: true,
        tags: const <LibraryMetadataTagViewData>[
          LibraryMetadataTagViewData(label: '纵横中文网', tone: LibraryMetadataTone.accent),
          LibraryMetadataTagViewData(label: '优质', tone: LibraryMetadataTone.neutral),
        ],
      ),
      LibraryBookListItemViewData(
        id: 'fixture-i-am-in-a-mental-hospital',
        title: '我在精神病院学斩神',
        subtitle: '第465章 神明的丝线',
        activityLabel: '昨天更新',
        coverVariant: LibraryCoverVariant.indigo,
        coverOrientation: CoverOrientation.landscape,
        coverAssetPath: 'assets/fixtures/home_covers/mental_hospital.png',
        status: LibraryBookStatus.completed,
        hasAttentionIndicator: true,
        tags: const <LibraryMetadataTagViewData>[
          LibraryMetadataTagViewData(label: '17K小说网', tone: LibraryMetadataTone.accent),
          LibraryMetadataTagViewData(label: '稳定', tone: LibraryMetadataTone.neutral),
        ],
      ),
      LibraryBookListItemViewData(
        id: 'fixture-beyond-the-deep-sky',
        title: '深空彼岸',
        subtitle: '第1723章 启航',
        activityLabel: '2天前更新',
        coverVariant: LibraryCoverVariant.ocean,
        coverAssetPath: 'assets/fixtures/home_covers/deep_space.png',
        status: LibraryBookStatus.local,
        tags: const <LibraryMetadataTagViewData>[
          LibraryMetadataTagViewData(label: '飞卢小说网', tone: LibraryMetadataTone.accent),
          LibraryMetadataTagViewData(label: '优质', tone: LibraryMetadataTone.neutral),
        ],
      ),
      LibraryBookListItemViewData(
        id: 'fixture-circle-of-inevitability',
        title: '宿命之环',
        subtitle: '第312章 新的契约',
        activityLabel: '3天前更新',
        coverVariant: LibraryCoverVariant.ember,
        coverAssetPath: 'assets/fixtures/home_covers/circle_of_inevitability.png',
        status: LibraryBookStatus.completed,
        tags: const <LibraryMetadataTagViewData>[
          LibraryMetadataTagViewData(label: '番茄小说', tone: LibraryMetadataTone.accent),
          LibraryMetadataTagViewData(label: '稳定', tone: LibraryMetadataTone.neutral),
        ],
      ),
    ],
  );
}
