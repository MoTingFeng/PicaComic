import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/network/base_comic.dart';

/// 回归测试: 列表多选跨页保留选区, 待下载列表能拿到跨页选中的作品。
///
/// 以前选区只按当前页算: 翻页后上一页选中的还在 selectedIds 里但下载时被忽略,
/// 全选/取消也会把上一页的选区误伤。
int _failed = 0;

void _check(bool ok, String name) {
  if (ok) {
    print('PASS $name');
  } else {
    _failed++;
    print('FAIL $name');
  }
}

CustomComic _comic(String id, String title) =>
    CustomComic(title, '作者$title', '', id, const [], '', 'picacg');

void main() {
  var logic = ComicsPageLogic<BaseComic>();
  var a = _comic('a', 'A');
  var b = _comic('b', 'B');
  var c = _comic('c', 'C');

  // 1) 长按进入多选: 先只有 id, 当前项重建时补上详情
  logic.enterSelectionMode('a');
  logic.rememberSelected(a);
  _check(logic.selectedComicList.length == 1 &&
          logic.selectedComicList.first.title == 'A',
      '长按进入多选: 当前项详情补全');

  // 2) 翻到第 2 页再选: 不清掉上一页的选区
  logic.selectPage([b, c]);
  _check(logic.selectedIds.length == 3 &&
          logic.selectedComicList.length == 3,
      '跨页选择: 上一页已选保留');

  // 3) 取消本页只移除当前页, 上一页保留
  logic.unselectPage([b, c]);
  _check(logic.selectedIds.length == 1 && logic.selectedIds.contains('a'),
      '取消本页: 其它页选区保留');

  // 4) 点卡片切换选中, 同时维护详情
  logic.toggleSelectComic(b);
  logic.toggleSelectComic(b);
  _check(!logic.selectedIds.contains('b') &&
          !logic.selectedComics.containsKey('b'),
      '点选取消: 详情一并清掉');

  // 5) 详情缺失时从已加载的页里找回(老数据/极端顺序)
  logic.dividedComics = {
    1: [a],
    2: [b, c]
  };
  logic.selectedIds.add('c');
  logic.selectedComics.remove('c');
  _check(logic.selectedComicList.any((e) => e.id == 'c' && e.title == 'C'),
      '待下载列表: 从已加载页找回详情');

  // 6) 移除单条只删那一条
  logic.removeSelection('a');
  _check(!logic.selectedIds.contains('a') &&
          !logic.selectedComics.containsKey('a') &&
          logic.selectedIds.contains('c'),
      '待下载列表: 移除单条');

  // 7) 退出多选清空全部
  logic.exitSelectionMode();
  _check(!logic.selecting &&
          logic.selectedIds.isEmpty &&
          logic.selectedComics.isEmpty,
      '退出多选: 清空跨页选区');

  // 8) 刷新列表会重置选区, 不留看不见的已选项
  logic.enterSelectionMode('b');
  logic.rememberSelected(b);
  logic.refresh();
  _check(!logic.selecting && logic.selectedIds.isEmpty,
      '刷新列表: 选区重置');

  print(_failed == 0 ? '全部通过' : '失败 $_failed 项');
  if (_failed != 0) {
    throw StateError('cross page select smoke failed');
  }
}
