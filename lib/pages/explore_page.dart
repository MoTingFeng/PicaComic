import 'package:flutter/material.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/comic_source/comic_source.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/network/base_comic.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/category_comics_page.dart';
import 'package:pica_comic/pages/search_result_page.dart';
import 'package:pica_comic/tools/extensions.dart';
import 'package:pica_comic/tools/translations.dart';

class ExplorePage extends StatefulWidget {
  const ExplorePage({super.key});

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage>
    with TickerProviderStateMixin {
  late TabController controller;

  bool showFB = true;

  double location = 0;

  var pages = appdata.appSettings.explorePages;

  @override
  void initState() {
    pages = appdata.appSettings.explorePages;
    var all = ComicSource.sources.map((e) => e.explorePages).expand((e) => e.map((e) => e.title)).toList();
    pages = pages.where((e) => all.contains(e)).toList();
    if(pages.isEmpty && appdata.appSettings.explorePages.isNotEmpty) {
      if(appdata.appSettings.explorePages.first.isNum) {
        // is odd data, update
        appdata.appSettings.explorePages = all;
        pages = all;
        appdata.updateSettings();
      }
    }
    controller = TabController(
      length: pages.length,
      vsync: this,
    );
    super.initState();
  }

  void refresh() {
    int page = controller.index;
    String currentPageId = pages[page];
    StateController.find<SimpleController>(tag: currentPageId).refresh();
  }

  Widget buildFAB() => Material(
        color: Colors.transparent,
        child: FloatingActionButton(
          key: const Key("FAB"),
          onPressed: refresh,
          child: const Icon(Icons.refresh),
        ),
      );

  Tab buildTab(String i) {
    return Tab(text: i.tl, key: Key(i));
  }

  Widget buildBody(String i) => _SingleExplorePage(i, key: Key(i));

  @override
  Widget build(BuildContext context) {
    Widget tabBar = Material(
      child: FilledTabBar(
        tabs: pages.map((e) => buildTab(e)).toList(),
        controller: controller,
      ),
    );

    return Stack(
      children: [
        Positioned.fill(
            child: Column(
          children: [
            tabBar,
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notifications) {
                  if (notifications.metrics.axis == Axis.horizontal) {
                    if (!showFB) {
                      setState(() {
                        showFB = true;
                      });
                    }
                    return true;
                  }

                  var current = notifications.metrics.pixels;

                  if ((current > location && current != 0) && showFB) {
                    setState(() {
                      showFB = false;
                    });
                  } else if ((current < location || current == 0) && !showFB) {
                    setState(() {
                      showFB = true;
                    });
                  }

                  location = current;
                  return false;
                },
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: TabBarView(
                    controller: controller,
                    children: pages
                        .map((e) => buildBody(e))
                        .toList(),
                  ),
                ),
              ),
            )
          ],
        )),
        Positioned(
          right: 16,
          bottom: 16,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 150),
            reverseDuration: const Duration(milliseconds: 150),
            child: showFB ? buildFAB() : const SizedBox(),
            transitionBuilder: (widget, animation) {
              var tween = Tween<Offset>(
                  begin: const Offset(0, 1), end: const Offset(0, 0));
              return SlideTransition(
                position: tween.animate(animation),
                child: widget,
              );
            },
          ),
        )
      ],
    );
  }
}

class _SingleExplorePage extends StatefulWidget {
  const _SingleExplorePage(this.title, {super.key});

  final String title;

  @override
  State<_SingleExplorePage> createState() => _SingleExplorePageState();
}

class _SingleExplorePageState extends StateWithController<_SingleExplorePage> {
  late final ExplorePageData data;

  bool loading = true;

  String? message;

  List<ExplorePagePart>? parts;

  late final String comicSourceKey;

  int key = 0;

  @override
  void initState() {
    super.initState();
    for (var source in ComicSource.sources) {
      for (var d in source.explorePages) {
        if (d.title == widget.title) {
          data = d;
          comicSourceKey = source.key;
          return;
        }
      }
    }
    throw "Explore Page ${widget.title} Not Found!";
  }

  @override
  Widget build(BuildContext context) {
    if (data.loadMultiPart != null) {
      return buildMultiPart();
    } else if (data.loadPage != null) {
      return buildComicList();
    } else if (data.loadMixed != null) {
      return _MixedExplorePage(
        data,
        comicSourceKey,
        key: ValueKey(key),
      );
    } else if (data.overridePageBuilder != null) {
      return Builder(
        builder: (context) {
          return data.overridePageBuilder!(context);
        },
        key: ValueKey(key),
      );
    } else {
      return const Center(
        child: Text("Empty Page"),
      );
    }
  }

  Widget buildComicList() =>
      _ComicList(data.loadPage!, tag.toString(), comicSourceKey);

  void load() async {
    var res = await data.loadMultiPart!();
    loading = false;
    if (mounted) {
      setState(() {
        if (res.error) {
          message = res.errorMessageWithoutNull;
        } else {
          parts = res.data;
        }
      });
    }
  }

  Widget buildMultiPart() {
    if (loading) {
      load();
      return const Center(
        child: CircularProgressIndicator(),
      );
    } else if (message != null) {
      return NetworkError(
        message: message!,
        retry: refresh,
        withAppbar: false,
      );
    } else {
      return buildPage();
    }
  }

  Widget buildPage() {
    // 多段页(「禁漫主页」就是这种)也要能多选: 一页一个选择态, 操作栏钉在顶部
    return StateBuilder<SliverGridSelectionLogic>(
      init: SliverGridSelectionLogic(),
      builder: (selection) => SmoothCustomScrollView(
        slivers: [
          // 始终保留这一格(未选中时零高), 切换多选时不改变 sliver 数量,
          // 免得滚动位置因为插入/移除一整条 sliver 而跳动
          SliverToBoxAdapter(
            child: selection.selecting
                ? buildExploreSelectionBar(
                    context,
                    selection: selection,
                    comics: [for (var part in parts!) ...part.comics],
                    sourceKey: comicSourceKey,
                  )
                : const SizedBox.shrink(),
          ),
          ..._buildPage(selection).toList(),
        ],
      ),
    );
  }

  Iterable<Widget> _buildPage(SliverGridSelectionLogic selection) sync* {
    for (var part in parts!) {
      yield* _buildExplorePagePart(part, comicSourceKey, selection);
    }
  }

  @override
  Object? get tag => widget.title;

  @override
  void refresh() {
    message = null;
    if (data.loadMultiPart != null) {
      setState(() {
        loading = true;
      });
    } else if (data.loadPage != null) {
      StateController.findOrNull<ComicsPageLogic>(tag: tag.toString())
          ?.refresh();
    } else {
      setState(() {
        key++;
      });
    }
  }
}

class _ComicList extends ComicsPage<BaseComic> {
  const _ComicList(this.builder, this.tag, this.sourceKey);

  @override
  final String tag;

  final ComicListBuilder builder;

  @override
  final String sourceKey;

  @override
  Future<Res<List<BaseComic>>> getComics(int i) {
    return builder(i);
  }

  @override
  String? get title => null;
}

class _MixedExplorePage extends StatefulWidget {
  const _MixedExplorePage(this.data, this.sourceKey, {super.key});

  final ExplorePageData data;

  final String sourceKey;

  @override
  State<_MixedExplorePage> createState() => _MixedExplorePageState();
}

class _MixedExplorePageState
    extends MultiPageLoadingState<_MixedExplorePage, Object> {
  @override
  Widget build(BuildContext context) {
    // 混合页(如 nhentai 的混合探索页)也支持多选: 一页一个选择态
    return StateBuilder<SliverGridSelectionLogic>(
      init: SliverGridSelectionLogic(),
      builder: (_) => super.build(context),
    );
  }

  Iterable<Widget> buildSlivers(BuildContext context, List<Object> data) sync* {
    var selection = StateController.findOrNull<SliverGridSelectionLogic>();
    if (selection != null) {
      var allComics = <BaseComic>[];
      for (var part in data) {
        if (part is ExplorePagePart) {
          allComics.addAll(part.comics);
        } else if (part is List<BaseComic>) {
          allComics.addAll(part);
        }
      }
      yield SliverToBoxAdapter(
        child: selection.selecting
            ? buildExploreSelectionBar(
                context,
                selection: selection,
                comics: allComics,
                sourceKey: widget.sourceKey,
              )
            : const SizedBox.shrink(),
      );
    }
    List<BaseComic> cache = [];
    for (var part in data) {
      if (part is ExplorePagePart) {
        if (cache.isNotEmpty) {
          yield SliverGridComics(
            comics: (cache),
            sourceKey: widget.sourceKey,
            selection: selection,
          );
          yield const SliverToBoxAdapter(child: Divider());
          cache.clear();
        }
        yield* _buildExplorePagePart(part, widget.sourceKey, selection);
        yield const SliverToBoxAdapter(child: Divider());
      } else {
        cache.addAll(part as List<BaseComic>);
      }
    }
    if (cache.isNotEmpty) {
      yield SliverGridComics(
        comics: (cache),
        sourceKey: widget.sourceKey,
      );
    }
  }

  @override
  Widget buildContent(BuildContext context, List<Object> data) {
    return SmoothCustomScrollView(
      slivers: [
        ...buildSlivers(context, data),
        if (haveNextPage) const ListLoadingIndicator().toSliver()
      ],
    );
  }

  @override
  Future<Res<List<Object>>> loadData(int page) async {
    var res = await widget.data.loadMixed!(page);
    if (res.error) {
      return res;
    }
    for (var element in res.data) {
      if (element is! ExplorePagePart && element is! List<BaseComic>) {
        return const Res.error("function loadMixed return invalid data");
      }
    }
    return res;
  }
}

/// 探索页多选操作栏: 全选 / 下载覆盖这一页所有分区的漫画。
Widget buildExploreSelectionBar(
  BuildContext context, {
  required SliverGridSelectionLogic selection,
  required List<BaseComic> comics,
  required String sourceKey,
}) {
  var allSelected = comics.isNotEmpty &&
      comics.every((comic) => selection.selectedIds.contains(comic.id));
  return buildComicsSelectionBar(
    context,
    selectedCount: selection.selectedIds.length,
    allSelected: allSelected,
    onToggleAll: () {
      if (allSelected) {
        selection.clearSelection();
      } else {
        selection.selectAll(comics.map((comic) => comic.id));
      }
    },
    onCancel: selection.exitSelectionMode,
    onDownload: () {
      var requests = <({String key, String target, String title})>[];
      for (var comic in comics) {
        if (selection.selectedIds.contains(comic.id)) {
          requests
              .add((key: sourceKey, target: comic.id, title: comic.title));
        }
      }
      if (requests.isEmpty) {
        showToast(message: "请先选择漫画".tl);
        return;
      }
      downloadComicsDirectly(requests, onConfirmed: selection.exitSelectionMode);
    },
  );
}

Iterable<Widget> _buildExplorePagePart(
    ExplorePagePart part, String sourceKey,
    [SliverGridSelectionLogic? selection]) sync* {
  Widget buildTitle(ExplorePagePart part) {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 5, 10),
          child: Row(
            children: [
              Text(
                part.title,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w500),
              ),
              const Spacer(),
              if (part.viewMore != null)
                TextButton(
                  onPressed: () {
                    var context = App.mainNavigatorKey!.currentContext!;
                    if (part.viewMore!.startsWith("search:")) {
                      context.to(
                        () => SearchResultPage(
                          keyword: part.viewMore!.replaceFirst("search:", ""),
                          sourceKey: sourceKey,
                        ),
                      );
                    } else if (part.viewMore!.startsWith("category:")) {
                      var cp = part.viewMore!.replaceFirst("category:", "");
                      var c = cp.split('@').first;
                      String? p = cp.split('@').last;
                      if (p == c) {
                        p = null;
                      }
                      context.to(
                        () => CategoryComicsPage(
                          category: c,
                          categoryKey:
                              ComicSource.find(sourceKey)!.categoryData!.key,
                          param: p,
                        ),
                      );
                    }
                  },
                  child: Text("查看更多".tl),
                )
            ],
          ),
        ),
      ),
    );
  }

  Widget buildComics(ExplorePagePart part) {
    return SliverGridComics(
        comics: part.comics, sourceKey: sourceKey, selection: selection);
  }

  yield buildTitle(part);
  yield buildComics(part);
}
