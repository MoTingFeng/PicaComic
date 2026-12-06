import 'package:flutter/material.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/download_enqueue_store.dart';
import 'package:pica_comic/tools/translations.dart';

/// 下载失败清单: 逐本列出「加入下载队列」失败的漫画。
///
/// 用途就是手动确认: 勾选要重试的 → 重试 → 成功(已入队/已在队列)的条目自动消失;
/// 不想再下的可以直接移除。清单落盘, 重启后仍在。
class DownloadEnqueueFailuresPage extends StatefulWidget {
  const DownloadEnqueueFailuresPage({super.key});

  @override
  State<DownloadEnqueueFailuresPage> createState() =>
      _DownloadEnqueueFailuresPageState();
}

class _DownloadEnqueueFailuresPageState
    extends State<DownloadEnqueueFailuresPage> {
  /// 选中项的 id (EnqueueFailureItem.id)
  final _selected = <String>{};

  bool _busy = false;

  DownloadEnqueueStore get _store => DownloadEnqueueStore.instance;

  @override
  void initState() {
    super.initState();
    // 从别处直接进本页时也要有落盘记录(从下载页进来时通常已经加载过)
    _store.load().then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  List<EnqueueFailureItem> get _selectedItems => [
        for (var item in _store.failureItems)
          if (_selected.contains(item.id)) item,
      ];

  bool _retryable(EnqueueFailureItem item) =>
      !enqueueFailureNotRetryable(item.message);

  void _toggle(EnqueueFailureItem item) {
    if (!_retryable(item)) {
      showToast(message: "这一本失败的原因是漫画源不支持下载, 重试也不会成功".tl);
      return;
    }
    setState(() {
      if (!_selected.add(item.id)) {
        _selected.remove(item.id);
      }
    });
  }

  void _selectAllRetryable() {
    setState(() {
      _selected
        ..clear()
        ..addAll(_store.failureItems.where(_retryable).map((item) => item.id));
    });
  }

  Future<void> _retrySelected() async {
    var items = _selectedItems;
    if (items.isEmpty) {
      showToast(message: "请先勾选要重试的漫画".tl);
      return;
    }
    setState(() => _busy = true);
    await retryEnqueueItems(items);
    if (!mounted) {
      return;
    }
    setState(() {
      _selected.clear();
      _busy = false;
    });
  }

  void _removeSelected() {
    var items = _selectedItems;
    if (items.isEmpty) {
      showToast(message: "请先勾选要移除的漫画".tl);
      return;
    }
    showConfirmDialog(
      context,
      "移除失败记录".tl,
      "只从这份清单里去掉 @c 本, 不会删除已经下载的内容。"
          .tlParams({"c": "${items.length}"}),
      () async {
        await _store.removeItems(items);
        if (!mounted) {
          return;
        }
        setState(() => _selected.clear());
      },
    );
  }

  void _clearAll() {
    showConfirmDialog(
      context,
      "清空失败清单".tl,
      "只清空这份清单, 不会删除已经下载的内容。".tl,
      () async {
        await _store.clearAll();
        if (!mounted) {
          return;
        }
        setState(() => _selected.clear());
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    var items = _store.failureItems;
    var scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text("下载失败清单".tl),
        actions: [
          if (items.isNotEmpty)
            IconButton(
              tooltip: "清空".tl,
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _clearAll,
            ),
        ],
      ),
      body: Column(
        children: [
          if (_store.lastBatch != null) _buildLastSessionRow(context),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        "没有失败的入队记录。\n在漫画列表里多选 → 下载 之后, 入队失败的漫画会出现在这里, "
                        "可以勾选后重试(重试成功的会自动消失)。",
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: scheme.outline),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      var item = items[index];
                      return _buildItem(context, item);
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar:
          items.isEmpty ? null : _buildActionBar(context, items),
    );
  }

  /// 最近一次批量入队的汇总(会话在内存里, 可重新打开那个面板)
  Widget _buildLastSessionRow(BuildContext context) {
    var batch = _store.lastBatch!;
    var scheme = Theme.of(context).colorScheme;
    var text = "上次入队：入队 @a · 跳过 @b · 失败 @c".tlParams({
      "a": "${batch.count(DownloadEnqueueResult.queued)}",
      "b": "${batch.count(DownloadEnqueueResult.skipped)}",
      "c": "${batch.count(DownloadEnqueueResult.failed)}",
    });
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      child: Row(
        children: [
          Icon(Icons.playlist_add_check_circle_outlined,
              size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 12, color: scheme.outline)),
          ),
          TextButton(
            onPressed: openLastBatchPanel,
            child: Text("查看".tl),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, EnqueueFailureItem item) {
    var scheme = Theme.of(context).colorScheme;
    var retryable = _retryable(item);
    var selected = _selected.contains(item.id);
    var time = DateTime.fromMillisecondsSinceEpoch(item.at);
    String two(int value) => value.toString().padLeft(2, "0");
    var when =
        "${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}";
    return InkWell(
      onTap: () => _toggle(item),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 16, 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: selected,
              onChanged: retryable ? (_) => _toggle(item) : null,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.request.title.replaceAll("\n", ""),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "${item.request.key} · $when",
                    style: TextStyle(fontSize: 11, color: scheme.outline),
                  ),
                  if (item.message.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        retryable
                            ? item.message
                            : "${item.message} · 重试也不会成功",
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: retryable ? scheme.error : scheme.outline,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionBar(
      BuildContext context, List<EnqueueFailureItem> items) {
    var retryable = items.where(_retryable).length;
    var selectedCount = _selectedItems.length;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Row(
          children: [
            TextButton(
              onPressed: retryable == 0 ? null : _selectAllRetryable,
              child: Text("全选可重试 (@a)".tlParams({"a": "$retryable"})),
            ),
            const Spacer(),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else ...[
              TextButton(
                onPressed: selectedCount == 0 ? null : _removeSelected,
                child: Text("移除选中 (@a)".tlParams({"a": "$selectedCount"})),
              ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: selectedCount == 0 ? null : _retrySelected,
                child: Text("重试选中 (@a)".tlParams({"a": "$selectedCount"})),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
