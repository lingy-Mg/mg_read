/// 普通模式按任务分组，TV 直接展开相同分类的子项。平台能力只在这里筛选。
/// 目录不持有设置值，路由仍由应用层打开。
library;

import 'dart:io';

import 'package:mg_read/features/profile/presentation/profile_view_data.dart';

abstract final class ProfileSettingsCatalog {
  /// 首页只保留定位子页所需的关键词。完整说明仍供读屏、TV 和子页使用。
  static String? indexLabel(ProfileSettingsItemViewData item) => switch (item.id) {
    'reading-settings' => '小说 · 音频 · 视频',
    'theme-appearance' => '明暗 · 配色 · 书架',
    'data-storage' => '缓存 · 导入导出',
    'connection-devices' => '同步 · 遥控',
    'advanced-settings' => _advanced.any((entry) => entry.id == 'node-runtime') ? '代理 · 运行时 · 诊断' : '代理 · 诊断',
    'about' => item.description,
    'feedback' => 'GitHub',
    _ => null,
  };

  static const preferences = [
    ProfileSettingsItemViewData(id: 'reading-settings', title: '阅读与播放', description: '小说阅读、音频与视频播放器', icon: ProfileSettingsIcon.reading),
    ProfileSettingsItemViewData(
      id: 'theme-appearance',
      title: '主题与外观',
      description: '显示模式、配色、动效与书架样式',
      icon: ProfileSettingsIcon.appearance,
    ),
  ];
  static const management = [
    ProfileSettingsItemViewData(id: 'data-storage', title: '数据与存储', description: '数据源、缓存与导入导出', icon: ProfileSettingsIcon.download),
    ProfileSettingsItemViewData(id: 'connection-devices', title: '连接与设备', description: '局域网同步与手机遥控', icon: ProfileSettingsIcon.devices),
  ];
  static const advanced = ProfileSettingsItemViewData(
    id: 'advanced-settings',
    title: '高级设置',
    description: '网络代理、运行时与问题诊断',
    icon: ProfileSettingsIcon.advanced,
  );
  static const categories = [...preferences, ...management, advanced];

  static List<ProfileSettingsItemViewData> support(String version) => [
    ProfileSettingsItemViewData(
      id: 'about',
      title: '关于我们',
      description: '版本 ${version.trim().isEmpty ? '--' : version.trim()}',
      icon: ProfileSettingsIcon.about,
    ),
    const ProfileSettingsItemViewData(id: 'feedback', title: '意见反馈', description: '在 GitHub 提交问题或建议', icon: ProfileSettingsIcon.feedback),
  ];

  static const sourceManagement = ProfileSettingsItemViewData(
    id: 'source-management',
    title: '数据源管理',
    description: '添加、更新或停用数据源',
    icon: ProfileSettingsIcon.sources,
  );
  static const sync = ProfileSettingsItemViewData(
    id: 'data-backup',
    title: '局域网同步',
    description: '在同一网络传输数据源、书架与进度',
    icon: ProfileSettingsIcon.backup,
  );
  static const downloads = ProfileSettingsItemViewData(
    id: 'video-downloads',
    title: '视频下载',
    description: '查看下载进度与本地视频',
    icon: ProfileSettingsIcon.download,
  );

  static const _reading = [
    ProfileSettingsItemViewData(id: 'novel-settings', title: '小说阅读', description: '自动检查新章节与章节预加载', icon: ProfileSettingsIcon.reading),
    ProfileSettingsItemViewData(id: 'audio-settings', title: '音频播放器', description: '退出行为、迷你播放条与播放进度', icon: ProfileSettingsIcon.audio),
    ProfileSettingsItemViewData(id: 'video-settings', title: '视频播放器', description: '广告过滤、解码与视频输出', icon: ProfileSettingsIcon.video),
  ];

  static const _appearance = [
    ProfileSettingsItemViewData(id: 'display-settings', title: '显示模式', description: '界面明暗、无动画与 TV 模式', icon: ProfileSettingsIcon.display),
    ProfileSettingsItemViewData(id: 'theme-colors', title: '主题配色', description: '分别设置日间与夜间的界面颜色', icon: ProfileSettingsIcon.appearance),
    ProfileSettingsItemViewData(
      id: 'bookshelf-settings',
      title: '书架样式',
      description: '浏览布局、封面信息与未读标记',
      icon: ProfileSettingsIcon.bookshelf,
    ),
  ];

  static const _storage = [
    sourceManagement,
    ProfileSettingsItemViewData(id: 'source-updates', title: '数据源更新', description: '空闲时自动安装更新', icon: ProfileSettingsIcon.update),
    ProfileSettingsItemViewData(id: 'downloads-cache', title: '缓存管理', description: '查看空间用量，清理数据源和图片缓存', icon: ProfileSettingsIcon.download),
    ProfileSettingsItemViewData(id: 'import-export', title: '导入导出', description: '选择数据源、书架与阅读进度', icon: ProfileSettingsIcon.importExport),
  ];

  static const _connections = [
    sync,
    ProfileSettingsItemViewData(
      id: 'tv-companion',
      title: '手机辅助 TV',
      description: '同一网络下，用手机选片、输入文字和遥控电视',
      icon: ProfileSettingsIcon.devices,
    ),
  ];

  static final _advanced = [
    const ProfileSettingsItemViewData(
      id: 'network-proxy',
      title: '代理设置',
      description: '按数据源与内容类型设置网络代理',
      icon: ProfileSettingsIcon.networkProxy,
    ),
    if ((Platform.isAndroid || Platform.isWindows || Platform.isMacOS) && !const bool.fromEnvironment('MGREAD_NATIVE_RUNTIME'))
      ProfileSettingsItemViewData(
        id: 'node-runtime',
        title: Platform.isAndroid ? 'Node.js 运行时' : 'JavaScript 运行时',
        description: '切换运行时，重启后生效',
        icon: ProfileSettingsIcon.sources,
      ),
    const ProfileSettingsItemViewData(id: 'diagnostics', title: '问题诊断', description: '查看异常与保存日志', icon: ProfileSettingsIcon.diagnostics),
  ];

  static ProfileSettingsItemViewData? find(String id) {
    for (final category in categories) {
      if (category.id == id) return category;
      for (final item in children(category.id)!) {
        if (item.id == id) return item;
      }
    }
    return null;
  }

  static List<ProfileSettingsItemViewData>? children(String id) => switch (id) {
    'reading-settings' => _reading,
    'theme-appearance' => _appearance,
    'data-storage' => _storage,
    'connection-devices' => _connections,
    'advanced-settings' => _advanced,
    _ => null,
  };
}
