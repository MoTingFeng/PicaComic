import 'dart:math' as math;

import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/read_positions.dart';
import 'package:pica_comic/network/custom_download_model.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/download_model.dart';

/// 一个已下载作品的阅读进度。
class DownloadProgressResult {
  const DownloadProgressResult(this.progress, {this.finished = false});

  /// 完成度 0..1: 只统计已下载内容, 按页数加权
  final double progress;

  /// 是否读完(双页模式末页会少记 1~2 页的页码, 需要留容差)
  final bool finished;

  static const none = DownloadProgressResult(0);
}

/// 已下载页的阅读进度筛选档位与匹配规则
class ReadingProgressFilter {
  const ReadingProgressFilter._();

  /// 不按进度筛选
  static const all = "";

  /// 有阅读记录(任意进度, 即旧的「已看过」)
  static const watched = "watched";

  /// 已看完(100%)
  static const finished = "finished";

  /// 看完 80% 以上
  static const over80 = "80";

  /// 看完 40% 以上
  static const over40 = "40";

  /// 已标记为待删除(看完退出时选了「待删除」)
  static const pendingDelete = "pendingDelete";

  /// [progress] 为 null 表示本地没有该作品的阅读记录
  static bool matches(String filter, DownloadProgressResult? progress) {
    if (filter.isEmpty) return true;
    if (progress == null) return false;
    if (filter == watched) return true;
    switch (filter) {
      case finished:
        return progress.finished;
      case over80:
        return progress.progress >= 0.8 - 1e-6;
      case over40:
        return progress.progress >= 0.4 - 1e-6;
      default:
        return true;
    }
  }
}

/// 已下载漫画的阅读进度计算。
///
/// 口径: 只统计已下载的章节, 按页数加权 —— 各话「读到的页码」之和 ÷ 各话页数之和。
/// 单话作品也能分出 40%/80%; 只看了一部分的作品不会被当成「已看完」。
/// 每话页码来自 ReadPositionStore(与已下载页每话进度同一数据源);
/// 老记录没有逐话页码时, 退回用当前话的阅读位置估算全书进度。
/// 是否读到最后一话的最后一页。
///
/// 双页模式读到最后时页码会停在末页前 1~2 页, 需要留容差;
/// 有章节的作品还要确认当前已经在最后一话。
bool isAtComicEnd({
  required bool hasEp,
  required int order,
  required int? totalEps,
  required int index,
  required int length,
  required bool twoPageMode,
}) {
  if (length <= 0) return false;
  if (hasEp && order < (totalEps ?? 1)) return false;
  var tolerance = twoPageMode ? 2 : 0;
  return index >= length - tolerance;
}

class DownloadReadProgress {
  DownloadReadProgress._();

  /// 页数缓存: key "$id#$ep"(无章节作品 ep=0 表示整本), value=页数。
  /// 已下载内容的页数不会变(重下/删章节除外), 同一次运行内复用, 避免每次筛选都扫目录。
  static final Map<String, int> _pageCounts = {};

  /// 清理缓存(测试用)
  static void clearCache() => _pageCounts.clear();

  /// 作品是否按章节分目录存放
  static bool hasEps(DownloadedItem item) {
    switch (item.type) {
      case DownloadType.picacg:
      case DownloadType.jm:
        return true;
      case DownloadType.other:
        return (item as CustomDownloadedItem).chapters != null;
      default:
        return false;
    }
  }

  static Future<int> _epPages(String id, int ep) async {
    final key = "$id#$ep";
    final cached = _pageCounts[key];
    if (cached != null) return cached;
    var count = 0;
    try {
      count = await DownloadManager().getEpLength(id, ep);
    } catch (_) {
      count = 0;
    }
    if (count > 0) _pageCounts[key] = count;
    return count;
  }

  static Future<int> _comicPages(String id) async {
    final key = "$id#0";
    final cached = _pageCounts[key];
    if (cached != null) return cached;
    var count = 0;
    try {
      count = await DownloadManager().getComicLength(id);
    } catch (_) {
      count = 0;
    }
    if (count > 0) _pageCounts[key] = count;
    return count;
  }

  /// [history] 必须非空(调用方已确认该作品有阅读记录)。
  static Future<DownloadProgressResult> compute(
      DownloadedItem item, String target, History history,
      {bool twoPageMode = false}) async {
    final positions = ReadPositionStore.instance.pagesOf(target);
    final tolerance = twoPageMode ? 2 : 0;
    if (!hasEps(item)) {
      final total = await _comicPages(item.id);
      if (total <= 0) return DownloadProgressResult.none;
      // 老数据没有逐话页码: 无章节作品的历史里 page 就是读到第几页, page=0 表示第 1 页
      var page = positions[1];
      page ??= history.ep == 1 && history.page > 0 ? history.page : 1;
      final progress = (page / total).clamp(0.0, 1.0).toDouble();
      return DownloadProgressResult(progress,
          finished: page >= total - tolerance);
    }

    // 没有任何逐话页码(老记录 / 已被淘汰): 用当前话的阅读位置估算全书进度
    if (positions.isEmpty) {
      if (history.ep <= 0 || history.page <= 0) {
        return DownloadProgressResult.none;
      }
      final totalEps = math.max(
          1, item.eps.isEmpty ? item.downloadedEps.length : item.eps.length);
      final epLen = history.maxPage ?? 0;
      final inEp = epLen > 0 ? (history.page / epLen).clamp(0.0, 1.0) : 0.0;
      final progress = (((history.ep - 1) + inEp) / totalEps)
          .clamp(0.0, 1.0)
          .toDouble();
      return DownloadProgressResult(progress);
    }

    var totalPages = 0;
    var readPages = 0;
    for (final idx in item.downloadedEps) {
      final ep = idx + 1;
      final pages = await _epPages(item.id, ep);
      if (pages <= 0) continue;
      totalPages += pages;
      var page = positions[ep];
      if (page == null && history.ep == ep && history.page > 0) {
        page = history.page;
      }
      if (page != null && page > 0) {
        readPages += page > pages ? pages : page;
      }
    }
    if (totalPages <= 0) return DownloadProgressResult.none;
    final progress = (readPages / totalPages).clamp(0.0, 1.0).toDouble();
    return DownloadProgressResult(progress,
        finished: readPages >= totalPages - tolerance);
  }
}
