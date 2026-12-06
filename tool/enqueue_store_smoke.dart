import 'package:pica_comic/foundation/download_enqueue_store.dart';

/// 回归测试: 重试失败项时的「逐项对账」。
///
/// 背景: 4.10.5 的重试是整条删除旧记录再写新的, 于是「点重试 → 面板里点中断」
/// 会把原来的失败记录直接弄丢。现在改成按 key+target 对账: 处理过的由本轮结果
/// 取代, 没处理到的继续保留。
int _failed = 0;

void _check(bool ok, String name) {
  if (ok) {
    print('PASS $name');
  } else {
    _failed++;
    print('FAIL $name');
  }
}

DownloadEnqueueRequest _req(String key, String target) =>
    (key: key, target: target, title: '标题-$target');

({DownloadEnqueueRequest request, String message}) _item(
        String key, String target, String message) =>
    (request: _req(key, target), message: message);

({DownloadEnqueueRequest request, String message}) _failedItem(
        String key, String target) =>
    _item(key, target, '网络错误');

void main() {
  // 1) 中断在第一步: 一项都没处理 → 旧记录原样保留
  var previous = [
    _failedItem('picacg', 'a'),
    _failedItem('picacg', 'b'),
    _failedItem('picacg', 'c'),
  ];
  var requests = [_req('picacg', 'a'), _req('picacg', 'b'), _req('picacg', 'c')];
  var merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [null, null, null],
  );
  _check(merged.length == 3, '中断在第一步: 旧记录全部保留');

  // 2) 处理了两项(一成功一失败) → 失败项 + 未处理的 1 项
  merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.failed, message: '又失败'),
      null,
    ],
  );
  _check(merged.length == 2, '处理 2/3: 只剩 1 失败 + 1 未处理');
  _check(
      merged.any((e) => e.request.target == 'b' && e.message == '又失败') &&
          merged.any((e) => e.request.target == 'c'),
      '处理 2/3: 失败项用本轮原因, 未处理项保留');

  // 3) 全部处理且都成功 → 记录清空
  merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.skipped),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
    ],
  );
  _check(merged.isEmpty, '全部成功: 记录清空');

  // 4) 只重试其中一项(其余从未失败过) → 只记这一项
  merged = mergeFailureItems(
    previous: [_failedItem('jm', 'x')],
    requests: [_req('jm', 'x')],
    outcomes: [const DownloadEnqueueOutcome(DownloadEnqueueResult.failed, message: 'still')],
  );
  _check(merged.length == 1 && merged.first.message == 'still', '单项重试仍失败: 只留一项');

  // 5) 旧记录里本轮根本没请求的项(确定性失败被跳过) → 保留
  merged = mergeFailureItems(
    previous: [
      _item('jm', 'x', '该漫画源不支持下载'),
      _failedItem('jm', 'y'),
    ],
    requests: [_req('jm', 'y')],
    outcomes: [null],
  );
  _check(
      merged.length == 2 &&
          merged.any((e) => e.request.target == 'x') &&
          merged.any((e) => e.request.target == 'y'),
      '跳过的确定性失败 + 中断的项都保留');

  print(_failed == 0 ? '全部通过' : '失败 $_failed 项');
  if (_failed != 0) {
    throw StateError('enqueue store smoke failed');
  }
}
