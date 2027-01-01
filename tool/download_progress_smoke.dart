import 'package:pica_comic/foundation/download_read_progress.dart';

/// 回归测试: 已下载页阅读进度筛选的档位匹配。
///
/// 只看了一半的作品不能被「已看完」筛中(旧的「全选已看过」就是这么误选的);
/// 40%/80% 是含等号的下限, 未看过(无阅读记录)的条目不能出现在任何进度档里。
int _failed = 0;

void _check(bool ok, String name) {
  if (ok) {
    print('PASS $name');
  } else {
    _failed++;
    print('FAIL $name');
  }
}

void main() {
  const none = DownloadProgressResult(0);
  const half = DownloadProgressResult(0.5);
  const almost = DownloadProgressResult(0.8);
  const low = DownloadProgressResult(0.4);
  const full = DownloadProgressResult(1, finished: true);
  const twoPageDone = DownloadProgressResult(0.8, finished: true);

  // 全部: 有没有阅读记录都显示
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.all, null),
      '全部: 未看过也显示');
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.all, half),
      '全部: 看过的显示');

  // 看过: 有阅读记录就行(任意进度), 没有记录的不显示
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.watched, none),
      '看过: 只看了一页也算看过');
  _check(!ReadingProgressFilter.matches(ReadingProgressFilter.watched, null),
      '看过: 无阅读记录不显示');

  // 已看完: 只有真读完的才中, 看了一半/80% 都没读完
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.finished, full),
      '已看完: 100% 命中');
  _check(
      !ReadingProgressFilter.matches(ReadingProgressFilter.finished, almost),
      '已看完: 80% 不命中');
  _check(
      !ReadingProgressFilter.matches(ReadingProgressFilter.finished, half),
      '已看完: 看了一半不命中');
  _check(ReadingProgressFilter.matches(
          ReadingProgressFilter.finished, twoPageDone),
      '已看完: 双页模式末页容差命中');

  // 阈值档: 含边界, 低于边界不中
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.over80, almost),
      '≥80%: 80% 边界命中');
  _check(!ReadingProgressFilter.matches(ReadingProgressFilter.over80, half),
      '≥80%: 50% 不命中');
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.over80, full),
      '≥80%: 看完的也命中');
  _check(ReadingProgressFilter.matches(ReadingProgressFilter.over40, low),
      '≥40%: 40% 边界命中');
  _check(
      !ReadingProgressFilter.matches(ReadingProgressFilter.over40, none),
      '≥40%: 0% 不命中');
  _check(
      !ReadingProgressFilter.matches(ReadingProgressFilter.over80, null),
      '≥80%: 未看过不命中');

  // 看完判据: 必须最后一话最后一页; 双页模式留 2 页容差
  _check(
      isAtComicEnd(
          hasEp: true, order: 3, totalEps: 3, index: 10, length: 10,
          twoPageMode: false),
      '看完判据: 最后一话最后一页命中');
  _check(
      !isAtComicEnd(
          hasEp: true, order: 2, totalEps: 3, index: 10, length: 10,
          twoPageMode: false),
      '看完判据: 不是最后一话不命中');
  _check(
      !isAtComicEnd(
          hasEp: false, order: 1, totalEps: null, index: 9, length: 10,
          twoPageMode: false),
      '看完判据: 单页模式差一页不命中');
  _check(
      isAtComicEnd(
          hasEp: true, order: 3, totalEps: 3, index: 8, length: 10,
          twoPageMode: true),
      '看完判据: 双页模式末页容差命中');
  _check(
      !isAtComicEnd(
          hasEp: false, order: 1, totalEps: null, index: 1, length: 0,
          twoPageMode: false),
      '看完判据: 没有页数不命中');

  print(_failed == 0 ? '全部通过' : '失败 $_failed 项');
  if (_failed != 0) {
    throw StateError('download progress smoke failed');
  }
}
