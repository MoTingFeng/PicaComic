import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/download_enqueue_store.dart';
import 'package:pica_comic/foundation/history.dart';
import 'package:pica_comic/foundation/read_positions.dart';
import 'package:pica_comic/network/app_dio.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/custom_download_model.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_download_model.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/network/htmanga_network/ht_download_model.dart';
import 'package:pica_comic/network/nhentai_network/download.dart';
import 'package:pica_comic/network/nhentai_network/nhentai_main_network.dart';
import 'package:pica_comic/pages/comic_page.dart';
import 'package:pica_comic/pages/picacg/comic_page.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/tools/extensions.dart';
import 'package:pica_comic/tools/io_tools.dart';
import 'package:pica_comic/foundation/ui_mode.dart';
import 'package:pica_comic/tools/pdf.dart';
import 'package:pica_comic/tools/tags_translation.dart';
import 'package:pica_comic/pages/downloading_page.dart';
import 'package:pica_comic/pages/ehentai/eh_gallery_page.dart';
import 'package:pica_comic/pages/hitomi/hitomi_comic_page.dart';
import 'package:pica_comic/pages/jm/jm_comic_page.dart';
import 'package:pica_comic/pages/nhentai/comic_page.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/eh_network/eh_download_model.dart';
import 'package:pica_comic/network/jm_network/jm_download.dart';
import 'package:pica_comic/network/picacg_network/picacg_download_model.dart';
import 'dart:io';
import 'package:pica_comic/tools/translations.dart';
import 'package:pica_comic/components/components.dart';

import 'htmanga/ht_comic_page.dart';

///已下载条目的源标识: 内置源取 DownloadType 名, 自定义源取真实 sourceKey
String _sourceKeyOf(DownloadedItem item) => item.sourceKey ?? item.type.name;

/// 已下载条目对应的阅读历史键(与历史记录里存的 target 一致), 拿不到返回 null
String? downloadHistoryTarget(DownloadedItem item) {
  switch (item.type) {
    case DownloadType.picacg:
      return (item as DownloadedComic).comicItem.id;
    case DownloadType.ehentai:
      return (item as DownloadedGallery).gallery.link;
    case DownloadType.jm:
      return item.id.startsWith('jm') ? item.id.substring(2) : null;
    case DownloadType.hitomi:
      return (item as DownloadedHitomiComic).comic.id;
    case DownloadType.htmanga:
      return item.id.startsWith('Ht') ? item.id.substring(2) : null;
    case DownloadType.nhentai:
      return item.id.startsWith('nhentai') ? item.id.substring(7) : item.id;
    case DownloadType.other:
      return (item as CustomDownloadedItem).comicId;
    default:
      return null;
  }
}

extension ReadComic on DownloadedItem {
  void read({int? ep}) async {
    final comic = this;
    if (comic.type == DownloadType.picacg) {
      var history =
          await History.findOrCreate((comic as DownloadedComic).comicItem);
      App.globalTo(
        () => ComicReadingPage.picacg(
          comic.id,
          ep ?? history.ep,
          comic.eps,
          comic.name,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.ehentai) {
      var history =
          await History.findOrCreate((comic as DownloadedGallery).gallery);
      App.globalTo(
        () => ComicReadingPage.ehentai(
          (comic).gallery,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.jm) {
      var history =
          await History.findOrCreate((comic as DownloadedJmComic).comic);
      App.globalTo(
        () => ComicReadingPage.jmComic(
          comic.comic,
          ep ?? history.ep,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.hitomi) {
      var history =
          await History.findOrCreate((comic as DownloadedHitomiComic).comic);
      App.globalTo(
        () => ComicReadingPage.hitomi(
          comic.comic,
          comic.link,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.htmanga) {
      var history =
          await History.findOrCreate((comic as DownloadedHtComic).comic);
      App.globalTo(
        () => ComicReadingPage.htmanga(
          comic.comic.id,
          comic.comic.title,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.nhentai) {
      var nc = NhentaiComic(
          comic.id.replaceFirst("nhentai", ""),
          comic.name,
          comic.subTitle,
          (comic as NhentaiDownloadedComic).cover,
          {},
          false,
          [],
          [],
          "");
      var history = await History.findOrCreate(nc);
      App.globalTo(
        () => ComicReadingPage.nhentai(
          comic.id.replaceFirst("nhentai", ""),
          comic.title,
          initialPage: ep == null ? history.page : 0,
        ),
      );
    } else if (comic.type == DownloadType.other) {
      comic as CustomDownloadedItem;
      var data = ComicInfoData(
        name,
        subTitle,
        comic.cover,
        null,
        {},
        null,
        null,
        null,
        0,
        null,
        comic.sourceKey,
        comic.id.replaceFirst("${comic.sourceKey}-", ""),
      );
      var history = await History.findOrCreate(data);
      App.globalTo(
        () => ComicReadingPage(
          CustomReadingData(
            data.target,
            data.title,
            ComicSource.find(comic.sourceKey),
            comic.chapters,
          ),
          ep == null ? history.page : 0,
          ep ?? history.ep,
        ),
      );
    }
  }
}

class DownloadPageLogic extends StateController {
  ///是否正在加载
  bool loading = true;

  ///是否处于选择状态
  bool selecting = false;

  ///已选择的数量
  int selectedNum = 0;

  ///已选择的漫画
  var selected = <bool>[];

  ///已下载的漫画
  var comics = <DownloadedItem>[];

  var baseComics = <DownloadedItem>[];

  bool searchMode = false;

  bool searchInit = false;

  String keyword = "";
  String keyword_ = "";

  ///源筛选: 空字符串表示「全部」, 否则为源 key (内置源如 picacg/jm, 自定义源为 sourceKey)
  String sourceFilter = "";
  String sourceFilter_ = "";

  ///列表内容被整体替换(重新加载/删除条目)后置位, 让下一次 find() 重算而不是走缓存
  bool filterDirty = true;

  void change() {
    loading = !loading;
    try {
      update();
    } catch (e) {
      //忽视
    }
  }

  void find() {
    if (!filterDirty &&
        keyword == keyword_ &&
        sourceFilter == sourceFilter_) {
      return;
    }
    filterDirty = false;
    keyword_ = keyword;
    sourceFilter_ = sourceFilter;
    comics.clear();
    // 源筛选与关键字搜索叠加生效: 选中某个源后, 列表只留该源的条目,
    // 全选/全选已看过/删除/导出都基于 comics, 因此自然只作用于当前源
    for (var element in baseComics) {
      if (sourceFilter.isNotEmpty && _sourceKeyOf(element) != sourceFilter) {
        continue;
      }
      if (keyword != "" &&
          !element.name.toLowerCase().contains(keyword) &&
          !element.subTitle.toLowerCase().contains(keyword)) {
        continue;
      }
      comics.add(element);
    }
    resetSelected(comics.length);
  }

  @override
  void refresh() {
    searchMode = false;
    selecting = false;
    selectedNum = 0;
    selected.clear();
    comics.clear();
    change();
  }

  void resetSelected(int length) {
    selected = List.generate(length, (index) => false);
    selectedNum = 0;
  }
}

class DownloadPage extends StatelessWidget {
  const DownloadPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return StateBuilder<DownloadPageLogic>(
        init: DownloadPageLogic(),
        builder: (logic) {
          if (logic.loading) {
            Future.wait([
              getComics(logic),
              Future.delayed(const Duration(milliseconds: 300))
            ]).then((v) {
              logic.resetSelected(logic.comics.length);
              logic.change();
            });
            return const Scaffold(
              body: Center(
                child: CircularProgressIndicator(),
              ),
            );
          } else {
            return Scaffold(
              floatingActionButton: buildFAB(context, logic),
              body: SmoothCustomScrollView(
                slivers: [
                  buildAppbar(context, logic),
                  ...buildComics(context, logic)
                ],
              ),
            );
          }
        });
  }

  List<Widget> buildComics(BuildContext context, DownloadPageLogic logic) {
    logic.find();
    // comics 已经是「当前源筛选 + 关键字」过滤后的结果, 直接整块铺网格;
    // 全选/全选已看过/删除/导出都基于 comics, 天然只作用于当前选中的源
    var history = buildEnqueueHistory(context, logic);
    return [
      if (history != null) history,
      buildGrid(context, logic, 0, logic.comics.length)
    ];
  }

  /// 上次批量入队的入口: 面板关掉/App 重启之后, 仍能回看结果并逐批重试失败项。
  ///
  /// - 面板状态在内存里: 「查看」重新打开同一个面板(每本状态 + 逐话页数都在)
  /// - 失败项按批落盘并保留最近若干批: 老记录不会被新一批覆盖, 可以逐条重试
  Widget? buildEnqueueHistory(
      BuildContext context, DownloadPageLogic logic) {
    var store = DownloadEnqueueStore.instance;
    var batch = store.lastBatch;
    if (batch == null && store.failureBatches.isEmpty) {
      return null;
    }
    var scheme = Theme.of(context).colorScheme;
    var rows = store.historyRows;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (batch != null) _buildLatestEnqueueRow(context, logic, batch),
                for (var failure in rows)
                  _buildEnqueueHistoryRow(context, logic, failure),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 常驻入口点开的内容: 最近一次入队 + 最近几条失败历史。
  ///
  /// 顶部横幅只在有记录时出现, 所以另给一个 appbar 入口(有失败项时带角标),
  /// 免得用户"找不到那个按钮"。
  void showEnqueueHistory(BuildContext context, DownloadPageLogic logic) {
    var store = DownloadEnqueueStore.instance;
    var batch = store.lastBatch;
    var rows = store.historyRows;
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text("批量入队记录".tl),
        contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (batch != null)
                _buildLatestEnqueueRow(context, logic, batch,
                    beforeAction: () => Navigator.of(dialogContext).pop()),
              for (var failure in rows)
                _buildEnqueueHistoryRow(context, logic, failure,
                    beforeAction: () => Navigator.of(dialogContext).pop()),
              if (batch == null && rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  child: Text(
                    "还没有批量入队记录。在漫画列表里多选 → 下载 之后，这里会保留每批的结果和失败项（失败项重启后也还在，可以逐条重试）。".tl,
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.outline),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text("关闭".tl),
          ),
        ],
      ),
    );
  }

  /// 顶部一行: 最近一次入队(内存里的会话)的汇总
  Widget _buildLatestEnqueueRow(
      BuildContext context, DownloadPageLogic logic, DownloadEnqueueBatch batch,
      {void Function()? beforeAction}) {
    var scheme = Theme.of(context).colorScheme;
    var failed = batch.count(DownloadEnqueueResult.failed);
    var text = "上次入队：入队 @a · 跳过 @b · 失败 @c".tlParams({
      "a": "${batch.count(DownloadEnqueueResult.queued)}",
      "b": "${batch.count(DownloadEnqueueResult.skipped)}",
      "c": "$failed",
    });
    return Row(
      children: [
        Icon(Icons.playlist_add_check_circle_outlined,
            size: 18, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              style: TextStyle(fontSize: 12, color: scheme.outline)),
        ),
        TextButton(
            onPressed: () {
              beforeAction?.call();
              openLastBatchPanel();
            },
            child: Text("查看".tl)),
        if (failed > 0)
          TextButton(
            onPressed: () async {
              beforeAction?.call();
              await retryPendingEnqueueFailures();
              logic.update();
            },
            child: Text("重试失败项 (@a)".tlParams({"a": "$failed"})),
          ),
      ],
    );
  }

  /// 历史行: 某一批失败记录 + 单独重试(重试成功后这条会被新结果替换)
  Widget _buildEnqueueHistoryRow(BuildContext context,
      DownloadPageLogic logic, EnqueueFailureBatch failure,
      {void Function()? beforeAction}) {
    var scheme = Theme.of(context).colorScheme;
    var time = DateTime.fromMillisecondsSinceEpoch(failure.at);
    String two(int v) => v.toString().padLeft(2, "0");
    var when =
        "${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}";
    var firstTitle = failure.items.first.request.title.replaceAll("\n", "");
    return Row(
      children: [
        Icon(Icons.history, size: 16, color: scheme.outline),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            "@t · 失败 @c 本 · @n".tlParams({
              "t": when,
              "c": "${failure.count}",
              "n": firstTitle,
            }),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: scheme.outline),
          ),
        ),
        TextButton(
          onPressed: () async {
            beforeAction?.call();
            await retryEnqueueFailures(failure);
            logic.update();
          },
          child: Text("重试".tl),
        ),
      ],
    );
  }

  Widget buildGrid(
      BuildContext context, DownloadPageLogic logic, int start, int count) {
    return SliverGrid(
      delegate: SliverChildBuilderDelegate(childCount: count,
          (context, index) {
        return buildItem(context, logic, start + index);
      }),
      gridDelegate: SliverGridDelegateWithComics(),
    );
  }

  /// 源筛选下拉: 「全部」+ 每个有已下载条目的源, 选完之后列表只剩该源的条目
  Widget _buildSourceFilter(BuildContext context, DownloadPageLogic logic) {
    var counts = <String, int>{};
    for (var comic in logic.baseComics) {
      var key = _sourceKeyOf(comic);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    var keys = counts.keys.toList()
      ..sort((a, b) {
        var rank = _groupRank(a).compareTo(_groupRank(b));
        return rank != 0 ? rank : _groupName(a).compareTo(_groupName(b));
      });
    // 只有一个源时筛选没有意义, 不占位置
    if (keys.length < 2) {
      return const SizedBox.shrink();
    }
    Widget entry(String key, String title, int count) {
      var current = key == logic.sourceFilter;
      return Row(
        children: [
          SizedBox(
            width: 24,
            child: current ? const Icon(Icons.check, size: 18) : null,
          ),
          Expanded(
              child: Text(title, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 12),
          Text("$count",
              style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context).colorScheme.outline)),
        ],
      );
    }

    return PopupMenuButton<String>(
      tooltip: "筛选漫画源".tl,
      position: PopupMenuPosition.under,
      onSelected: (key) {
        logic.sourceFilter = key;
        appdata.settings[90] = key;
        appdata.updateSettings();
        // 切换源后重算 comics, 选中状态随 resetSelected 一起清空,
        // 不会出现「在 A 源勾选、切到 B 源后误删 A 源条目」
        logic.filterDirty = true;
        logic.find();
        logic.update();
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: "",
          child: entry("", "全部".tl, logic.baseComics.length),
        ),
        for (var key in keys)
          PopupMenuItem(
            value: key,
            child: entry(key, _groupName(key), counts[key] ?? 0),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Icon(
          logic.sourceFilter.isEmpty
              ? Icons.filter_alt_outlined
              : Icons.filter_alt,
          color: logic.sourceFilter.isEmpty
              ? null
              : Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  /// 内置源的固定分组顺序; 自定义源排在其后, 组间按显示名排序
  static const _builtinGroupOrder = [
    "picacg",
    "ehentai",
    "jm",
    "hitomi",
    "htmanga",
    "nhentai"
  ];

  /// 源在下拉里的显示名
  String _groupName(String key) {
    var name = ComicSource.find(key)?.name;
    if (name != null && name.isNotEmpty) {
      return name;
    }
    switch (key) {
      case "jm":
        return "禁漫天堂";
      case "htmanga":
        return "绅士漫画";
      default:
        return key;
    }
  }

  /// 组的先后顺序: 内置源固定序, 自定义源排后面按名称
  int _groupRank(String key) {
    var i = _builtinGroupOrder.indexOf(key);
    return i == -1 ? _builtinGroupOrder.length : i;
  }

  /// 把同源条目聚到一起, 组内保持原有排序
  List<DownloadedItem> _applyGrouping(List<DownloadedItem> comics) {
    var buckets = <String, List<DownloadedItem>>{};
    for (var comic in comics) {
      buckets.putIfAbsent(_sourceKeyOf(comic), () => []).add(comic);
    }
    var keys = buckets.keys.toList()
      ..sort((a, b) {
        var rank = _groupRank(a).compareTo(_groupRank(b));
        return rank != 0 ? rank : _groupName(a).compareTo(_groupName(b));
      });
    return [for (var key in keys) ...buckets[key]!];
  }

  Future<void> getComics(DownloadPageLogic logic) async {
    // 批量入队的失败记录落盘在本地: 重启 App 后下载页也要有入口能回看/重试
    await DownloadEnqueueStore.instance.load();
    var order = '', direction = 'desc';
    switch (appdata.settings[26][0]) {
      case "0":
        order = 'time';
      case "1":
        order = 'title';
      case "2":
        order = 'subtitle';
      case "3":
        order = 'size';
      default:
        throw UnimplementedError();
    }
    if (appdata.settings[26][1] == "1") {
      direction = 'asc';
    }
    logic.comics = DownloadManager().getAll(order, direction);
    // 同源条目始终聚在一起(组内保持上面的排序), 但不再插入分组标题,
    // 由顶部的源筛选下拉决定当前显示哪个源
    logic.comics = _applyGrouping(logic.comics);
    logic.baseComics = logic.comics.toList();
    // 90 号槽位存的是当前筛选的源 key; 旧版本把它当过布尔开关("0"/"1"),
    // 这两个值不是合法源 key, 一律视为「全部」
    var saved = appdata.settings[90];
    logic.sourceFilter = (saved == "0" || saved == "1") ? "" : saved;
    // 记住的源已经被整源删空 / 源被禁用时, 回到「全部」, 避免打开就是空列表
    if (logic.sourceFilter.isNotEmpty &&
        !logic.baseComics
            .any((comic) => _sourceKeyOf(comic) == logic.sourceFilter)) {
      logic.sourceFilter = "";
      appdata.settings[90] = "";
      appdata.updateSettings();
    }
    logic.filterDirty = true;
  }

  Future<void> export(DownloadPageLogic logic) async {
    var comics = <DownloadedItem>[];
    for (int i = 0; i < logic.selected.length; i++) {
      if (logic.selected[i]) {
        comics.add(logic.comics[i]);
      }
    }
    if (comics.isEmpty) {
      return;
    }
    bool res;
    if (comics.length > 1) {
      res = await exportComics(comics);
    } else {
      res = await exportComic(
          comics.first.id, comics.first.name, comics.first.eps);
    }
    App.globalBack();
    if (!res) {
      showToast(message: "导出失败".tl);
    }
  }

  void downloadFont() async {
    bool canceled = false;
    var cancelToken = CancelToken();
    var controller = showLoadingDialog(
      App.globalContext!,
      onCancel: () {
        canceled = true;
        cancelToken.cancel();
      },
      barrierDismissible: false,
      allowCancel: true,
      message: "Downloading",
    );
    var dio = logDio();
    try {
      await dio.download(
        "https://raw.githubusercontent.com/Pacalini/PicaComic/master/fonts/NotoSansSC-Regular.ttf",
        "${App.dataPath}/font.ttf",
        cancelToken: cancelToken,
      );
    } catch (e) {
      showToast(message: "下载失败".tl);
      controller.close();
      return;
    }
    if (!canceled) {
      controller.close();
      showToast(message: "下载完成".tl);
    }
  }

  void exportAsPdf(DownloadedItem? comic, DownloadPageLogic logic) async {
    if (comic == null) {
      for (int i = 0; i < logic.selected.length; i++) {
        if (logic.selected[i]) {
          comic = logic.comics[i];
        }
      }
    }
    if (comic == null) {
      showToast(message: "请选择一个漫画".tl);
      return;
    }
    var file = File("${App.dataPath}/font.ttf");
    if (!App.isWindows && !await file.exists()) {
      showConfirmDialog(App.globalContext!, "缺少字体".tl,
          "需要下载字体文件(10.1MB), 是否继续?".tl, downloadFont);
    } else {
      bool canceled = false;
      var controller = showLoadingDialog(
        App.globalContext!,
        onCancel: () => canceled = true,
        allowCancel: false,
      );
      var fileName = "${comic.name}.pdf";
      fileName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '');
      await createPdfFromComicWithIsolate(
          title: comic.name,
          comicPath: "${downloadManager.path}/${downloadManager.getDirectory(comic.id)}",
          savePath: "${App.cachePath}/$fileName",
          chapters: comic.eps,
          chapterIndexes: comic.downloadedEps);
      if (!canceled) {
        controller.close();
        await exportPdf("${App.cachePath}/$fileName");
      }
    }
  }

  /// 把下载条目还原成写历史记录时用的 target:
  /// 与 ReadComic.read / History.findOrCreate 的键保持一致, 才能点亮
  /// ComicTile 上的阅读位置角标。
  String? _historyTargetOf(DownloadedItem item) =>
      downloadHistoryTarget(item);

  Widget buildItem(BuildContext context, DownloadPageLogic logic, int index) {
    bool selected = logic.selected[index];
    var type = logic.comics[index].type.name;
    if (logic.comics[index].type == DownloadType.other) {
      type = (logic.comics[index] as CustomDownloadedItem).sourceName;
    }
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Container(
        decoration: BoxDecoration(
            color: selected
                ? Theme.of(context).colorScheme.surfaceContainerHighest
                : Colors.transparent,
            borderRadius: const BorderRadius.all(Radius.circular(16))),
        child: DownloadedComicTile(
          name: logic.comics[index].name,
          author: logic.comics[index].subTitle,
          imagePath: downloadManager.getCover(logic.comics[index].id),
          type: type,
          tag: logic.comics[index].tags,
          comicId: _historyTargetOf(logic.comics[index]),
          onTap: () async {
            if (logic.selecting) {
              logic.selected[index] = !logic.selected[index];
              logic.selected[index] ? logic.selectedNum++ : logic.selectedNum--;
              if (logic.selectedNum == 0) {
                logic.selecting = false;
              }
              logic.update();
            } else {
              showInfo(index, logic, context);
            }
          },
          size: () {
            if (logic.comics[index].comicSize != null) {
              return logic.comics[index].comicSize!.toStringAsFixed(2);
            } else {
              return "未知大小".tl;
            }
          }.call(),
          onLongTap: () {
            if (logic.selecting) return;
            showDownloadedComicMenu(context, logic, index);
          },
          onSecondaryTap: (details) {
            showDesktopMenu(App.globalContext!,
                Offset(details.globalPosition.dx, details.globalPosition.dy), [
              DesktopMenuEntry(
                text: "阅读".tl,
                onClick: () {
                  logic.comics[index].read();
                },
              ),
              DesktopMenuEntry(
                text: "删除".tl,
                onClick: () {
                  showConfirmDialog(context, "确认删除".tl, "此操作无法撤销, 是否继续?".tl,
                      () {
                    downloadManager.delete([logic.comics[index].id]);
                    logic.comics.removeAt(index);
                    logic.selected.removeAt(index);
                    logic.update();
                  });
                },
              ),
              DesktopMenuEntry(
                text: "导出".tl,
                onClick: () =>
                    Future.delayed(const Duration(milliseconds: 200), () {
                  Future<void>.delayed(
                    const Duration(milliseconds: 200),
                    () => showDialog(
                      context: App.globalContext!,
                      barrierDismissible: false,
                      barrierColor: Colors.black26,
                      builder: (context) => SimpleDialog(
                        children: [
                          SizedBox(
                            width: 200,
                            height: 200,
                            child: Center(
                              child: SizedBox(
                                width: 50,
                                height: 80,
                                child: Column(
                                  children: [
                                    const SizedBox(
                                      height: 10,
                                    ),
                                    const CircularProgressIndicator(),
                                    const SizedBox(
                                      height: 9,
                                    ),
                                    Text("打包中".tl)
                                  ],
                                ),
                              ),
                            ),
                          )
                        ],
                      ),
                    ),
                  );
                  Future<void>.delayed(const Duration(milliseconds: 500),
                      () async {
                    var res = await exportComic(logic.comics[index].id,
                        logic.comics[index].name, logic.comics[index].eps);
                    App.globalBack();
                    if (res) {
                      //忽视
                    } else {
                      showToast(message: "导出失败".tl);
                    }
                  });
                }),
              ),
              DesktopMenuEntry(
                text: "导出为pdf".tl,
                onClick: () {
                  exportAsPdf(logic.comics[index], logic);
                },
              ),
              DesktopMenuEntry(
                text: "查看漫画详情".tl,
                onClick: () {
                  Future.delayed(const Duration(milliseconds: 300), () {
                    toComicInfoPage(logic.comics[index]);
                  });
                },
              ),
              DesktopMenuEntry(
                text: "复制路径".tl,
                onClick: () {
                  Future.delayed(const Duration(milliseconds: 300), () {
                    var path =
                        "${downloadManager.path}/${downloadManager.getDirectory(logic.comics[index].id)}";
                    Clipboard.setData(ClipboardData(text: path));
                  });
                },
              ),
            ]);
          },
        ),
      ),
    );
  }

  void toComicInfoPage(DownloadedItem comic) => _toComicInfoPage(comic);

  void showInfo(int index, DownloadPageLogic logic, BuildContext context) {
    if (UiMode.m1(context)) {
      showModalBottomSheet(
          context: context,
          builder: (context) {
            return DownloadedComicInfoView(logic.comics[index], logic);
          });
    } else {
      showSideBar(App.globalContext!,
          DownloadedComicInfoView(logic.comics[index], logic),
          useSurfaceTintColor: true);
    }
  }

  Widget buildFAB(BuildContext context, DownloadPageLogic logic) =>
      FloatingActionButton(
        enableFeedback: true,
        onPressed: () {
          if (!logic.selecting) {
            logic.selecting = true;
            logic.update();
          } else {
            if (logic.selectedNum == 0) return;
            showDialog(
                context: context,
                builder: (dialogContext) {
                  return AlertDialog(
                    title: Text("删除".tl),
                    content: Text("要删除已选择的项目吗? 此操作无法撤销".tl),
                    actions: [
                      TextButton(
                          onPressed: () => App.globalBack(),
                          child: Text("取消".tl)),
                      TextButton(
                          onPressed: () async {
                            App.globalBack();
                            var comics = <String>[];
                            for (int i = 0; i < logic.selected.length; i++) {
                              if (logic.selected[i]) {
                                comics.add(logic.comics[i].id);
                              }
                            }
                            await downloadManager.delete(comics);
                            // 从列表本地移除已删除项, 而不是整页 refresh,
                            // 避免刷新导致滚动位置复位
                            logic.comics
                                .removeWhere((c) => comics.contains(c.id));
                            logic.baseComics
                                .removeWhere((c) => comics.contains(c.id));
                            logic.searchMode = false;
                            logic.selecting = false;
                            // 当前筛选的源被删空时回到「全部」, 不留一个空列表
                            if (logic.sourceFilter.isNotEmpty &&
                                !logic.baseComics.any((c) =>
                                    _sourceKeyOf(c) == logic.sourceFilter)) {
                              logic.sourceFilter = "";
                              appdata.settings[90] = "";
                              appdata.updateSettings();
                            }
                            logic.filterDirty = true;
                            logic.find();
                            logic.update();
                          },
                          child: Text("确认".tl)),
                    ],
                  );
                });
          }
        },
        child: logic.selecting
            ? const Icon(Icons.delete_forever_outlined)
            : const Icon(Icons.checklist_outlined),
      );

  Widget buildTitle(BuildContext context, DownloadPageLogic logic) {
    if (logic.searchMode && !logic.selecting) {
      final FocusNode focusNode = FocusNode();
      focusNode.requestFocus();
      bool focus = logic.searchInit;
      logic.searchInit = false;
      return TextField(
        focusNode: focus ? focusNode : null,
        decoration:
        InputDecoration(border: InputBorder.none, hintText: "搜索".tl),
        onChanged: (s) {
          logic.keyword = s.toLowerCase();
          logic.update();
        },
      );
    } else {
      return logic.selecting
          ? Text("已选择 @num 个项目".tlParams({"num": logic.selectedNum.toString()}))
          : Text("已下载".tl);
    }
  }

  Widget buildAppbar(BuildContext context, DownloadPageLogic logic) {
    return SliverAppbar(
      radius: UiMode.m1(context) ? 0 : 16,
      color: logic.selecting
        ? Theme.of(context).colorScheme.primaryContainer
        : null,
      leading: logic.selecting
          ? IconButton(
          onPressed: () {
            logic.selecting = false;
            logic.selectedNum = 0;
            for (int i = 0; i < logic.selected.length; i++) {
              logic.selected[i] = false;
            }
            logic.update();
          },
          icon: const Icon(Icons.close))
          : IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back)),
      title: buildTitle(context, logic),
      actions: buildActions(context, logic),
    );
  }

  List<Widget> buildActions(BuildContext context, DownloadPageLogic logic) {
    return [
      if (!logic.selecting && !logic.searchMode)
        _buildSourceFilter(context, logic),
      if (!logic.selecting && !logic.searchMode)
        Tooltip(
          message: "排序".tl,
          child: IconButton(
            icon: const Icon(Icons.sort),
            onPressed: () async {
              bool changed = false;
              await showDialog(
                  context: context,
                  builder: (context) => SimpleDialog(
                    title: Text("漫画排序模式".tl),
                    children: [
                      SizedBox(
                        width: 400,
                        child: Column(
                          children: [
                            ListTile(
                              title: Text("漫画排序模式".tl),
                              trailing: Select(
                                initialValue:
                                int.parse(appdata.settings[26][0]),
                                onChange: (i) {
                                  appdata.settings[26] = appdata
                                      .settings[26]
                                      .setValueAt(i.toString(), 0);
                                  appdata.updateSettings();
                                  changed = true;
                                },
                                values: ["时间", "漫画名", "作者名", "大小"].tl,
                              ),
                            ),
                            ListTile(
                              title: Text("倒序".tl),
                              trailing: StatefulSwitch(
                                initialValue:
                                appdata.settings[26][1] == "1",
                                onChanged: (b) {
                                  if (b) {
                                    appdata.settings[26] = appdata
                                        .settings[26]
                                        .setValueAt("1", 1);
                                  } else {
                                    appdata.settings[26] = appdata
                                        .settings[26]
                                        .setValueAt("0", 1);
                                  }
                                  appdata.updateSettings();
                                  changed = true;
                                },
                              ),
                            ),
                          ],
                        ),
                      )
                    ],
                  ));
              if (changed) {
                logic.refresh();
              }
            },
          ),
        ),
      if (!logic.selecting && !logic.searchMode)
        Tooltip(
          message: "批量入队记录".tl,
          child: IconButton(
            // 常驻入口: 之前只在有记录时显示一条横幅, 没数据就完全看不到入口
            icon: Badge(
              isLabelVisible:
                  DownloadEnqueueStore.instance.failureBatches.isNotEmpty,
              label: Text(
                  "${DownloadEnqueueStore.instance.failureBatches.fold<int>(0, (sum, batch) => sum + batch.count)}"),
              child: const Icon(Icons.playlist_add_check_circle_outlined),
            ),
            onPressed: () => showEnqueueHistory(context, logic),
          ),
        ),
      if (!logic.selecting && !logic.searchMode)
        Tooltip(
          message: "下载管理器".tl,
          child: IconButton(
            icon: const Icon(Icons.download_for_offline),
            onPressed: () {
              showPopUpWidget(
                App.globalContext!,
                const DownloadingPage(),
              );
            },
          ),
        )
      else if (logic.selecting)
        Tooltip(
          message: "更多".tl,
          child: IconButton(
            icon: const Icon(Icons.more_horiz),
            onPressed: () {
              showMenu(
                  context: context,
                  position: RelativeRect.fromLTRB(
                      MediaQuery.of(context).size.width - 60,
                      50,
                      MediaQuery.of(context).size.width - 60,
                      50),
                  items: [
                    PopupMenuItem(
                      child: Text("全选".tl),
                      onTap: () {
                        for (int i = 0; i < logic.selected.length; i++) {
                          logic.selected[i] = true;
                        }
                        logic.selectedNum = logic.comics.length;
                        logic.update();
                      },
                    ),
                    PopupMenuItem(
                      child: Text("全选已看过".tl),
                      onTap: () {
                        // 判据与封面上的阅读位置角标一致: 本地历史记录里
                        // 有该条目(键由 _historyTargetOf 还原)即视为看过
                        logic.selected = logic.comics.map((comic) {
                          var target = _historyTargetOf(comic);
                          return target != null &&
                              HistoryManager().findSync(target) != null;
                        }).toList();
                        logic.selectedNum =
                            logic.selected.where((e) => e).length;
                        if (logic.selectedNum == 0) {
                          showToast(message: "没有已看过的漫画".tl);
                        }
                        logic.update();
                      },
                    ),
                    PopupMenuItem(
                      child: Text("导出".tl),
                      onTap: () => exportSelectedComic(context, logic),
                    ),
                    PopupMenuItem(
                      child: Text("导出为pdf".tl),
                      onTap: () => exportAsPdf(null, logic),
                    ),
                    PopupMenuItem(
                      child: Text("查看漫画详情".tl),
                      onTap: () => Future.delayed(
                          const Duration(milliseconds: 200), () {
                        if (logic.selectedNum != 1) {
                          showToast(message: "请选择一个漫画".tl);
                        } else {
                          for (int i = 0; i < logic.selected.length; i++) {
                            if (logic.selected[i]) {
                              toComicInfoPage(logic.comics[i]);
                            }
                          }
                        }
                      }),
                    ),
                    PopupMenuItem(
                      child: Text("添加至本地收藏".tl),
                      onTap: () => Future.delayed(
                        const Duration(milliseconds: 200),
                            () => addToLocalFavoriteFolder(
                            App.globalContext!, logic),
                      ),
                    ),
                  ]);
            },
          ),
        ),
      if (!logic.selecting)
        Tooltip(
          message: "搜索".tl,
          child: IconButton(
            icon: const Icon(Icons.search),
            onPressed: () {
              logic.searchMode = !logic.searchMode;
              logic.searchInit = true;
              if (!logic.searchMode) {
                logic.keyword = "";
              }
              logic.update();
            },
          ),
        )
    ];
  }

  void exportSelectedComic(BuildContext context, DownloadPageLogic logic) {
    if (logic.selectedNum == 0) {
      showToast(message: "请选择漫画".tl);
    } else {
      Future<void>.delayed(
        const Duration(milliseconds: 200),
        () => showDialog(
          context: App.globalContext!,
          barrierColor: Colors.black26,
          barrierDismissible: false,
          builder: (context) => const SimpleDialog(
            children: [
              SizedBox(
                width: 200,
                height: 200,
                child: Center(
                  child: SizedBox(
                    width: 50,
                    height: 75,
                    child: Column(
                      children: [
                        SizedBox(
                          height: 10,
                        ),
                        CircularProgressIndicator(),
                        SizedBox(
                          height: 9,
                        ),
                        Text("打包中")
                      ],
                    ),
                  ),
                ),
              )
            ],
          ),
        ),
      );
      Future<void>.delayed(
          const Duration(milliseconds: 500), () => export(logic));
    }
  }

  void addToLocalFavoriteFolder(BuildContext context, DownloadPageLogic logic) {
    String? folder;
    showDialog(
        context: App.globalContext!,
        builder: (context) => SimpleDialog(
              title: const Text("复制到..."),
              children: [
                SizedBox(
                  width: 400,
                  height: 132,
                  child: Column(
                    children: [
                      ListTile(
                        title: Text("收藏夹".tl),
                        trailing: Select(
                          width: 156,
                          values: LocalFavoritesManager().folderNames,
                          initialValue: null,
                          onChange: (i) =>
                              folder = LocalFavoritesManager().folderNames[i],
                        ),
                      ),
                      const Spacer(),
                      Center(
                        child: FilledButton(
                          child: Text("确认".tl),
                          onPressed: () {
                            if (folder == null) {
                              return;
                            }
                            for (int i = 0; i < logic.selected.length; i++) {
                              if (logic.selected[i]) {
                                var comic = logic.comics[i];
                                LocalFavoritesManager().addComic(
                                    folder!,
                                    switch (comic.type) {
                                      DownloadType.picacg =>
                                        FavoriteItem.fromPicacg(
                                            (comic as DownloadedComic)
                                                .comicItem
                                                .toBrief()),
                                      DownloadType.ehentai =>
                                        FavoriteItem.fromEhentai(
                                            (comic as DownloadedGallery)
                                                .gallery
                                                .toBrief()),
                                      DownloadType.jm =>
                                        FavoriteItem.fromJmComic(
                                            (comic as DownloadedJmComic)
                                                .comic
                                                .toBrief()),
                                      DownloadType.nhentai => FavoriteItem
                                          .fromNhentai(NhentaiComicBrief(
                                              comic.name,
                                              (comic as NhentaiDownloadedComic)
                                                  .cover,
                                              comic.id,
                                              "",
                                              const [])),
                                      DownloadType.hitomi =>
                                        FavoriteItem.fromHitomi((comic
                                                as DownloadedHitomiComic)
                                            .comic
                                            .toBrief(comic.link, comic.cover)),
                                      DownloadType.htmanga =>
                                        FavoriteItem.fromHtcomic(
                                            (comic as DownloadedHtComic)
                                                .comic
                                                .toBrief()),
                                      DownloadType.other => () {
                                          var c =
                                              (comic as CustomDownloadedItem);
                                          return FavoriteItem.custom(
                                              CustomComic(
                                                  c.name,
                                                  c.subTitle,
                                                  c.cover,
                                                  c.comicId,
                                                  c.tags,
                                                  "",
                                                  c.sourceKey));
                                        }(),
                                      DownloadType.favorite =>
                                        throw UnimplementedError(),
                                    });
                              }
                            }
                            App.globalBack();
                          },
                        ),
                      ),
                      const SizedBox(
                        height: 16,
                      ),
                    ],
                  ),
                )
              ],
            ));
  }
}

class DownloadedComicInfoView extends StatefulWidget {
  const DownloadedComicInfoView(this.item, this.logic, {Key? key})
      : super(key: key);
  final DownloadedItem item;
  final DownloadPageLogic logic;

  @override
  State<DownloadedComicInfoView> createState() =>
      _DownloadedComicInfoViewState();
}

class _DownloadedComicInfoViewState extends State<DownloadedComicInfoView> {
  String name = "";
  List<String> eps = [];
  List<int> downloadedEps = [];
  late final comic = widget.item;

  /// 这个作品的历史(上次读到哪一话哪一页)
  History? history;

  /// 每一话各自停在第几页
  Map<int, int> epPages = const {};

  /// 每一话的总页数(只有已下载的话能直接数出来)
  Map<int, int> epTotals = {};

  bool _totalsLoading = false;

  bool _totalsLoaded = false;

  void loadProgress() {
    var target = downloadHistoryTarget(comic);
    if (target == null) return;
    history = HistoryManager().findSync(target);
    epPages = ReadPositionStore.instance.pagesOf(target);
  }

  /// 数一下每个已下载章节有几页, 好显示「3/12」这种进度
  void loadEpTotals() {
    if (_totalsLoaded || _totalsLoading) return;
    _totalsLoading = true;
    var id = comic.id;
    var eps = List<int>.from(downloadedEps);
    Future(() async {
      var result = <int, int>{};
      for (final i in eps) {
        try {
          var length = await DownloadManager().getEpLength(id, i + 1);
          if (length > 0) result[i + 1] = length;
        } catch (_) {
          // 目录不存在等情况下跳过, 只是不显示总页数
        }
      }
      if (!mounted) return;
      setState(() {
        epTotals = result;
        _totalsLoading = false;
        _totalsLoaded = true;
      });
    });
  }

  /// 章节格子上的进度文案: 「看到 3/12」「上次读到 3/12」「共 12 页」
  String? epProgressLabel(int index) {
    var ep = index + 1;
    var isLast = history?.ep == ep;
    var page = epPages[ep] ?? (isLast ? history?.page : null);
    var total = epTotals[ep] ?? (isLast ? history?.maxPage : null);
    if (total != null && total <= 0) total = null;
    if (page == null || page <= 0) {
      return total == null ? null : "共 $total 页".tl;
    }
    var progress = total == null ? "第 $page 页" : "$page/$total";
    return isLast ? "上次读到 $progress".tl : "看到 $progress".tl;
  }

  /// 「阅读」按钮上的文案: 没读过就是开始阅读, 读过就写明续到哪
  String readLabel() {
    var h = history;
    if (h == null || h.ep <= 0) return "开始阅读".tl;
    var ep = h.ep;
    var epName = ep <= eps.length ? eps[ep - 1] : "$ep";
    var page = epPages[ep] ?? h.page;
    if (page <= 0) return "继续阅读 · $epName".tl;
    return "继续阅读 · $epName · 第 $page 页".tl;
  }

  deleteEpisode(int i) {
    showConfirmDialog(context, "确认删除".tl, "要删除这个章节吗".tl, () async {
      var message = await DownloadManager().deleteEpisode(comic, i);
      if (message == null) {
        _totalsLoaded = false;
        epTotals = {};
        setState(() {});
      } else {
        showToast(message: message);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    getInfo();
    loadProgress();
    loadEpTotals();
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 16, 0, 16),
            child: Text(
              name,
              style: const TextStyle(fontSize: 22),
            ),
          ),
          Expanded(
            child: GridView.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 300,
                childAspectRatio: 4,
              ),
              itemBuilder: (BuildContext context, int i) {
                return Padding(
                  padding: const EdgeInsets.all(4),
                  child: InkWell(
                    borderRadius: const BorderRadius.all(Radius.circular(16)),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius:
                            const BorderRadius.all(Radius.circular(16)),
                        color: downloadedEps.contains(i)
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 16,
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  eps[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (epProgressLabel(i) != null)
                                  Text(
                                    epProgressLabel(i)!,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(
                            width: 4,
                          ),
                          if (downloadedEps.contains(i))
                            const Icon(Icons.download_done),
                          const SizedBox(
                            width: 16,
                          ),
                        ],
                      ),
                    ),
                    onTap: () => readSpecifiedEps(i),
                    onLongPress: () {
                      deleteEpisode(i);
                    },
                    onSecondaryTapDown: (details) {
                      deleteEpisode(i);
                    },
                  ),
                );
              },
              itemCount: eps.length,
            ),
          ),
          SizedBox(
              height: 50,
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                        onPressed: () {
                          App.globalBack();
                          _toComicInfoPage(widget.item);
                        },
                        child: Text("查看详情".tl)),
                  ),
                  const SizedBox(
                    width: 16,
                  ),
                  Expanded(
                    child: FilledButton(
                        onPressed: () => read(), child: Text(readLabel())),
                  ),
                ],
              )),
          SizedBox(
            height: MediaQuery.of(context).padding.bottom,
          )
        ],
      ),
    );
  }

  void getInfo() {
    name = comic.name;
    eps = comic.eps;
    downloadedEps = comic.downloadedEps;
  }

  void read() {
    comic.read();
  }

  void readSpecifiedEps(int i) {
    comic.read(ep: i + 1);
  }
}

/// 下载页长按已下载漫画时的菜单。
///
/// 「继续下载」只补缺失或失败的章节(已下好的不动);
/// 「重新下载」会先删掉已有内容再整本重下。
void showDownloadedComicMenu(
    BuildContext context, DownloadPageLogic logic, int index) {
  var item = logic.comics[index];
  final key = item.sourceKey;
  final target = item.reDownloadTarget;
  var canDownload = key != null && target != null;

  showModalBottomSheet(
    context: App.globalContext!,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              item.name.replaceAll("\n", ""),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.chrome_reader_mode),
            title: Text("阅读".tl),
            onTap: () {
              sheetContext.pop();
              item.read();
            },
          ),
          if (canDownload)
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: Text("继续下载".tl),
              subtitle: Text("只补下缺失或失败的章节".tl),
              onTap: () {
                Navigator.of(sheetContext).pop();
                downloadComicDirectly(
                  sourceKey: key,
                  target: target,
                  title: item.name,
                  selectChapter: false,
                );
              },
            ),
          if (canDownload)
            ListTile(
              leading: const Icon(Icons.refresh),
              title: Text("重新下载".tl),
              subtitle: Text("清空已下载内容后整本重下".tl),
              onTap: () {
                Navigator.of(sheetContext).pop();
                showConfirmDialog(
                  App.globalContext!,
                  "确认重新下载".tl,
                  "会先删除已下载的内容, 再重新下载整本。是否继续?".tl,
                  () async {
                    await DownloadManager().delete([item.id]);
                    logic.comics.removeAt(index);
                    logic.selected.removeAt(index);
                    logic.update();
                    await downloadComicDirectly(
                      sourceKey: key,
                      target: target,
                      title: item.name,
                      selectChapter: false,
                    );
                  },
                );
              },
            ),
          ListTile(
            leading: const Icon(Icons.delete_outline),
            title: Text("删除".tl),
            onTap: () {
              sheetContext.pop();
              showConfirmDialog(
                App.globalContext!,
                "确认删除".tl,
                "此操作无法撤销, 是否继续?".tl,
                () {
                  DownloadManager().delete([item.id]);
                  logic.comics.removeAt(index);
                  logic.selected.removeAt(index);
                  logic.update();
                },
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.checklist),
            title: Text("多选".tl),
            onTap: () {
              sheetContext.pop();
              logic.selected[index] = true;
              logic.selectedNum++;
              logic.selecting = true;
              logic.update();
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class DownloadedComicTile extends ComicTile {
  final String size;
  /// 封面文件; null 表示下载记录/封面文件已不在(例如刚被删除), 显示占位图
  final File? imagePath;
  final String author;
  final String name;
  final String type;
  final List<String> tag;
  final String? comicId;
  final void Function() onTap;
  final void Function() onLongTap;
  final void Function(TapDownDetails details) onSecondaryTap;

  @override
  List<String>? get tags => tag.map((e) =>
    App.locale.languageCode == "zh"
        ? e.translateTagsToCN
        : e
  ).toList();

  @override
  String get description => "${size}MB";

  @override
  Widget get image => imagePath == null
      ? const Center(child: Icon(Icons.image_not_supported_outlined))
      : Image.file(
          imagePath!,
          fit: BoxFit.cover,
          height: double.infinity,
          // 构建之后文件可能被删掉(删除下载), 这里兜底成占位图,
          // 否则 FileImage 会抛 PathNotFoundException
          errorBuilder: (_, __, ___) =>
              const Center(child: Icon(Icons.image_not_supported_outlined)),
        );

  @override
  void onTap_() => onTap();

  @override
  String get subTitle => author;

  @override
  String get title => name;

  @override
  void onLongTap_() => onLongTap();

  @override
  void onSecondaryTap_(details) => onSecondaryTap(details);

  @override
  String? get badge => type;

  /// 历史记录的键(各源写入 history 时的 target); null 表示无法还原
  @override
  String? get comicID => comicId;

  const DownloadedComicTile(
      {required this.size,
      required this.imagePath,
      required this.author,
      required this.name,
      this.comicId,
      required this.onTap,
      required this.onLongTap,
      required this.onSecondaryTap,
      required this.type,
      required this.tag,
      super.key});
}

void _toComicInfoPage(DownloadedItem comic) {
  var context = App.mainNavigatorKey!.currentContext!;
  if (comic is DownloadedComic) {
    context.to(() => PicacgComicPage((comic).comicItem.id, null));
  } else if (comic is DownloadedGallery) {
    context.to(() => EhGalleryPage((comic).gallery.toBrief()));
  } else if (comic is DownloadedJmComic) {
    context.to(() => JmComicPage((comic).comic.id));
  } else if (comic is DownloadedHitomiComic) {
    context.to(() => HitomiComicPage(comic.toBrief()));
  } else if (comic is DownloadedHtComic) {
    context.to(() => HtComicPage(comic.id.replaceFirst('Ht', '')));
  } else if (comic is NhentaiDownloadedComic) {
    context.to(() => NhentaiComicPage(comic.id.replaceFirst("nhentai", "")));
  } else if (comic is CustomDownloadedItem) {
    context.to(() => ComicPage(sourceKey: comic.sourceKey, id: comic.comicId));
  }
}
