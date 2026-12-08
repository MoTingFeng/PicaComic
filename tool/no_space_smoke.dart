import 'dart:io';

import 'package:pica_comic/network/download_model.dart';

/// 回归测试: 只有「存储空间不足」才是不该重试的写盘错误。
///
/// 背景: 真机日志里磁盘写满时是 FileSystemException + OSError(errno 28),
/// 4.10.10 起遇到它会全局暂停下载、不消耗重试次数。误判成普通网络错误会让
/// 每张图都白重试几轮, 误判成"空间不足"则会在大文件写失败时无限暂停, 两边都要防。
void main() {
  final cases = <MapEntry<String, Object?>>[
    MapEntry('linux/android ENOSPC(errno 28)', FileSystemException(
        'writeFrom failed', '/data/x/1.part',
        OSError('No space left on device', 28))),
    MapEntry('windows ERROR_DISK_FULL(112)', FileSystemException(
        'writeFrom failed', 'C:/x/1.part',
        OSError('There is not enough space on the disk.', 112))),
    MapEntry('其它 IO 错误(errno 5)', FileSystemException(
        'writeFrom failed', '/data/x/1.part', OSError('I/O error', 5))),
    MapEntry('没有 osError 的 FileSystemException',
        FileSystemException('path not found', '/data/x')),
    MapEntry('SocketException', const SocketException('connection reset')),
    MapEntry('null', null),
  ];
  final expected = [true, true, false, false, false, false];

  var failed = 0;
  for (var i = 0; i < cases.length; i++) {
    var actual = isNoSpaceError(cases[i].value);
    var ok = actual == expected[i];
    if (!ok) failed++;
    print('${ok ? "PASS" : "FAIL"} ${cases[i].key}: 期望 ${expected[i]} 实际 $actual');
  }
  print(failed == 0 ? '全部通过' : '失败 $failed 项');
  if (failed != 0) {
    exitCode = 1;
  }
}
