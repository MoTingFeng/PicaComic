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

  /// 失败项下标(供「重试失败项」)
  List<int> get failedIndices => [
        for (var i = 0; i < outcomes.value.length; i++)
          if (outcomes.value[i]?.result == DownloadEnqueueResult.failed) i,
      ];
}

/// 批量入队结果的仓库。
///
/// 两件事:
/// 1. 最近一次批量会话留在内存里 —— 面板关掉后可以从下载页重新打开回看;
/// 2. 失败项落盘 —— 重启后仍然能在下载页看到「上次入队失败 N 本」并一键重试。
class DownloadEnqueueStore {
  DownloadEnqueueStore._();

  static final DownloadEnqueueStore instance = DownloadEnqueueStore._();

  /// 最近一次批量入队(仅内存)
  DownloadEnqueueBatch? lastBatch;

  /// 落盘的失败项
  List<({DownloadEnqueueRequest request, String message, int at})>
      pendingFailures = [];

  bool _loaded = false;

  File get _file => File("${App.dataPath}/download_enqueue_failures.json");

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
      var items = json["items"];
      if (items is! List) {
        return;
      }
      var parsed = <({DownloadEnqueueRequest request, String message, int at})>[];
      for (var item in items) {
        if (item is! Map) {
          continue;
        }
        var key = item["key"];
        var target = item["target"];
        if (key is! String || target is! String) {
          continue;
        }
        parsed.add((
          request: (
            key: key,
            target: target,
            title: item["title"] is String ? item["title"] as String : "",
          ),
          message: item["message"] is String ? item["message"] as String : "",
          at: item["at"] is int ? item["at"] as int : 0,
        ));
      }
      pendingFailures = parsed;
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "读取入队失败记录失败(忽略): $e\n$s");
    }
  }

  /// 记录一次批量结果: 更新内存会话, 并用这一批的失败项覆盖落盘内容
  Future<void> recordBatch(DownloadEnqueueBatch batch) async {
    lastBatch = batch;
    var failures =
        <({DownloadEnqueueRequest request, String message, int at})>[];
    var now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < batch.requests.length; i++) {
      var outcome = batch.outcomes.value[i];
      if (outcome?.result == DownloadEnqueueResult.failed) {
        failures.add((
          request: batch.requests[i],
          message: outcome?.message ?? "",
          at: now,
        ));
      }
    }
    pendingFailures = failures;
    await _save();
  }

  Future<void> _save() async {
    try {
      if (pendingFailures.isEmpty) {
        if (_file.existsSync()) {
          _file.deleteSync();
        }
        return;
      }
      await _file.writeAsString(jsonEncode({
        "updatedAt": DateTime.now().millisecondsSinceEpoch,
        "items": [
          for (var failure in pendingFailures)
            {
              "key": failure.request.key,
              "target": failure.request.target,
              "title": failure.request.title,
              "message": failure.message,
              "at": failure.at,
            }
        ],
      }));
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, "Download", "写入入队失败记录失败(忽略): $e\n$s");
    }
  }
}
