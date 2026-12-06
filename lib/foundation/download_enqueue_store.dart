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

/// 某一批入队里失败的条目(落盘, 跨重启保留)。
///
/// [at] 是这批失败记录的时间戳, 同时当作批次标识: 重试某一批时用它替换旧记录。
class EnqueueFailureBatch {
  EnqueueFailureBatch(this.at, this.items);

  final int at;

  final List<({DownloadEnqueueRequest request, String message})> items;

  int get count => items.length;

  List<DownloadEnqueueRequest> get requests =>
      [for (var item in items) item.request];

  Map<String, dynamic> toJson() => {
        "at": at,
        "items": [
          for (var item in items)
            {
              "key": item.request.key,
              "target": item.request.target,
              "title": item.request.title,
              "message": item.message,
            }
        ],
      };

  static EnqueueFailureBatch? tryParse(dynamic json) {
    if (json is! Map) {
      return null;
    }
    var at = json["at"] is int ? json["at"] as int : 0;
    var rawItems = json["items"];
    if (rawItems is! List) {
      return null;
    }
    var items = <({DownloadEnqueueRequest request, String message})>[];
    for (var item in rawItems) {
      if (item is! Map) {
        continue;
      }
      var key = item["key"];
      var target = item["target"];
      if (key is! String || target is! String) {
        continue;
      }
      items.add((
        request: (
          key: key,
          target: target,
          title: item["title"] is String ? item["title"] as String : "",
        ),
        message: item["message"] is String ? item["message"] as String : "",
      ));
    }
    if (items.isEmpty) {
      return null;
    }
    return EnqueueFailureBatch(at, items);
  }
}

/// 重试对账(纯函数, 便于测试): 本轮失败项 + 旧记录里本轮**没处理到**的项。
///
/// 「处理到」的判据是本轮 outcomes 对应下标非 null —— 无论成功还是失败,
/// 都由本轮结果取代旧条目; 没处理到的(中途中断、或那些重试也不会成功的项)保留。
/// 以前是整条删除旧记录, 于是「点重试 → 面板里点中断」会直接把失败记录弄丢。
List<({DownloadEnqueueRequest request, String message})> mergeFailureItems({
  required List<({DownloadEnqueueRequest request, String message})> previous,
  required List<DownloadEnqueueRequest> requests,
  required List<DownloadEnqueueOutcome?> outcomes,
}) {
  var result = <({DownloadEnqueueRequest request, String message})>[];
  for (var i = 0; i < requests.length; i++) {
    var outcome = outcomes[i];
    if (outcome?.result == DownloadEnqueueResult.failed) {
      result.add((request: requests[i], message: outcome?.message ?? ""));
    }
  }
  for (var item in previous) {
    var index = -1;
    for (var i = 0; i < requests.length; i++) {
      if (requests[i].key == item.request.key &&
          requests[i].target == item.request.target) {
        index = i;
        break;
      }
    }
    // 本轮处理过(成功或失败) → 已被本轮结果取代, 不再保留旧条目
    if (index >= 0 && outcomes[index] != null) {
      continue;
    }
    result.add(item);
  }
  return result;
}

/// 批量入队结果的仓库。
///
/// 两件事:
/// 1. 最近一次批量会话留在内存里 —— 面板关掉后可以从下载页重新打开回看;
/// 2. 失败项按批落盘并保留最近若干批 —— 重启后仍能在下载页看到并逐批重试
///    (不再像第一版那样被下一批直接覆盖)。
class DownloadEnqueueStore {
  DownloadEnqueueStore._();

  static final DownloadEnqueueStore instance = DownloadEnqueueStore._();

  /// 最多保留多少批失败记录
  static const maxFailureBatches = 20;

  /// 下载页最多展示几条历史(不含当前内存里这一批)
  static const maxHistoryRows = 3;

  /// 最近一次批量入队(仅内存)
  DownloadEnqueueBatch? lastBatch;

  /// 落盘的失败记录, 最新的在前
  List<EnqueueFailureBatch> failureBatches = [];

  /// 最近一次批量记录对应的失败批次时间。
  /// 用来在历史列表里排除它: 它已经由顶部的「上次入队」那一行表示了。
  int? lastBatchFailureAt;

  bool _loaded = false;

  File get _file => File("${App.dataPath}/download_enqueue_failures.json");

  /// 除当前这批之外的历史记录(最新在前, 最多 [maxHistoryRows] 条)
  List<EnqueueFailureBatch> get historyRows => failureBatches
      .where((batch) => batch.at != lastBatchFailureAt)
      .take(maxHistoryRows)
      .toList();

  /// 最新一批失败条目(顶部「重试失败项」用)
  EnqueueFailureBatch? get latestFailureBatch =>
      failureBatches.isEmpty ? null : failureBatches.first;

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
      var batches = json["batches"];
      if (batches is List) {
        for (var item in batches) {
          var batch = EnqueueFailureBatch.tryParse(item);
          if (batch != null) {
            failureBatches.add(batch);
          }
        }
      } else if (json["items"] is List) {
        // 兼容 4.10.5 的旧格式: {"updatedAt":..., "items":[...]}, 只有一批
        var legacy = EnqueueFailureBatch.tryParse({
          "at": json["updatedAt"] is int ? json["updatedAt"] : 0,
          "items": json["items"],
        });
        if (legacy != null) {
          failureBatches.add(legacy);
        }
      }
      failureBatches.sort((a, b) => b.at.compareTo(a.at));
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "读取入队失败记录失败(忽略): $e\n$s");
    }
  }

  /// 记录一次批量结果, 返回本次新写入的失败批次时间(没有失败项时返回 null)。
  ///
  /// [replacesAt] 不为空表示这是一次「重试某一批」: 按 key+target **逐项对账**——
  /// 本轮处理过的项由本轮结果取代; 本轮**没处理到**的项(中途点中断、或跳过那些
  /// 重试也不会成功的项)继续留在记录里。以前是整条删除, 于是「点重试 →
  /// 面板里点中断」会把原来的失败记录直接弄丢。
  ///
  /// [asMainSession] 为 false 时不更新 [lastBatch]: 重试批次不该顶掉
  /// 「上次入队」那次会话, 否则顶部「查看」看到的就变成重试的这一小批了。
  Future<int?> recordBatch(DownloadEnqueueBatch batch,
      {int? replacesAt, bool asMainSession = true}) async {
    if (asMainSession) {
      lastBatch = batch;
    }
    var at = DateTime.now().millisecondsSinceEpoch;
    var previous = <({DownloadEnqueueRequest request, String message})>[];
    var replacedCurrentSession = false;
    if (replacesAt != null) {
      replacedCurrentSession = replacesAt == lastBatchFailureAt;
      for (var item in failureBatches) {
        if (item.at == replacesAt) {
          previous = item.items;
          break;
        }
      }
      failureBatches.removeWhere((item) => item.at == replacesAt);
    }
    var merged = mergeFailureItems(
      previous: previous,
      requests: batch.requests,
      outcomes: batch.outcomes.value,
    );
    if (asMainSession || replacedCurrentSession) {
      lastBatchFailureAt = null;
    }
    if (merged.isNotEmpty) {
      failureBatches.insert(0, EnqueueFailureBatch(at, merged));
      if (asMainSession || replacedCurrentSession) {
        lastBatchFailureAt = at;
      }
      if (failureBatches.length > maxFailureBatches) {
        failureBatches = failureBatches.take(maxFailureBatches).toList();
      }
    }
    await _save();
    return merged.isEmpty ? null : at;
  }

  Future<void> _save() async {
    try {
      if (failureBatches.isEmpty) {
        if (_file.existsSync()) {
          _file.deleteSync();
        }
        return;
      }
      await _file.writeAsString(jsonEncode({
        "version": 2,
        "updatedAt": DateTime.now().millisecondsSinceEpoch,
        "batches": [for (var batch in failureBatches) batch.toJson()],
      }));
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "写入入队失败记录失败(忽略): $e\n$s");
    }
  }
}
