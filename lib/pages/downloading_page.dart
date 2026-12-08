import 'package:flutter/material.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/image_loader/cached_image.dart';
import 'package:pica_comic/network/download.dart';
import 'package:pica_comic/network/eh_network/eh_download_model.dart';
import 'package:pica_comic/tools/translations.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/components/components.dart';

class DownloadingPage extends StatefulWidget {
  const DownloadingPage({Key? key}) : super(key: key);

  @override
  State<DownloadingPage> createState() => _DownloadingPageState();
}

class _DownloadingPageState extends State<DownloadingPage> {
  var comics = <DownloadingItem>[];

  @override
  void dispose() {
    downloadManager.removeListener(onChange);
    super.dispose();
  }

  @override
  void initState() {
    downloadManager.addListener(onChange);
    comics = List.from(downloadManager.downloading);
    _lastSignature = _signature();
    super.initState();
  }

  /// 队列里每项的身份 + 是否失败。失败标记一变就得整页重建(换掉按钮/文案),
  /// 只刷进度是刷不出来的。
  String _signature() =>
      downloadManager.downloading.map((e) => "${e.id}:${e.isFailed}").join(",");

  String _lastSignature = "";

  void onChange() {
    if (_signature() != _lastSignature) {
      _lastSignature = _signature();
      rebuild();
    } else {
      /// 并发下载时每个任务都要刷自己的进度, 不能只刷队首那一个
      for (var k in _tileKeys.values.toList()) {
        k.currentState?.updateUi();
      }
    }
  }

  void rebuild() {
    setState(() {
      comics = List.from(downloadManager.downloading);
    });
    _tileKeys.removeWhere((id, _) => !comics.any((e) => e.id == id));
  }

  /// 每个任务一个稳定的 key, 让所有任务的进度都能各自刷新
  final _tileKeys = <String, GlobalKey<_DownloadingTileState>>{};

  GlobalKey<_DownloadingTileState> _keyFor(String id) =>
      _tileKeys.putIfAbsent(id, () => GlobalKey<_DownloadingTileState>());

  @override
  Widget build(BuildContext context) {
    var widgets = <Widget>[];
    for (var i in comics) {
      widgets.add(_DownloadingTile(
        comic: i,
        cancel: () {
          showConfirmDialog(context, "取消".tl, "取消下载任务?".tl, () {
            setState(() {
              downloadManager.cancel(i.id);
            });
          });
        },
        onComicPositionChange: rebuild,
        key: _keyFor(i.id),
      ));
    }

    final body = ListView.builder(
        itemCount: downloadManager.downloading.length + 1,
        padding: EdgeInsets.zero,
        itemBuilder: (context, index) {
          if (index == 0) {
            String downloadStatus;
            if (downloadManager.isDownloading) {
              downloadStatus = " 下载中".tl;
            } else if (downloadManager.downloading.isNotEmpty) {
              downloadStatus = " 已暂停".tl;
            } else {
              downloadStatus = "";
            }

            String downloadTaskText = "@length 项下载任务".tlParams(
                {"length": downloadManager.downloading.length.toString()});

            var failedCount =
                downloadManager.downloading.where((e) => e.isFailed).length;
            var free = downloadManager.freeSpaceMB;
            String displayText = downloadTaskText + downloadStatus;
            if (downloadManager.noSpace) {
              displayText = "存储空间不足".tl +
                  (free >= 0 ? ", 剩余 ${free}MB" : "") +
                  " · " +
                  "下载已暂停".tl;
            } else if (failedCount > 0) {
              displayText = downloadTaskText +
                  " · " +
                  "@count 项失败".tlParams({"count": failedCount.toString()});
            }
            return Container(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).colorScheme.outlineVariant,
                    ),
                  ),
                ),
                height: 48,
                child: Row(
                  children: [
                    const SizedBox(
                      width: 16,
                    ),
                    downloadManager.isDownloading
                        ? const Icon(
                            Icons.downloading,
                            color: Colors.blue,
                          )
                        : downloadManager.noSpace
                            ? const Icon(
                                Icons.sd_storage,
                                color: Colors.red,
                              )
                            : const Icon(
                                Icons.pause_circle_outline_outlined,
                                color: Colors.red,
                              ),
                    const SizedBox(
                      width: 12,
                    ),
                    Text(displayText),
                    const Spacer(),
                    if (downloadManager.downloading.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          downloadManager.isDownloading
                              ? downloadManager.pause()
                              : downloadManager.start();
                          setState(() {});
                        },
                        child: downloadManager.isDownloading
                            ? Text("暂停".tl)
                            : (failedCount > 0 || downloadManager.noSpace
                                ? Text("重试".tl)
                                : Text("继续".tl)),
                      ),
                    const SizedBox(
                      width: 16,
                    ),
                  ],
                ));
          } else {
            return widgets[index - 1];
          }
        });

    return PopUpWidgetScaffold(
      title: "下载管理器".tl,
      body: body,
    );
  }
}

class _DownloadingTile extends StatefulWidget {
  const _DownloadingTile({
    required this.comic,
    required this.cancel,
    required this.onComicPositionChange,
    super.key,
  });

  final DownloadingItem comic;

  final void Function() cancel;

  final void Function() onComicPositionChange;

  @override
  State<_DownloadingTile> createState() => _DownloadingTileState();
}

class _DownloadingTileState extends State<_DownloadingTile> {
  late DownloadingItem comic;

  double value = 0.0;
  int downloadPages = 0;
  int? pagesCount;
  int? speed;

  @override
  initState() {
    super.initState();
    comic = widget.comic;
    updateStatistic();
  }

  @override
  void didUpdateWidget(covariant _DownloadingTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.comic != comic) {
      setState(() {
        comic = widget.comic;
      });
    }
  }

  void updateStatistic() {
    /// 并发下载时同时活动的任务不止一个, 所以按「是不是本源的活动任务」判断
    if (!DownloadManager().isActive(comic)) {
      return;
    }
    speed = comic.currentSpeed;
    downloadPages = comic.downloadedPages;
    pagesCount = comic.totalPages;
    if (pagesCount == 0) {
      pagesCount = null;
    }
    /// 地址是边下边取的任务总页数不可知, 用"话"算进度, 否则会超过 100%
    var epsTotal = comic.episodeTotal;
    if (epsTotal != null && epsTotal > 0) {
      value = ((comic.episodeDone ?? 0) / epsTotal).clamp(0.0, 1.0).toDouble();
    } else if (pagesCount != null && pagesCount! > 0) {
      value = (downloadPages / pagesCount!).clamp(0.0, 1.0).toDouble();
    }
  }

  void updateUi() {
    setState(() {
      updateStatistic();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      child: SizedBox(
        height: 114,
        width: double.infinity,
        child: Row(
          children: [
            Container(
              width: 84,
              height: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: context.colorScheme.secondaryContainer,
              ),
              clipBehavior: Clip.antiAlias,
              child: AnimatedImage(
                image: CachedImageProvider(comic.cover,
                    headers: {"User-Agent": webUA}),
                width: 84,
                height: double.infinity,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    comic.title,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const Spacer(),
                  Text(
                    getProgressText(),
                    style: TextStyle(
                        fontSize: 12,
                        color: comic.isFailed
                            ? Theme.of(context).colorScheme.error
                            : null),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: value,
                    color: comic.isFailed
                        ? Theme.of(context).colorScheme.error
                        : null,
                  ),
                  const SizedBox(height: 4),
                ],
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 50,
              child: Column(
                children: [
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: widget.cancel,
                  ),
                  const Spacer(),
                  if (comic.isFailed)
                    IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: "重试".tl,
                      onPressed: () {
                        DownloadManager().retryTask(comic);
                        widget.onComicPositionChange();
                      },
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.vertical_align_top),
                      onPressed: () {
                        DownloadManager().moveToFirst(comic);
                        widget.onComicPositionChange();
                      },
                    ),
                  const Spacer(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _bytesToSize(int bytes) {
    if (bytes < 1024) {
      return "$bytes B";
    } else if (bytes < 1024 * 1024) {
      return "${(bytes / 1024).toStringAsFixed(2)} KB";
    } else if (bytes < 1024 * 1024 * 1024) {
      return "${(bytes / 1024 / 1024).toStringAsFixed(2)} MB";
    } else {
      return "${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB";
    }
  }

  String getProgressText() {
    if (comic.isFailed) {
      var reason = comic.failReason ?? "";
      return "${"下载失败".tl}${reason.isEmpty ? "" : ": $reason"}";
    }
    if (pagesCount == null) {
      if (DownloadManager().isActive(comic)) {
        var total = comic.linkTotal;
        if (total != null && total > 0) {
          /// 显示已取到图片列表的话数, 否则话多时这一步看起来像卡死
          return "${"获取图片信息...".tl} ${comic.linkDone ?? 0}/$total";
        }
        return "获取图片信息...".tl;
      } else {
        return "";
      }
    }

    String speedInfo = "";
    if (speed != null) {
      speedInfo = "${_bytesToSize(speed!)}/s";
    }

    String status = "${"已下载".tl}$downloadPages/$pagesCount";

    /// 边下边取地址的任务按"话"报进度(页数分母不可知)
    var epsTotal = comic.episodeTotal;
    if (epsTotal != null && epsTotal > 0) {
      status = "${"已下载".tl}${comic.episodeDone ?? 0}/$epsTotal ${"话".tl}";
    }

    if (comic is EhDownloadingItem
        && (comic as EhDownloadingItem).downloadType != 0) {
      status = "${_bytesToSize(downloadPages).split(' ').first}"
          "/${_bytesToSize(pagesCount!)}";
    }

    return "$status  $speedInfo";
  }
}
