import 'package:pica_comic/foundation/download_enqueue_store.dart';

/// 回归测试: 入队失败清单的「逐项对账」。
///
/// 目标行为: 勾选重试后, 成功的条目从清单消失, 仍失败的只更新原因和时间(不重复),
/// 本轮没处理到的(中途中断、因源不支持被跳过)原样保留。
int _failed = 0;

void _check(bool ok, String name) {
  if (ok) {
    print('PASS $name');
  } else {
    _failed++;
    print('FAIL $name');
  }
}

DownloadEnqueueRequest _req(String target) =>
    (key: 'picacg', target: target, title: '标题-$target');

EnqueueFailureItem _item(String target, String message, int at) =>
    EnqueueFailureItem(request: _req(target), message: message, at: at);

void main() {
  var previous = [
    _item('a', '网络错误', 100),
    _item('b', '超时', 200),
    _item('c', '解析失败', 300),
  ];
  var requests = [_req('a'), _req('b'), _req('c')];

  // 1) 一项都没处理(中断在第一步) → 清单不变
  var merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [null, null, null],
    at: 400,
  );
  _check(merged.length == 3, '中断在第一步: 清单不变');

  // 2) a 成功入队, b 仍失败, c 没处理 → a 消失、b 更新、c 保留
  merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.failed, message: '还是超时'),
      null,
    ],
    at: 400,
  );
  _check(merged.length == 2, '处理 2/3: 成功的消失, 剩 2 条');
  _check(
      merged.any((e) => e.request.target == 'b' && e.message == '还是超时' && e.at == 400),
      '处理 2/3: 失败项更新为新原因和时间');
  _check(merged.any((e) => e.request.target == 'c' && e.at == 300),
      '处理 2/3: 未处理项原样保留');

  // 3) 全部成功 → 清单清空
  merged = mergeFailureItems(
    previous: previous,
    requests: requests,
    outcomes: [
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.skipped),
      const DownloadEnqueueOutcome(DownloadEnqueueResult.queued),
    ],
    at: 400,
  );
  _check(merged.isEmpty, '全部成功/跳过: 清单清空');

  // 4) 同一本重复失败 → 只有一条(去重, 取最新原因)
  merged = mergeFailureItems(
    previous: [_item('a', '旧原因', 100)],
    requests: [_req('a')],
    outcomes: [
      const DownloadEnqueueOutcome(DownloadEnqueueResult.failed, message: '新原因'),
    ],
    at: 500,
  );
  _check(merged.length == 1 && merged.first.message == '新原因' && merged.first.at == 500,
      '同一本再次失败: 去重并更新原因');

  // 5) 因源不支持被跳过(不在本次 requests 里) → 保留在清单
  merged = mergeFailureItems(
    previous: [_item('x', '该漫画源不支持下载', 100), _item('a', '超时', 200)],
    requests: [_req('a')],
    outcomes: [const DownloadEnqueueOutcome(DownloadEnqueueResult.queued)],
    at: 600,
  );
  _check(merged.length == 1 && merged.first.request.target == 'x',
      '不支持下载的条目保留, 成功的移除');

  // 6) 排序: 最近失败的在前
  merged = mergeFailureItems(
    previous: [_item('a', 'err', 100), _item('b', 'err', 300)],
    requests: const [],
    outcomes: const [],
    at: 0,
  );
  _check(merged.first.request.target == 'b', '排序: 最近失败在前');

  print(_failed == 0 ? '全部通过' : '失败 $_failed 项');
  if (_failed != 0) {
    throw StateError('enqueue store smoke failed');
  }
}
