part of 'components.dart';

class ComicsPageLogic<T extends BaseComic> extends StateController {
  bool loading = true;

  ///用于正常模式下的漫画数据储存
  List<T>? comics;

  ///用于分页模式下的漫画数据储存
  Map<int, List<T>>? dividedComics;

  ///错误信息, null表示没有错误
  String? message;

  /// 最大页数, 为null表示不知道或者无穷
  int? maxPage;

  ///当前的页面序号
  int current = 1;

  ///是否正在获取数据， 用于在顺序浏览模式下， 避免同时进行多个网络请求
  bool loadingData = false;

  bool showFloatingButton = true;

  /// 是否处于多选模式
  bool selecting = false;

  /// 多选模式下已选中的漫画 id(可跨页积累)
  final Set<String> selectedIds = {};

  /// 已选漫画的详情: 翻到其它页后当前页已经没有它,
  /// 待下载列表和批量下载仍需要标题等信息
  final Map<String, T> selectedComics = {};

  /// 进入多选模式; 传入 id 时把当前长按的那一项直接选中
  void enterSelectionMode([String? id]) {
    selecting = true;
    selectedIds.clear();
    selectedComics.clear();
    if (id != null) {
      selectedIds.add(id);
    }
    update();
  }

  void exitSelectionMode() {
    selecting = false;
    selectedIds.clear();
    selectedComics.clear();
    update();
  }

  void toggleSelect(String id) {
    if (selectedIds.remove(id)) {
      selectedComics.remove(id);
    } else {
      selectedIds.add(id);
    }
    update();
  }

  /// 点击当前页的一张卡片: 选中时顺带落下详情, 取消时一并清掉
  void toggleSelectComic(T comic) {
    if (selectedIds.remove(comic.id)) {
      selectedComics.remove(comic.id);
    } else {
      selectedIds.add(comic.id);
      selectedComics[comic.id] = comic;
    }
    update();
  }

  /// 补全当前页里已选条目的详情(长按多选时只传了 id, 由第一次重建补上)
  void rememberSelected(T comic) {
    if (selectedIds.contains(comic.id)) {
      selectedComics.putIfAbsent(comic.id, () => comic);
    }
  }

  /// 把当前页的漫画加入已选, 不清掉其它页已选的
  void selectPage(Iterable<T> comics) {
    for (final comic in comics) {
      selectedIds.add(comic.id);
      selectedComics[comic.id] = comic;
    }
    update();
  }

  /// 只取消当前页已选的漫画, 其它页已选的保留
  void unselectPage(Iterable<T> comics) {
    for (final comic in comics) {
      selectedIds.remove(comic.id);
      selectedComics.remove(comic.id);
    }
    update();
  }

  /// 从待下载列表里移除一条
  void removeSelection(String id) {
    selectedIds.remove(id);
    selectedComics.remove(id);
    update();
  }

  T? _findLoadedComic(String id) {
    if (dividedComics != null) {
      for (final list in dividedComics!.values) {
        for (final comic in list) {
          if (comic.id == id) return comic;
        }
      }
    }
    if (comics != null) {
      for (final comic in comics!) {
        if (comic.id == id) return comic;
      }
    }
    return null;
  }

  /// 当前跨页已选的漫画(按选中顺序), 详情缺失时扫已加载过的页补
  List<T> get selectedComicList {
    final result = <T>[];
    for (final id in selectedIds) {
      final comic = selectedComics[id] ?? _findLoadedComic(id);
      if (comic != null) result.add(comic);
    }
    return result;
  }

  void selectAll(Iterable<String> ids) {
    selectedIds
      ..clear()
      ..addAll(ids);
    selectedComics.removeWhere((key, _) => !selectedIds.contains(key));
    update();
  }

  void clearSelection() {
    selectedIds.clear();
    selectedComics.clear();
    update();
  }

  void get(Future<Res<List<T>>> Function(int) getComics) async {
    if (loadingData) return;
    loadingData = true;
    Future.microtask(() => update());
    if (comics == null) {
      var res = await getComics(1);
      if (res.error) {
        message = res.errorMessage;
      } else {
        comics = res.data;
        dividedComics = {};
        dividedComics![1] = res.data;
        if (res.subData is int) {
          maxPage = res.subData;
        }
        if (res.data.isEmpty) {
          maxPage = 1;
        }
      }
      loading = false;
      loadingData = false;
      update();
    } else {
      var res = await getComics(current);
      if (res.error) {
        message = res.errorMessage;
      } else {
        dividedComics![current] = res.data;
      }
      loading = false;
      loadingData = false;
      update();
    }
  }

  int _emptyPageCount = 0;

  void loadNextPage(Future<Res<List<T>>> Function(int) getComics) async {
    if (maxPage != null && current >= maxPage!) return;
    if (loadingData) return;
    loadingData = true;
    Future.microtask(() => update());
    var res = await getComics(current + 1);
    if (res.error) {
      showToast(message: res.errorMessage!);
    } else {
      if (res.subData is int) {
        maxPage = res.subData;
      }
      if (res.data.isEmpty) {
        _emptyPageCount++;
        if (_emptyPageCount > 3 && maxPage == null) {
          // 某些漫画源不会返回总页数, 而app的网络代码会根据用户设置进行屏蔽操作
          // 空页面既可能是因为没有更多页面, 也可能是因为被屏蔽了
          // 如果连续3次加载空页面, 则认为已经加载完毕
          maxPage = current;
        }
        // 等待一会儿再加载, 避免因为某些错误导致无限加载
        await Future.delayed(const Duration(seconds: 1));
      } else {
        _emptyPageCount = 0;
        comics!.addAll(res.data);
      }
    }
    current++;
    loadingData = false;
    update();
  }

  /// 顺序模式(累加列表)下补齐加载到第 [target] 页, 用于跳回上次浏览的位置。
  ///
  /// 返回是否补齐成功; 某页请求失败或返回空都会停下并返回 false。
  Future<bool> loadTo(
      Future<Res<List<T>>> Function(int) getComics, int target,
      {void Function(int loaded, int target)? onProgress}) async {
    var list = comics;
    if (list == null) return false;
    // 占用加载锁: 补齐期间滚动到底不再触发 loadNextPage, 避免同一页被请求两次
    if (loadingData) return false;
    loadingData = true;
    try {
      if (maxPage != null && target > maxPage!) target = maxPage!;
      while (current < target) {
        onProgress?.call(current, target);
        var res = await getComics(current + 1);
        if (res.error) {
          showToast(message: res.errorMessage!);
          return false;
        }
        if (res.subData is int) {
          maxPage = res.subData as int;
        }
        if (res.data.isEmpty) {
          // 该页为空(到底或被屏蔽): 不再往后补
          maxPage ??= current;
          update();
          return false;
        }
        dividedComics ??= {};
        dividedComics![current + 1] = res.data;
        list.addAll(res.data);
        current++;
        update();
      }
      onProgress?.call(current, target);
      return true;
    } finally {
      loadingData = false;
    }
  }

  /// 分页模式下直接跳到第 [page] 页(只需一次请求)
  Future<bool> jumpTo(
      Future<Res<List<T>>> Function(int) getComics, int page) async {
    if (maxPage != null && page > maxPage!) page = maxPage!;
    if (page < 1) page = 1;
    dividedComics ??= {};
    var res = await getComics(page);
    if (res.error) {
      showToast(message: res.errorMessage!);
      return false;
    }
    if (res.subData is int) {
      maxPage = res.subData as int;
    }
    dividedComics![page] = res.data;
    current = page;
    loading = false;
    update();
    return true;
  }

  @override
  void refresh() {
    loading = true;
    comics = null;
    message = null;
    selecting = false;
    selectedIds.clear();
    selectedComics.clear();
    update();
  }
}

/// 漫画列表页面
///
/// T为漫画信息模型
abstract class ComicsPage<T extends BaseComic> extends StatelessWidget {
  const ComicsPage({super.key});

  ///标题
  String? get title;

  /// 是否居中标题
  bool get centerTitle => true;

  /// 获取图片, 参数为页面序号, **从1开始**
  ///
  /// 返回值Res的subData为页面总数
  Future<Res<List<T>>> getComics(int i);

  /// 漫画源标识符
  String get sourceKey;

  /// 显示一个刷新按钮, 需要Scaffold启用
  bool get withRefreshFloatingButton => false;

  String? get tag;

  Widget? get tailing => null;

  Widget? get header => null;

  bool get showPageIndicator => true;

  List<ComicTileMenuOption>? get addonMenuOptions => null;

  /// 列表每次重建时回调(记录浏览位置这类副作用用), 默认不做任何事
  void Function(ComicsPageLogic<T> logic)? get onLogicUpdate => null;

  /// 刷新页面
  void refresh() {
    StateController.find<ComicsPageLogic<T>>(tag: tag).refresh();
  }

  @override
  Widget build(context) {
    Widget? removeSliver(Widget? widget) {
      if (widget == null) return null;

      if (widget is SliverToBoxAdapter) {
        return widget.child;
      }

      if (widget is SliverPersistentHeader) {
        return SizedBox(
          height: widget.delegate.minExtent,
          child: widget.delegate.build(
            context,
            widget.delegate.minExtent,
            false,
          ),
        );
      }

      return widget;
    }

    Widget body = StateBuilder<ComicsPageLogic<T>>(
        init: ComicsPageLogic<T>(),
        tag: tag,
        builder: (logic) {
          onLogicUpdate?.call(logic);
          if (logic.dividedComics?[logic.current] == null &&
              logic.message == null &&
              appdata.settings[25] != "0") {
            logic.loading = true;
          }
          if (logic.loading) {
            logic.get(getComics);
            return Column(
              children: [
                if (title != null) const Appbar(title: Text("")),
                removeSliver(header) ?? const SizedBox(),
                const Expanded(
                  child: Center(
                    child: CircularProgressIndicator(),
                  ),
                )
              ],
            );
          } else if (logic.message != null) {
            return Column(
              children: [
                removeSliver(header) ?? const SizedBox(),
                Expanded(
                    child: NetworkError(
                  message: logic.message ?? "Network Error",
                  retry: logic.refresh,
                  withAppbar: title != null,
                ))
              ],
            );
          } else {
            if (appdata.settings[25] == "0") {
              List<T> comics = [];
              if (appdata.appSettings.fullyHideBlockedWorks) {
                for (var comic in logic.comics!) {
                  if (isBlocked(comic) == null) {
                    comics.add(comic);
                  }
                }
              } else {
                comics = logic.comics!;
              }
              if (comics.isEmpty) {
                return SmoothCustomScrollView(
                  slivers: [
                    if (title != null)
                      SliverAppbar(
                        title: Text(title!),
                        actions: tailing != null ? [tailing!] : null,
                      ),
                    if (header != null) header!,
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: buildEmptyView(context),
                    ),
                  ],
                );
              }
              var content = SmoothCustomScrollView(
                slivers: [
                  if (title != null)
                    SliverAppbar(
                      title: Text(title!),
                      actions: tailing != null ? [tailing!] : null,
                    ),
                  if (header != null) header!,
                  SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                        childCount: comics.length, (context, i) {
                      if (i == comics.length - 1) {
                        logic.loadNextPage(getComics);
                      }
                      return buildItem(context, comics[i]);
                    }),
                    gridDelegate: SliverGridDelegateWithComics(),
                  ),
                  if (logic.current < (logic.maxPage ?? 114514) &&
                      logic.loadingData)
                    const SliverToBoxAdapter(
                      child: ListLoadingIndicator(),
                    )
                  else
                    const SliverToBoxAdapter(
                      child: SizedBox(
                        height: 80,
                      ),
                    )
                ],
              );
              return buildSelectableBody(context, logic, comics, content);
            } else {
              List<T> comics = [];
              if (appdata.appSettings.fullyHideBlockedWorks) {
                for (var comic in logic.dividedComics![logic.current]!) {
                  if (isBlocked(comic) == null) {
                    comics.add(comic);
                  }
                }
              } else {
                comics = logic.dividedComics![logic.current]!;
              }
              if (comics.isEmpty) {
                return SmoothCustomScrollView(
                  slivers: [
                    if (title != null)
                      SliverAppbar(
                        title: Text(title!),
                        actions: tailing != null ? [tailing!] : null,
                      ),
                    if (header != null) header!,
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: buildEmptyView(context),
                    ),
                  ],
                );
              }
              Widget body = SmoothCustomScrollView(
                slivers: [
                  if (title != null)
                    SliverAppbar(
                      title: Text(title!),
                      actions: tailing != null ? [tailing!] : null,
                    ),
                  if (header != null) header!,
                  if (showPageIndicator &&
                      appdata.settings[64] == "0" &&
                      logic.maxPage != 1)
                    buildPageSelector(context, logic),
                  SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                        childCount: comics.length, (context, i) {
                      return buildItem(context, comics[i]);
                    }),
                    gridDelegate: SliverGridDelegateWithComics(),
                  ),
                  if (showPageIndicator &&
                      appdata.settings[64] == "0" &&
                      logic.maxPage != 1)
                    buildPageSelector(context, logic),
                  SliverPadding(
                      padding: EdgeInsets.only(
                          bottom: MediaQuery.of(context).padding.bottom))
                ],
              );

              body = NotificationListener<ScrollUpdateNotification>(
                onNotification: (notifications) {
                  if (notifications.scrollDelta != null) {
                    if (notifications.scrollDelta! > 0 &&
                        logic.showFloatingButton) {
                      logic.showFloatingButton = false;
                      logic.update();
                    } else if ((notifications.scrollDelta! < 0 ||
                            notifications.metrics.pixels ==
                                notifications.metrics.minScrollExtent ||
                            notifications.metrics.pixels ==
                                notifications.metrics.maxScrollExtent) &&
                        !logic.showFloatingButton) {
                      logic.showFloatingButton = true;
                      logic.update();
                    }
                  }
                  return false;
                },
                child: body,
              );

              body = buildSelectableBody(context, logic, comics, body);

              if (showPageIndicator && appdata.settings[64] == "1") {
                return Stack(
                  children: [
                    Positioned.fill(
                      child: body,
                    ),
                    Positioned(
                      left: 0,
                      right: 12,
                      top: 0,
                      bottom: 0,
                      child: buildPageSelectorRight(context, logic),
                    )
                  ],
                );
              } else {
                return body;
              }
            }
          }
        });

    if (header != null && UiMode.m1(context)) {
      body = SafeArea(
        bottom: false,
        child: body,
      );
    }

    if (withRefreshFloatingButton) {
      return Scaffold(
        floatingActionButton: FloatingActionButton(
          child: const Icon(Icons.refresh),
          onPressed: () {
            refresh();
          },
        ),
        body: body,
      );
    } else {
      return Material(
        child: body,
      );
    }
  }

  Widget buildPageSelector(BuildContext context, ComicsPageLogic logic) {
    return SliverToBoxAdapter(
      child: Material(
        color: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8, top: 8),
          child: SizedBox(
            width: 300,
            height: 42,
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                ),
                FilledButton.tonal(
                    onPressed: () => prevPage(logic), child: Text("上一页".tl)),
                const Spacer(),
                ActionChip(
                  label: Text(
                      "${"页面".tl}: ${logic.current}/${logic.maxPage?.toString() ?? "?"}"),
                  onPressed: () async {
                    selectPage(logic);
                  },
                  elevation: 1,
                  side: BorderSide.none,
                ),
                const Spacer(),
                FilledButton.tonal(
                    onPressed: () => nextPage(logic), child: Text("下一页".tl)),
                const SizedBox(
                  width: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget buildPageSelectorRight(BuildContext context, ComicsPageLogic logic) {
    return Align(
        alignment: Alignment.centerRight,
        child: AnimatedSlide(
          offset: logic.showFloatingButton
              ? const Offset(0, 0)
              : const Offset(1.5, 0),
          duration: const Duration(milliseconds: 200),
          child: Material(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(16),
            elevation: 3,
            child: SizedBox(
              height: 156,
              width: 58,
              child: Column(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(16),
                          topRight: Radius.circular(16)),
                      onTap: () {
                        prevPage(logic);
                      },
                      child: const SizedBox.expand(
                        child: Center(
                          child: Icon(Icons.keyboard_arrow_left),
                        ),
                      ),
                    ),
                  ),
                  const Divider(
                    height: 1,
                  ),
                  Expanded(
                      child: InkWell(
                    onTap: () {
                      selectPage(logic);
                    },
                    child: SizedBox.expand(
                      child: Center(
                        child: Text(
                            "${logic.current}/${logic.maxPage?.toString() ?? "?"}"),
                      ),
                    ),
                  )),
                  const Divider(
                    height: 1,
                  ),
                  Expanded(
                    child: InkWell(
                      borderRadius: const BorderRadius.only(
                          bottomLeft: Radius.circular(16),
                          bottomRight: Radius.circular(16)),
                      onTap: () {
                        nextPage(logic);
                      },
                      child: const SizedBox.expand(
                        child: Center(
                          child: Icon(Icons.keyboard_arrow_right),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ));
  }

  void nextPage(ComicsPageLogic logic) {
    if (logic.current == logic.maxPage || logic.current == 0) {
      showToast(message: "已经是最后一页了".tl);
    } else {
      logic.current++;
      logic.update();
    }
  }

  void prevPage(ComicsPageLogic logic) {
    if (logic.current == 1 || logic.current == 0) {
      showToast(message: "已经是第一页了".tl);
    } else {
      logic.current--;
      logic.update();
    }
  }

  void selectPage(ComicsPageLogic logic) async {
    String res = "";
    await showDialog(
        context: App.globalContext!,
        builder: (dialogContext) {
          var controller = TextEditingController();
          return SimpleDialog(
            title: const Text("切换页面"),
            children: [
              const SizedBox(
                width: 300,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                child: TextField(
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: "页码".tl,
                    suffixText:
                        "${"输入范围: ".tl}1-${logic.maxPage?.toString() ?? "?"}",
                  ),
                  controller: controller,
                  onSubmitted: (s) {
                    res = s;
                    App.globalBack();
                  },
                ),
              ),
              Center(
                child: FilledButton(
                  child: Text("提交".tl),
                  onPressed: () {
                    res = controller.text;
                    App.globalBack();
                  },
                ),
              )
            ],
          );
        });
    if (res.isNum) {
      int i = int.parse(res);
      if (logic.maxPage == null || (i > 0 && i <= logic.maxPage!)) {
        logic.current = i;
        logic.update();
        return;
      }
    }
    if (res != "") {
      showToast(message: "输入的数字不正确".tl);
    }
  }

  Widget buildEmptyView(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.search_off, size: 56),
          const SizedBox(height: 12),
          Text("无匹配结果".tl,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget buildItem(BuildContext context, T item) {
    var tile = buildComicTile(context, item, sourceKey,
        addonMenuOptions: addonMenuOptions);
    var logic = StateController.findOrNull<ComicsPageLogic<T>>(tag: tag);
    if (logic == null) {
      return tile;
    }
    // 长按进入多选时只有 id, 借当前页重建把已选条目的详情补进选择态
    logic.rememberSelected(item);
    if (!logic.selecting) {
      return tile;
    }
    return buildSelectableComicTile(context, tile, item.id,
        logic.selectedIds, (_) => logic.toggleSelectComic(item));
  }

  /// 多选模式下的顶部操作栏
  ///
  /// 选区跨页保留: 全选/取消只作用于当前页, 已选数量与下载作用于所有页
  Widget buildSelectionBar(
      BuildContext context, ComicsPageLogic logic, List<T> comics) {
    var allSelected = comics.isNotEmpty &&
        comics.every((comic) => logic.selectedIds.contains(comic.id));
    return buildComicsSelectionBar(
      context,
      selectedCount: logic.selectedIds.length,
      allSelected: allSelected,
      allSelectedText: "取消本页",
      onToggleAll: () {
        if (allSelected) {
          logic.unselectPage(comics);
        } else {
          logic.selectPage(comics);
        }
      },
      onCancel: logic.exitSelectionMode,
      onDownload: () => downloadSelected(logic),
      onViewSelected: () => showPendingDownloadList(logic),
    );
  }

  /// 批量下载已选的全部漫画(含之前页面选中的)
  void downloadSelected(ComicsPageLogic logic) {
    var requests = <({String key, String target, String title})>[];
    for (var comic in logic.selectedComicList) {
      requests.add((key: sourceKey, target: comic.id, title: comic.title));
    }
    if (requests.isEmpty) {
      showToast(message: "请先选择漫画".tl);
      return;
    }
    // 确认下载后由回调退出多选(清空选择并收起横幅);
    // 在确认框点取消则保留选择, 可继续调整
    downloadComicsDirectly(requests, onConfirmed: logic.exitSelectionMode);
  }

  /// 待下载列表: 查看跨页选中的漫画, 可逐条移除/清空/直接下载
  void showPendingDownloadList(ComicsPageLogic logic) {
    showModalBottomSheet(
      context: App.globalContext!,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          var selected = logic.selectedComicList;
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    "待下载列表 (@a)".tlParams({"a": "${selected.length}"}),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    "跨页选中的漫画都在这里, 可以逐条移除".tl,
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.outline),
                  ),
                ),
                const Divider(height: 1),
                if (selected.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(child: Text("还没有选择漫画".tl)),
                  )
                else
                  ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight:
                            MediaQuery.of(context).size.height * 0.45),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: selected.length,
                      itemBuilder: (context, i) {
                        var comic = selected[i];
                        return ListTile(
                          leading: const Icon(Icons.book_outlined),
                          title: Text(comic.title.replaceAll("\n", ""),
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: comic.subTitle.isEmpty
                              ? null
                              : Text(comic.subTitle,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: "移除".tl,
                            onPressed: () {
                              logic.removeSelection(comic.id);
                              setSheetState(() {});
                            },
                          ),
                        );
                      },
                    ),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () {
                                logic.clearSelection();
                                setSheetState(() {});
                              },
                        child: Text("清空".tl),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () {
                                Navigator.of(sheetContext).pop();
                                downloadSelected(logic);
                              },
                        child: Text("下载所选 (@a)"
                            .tlParams({"a": "${selected.length}"})),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 多选模式下在列表上方插入操作栏
  Widget buildSelectableBody(BuildContext context, ComicsPageLogic logic,
      List<T> comics, Widget child) {
    // 注意: 这里必须保持树结构稳定 —— 不能"不选中时直接返回 child、选中时再包一层 Column",
    // 否则切换多选时滚动视图会被挂到新位置, ScrollPosition 重建, 列表直接跳回顶部。
    // 统一用 Column + 固定占位, 只替换顶部那一格。
    return Column(
      children: [
        if (logic.selecting)
          buildSelectionBar(context, logic, comics)
        else
          const SizedBox.shrink(),
        Expanded(child: child),
      ],
    );
  }
}

/// 混合布局页(多段网格, 如「禁漫主页」)上的多选状态。
///
/// 和 [ComicsPageLogic] 的区别: 不涉及分页和加载, 只承载选择态。
/// 一页放一个; 长按菜单找不到 ComicsPageLogic 时回退到这个。
class SliverGridSelectionLogic extends StateController {
  bool selecting = false;

  final Set<String> selectedIds = {};

  void enterSelectionMode([String? id]) {
    selecting = true;
    selectedIds.clear();
    if (id != null) {
      selectedIds.add(id);
    }
    update();
  }

  void exitSelectionMode() {
    selecting = false;
    selectedIds.clear();
    update();
  }

  void toggleSelect(String id) {
    if (!selectedIds.remove(id)) {
      selectedIds.add(id);
    }
    update();
  }

  void selectAll(Iterable<String> ids) {
    selectedIds
      ..clear()
      ..addAll(ids);
    update();
  }

  void clearSelection() {
    selectedIds.clear();
    update();
  }
}

/// 多选态下给一格漫画套一层选择层: 点击切换选中, 选中显示描边 + 右上角对勾。
Widget buildSelectableComicTile(BuildContext context, Widget tile, String id,
    Set<String> selectedIds, void Function(String id) onToggle) {
  var selected = selectedIds.contains(id);
  var primary = Theme.of(context).colorScheme.primary;
  return GestureDetector(
    onTap: () => onToggle(id),
    child: Stack(
      children: [
        IgnorePointer(child: tile),
        Positioned.fill(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            decoration: BoxDecoration(
              color: selected ? primary.withOpacity(0.3) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: selected ? Border.all(color: primary, width: 2) : null,
            ),
            child: selected
                ? Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.check_circle, color: primary),
                    ),
                  )
                : null,
          ),
        ),
      ],
    ),
  );
}

/// 多选操作栏: 已选 N · 全选本页 · 下载 · 取消。
///
/// 普通列表页(ComicsPage)和混合布局页(多段网格)共用这一份 UI。
Widget buildComicsSelectionBar(
  BuildContext context, {
  required int selectedCount,
  required bool allSelected,
  required void Function() onToggleAll,
  required void Function() onDownload,
  required void Function() onCancel,
  VoidCallback? onViewSelected,
  String? allSelectedText,
}) {
  Widget count;
  if (onViewSelected != null) {
    count = TextButton(
      onPressed: onViewSelected,
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text("待下载 @a".tlParams({"a": "$selectedCount"})),
    );
  } else {
    count = Text("@a 已选".tlParams({"a": "$selectedCount"}));
  }
  return Material(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        children: [
          count,
          const Spacer(),
          TextButton(
            onPressed: onToggleAll,
            child: Text(
                allSelected ? (allSelectedText ?? "取消全选").tl : "全选本页".tl),
          ),
          const SizedBox(width: 4),
          FilledButton(
            onPressed: onDownload,
            child: Text("下载".tl),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: onCancel,
            child: Text("取消".tl),
          ),
        ],
      ),
    ),
  );
}

class SliverGridComicsController extends StateController {}

class SliverGridComics extends StatelessWidget {
  const SliverGridComics({
    super.key,
    required this.comics,
    required this.sourceKey,
    this.onLastItemBuild,
    this.selection,
  });

  final List<BaseComic> comics;

  final String sourceKey;

  final void Function()? onLastItemBuild;

  /// 多选状态; 为 null 表示这个网格不支持多选(详情页推荐位等场景)
  ///
  /// 传入时由所在页面注册 [SliverGridSelectionLogic], 这里只订阅它的变化。
  final SliverGridSelectionLogic? selection;

  @override
  Widget build(BuildContext context) {
    return StateBuilder<SliverGridComicsController>(
      init: SliverGridComicsController(),
      builder: (controller) {
        List<BaseComic> comics = [];
        if (appdata.appSettings.fullyHideBlockedWorks) {
          for (var comic in this.comics) {
            if (isBlocked(comic) == null) {
              comics.add(comic);
            }
          }
        } else {
          comics = this.comics;
        }
        if (selection == null) {
          return _SliverGridComics(
            comics: comics,
            sourceKey: sourceKey,
            onLastItemBuild: onLastItemBuild,
          );
        }
        // 订阅选择态: 选中/取消时网格重画(格子有限, 代价可接受)
        return StateBuilder<SliverGridSelectionLogic>(
          builder: (logic) => _SliverGridComics(
            comics: comics,
            sourceKey: sourceKey,
            onLastItemBuild: onLastItemBuild,
            selection: logic,
          ),
        );
      },
    );
  }
}

class _SliverGridComics extends StatelessWidget {
  const _SliverGridComics({
    required this.comics,
    required this.sourceKey,
    this.onLastItemBuild,
    this.selection,
  });

  final List<BaseComic> comics;

  final String sourceKey;

  final void Function()? onLastItemBuild;

  final SliverGridSelectionLogic? selection;

  @override
  Widget build(BuildContext context) {
    var selection = this.selection;
    var selecting = selection != null && selection.selecting;
    return SliverGrid(
      delegate: SliverChildBuilderDelegate(
            (context, index) {
          if (index == comics.length - 1) {
            onLastItemBuild?.call();
          }
          var comic = comics[index];
          var tile = buildComicTile(context, comic, sourceKey);
          if (!selecting) {
            return tile;
          }
          return buildSelectableComicTile(
              context, tile, comic.id, selection!.selectedIds,
              selection.toggleSelect);
        },
        childCount: comics.length,
      ),
      gridDelegate: SliverGridDelegateWithComics(),
    );
  }
}