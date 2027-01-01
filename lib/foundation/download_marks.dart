import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';

/// 已下载漫画的「待删除」标记(按下载条目 id 记录, 落盘跨重启保留)。
///
/// 阅读器看完退出时让用户选「待删除」或「下次继续看」; 选了待删除的条目
/// 之后在已下载页按「待删除」筛出来批量删除。删除下载内容时标记一并清掉。
class DownloadMarkStore extends ChangeNotifier {
  DownloadMarkStore._();

  static final DownloadMarkStore instance = DownloadMarkStore._();

  final Set<String> _pendingDelete = <String>{};
  bool _loaded = false;

  File get _file => File("${App.dataPath}/download_marks.json");

  void _load() {
    if (_loaded) return;
    _loaded = true;
    try {
      if (!_file.existsSync()) return;
      var data = jsonDecode(_file.readAsStringSync());
      if (data is List) {
        for (var id in data) {
          if (id is String && id.isNotEmpty) _pendingDelete.add(id);
        }
      }
    } catch (e) {
      LogManager.addLog(
          LogLevel.warning, "DownloadMark", "读取待删除标记失败: $e");
    }
  }

  void _save() {
    try {
      _file.writeAsStringSync(jsonEncode(_pendingDelete.toList()));
    } catch (e) {
      LogManager.addLog(
          LogLevel.warning, "DownloadMark", "保存待删除标记失败: $e");
    }
  }

  bool isPendingDelete(String downloadId) {
    _load();
    return _pendingDelete.contains(downloadId);
  }

  Set<String> get pendingDeleteIds {
    _load();
    return Set.unmodifiable(_pendingDelete);
  }

  void markPendingDelete(String downloadId) {
    _load();
    if (downloadId.isEmpty) return;
    if (_pendingDelete.add(downloadId)) {
      _save();
      notifyListeners();
    }
  }

  void clearPendingDelete(String downloadId) {
    _load();
    if (_pendingDelete.remove(downloadId)) {
      _save();
      notifyListeners();
    }
  }

  void removeMarks(Iterable<String> downloadIds) {
    _load();
    var changed = false;
    for (var id in downloadIds) {
      if (_pendingDelete.remove(id)) changed = true;
    }
    if (changed) {
      _save();
      notifyListeners();
    }
  }

  /// 测试用: 清空内存状态(不写盘)
  void resetForTest() {
    _loaded = true;
    _pendingDelete.clear();
  }
}
