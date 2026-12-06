import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/tools/translations.dart';

/// 一次批量入队里的单本请求 (漫画源 key / 源内标识 / 标题)
typedef DownloadEnqueueRequest = ({String key, String target, String title});

/// 单本漫画加入下载队列的结果, 用于批量下载时逐条展示。
enum DownloadEnqueueResult {
  /// 已加入下载队列
  queued,

  /// 已下载过、已在队列中、或用户取消
  skipped,

  /// 拉取信息失败, 或该源不支持
  failed,
}

/// 单本漫画的处理结果 + 展示用的信息。
class DownloadEnqueueOutcome {
  const DownloadEnqueueOutcome(
    this.result, {
    this.epCount,
    this.pageCount,
    this.epIds,
    this.message,
  });

  final DownloadEnqueueResult result;

  /// 话数(整本源恒为 1)
  final int? epCount;

  /// 总页数; 源未提供时为 null(例如禁漫)
  final int? pageCount;

  /// 逐话标识, 供展开时按需查询每话页数; 整本源为 null
  final List<String>? epIds;

  /// 失败原因
  final String? message;

  String get summary {
    var parts = <String>[];
    if (epCount != null) {
      parts.add(epCount! <= 1 ? "1话".tl : "@c话".tlParams({"c": "$epCount"}));
    }
    if (pageCount != null) {
      parts.add("@cP".tlParams({"c": "$pageCount"}));
    }
    return parts.join(" · ");
  }
}

/// 一次批量入队会话。
///
/// 面板直接读写这里的 ValueNotifier, 所以面板关掉之后还能用同一个对象重新打开,
/// 回看每一本的最终状态。以前这些状态是 dialog 里的局部变量, 关掉就彻底没了。
class DownloadEnqueueBatch {
  DownloadEnqueueBatch(this.requests)
      : outcomes = ValueNotifier<List<DownloadEnqueueOutcome?>>(
            List<DownloadEnqueueOutcome?>.filled(requests.length, null));

  final List<DownloadEnqueueRequest> requests;

  final ValueNotifier<List<DownloadEnqueueOutcome?>> outcomes;

  final ValueNotifier<int> currentIndex = ValueNotifier<int>(-1);

  final ValueNotifier<bool> running = ValueNotifier<bool>(true);

  /// 用户点过「中断」
  bool cancelled = false;

  int get processedCount => outcomes.value.where((e) => e != null).length;

  int count(DownloadEnqueueResult result) =>
      outcomes.value.where((e) => e?.result == result).length;

  bool get allDone => outcomes.value.every((e) => e != null);

  bool get anyFailed =>
      outcomes.value.any((e) => e?.result == DownloadEnqueueResult.failed);

  /// 失败项下标(供面板里的「重试失败项」)
  List<int> get failedIndices => [
        for (var i = 0; i < outcomes.value.length; i++)
          if (outcomes.value[i]?.result == DownloadEnqueueResult.failed) i,
      ];
}

/// 一条入队失败记录(按漫画去重, 同一本多次失败只留最新一条)。
class EnqueueFailureItem {
  const EnqueueFailureItem({
    required this.request,
    required this.message,
    required this.at,
  });

  final DownloadEnqueueRequest request;

  /// 最近一次失败原因
  final String message;

  /// 最近一次失败时间(毫秒)
  final int at;

  /// 去重用的键
  String get id => "${request.key}\u0000${request.target}";

  Map<String, dynamic> toJson() => {
        "key": request.key,
        "target": request.target,
        "title": request.title,
        "message": message,
        "at": at,
      };

  static EnqueueFailureItem? tryParse(dynamic json) {
    if (json is! Map) {
      return null;
    }
    var key = json["key"];
    var target = json["target"];
    if (key is! String || target is! String) {
      return null;
    }
    return EnqueueFailureItem(
      request: (
        key: key,
        target: target,
        title: json["title"] is String ? json["title"] as String : "",
      ),
      message: json["message"] is String ? json["message"] as String : "",
      at: json["at"] is int ? json["at"] as int : 0,
    );
  }
}

/// 重试/记录时的逐项对账(纯函数, 便于测试)。
///
/// 从 [previous] 出发: 本轮**处理过**的漫画, 失败就更新原因和时间, 成功(入队/跳过)
/// 就从清单里移除; 本轮**没处理到**的(中途中断、或跳过的确定性失败)原样保留。
/// 这样「重试成功即消失、失败只更新一条」, 不会因为重试产生重复条目。
List<EnqueueFailureItem> mergeFailureItems({
  required List<EnqueueFailureItem> previous,
  required List<DownloadEnqueueRequest> requests,
  required List<DownloadEnqueueOutcome?> outcomes,
  required int at,
}) {
  // key -> 请求在本轮的下标
  var indexOf = <String, int>{};
  for (var i = 0; i < requests.length; i++) {
    var request = requests[i];
    indexOf["${request.key}\u0000${request.target}"] = i;
  }
  var merged = <String, EnqueueFailureItem>{
    for (var item in previous) item.id: item,
  };
  for (var i = 0; i < requests.length; i++) {
    var outcome = outcomes[i];
    if (outcome == null) {
      continue;
    }
    var request = requests[i];
    var id = "${request.key}\u0000${request.target}";
    if (outcome.result == DownloadEnqueueResult.failed) {
      merged[id] = EnqueueFailureItem(
        request: request,
        message: outcome.message ?? "",
        at: at,
      );
    } else {
      merged.remove(id);
    }
  }
  var result = merged.values.toList()
    ..sort((a, b) => b.at.compareTo(a.at));
  return result;
}

/// 这类失败是确定性的, 重试没有意义(该源根本不支持下载)
bool enqueueFailureNotRetryable(String message) => message.contains("不支持下载");

/// 入队失败清单(落盘) + 最近一次入队会话(仅内存)。
///
/// 失败项按**漫画**去重保存, 重启后仍可在下载页的「下载失败清单」里勾选重试;
/// 重试成功的会自动从清单消失。
class DownloadEnqueueStore {
  DownloadEnqueueStore._();

  static final DownloadEnqueueStore instance = DownloadEnqueueStore._();

  /// 最多保存多少条失败项, 超了丢最旧的
  static const maxFailureItems = 200;

  /// 最近一次批量入队(仅内存, 供「查看面板」)
  DownloadEnqueueBatch? lastBatch;

  /// 失败清单, 最近失败的在前
  List<EnqueueFailureItem> failureItems = [];

  bool _loaded = false;

  File get _file => File("${App.dataPath}/download_enqueue_failures.json");

  /// 可以重试的条目数(排除「该源不支持下载」)
  int get retryableCount =>
      failureItems.where((item) => !enqueueFailureNotRetryable(item.message)).length;

  /// 读一次就够了; 失败不影响功能(只影响入口显示)
  Future<void> load() async {
    if (_loaded) {
      return;
    }
    _loaded = true;
    try {
      if (!_file.existsSync()) {
        return;
      }
      var json = jsonDecode(await _file.readAsString());
      if (json is! Map) {
        return;
      }
      var rawItems = <dynamic>[];
      if (json["items"] is List) {
        // v1 / v3: 直接是条目列表
        rawItems = json["items"] as List;
      } else if (json["batches"] is List) {
        // v2: 按批保存, 扁平化后按漫画去重
        for (var batch in json["batches"] as List) {
          if (batch is Map && batch["items"] is List) {
            rawItems.addAll(batch["items"] as List);
          }
        }
      }
      var merged = <String, EnqueueFailureItem>{};
      for (var raw in rawItems) {
        var item = EnqueueFailureItem.tryParse(raw);
        if (item == null) {
          continue;
        }
        var existing = merged[item.id];
        if (existing == null || item.at >= existing.at) {
          merged[item.id] = item;
        }
      }
      failureItems = merged.values.toList()
        ..sort((a, b) => b.at.compareTo(a.at));
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "读取入队失败记录失败(忽略): $e\n$s");
    }
  }

  /// 记录一轮处理结果: 失败的更新/新增, 成功的从清单移除。
  ///
  /// [asMainSession] 为 false 时不更新 [lastBatch] —— 重试不该顶掉「上次入队」会话。
  Future<void> recordBatch(DownloadEnqueueBatch batch,
      {bool asMainSession = true}) async {
    if (asMainSession) {
      lastBatch = batch;
    }
    var at = DateTime.now().millisecondsSinceEpoch;
    failureItems = mergeFailureItems(
      previous: failureItems,
      requests: batch.requests,
      outcomes: batch.outcomes.value,
      at: at,
    );
    if (failureItems.length > maxFailureItems) {
      failureItems = failureItems.take(maxFailureItems).toList();
    }
    await _save();
  }

  /// 手动移除条目(不想再下 / 已经自己处理掉了)
  Future<void> removeItems(Iterable<EnqueueFailureItem> items) async {
    var ids = {for (var item in items) item.id};
    if (ids.isEmpty) {
      return;
    }
    failureItems.removeWhere((item) => ids.contains(item.id));
    await _save();
  }

  Future<void> clearAll() async {
    if (failureItems.isEmpty) {
      return;
    }
    failureItems = [];
    await _save();
  }

  Future<void> _save() async {
    try {
      if (failureItems.isEmpty) {
        if (_file.existsSync()) {
          _file.deleteSync();
        }
        return;
      }
      await _file.writeAsString(jsonEncode({
        "version": 3,
        "updatedAt": DateTime.now().millisecondsSinceEpoch,
        "items": [for (var item in failureItems) item.toJson()],
      }));
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "写入入队失败记录失败(忽略): $e\n$s");
    }
  }
}
