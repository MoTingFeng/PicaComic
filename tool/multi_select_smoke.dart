import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/pair.dart';
import 'package:pica_comic/foundation/state_controller.dart';

/// 回归测试: 混合多段页(如「禁漫主页」)的多选状态机。
///
/// 这类页面没有 ComicsPageLogic, 长按菜单回退到 SliverGridSelectionLogic;
/// 选择态的语义必须和普通列表页一致(进多选选中当前项、切换、全选、退出清空)。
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
  var logic = SliverGridSelectionLogic();
  var notified = 0;
  logic.stateUpdaters.add(Pair(null, () {
    notified++;
  }));

  // 1) 长按进多选: 当前项直接选中
  logic.enterSelectionMode('a');
  _check(logic.selecting && logic.selectedIds.length == 1 &&
      logic.selectedIds.contains('a'), '长按进多选: 当前项直接选中');
  _check(notified > 0, '状态变化会通知界面刷新');

  // 2) 切换选中
  logic.toggleSelect('b');
  _check(logic.selectedIds.length == 2, '点选第二项');
  logic.toggleSelect('b');
  _check(logic.selectedIds.length == 1 && !logic.selectedIds.contains('b'),
      '再点一次取消选中');

  // 3) 全选覆盖旧选择
  logic.selectAll(['a', 'c', 'd']);
  _check(logic.selectedIds.length == 3 && logic.selectedIds.contains('d'),
      '全选: 追加到选择集');

  // 4) 退出多选清空
  logic.exitSelectionMode();
  _check(!logic.selecting && logic.selectedIds.isEmpty, '退出多选: 清空并复位');

  // 5) 进入多选不带 id (程序化进入)
  logic.enterSelectionMode();
  _check(logic.selecting && logic.selectedIds.isEmpty, '不带 id 进入: 不预选');

  // 6) clearSelection 只清选择、不退出多选
  logic.selectAll(['x']);
  logic.clearSelection();
  _check(logic.selecting && logic.selectedIds.isEmpty,
      '取消全选: 保持多选模式、清空选择');

  // 8) 最近注册优先: 弹窗里的选择态要压过它后面的底层列表页
  var older = SliverGridSelectionLogic();
  StateController.put(older);
  var newer = SliverGridSelectionLogic();
  StateController.put(newer);
  var latest = StateController.findLatestWhere(
      (c) => c is SliverGridSelectionLogic);
  _check(identical(latest, newer), '弹窗选择态: 最近注册的优先');
  older.dispose();
  newer.dispose();

  print(_failed == 0 ? '全部通过' : '失败 $_failed 项');
  if (_failed != 0) {
    throw StateError('multi select smoke failed');
  }
}