import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/download_marks.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/custom_download_model.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/network/eh_network/eh_download_model.dart';
import 'package:pica_comic/network/eh_network/eh_models.dart';
import 'package:pica_comic/network/eh_network/get_gallery_id.dart';
import 'package:pica_comic/network/favorite_download.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_download_model.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_models.dart';
import 'package:pica_comic/network/htmanga_network/ht_download_model.dart';
import 'package:pica_comic/network/htmanga_network/models.dart';
import 'package:pica_comic/network/jm_network/jm_download.dart';
import 'package:pica_comic/network/jm_network/jm_models.dart';
import 'package:pica_comic/network/nhentai_network/download.dart';
import 'package:pica_comic/network/picacg_network/picacg_download_model.dart';
import 'package:pica_comic/pages/download_page.dart';
import 'package:pica_comic/tools/extensions.dart';
import 'package:pica_comic/tools/io_extensions.dart';
import 'package:pica_comic/tools/io_tools.dart';
import 'package:pica_comic/tools/translations.dart';
import 'package:sqlite3/sqlite3.dart';

import 'nhentai_network/models.dart';
import 'picacg_network/models.dart';

typedef DownloadingCallback = void Function();

class DownloadManager with _DownloadDb implements Listenable {
  static DownloadManager? cache;

  factory DownloadManager() => cache ?? (cache = DownloadManager._create());

  DownloadManager._create();

  ///下载目录
  String? path;

  ///下载队列
  var downloading = Queue<DownloadingItem>();

  ///是否正在下载
  bool isDownloading = false;

  ///是否出现了错误
  bool _error = false;

  ///是否出现了错误
  bool get error => _error;

  /// 存储空间不足导致的暂停。跟普通暂停分开: UI 要提示"存储不足", 而且用户
  /// 清理完点继续就该直接恢复(任务没被标失败、重试次数也没动)。
  bool _noSpace = false;

  bool get noSpace => _noSpace;

  /// 剩余空间(MB), -1 表示取不到
  int _freeSpaceMB = -1;
  int _freeSpaceAt = 0;

  int get freeSpaceMB => _freeSpaceMB;

  /// 剩余空间低于这个值就不让开始下载(一张漫画就几百 MB, 150MB 只够写一点)
  static const _noSpaceThresholdMB = 150;

  /// 剩余空间: 用 df -k 读挂载点的可用块数(安卓 toybox 的 df 也支持 -k)。
  /// 30 秒内复用上次结果 —— 内存采样每 5 秒一次, 不要每次都起进程。
  int _checkFreeSpaceMB() {
    var now = DateTime.now().millisecondsSinceEpoch;
    if (_freeSpaceMB >= 0 && now - _freeSpaceAt < 30000) {
      return _freeSpaceMB;
    }
    _freeSpaceAt = now;
    try {
      var dir = path ?? "/";
      var result = Process.runSync("df", ["-k", dir]);
      if (result.exitCode == 0) {
        var lines = (result.stdout as String)
            .split("\n")
            .where((e) => e.trim().isNotEmpty)
            .toList();
        // 设备名过长时 df 会把表头折成两行, 所以取"字段数够的那个数据行"
        for (var line in lines.skip(1)) {
          var fields = line
              .split(RegExp(r"\s+"))
              .where((e) => e.isNotEmpty)
              .toList();
          if (fields.length < 6) continue;
          var kb = int.tryParse(fields[3]);
          if (kb != null) {
            _freeSpaceMB = kb ~/ 1024;
            return _freeSpaceMB;
          }
        }
      }
    } catch (_) {
      // 取不到就记 -1, 不影响下载
    }
    _freeSpaceMB = -1;
    return _freeSpaceMB;
  }

  ///是否初始化
  bool _runInit = false;

  @override
  Database? _db;

  final List<VoidCallback> _listeners = [];

  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  void notifyListeners() {
    for (var listener in _listeners) {
      listener();
    }
  }

  ///获取下载目录
  Future<void> _getPath() async {
    if (appdata.settings[22] == "") {
      final appPath = await getApplicationSupportDirectory();
      path = "${appPath.path}/download";
    } else {
      path = appdata.settings[22];
    }
    if (App.isIOS) {
      if (path!.startsWith('/var/mobile/Containers/Data/Application/')) {
        if (!Directory(path!).existsSync()) {
          final appPath = await getApplicationSupportDirectory();
          path = "${appPath.path}/download";
        }
      }
    }
    var dir = Directory(path!);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (App.isAndroid) {
      var file = File("$path/.nomedia");
      if (!file.existsSync()) {
        await file.create();
      }
    }
  }

  ///更换下载目录
  Future<String> updatePath(String newPath, {bool transform = true}) async {
    if (transform) {
      var source = Directory(path!);
      final appPath = await getApplicationSupportDirectory();
      var destination = Directory(
        newPath == "" ? "${appPath.path}${pathSep}download" : newPath,
      );
      try {
        await copyDirectory(source, destination);
        for (var i in source.listSync()) {
          await i.delete(recursive: true);
        }
      } catch (e) {
        return e.toString();
      }
    }

    _runInit = false;
    _db!.dispose();
    downloading.clear();
    await init();
    return "ok";
  }

  ///读取数据, 获取未完成的下载和已下载的漫画ID
  Future<void> _getInfo() async {
    //读取数据
    var file = File("$path${pathSep}newDownload.json");
    if (!file.existsSync()) {
      await _saveInfo();
    } else {
      try {
        var json = const JsonDecoder().convert(file.readAsStringSync());
        for (var item in json["downloading"]) {
          downloading.add(
              downloadingItemFromMap(item, _onFinish, _onError, _saveInfo));
        }
      } catch (e, s) {
        LogManager.addLog(LogLevel.error, "IO",
            "Failed to read downloaded information\n$e\n$s");
        file.deleteSync();
        await _saveInfo();
      }
    }
  }

  Future<void> _initDb() async {
    var oldData = <String, DownloadedItem>{};
    if (!File("$path/download.db").existsSync()) {
      for (var entry in Directory(path!).listSync()) {
        if (entry is Directory) {
          var infoFile = File("${entry.path}/info.json");
          if (infoFile.existsSync()) {
            var id = entry.name;
            var json = infoFile.readAsStringSync();
            var time = infoFile.lastModifiedSync();
            var comic = _getComicFromJson(id, json, time);
            if (comic != null) {
              infoFile.delete();
              var directory = comic.name;
              int i = -1;
              while (entry is Directory) {
                try {
                  entry = entry.renameX(directory);
                  break;
                } catch (e) {
                  i++;
                  if(i > 20) {
                    // it seems that the error is unrelated to the directory name
                    Log.error("IO", "Failed to rename directory: Trying rename ${entry.name} to ${comic.name}\n$e");
                    break;
                  }
                  directory = comic.name + i.toString();
                }
              }
              oldData[entry.name] = comic;
            }
          }
        }
      }
    }
    _db = sqlite3.open("$path/download.db");
    _createTable();
    for (var entry in oldData.entries) {
      _addToDb(entry.value, entry.key);
    }
  }

  void dispose() {
    _stopMemorySampling();
    _runInit = false;
    downloading.forEach((e) => e.stop());
    downloading.clear();
    _db?.dispose();
    _db = null;
  }

  ///初始化下载管理器
  Future<void> init() async {
    if (_runInit) return;
    _runInit = true;
    await _getPath();
    await _getInfo();
    await _dropInvalidTasks();
    await _initDb();
    // 内存采样常驻: 从 App 启动就开始记, 不再等有任务才开
    _startMemorySampling();
  }

  /// 恢复出来的任务里, 有些配置已经残缺到永远跑不完(例如哔咔任务没有任何
  /// 待下载章节): 它们一进 start() 就会报错, 再走 retry 一路到 onError,
  /// 最终把整个下载 _onError -> pause() 掉, 表现就是两个 0/0 僵尸任务
  /// 让所有下载都停了。这里在恢复队列后直接丢掉, 并立刻落盘, 下次启动不再恢复。
  Future<void> _dropInvalidTasks() async {
    var invalid = downloading.where((e) => e.isInvalid).toList();
    if (invalid.isEmpty) return;
    for (var item in invalid) {
      downloading.remove(item);
      LogManager.addLog(LogLevel.warning, "Download",
          "丢弃无法恢复的下载任务 ${item.id}(${item.title}): 任务配置不完整(没有待下载章节)");
    }
    await _saveInfo();
  }

  /// 正在进行的落盘, 非 null 表示已有一轮写在跑
  Future<void>? _saving;

  /// 上一轮写的过程中又来了保存请求, 写完当前这轮要再补一轮
  bool _saveAgain = false;

  ///储存当前的下载队列信息, 每完成一张图片的下载调用一次
  ///
  /// newDownload.json 是全量重写, 而本方法会被每张图片的完成回调并发触发
  /// (多源并行下载时尤其密集)。两次重写交错会把文件写成半截 JSON, 下次启动
  /// 就读不出来(日志里表现为 Failed to read downloaded information)。
  /// 所以这里把落盘串行化: 有写在跑就只记一个待写标记, 由那轮写完后补写。
  Future<void> _saveInfo() async {
    notifyListeners();
    var running = _saving;
    if (running != null) {
      _saveAgain = true;
      return running;
    }
    running = _saveInfoLoop();
    _saving = running;
    return running;
  }

  Future<void> _saveInfoLoop() async {
    try {
      do {
        _saveAgain = false;
        var data = <String, dynamic>{};
        data["downloading"] = <Map<String, dynamic>>[];
        for (var item in downloading) {
          data["downloading"].add(item.toMap());
        }
        var file = File("$path${pathSep}newDownload.json");
        await file.writeAsString(const JsonEncoder().convert(data));
      } while (_saveAgain);
    } catch (e, s) {
      /// 落盘失败不该把调用方(每张图片的完成回调)一起带崩
      LogManager.addLog(LogLevel.error, "IO",
          "Failed to save downloaded information\n$e\n$s");
    } finally {
      _saving = null;
    }
  }

  /// 每个漫画源当前正在下载的任务: sourceKey -> 任务 id。
  /// 同一个源同时只跑一个任务(避免同源并发被风控), 不同源之间并行。
  final Map<String, String> _activeTasks = {};

  /// 常驻内存采样: App 启动后一直跑, 任务结束/异常都不停。
  /// 任务活跃(有源在飞)时 5 秒一条, 空闲时 30 秒一条。
  ///
  /// 之前只在下载期间采样, 任务一结束就停 —— 真机 OOM 崩溃前 12 分钟
  /// 一条样本都没有, 完全看不出内存在涨。
  Timer? _memoryTimer;

  /// 上一次采样的时间, 用于按活跃/空闲决定间隔
  DateTime? _lastSampleAt;

  void _startMemorySampling() {
    _memoryTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _maybeSampleMemory();
    });
  }

  /// 只允许由 dispose() 调用: 任务结束、暂停都不再停止采样
  void _stopMemorySampling() {
    _memoryTimer?.cancel();
    _memoryTimer = null;
    _lastSampleAt = null;
  }

  /// 有任务在飞才算活跃(空闲 30s, 活跃 5s)
  bool get _hasActiveTask => _activeTasks.isNotEmpty;

  void _maybeSampleMemory() {
    var now = DateTime.now();
    var interval = _hasActiveTask
        ? const Duration(seconds: 5)
        : const Duration(seconds: 30);
    var last = _lastSampleAt;
    if (last != null && now.difference(last) < interval) return;
    _lastSampleAt = now;
    _sampleMemory();
  }

  /// 每个指标单独容错: 取不到记 -1/0, 不影响其它字段, 也不影响下载
  int _safeInt(int Function() f) {
    try {
      return f();
    } catch (_) {
      return -1;
    }
  }

  double _safeDouble(double Function() f) {
    try {
      return f();
    } catch (_) {
      return -1;
    }
  }

  String _mbText(int bytes) =>
      bytes < 0 ? "-1" : "${bytes ~/ (1024 * 1024)}";

  /// 下载目录里的文件数(递归)。递归枚举设了上限, 免得目录很大时
  /// 每 5 秒全量扫一遍卡住主线程(实测两万文件会明显拖慢首屏);
  /// 触到上限记成 "5000+"。
  static const _dirFileCountLimit = 5000;

  /// 内存告警阈值: 4.10.3 的真机日志里峰值到过 1901MB(maxRss 1950MB),
  /// 超阈值时额外记一条带图片缓存明细的告警, 方便判断是谁占的
  static const _memoryWarnThresholdBytes = 1200 * 1024 * 1024;

  String _downloadDirFileCount() {
    try {
      var dirPath = path;
      if (dirPath == null) return "-1";
      var dir = Directory(dirPath);
      if (!dir.existsSync()) return "-1";
      var count = 0;
      for (var entry in dir.listSync()) {
        if (entry is File) {
          count++;
        } else if (entry is Directory) {
          count += entry.listSync(recursive: true).length;
        }
        if (count >= _dirFileCountLimit) {
          return "$_dirFileCountLimit+";
        }
      }
      return "$count";
    } catch (_) {
      return "-1";
    }
  }

  /// 打开的文件描述符数: fd 泄漏也是内存/句柄涨的一个来源。
  /// 非 Linux(拿不到 /proc)时记 -1。
  int _openFileDescriptorCount() {
    try {
      return Directory("/proc/self/fd").listSync().length;
    } catch (_) {
      return -1;
    }
  }

  void _sampleMemory() {
    try {
      var rss = _safeInt(() => ProcessInfo.currentRss);
      var maxRss = _safeInt(() => ProcessInfo.maxRss);
      var tasks = 0;
      var images = 0;
      try {
        tasks = downloading.length;
        for (var task in downloading) {
          images += task.activeImages;
        }
      } catch (_) {
        // 任务队列读不到不影响内存数字
      }
      var logs = _safeInt(() => LogManager.logs.length);
      var logFileMb = _safeDouble(() {
        var file = LogManager.logFile;
        if (file == null) return -1;
        return file.lengthSync() / (1024 * 1024);
      });
      var jsonKb = _safeDouble(() {
        var p = path;
        if (p == null) return -1;
        var file = File("$p${pathSep}newDownload.json");
        if (!file.existsSync()) return -1;
        return file.lengthSync() / 1024;
      });
      var dirFiles = _downloadDirFileCount();
      var fds = _openFileDescriptorCount();
      // 位图缓存占用: 以前只有总 rss, 看不出 1.9GB 里有多少是解码后的图片
      var imgMem =
          _safeInt(() => PaintingBinding.instance.imageCache.currentSizeBytes);
      var imgLive =
          _safeInt(() => PaintingBinding.instance.imageCache.liveImageCount);
      var imgPending =
          _safeInt(() => PaintingBinding.instance.imageCache.pendingImageCount);
      LogManager.addLog(
          LogLevel.info,
          "Memory",
          "rss=${_mbText(rss)}MB maxRss=${_mbText(maxRss)}MB "
              "tasks=$tasks sources=${_activeTasks.length} images=$images "
              "imgMem=${_mbText(imgMem)}MB imgLive=$imgLive imgPend=$imgPending "
              "logs=$logs logMB=${logFileMb.toStringAsFixed(1)} "
              "jsonKB=${jsonKb.toStringAsFixed(1)} dirFiles=$dirFiles fd=$fds "
              "freeMB=${_checkFreeSpaceMB()}");
      if (rss > _memoryWarnThresholdBytes) {
        LogManager.addLogThrottled("memory_high", LogLevel.warning, "Memory",
            "内存偏高 rss=${_mbText(rss)}MB maxRss=${_mbText(maxRss)}MB "
                "imgMem=${_mbText(imgMem)}MB imgLive=$imgLive imgPend=$imgPending "
                "tasks=$tasks images=$images sources=${_activeTasks.length} "
                "dirFiles=$dirFiles fd=$fds",
            window: const Duration(minutes: 5));
      }
    } catch (e) {
      // 采样本身失败绝不能影响下载
      LogManager.addLogThrottled("memory_sample_failed", LogLevel.warning,
          "Memory", "内存采样失败: $e");
    }
  }

  /// 全局同时在飞的图片数上限(设置 92)。0 或无法解析表示不限制。
  /// 以前是"每任务 6 张 × 任务数", 任务一多内存就翻倍, 这里按源数摊薄。
  int get imageConcurrencyLimit {
    var value = int.tryParse(appdata.settings[92]);
    if (value == null || value <= 0) {
      return 0;
    }
    return value;
  }

  /// 当前活跃的源/任务数, 供每个任务算自己那份并发额度
  int get activeTaskCount => _activeTasks.isEmpty ? 1 : _activeTasks.length;

  /// 该任务是否是它所在源当前的活动任务
  bool isActive(DownloadingItem item) => _activeTasks[item.sourceKey] == item.id;

  /// 启动任务并占住它所在源的槽
  void _startTask(DownloadingItem item) {
    _activeTasks[item.sourceKey] = item.id;
    _startMemorySampling();
    item.start();
  }

  /// 该任务所在源空闲时才启动它
  void _startIfIdle(DownloadingItem item) {
    // 失败任务只在用户手动重试或主动「继续」时再跑, 自动调度一律跳过
    if (item.isFailed) return;
    if (_activeTasks.containsKey(item.sourceKey)) return;
    _startTask(item);
  }

  /// 释放任务占用的源槽
  void _releaseTask(DownloadingItem item) {
    if (_activeTasks[item.sourceKey] == item.id) {
      _activeTasks.remove(item.sourceKey);
    }
  }

  /// 给每个空闲的源各启动一个任务(按队列顺序, 同源只取最早的那个)。
  /// 先全部占槽再逐个启动: start() 内部可能改动队列, 不能在遍历中直接调。
  void _startIdleTasks() {
    var pending = <DownloadingItem>[];
    for (var item in downloading) {
      if (item.isFailed) continue;
      if (_activeTasks.containsKey(item.sourceKey)) continue;
      _activeTasks[item.sourceKey] = item.id;
      pending.add(item);
    }
    if (pending.isNotEmpty) {
      _startMemorySampling();
    }
    for (var item in pending) {
      item.start();
    }
  }

  /// move comic to first
  ///
  /// 并发下载时不再为此暂停其它源的任务, 只保证该源的下一个名额归它。
  void moveToFirst(DownloadingItem item) {
    if (downloading.first == item) {
      return;
    }
    downloading.remove(item);
    downloading.addFirst(item);
    if (!isActive(item)) {
      //置顶视为继续下载: 暂停状态下也能靠它把本源跑起来
      if (item.isFailed) {
        item.clearFailure();
      }
      isDownloading = true;
      _startIfIdle(item);
    }
    notifyListeners();
  }

  String generateId(String source, String id) {
    var comicSource = ComicSource.find(source)!;
    if (comicSource.matchBriefIdReg != null) {
      id = RegExp(comicSource.matchBriefIdReg!).firstMatch(id)!.group(1)!;
    }
    id = "$source-$id";
    return id;
  }

  ///分话下载的任务每下完一话调用一次: 立刻把这本书写进「已下载」列表,
  ///这样用户不必等整本下完就能看到它、并阅读已经下完的话。
  ///
  ///[refresh] 是否让「已下载」页面立刻刷新 —— 只在第一话写入时为 true,
  ///后面每话都刷会让用户正在看的列表反复跳动。
  Future<void> addPartiallyDownloaded(
      DownloadedItem item, String directory, {bool refresh = true}) async {
    _addToDb(item, directory);
    await _saveInfo();
    if (refresh) {
      StateController.findOrNull<DownloadPageLogic>()?.refresh();
    }
  }

  /// 历史完成回调。
  ///
  /// 完成通知已由 [onTaskFinished] 接管 —— 那个版本带着任务身份, 并发下载时
  /// 才能知道是哪一本下完了。这里保留空实现, 只为不改动各源的构造签名。
  void _onFinish() {}

  /// 当一个下载任务完成时, 由 DownloadingItem.notifyDownloadFinished() 调用。
  /// 必须带上任务本身: 并发下载时完成的未必是队首。
  Future<void> onTaskFinished(DownloadingItem task) async {
    downloading.remove(task);
    _releaseTask(task);
    _addToDb(await task.toDownloadedItem(), task.directory!);
    await _saveInfo();
    StateController.findOrNull<DownloadPageLogic>()?.refresh();
    //清除已完成的任务, 给空闲的源安排下一个任务
    _startIdleTasks();
    if (_activeTasks.isEmpty) {
      //标记状态为未在下载(内存采样不再停: 常驻才能抓到崩溃前的曲线)
      isDownloading = false;
      notifications.endProgress();
    }
  }

  /// 用解析完成的真实任务替换占位任务(见 FavoriteDownloading):
  /// 占位任务本身不下载图片, 只是先解析出真实的下载任务。
  void replaceTask(DownloadingItem old, DownloadingItem replacement) {
    downloading.remove(old);
    _releaseTask(old);
    if (!downloading.any((e) => e.id == replacement.id)) {
      downloading.addFirst(replacement);
    }
    isDownloading = true;
    _startIfIdle(replacement);
    notifyListeners();
    _saveInfo();
  }

  /// 按 id 在下载队列里找任务。
  /// 不用 firstWhereOrNull: 那个扩展只对 List 定义, Queue 上用不了。
  DownloadingItem? _findTask(String id) {
    for (var item in downloading) {
      if (item.id == id) return item;
    }
    return null;
  }

  ///暂停下载(所有源的活动任务)
  void pause() {
    isDownloading = false;
    //内存采样常驻, 暂停不再停采样(只是间隔回到空闲的 30s)
    for (var id in _activeTasks.values.toList()) {
      _findTask(id)?.pause();
    }
    _activeTasks.clear();
  }

  /// 兼容老的回调签名: 失败已经按任务隔离(见 [onTaskFailed]), 不再全局暂停。
  /// 这个字段还得留着, 因为各源的 DownloadingItem 构造时要传; 真走到这里
  /// 说明有漏改的调用点, 记一条 warning, 而不是把整个下载停掉。
  void _onError() {
    LogManager.addLog(LogLevel.warning, "Download",
        "收到未携带任务信息的 onError 回调, 已忽略(失败应按任务隔离处理)");
  }

  /// 任务级重试耗尽: 只处理这一个任务, 不碰其它源在飞的任务。
  /// 失败任务标记后移到队尾, 同源的下一本立刻顶上 —— 这就是"跳过"。
  void onTaskFailed(DownloadingItem task, Object? error) {
    var reason = _failureReason(error);
    task.markFailed(reason);
    _releaseTask(task);
    if (downloading.remove(task)) {
      downloading.add(task);
    }
    LogManager.addLog(LogLevel.error, "Download",
        "下载失败, 已跳过并排到队尾(重试已用尽): ${task.title}(${task.id}) - $reason");
    notifyListeners();
    _saveInfo();
    _startIdleTasks();
    if (_activeTasks.isEmpty) {
      isDownloading = false;
      notifications.endProgress();
      notifications.sendNotification("下载失败".tl, "已跳过失败任务, 点击查看".tl);
    }
  }

  /// 手动重试一个失败任务: 清掉失败标记后排到最前, 该源空闲就立刻重新跑。
  void retryTask(DownloadingItem task) {
    task.clearFailure();
    _releaseTask(task);
    if (downloading.remove(task)) {
      downloading.addFirst(task);
    }
    _error = false;
    isDownloading = true;
    _startIfIdle(task);
    notifyListeners();
    _saveInfo();
  }

  /// 失败原因压成一行: 落盘和界面都不该出现整段堆栈
  String _failureReason(Object? error) {
    var text = error?.toString() ?? "未知错误";
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) {
      text = "未知错误";
    }
    return text.length > 200 ? "${text.substring(0, 200)}…" : text;
  }

  /// 存储写满: 这是唯一需要全局暂停的失败。
  /// 不消耗重试次数、不标记任务失败, 腾出空间后点「继续/重试」就能接着下。
  void pauseForNoSpace(DownloadingItem task, Object error) {
    if (_noSpace) {
      // 已经在"空间不足"状态: 其余在飞的图会陆续报同样的错, 不要重复刷日志和通知
      return;
    }
    _noSpace = true;
    // 下次读剩余空间必须重新算, 否则 30 秒缓存会把"刚清完空间"判成还没清
    _freeSpaceAt = 0;
    var free = _checkFreeSpaceMB();
    LogManager.addLog(LogLevel.error, "Download",
        "存储空间不足, 已暂停全部下载(剩余 $free MB): ${task.title}(${task.id}) - $error");
    for (var item in downloading) {
      // 空间不足不是图片本身的问题, 恢复后不要把上次的连续失败次数带进去
      item.resetImageRetries();
    }
    pause();
    notifications.sendNotification("存储空间不足".tl, "下载已暂停, 清理空间后点继续".tl);
    notifyListeners();
  }

  /// 开始或继续下载(用户主动操作): 之前失败的任务也再给一次机会。
  void start() {
    _error = false;
    _noSpace = false;
    _freeSpaceAt = 0;
    var free = _checkFreeSpaceMB();
    if (free >= 0 && free < _noSpaceThresholdMB) {
      // 空间不够还硬开, 只会把每张图都写成失败, 直接挡住
      _noSpace = true;
      isDownloading = false;
      LogManager.addLog(LogLevel.warning, "Download",
          "剩余空间只有 $free MB, 已阻止开始下载");
      notifyListeners();
      return;
    }
    isDownloading = true;
    for (var item in downloading) {
      if (item.isFailed) {
        item.clearFailure();
      }
    }
    _startIdleTasks();
  }

  ///取消指定的下载
  void cancel(String id) {
    var item = _findTask(id);
    if (item == null) return;

    item.stop();
    downloading.remove(item);
    _releaseTask(item);

    notifyListeners();

    if (downloading.isEmpty) {
      isDownloading = false;
      notifications.endProgress();
    } else {
      _startIdleTasks();
    }
    _saveInfo();
  }

  Future<DownloadedItem?> getComicOrNull(String id) async {
    return _getComicWithDb(id);
  }

  ///删除已下载的漫画
  ///
  ///必须先取目录名再删数据库记录: getDirectory 靠查库解析 id -> 目录,
  ///顺序反了会导致整批删除在第一项就抛异常中断。
  Future<void> delete(List<String> ids) async {
    for (var id in ids) {
      try {
        var directory = getDirectoryOrNull(id);
        _DownloadDb._cache.remove(id);
        _deleteFromDb(id);
        // 下载记录都删了, 对应的「待删除」标记也一并清掉, 免得重下后还带着旧标记
        DownloadMarkStore.instance.removeMarks([id]);
        // 目录名查不到时只清数据库记录: 空目录名拼出来就是下载根目录,
        // 用它去删会把整批下载全带走
        if (directory == null || directory.isEmpty) {
          continue;
        }
        var comic = Directory("$path/$directory");
        try {
          comic.delete(recursive: true);
        } catch (e) {
          if (e is PathNotFoundException) {
            //忽略
          } else {
            rethrow;
          }
        }
      } catch (e) {
        //单项失败不阻断整批删除
        LogManager.addLog(LogLevel.error, "IO", "Failed to delete $id\n$e");
      }
    }
  }

  /// return error message when error, or null if success.
  Future<String?> deleteEpisode(DownloadedItem comic, int ep) async {
    try {
      if (comic.downloadedEps.length == 1) {
        return "Delete Error: only one downloaded episode";
      }
      var directory = getDirectoryOrNull(comic.id);
      if (directory == null || directory.isEmpty) {
        return "Delete Error: download record not found";
      }
      if (Directory("$path/$directory/${ep + 1}").existsSync()) {
        Directory("$path/$directory/${ep + 1}")
            .deleteSync(recursive: true);
      }
      var size = Directory("$path/$directory").getMBSizeSync();
      comic.downloadedEps.remove(ep);
      comic.comicSize = size;
      _addToDb(comic, comic.directory ?? directory);
      return null;
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "IO", "$e/n$s");
      return e.toString();
    }
  }

  /// 获取漫画章节的长度, 适用于有章节的漫画
  Future<int> getEpLength(String id, int ep) async {
    var directory = Directory("$path/${getDirectory(id)}/$ep");
    var files = directory.list();
    return files.length;
  }

  /// 获取漫画的长度, 适用于无章节的漫画
  Future<int> getComicLength(String id) async {
    var directory = Directory("$path/${getDirectory(id)}");
    var files = directory.list();
    return await files.length - 1;
  }

  ///获取图片, 对于无章节的漫画, ep参数为0
  File getImage(String id, int ep, int index) {
    String downloadPath;
    if (ep == 0) {
      downloadPath = "$path/${getDirectory(id)}/";
    } else {
      downloadPath = "$path/${getDirectory(id)}/$ep/";
    }
    for (var file in Directory(downloadPath).listSync()) {
      if (file.uri.pathSegments.last.replaceFirst(RegExp(r"\..+"), "") ==
          index.toString()) {
        return file as File;
      }
    }
    throw Exception("File not found");
  }

  Future<File> getImageAsync(String id, int ep, int index) async {
    String downloadPath;
    if (ep == 0) {
      downloadPath = "$path/${getDirectory(id)}/";
    } else {
      downloadPath = "$path/${getDirectory(id)}/$ep/";
    }
    var fileName  = _downloadedFileName["$id$ep$index"];
    if(fileName != null) {
      return File(downloadPath + fileName);
    }
    await for (var file in Directory(downloadPath).list()) {
      var i = file.uri.pathSegments.last.replaceFirst(RegExp(r"\..+"), "");
      if(i.isNum) {
        if(_downloadedFileName.length > 2000) {
          _downloadedFileName.remove(_downloadedFileName.keys.first);
        }
        _downloadedFileName["$id$ep$i"] = file.name;
      }
    }
    if(_downloadedFileName["$id$ep$index"] == null) {
      throw Exception("File not found");
    }
    return File(downloadPath + _downloadedFileName["$id$ep$index"]!);
  }

  static final _downloadedFileName = <String, String>{};

  /// 获取封面, 所有漫画源通用。
  /// 记录已删除或封面文件不在时返回 null, 由界面显示占位图 ——
  /// 直接 Image.file 一个不存在的文件会让 FileImage 抛 PathNotFoundException。
  File? getCover(String id) {
    var directory = getDirectoryOrNull(id);
    if (directory == null) {
      return null;
    }
    var file = File("$path/$directory/cover.jpg");
    return file.existsSync() ? file : null;
  }
}

DownloadingItem downloadingItemFromMap(
    Map<String, dynamic> map,
    void Function() whenFinish,
    void Function() whenError,
    Future<void> Function() updateInfo) {
  switch (map["type"]) {
    case 0:
      return PicDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 1:
      return EhDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 2:
      return JmDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 3:
      return HitomiDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 4:
      return DownloadingHtComic.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 5:
      return NhentaiDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 6:
      return CustomDownloadingItem.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    case 7:
      return FavoriteDownloading.fromMap(
          map, whenFinish, whenError, updateInfo, map["id"]);
    default:
      throw UnimplementedError();
  }
}

/// 从已下载记录反推「继续下载 / 重新下载」所需的源标识与原始标识。
///
/// 各源的下载 id 规则不同(见 [DownloadedItem.id]), 这里统一还原,
/// 供下载页的长按菜单使用。hitomi 与 e-hentai 的原始链接存在记录内部,
/// 需要靠类型判断取回。
extension DownloadedItemExt on DownloadedItem {
  /// 该记录所属的漫画源 key; 无法判断时为 null
  String? get sourceKey {
    switch (type) {
      case DownloadType.picacg:
        return 'picacg';
      case DownloadType.ehentai:
        return 'ehentai';
      case DownloadType.jm:
        return 'jm';
      case DownloadType.hitomi:
        return 'hitomi';
      case DownloadType.htmanga:
        return 'htmanga';
      case DownloadType.nhentai:
        return 'nhentai';
      default:
        // 自定义源: id 形如 "<sourceKey>-<comicId>"
        var i = id.indexOf('-');
        return i > 0 ? id.substring(0, i) : null;
    }
  }

  /// 传给源接口的原始标识; 无法还原时为 null
  String? get reDownloadTarget {
    switch (type) {
      case DownloadType.picacg:
        return id;
      case DownloadType.ehentai:
        return this is DownloadedGallery
            ? (this as DownloadedGallery).gallery.link
            : null;
      case DownloadType.jm:
        return id.startsWith('jm') ? id.substring(2) : null;
      case DownloadType.hitomi:
        return this is DownloadedHitomiComic
            ? (this as DownloadedHitomiComic).link
            : null;
      case DownloadType.htmanga:
        return id.startsWith('Ht') ? id.substring(2) : null;
      case DownloadType.nhentai:
        return id.startsWith('nhentai') ? id.substring(7) : null;
      default:
        var i = id.indexOf('-');
        return i > 0 ? id.substring(i + 1) : null;
    }
  }
}

extension AddDownloadExt on DownloadManager {
  /// 统一入队: 同一漫画(同 id)不重复添加, 防止重复下载与下载页出现重复任务
  void _enqueueDownload(DownloadingItem item) {
    if (downloading.any((e) => e.id == item.id)) {
      return;
    }
    downloading.addLast(item);
    _saveInfo();
    isDownloading = true;
    //该源空闲时才真的开跑: 同源仍按队列串行, 不同源并行
    _startIfIdle(item);
  }

  ///添加哔咔漫画下载
  void addPicDownload(ComicItem comic, List<int> downloadEps) {
    _enqueueDownload(PicDownloadingItem(
        comic, downloadEps, _onFinish, _onError, _saveInfo, comic.id));
  }

  ///添加E-Hentai下载
  void addEhDownload(Gallery gallery, [int type = 0]) {
    final id = getGalleryId(gallery.link);
    _enqueueDownload(
        EhDownloadingItem(gallery, _onFinish, _onError, _saveInfo, id, type));
  }

  ///添加禁漫下载
  void addJmDownload(JmComicInfo comic, List<int> downloadEps) {
    _enqueueDownload(JmDownloadingItem(
        comic, downloadEps, _onFinish, _onError, _saveInfo, "jm${comic.id}"));
  }

  ///添加Hitomi下载
  void addHitomiDownload(HitomiComic comic, String cover, String link) {
    final id = "hitomi${comic.id}";
    _enqueueDownload(HitomiDownloadingItem(
        comic, cover, link, _onFinish, _onError, _saveInfo, id));
  }

  ///添加绅士漫画下载
  void addHtDownload(HtComicInfo comic) {
    final id = "Ht${comic.id}";
    _enqueueDownload(
        DownloadingHtComic(comic, _onFinish, _onError, _saveInfo, id));
  }

  void addNhentaiDownload(NhentaiComic comic) {
    final id = "nhentai${comic.id}";
    _enqueueDownload(
        NhentaiDownloadingItem(comic, _onFinish, _onError, _saveInfo, id));
  }

  void addCustomDownload(ComicInfoData comic, List<int> downloadEps) {
    var id = generateId(comic.sourceKey, comic.comicId);
    _enqueueDownload(CustomDownloadingItem(
        comic, downloadEps, _onFinish, _onError, _saveInfo, id));
  }

  void addFavoriteDownload(FavoriteItem comic) {
    var id = switch (comic.type.key) {
      0 => comic.target,
      1 => getGalleryId(comic.target),
      2 => "jm${comic.target}",
      3 => "hitomi${RegExp(r"\d+(?=\.html)").firstMatch(comic.target)![0]!}",
      4 => "Ht${comic.target}",
      6 => "nhentai${comic.target}",
      _ => generateId(comic.type.comicSource.key, comic.target)
    };
    _enqueueDownload(
        FavoriteDownloading(comic, _onFinish, _onError, _saveInfo, id));
  }
}

DownloadedItem? _getComicFromJson(String id, String json, DateTime time, [String? directory]) {
  DownloadedItem comic;
  try {
    if (id.contains('-')) {
      comic = CustomDownloadedItem.fromJson(jsonDecode(json));
    } else if (id.startsWith("jm")) {
      comic = DownloadedJmComic.fromMap(jsonDecode(json));
    } else if (id.startsWith("hitomi")) {
      comic = DownloadedHitomiComic.fromMap(jsonDecode(json));
    } else if (id.startsWith("nhentai")) {
      comic = NhentaiDownloadedComic.fromJson(jsonDecode(json));
    } else if (id.startsWith("Ht")) {
      comic = DownloadedHtComic.fromJson(jsonDecode(json));
    } else if (id.isNum) {
      comic = DownloadedGallery.fromJson(jsonDecode(json));
    } else {
      comic = DownloadedComic.fromJson(jsonDecode(json));
    }
    comic.time = time;
    comic.directory = directory;
    return comic;
  } catch (e, s) {
    LogManager.addLog(
        LogLevel.error, "IO", "Failed to get a downloaded comic info:\n$e\n$s");
    return null;
  }
}

abstract mixin class _DownloadDb {
  Database? get _db;

  void _createTable() {
    _db!.execute('''
      create table if not exists download (
        id text primary key,
        title text,
        subtitle text,
        time int,
        directory text,
        size int,
        json text
      )
    ''');
  }

  void _addToDb(DownloadedItem item, String directory, [DateTime? time]) {
    _db!.execute('''
      insert or replace into download
      values (?,?,?,?,?,?,?)
    ''', [
      item.id,
      item.name,
      item.subTitle,
      (time ?? DateTime.now()).millisecondsSinceEpoch,
      directory,
      item.comicSize,
      jsonEncode(item.toJson()),
    ]);
  }

  bool isExists(String id) {
    var result = _db!.select('''
      select id from download
      where id = ?
    ''', [id]);
    return result.isNotEmpty;
  }

  void _deleteFromDb(String id) {
    _db!.execute('''
      delete from download
      where id = ?
    ''', [id]);
  }

  DownloadedItem? _getComicWithDb(String id) {
    var result = _db!.select('''
      select * from download
      where id = ?
    ''', [id]);
    if (result.isEmpty) return null;
    var data = result.first;
    return _getComicFromJson(
      data['id'],
      data['json'],
      DateTime.fromMillisecondsSinceEpoch(data['time']),
      data['directory'],
    );
  }

  int get total {
    var result = _db!.select('''
      select count(*) from download
    ''');
    return result.first['count(*)'];
  }

  /// order: time, title, subtitle, size
  List<DownloadedItem> getAll(
      [String order = 'time', String direction = 'desc']) {
    var result = _db!.select('''
      select * from download
      order by $order $direction
    ''');
    var list = <DownloadedItem>[];
    for (var row in result) {
      // 单条记录损坏不能让整个下载页白屏:
      // 解析失败就丢弃该条, 并清理它残留的磁盘目录与数据库条目
      var id = row['id'];
      try {
        var item = _getComicFromJson(
          id as String,
          row['json'] as String,
          DateTime.fromMillisecondsSinceEpoch(row['time'] as int),
          row['directory'] is String ? row['directory'] as String : null,
        );
        if (item != null) {
          list.add(item);
        } else {
          _discardBrokenDownload(id, row['directory']);
        }
      } catch (e) {
        if (id is String) {
          _discardBrokenDownload(id, null);
        }
      }
    }
    return list;
  }

  /// 丢弃一条无法解析的下载记录: 先删磁盘目录, 再删数据库条目
  void _discardBrokenDownload(String id, dynamic directory) {
    if (directory is String && directory.isNotEmpty) {
      try {
        var dir = Directory("${DownloadManager().path}/$directory");
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      } catch (_) {
        // 目录已不存在或无法删除, 忽略
      }
    }
    try {
      _deleteFromDb(id);
    } catch (e) {
      LogManager.addLog(
          LogLevel.error, "IO", "Failed to remove broken download record: $e");
    }
  }

  static final _cache = <String, String>{};

  /// 查 id 对应的下载目录名; 记录已经不在了(比如刚删除、列表还没刷新)返回 null。
  ///
  /// 原来这里直接 `result.first`，删除后列表残影会抛 "Bad state: No element"，
  /// 而且是在 widget 构建里抛，整块区域变错误块。
  String? getDirectoryOrNull(String id) {
    var cached = _cache[id];
    if (cached != null) {
      return cached;
    }
    var result = _db!.select('''
      select directory from download
      where id = ?
    ''', [id]);
    if (result.isEmpty) {
      LogManager.addLogThrottled("download_dir_missing", LogLevel.warning,
          "Download", "下载记录已不存在, 跳过目录查找: id=$id");
      return null;
    }
    var directory = _findAccurateDirectory(result.first['directory'].toString());
    if(_cache.length > 50) {
      _cache.remove(_cache.keys.first);
    }
    _cache[id] = directory;
    return directory;
  }

  /// 旧接口: 记录不存在时返回空串。
  /// 拼出来的路径一定不存在(不会误命中别的目录), 但调用方不能拿它去删目录。
  String getDirectory(String id) => getDirectoryOrNull(id) ?? '';

  String _findAccurateDirectory(String directory) {
    return sanitizeFileName(directory);
  }
}
