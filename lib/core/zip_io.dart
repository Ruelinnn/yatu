import 'dart:convert' show latin1, utf8;
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

/// 中央目录的读取上限：避免伪造的超大目录长度导致内存占用失控。
const int kMaxCentralDirectoryBytes = 64 * 1024 * 1024;

/// 允许的条目总数上限（写入端限制在 65534 个以内）。
const int kMaxZipEntries = 200000;

/// 单张图片解压后的最大体积：解压前按声明大小拦截，解压时再按实际输出拦截一次。
const int kMaxImageEntryBytes = 256 * 1024 * 1024;

/// 单个非图片附件解压后的最大体积。
const int kMaxOtherEntryBytes = 1024 * 1024 * 1024;

/// 输出 ZIP 32 位字段的上限，留出少量余量。
const int _kLimit32 = 0xFFFFFFF0;

/// 压缩方式：不压缩存储。
const int methodStored = 0;

/// 压缩方式：Deflate。
const int methodDeflate = 8;

/// 计算/生成 ZIP 使用的 Raw Deflate（无 zlib 头）字节；供写回与体积预算预估共用。
Uint8List deflateZipRaw(List<int> data) {
  final filter = RawZLibFilter.deflateFilter(raw: true);
  final out = BytesBuilder(copy: true);
  void drain({required bool end}) {
    while (true) {
      final chunk = filter.processed(flush: end, end: end);
      if (chunk == null || chunk.isEmpty) break;
      out.add(chunk);
    }
  }

  filter.process(data, 0, data.length);
  drain(end: false);
  drain(end: true);
  return out.takeBytes();
}

/// 读写 ZIP 时遇到格式错误、越界或校验失败抛出的异常。
class ArchiveFormatException implements Exception {
  ArchiveFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ZipEntryInfo {
  ZipEntryInfo({
    required this.name,
    required this.rawName,
    required this.flags,
    required this.method,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
    this.modTime = 0,
    this.modDate = 0,
    this.isUtf8 = false,
  });

  /// 条目名：带 UTF-8 标志位或合法 UTF-8 时按 UTF-8 解码，否则 latin1 原样保留。
  final String name;

  /// 中央目录里原始的文件名字节，原样写回时使用。
  final Uint8List rawName;

  final int flags;
  final int method;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
  final int modTime;
  final int modDate;
  final bool isUtf8;

  bool get isDirectory => name.endsWith('/');
  bool get isFile => !isDirectory;
  bool get isEncrypted => (flags & 0x1) != 0;
  bool get canDecompress => method == methodStored || method == methodDeflate;
}

/// 把路径规范成安全、可写的条目名：
/// 统一用 `/`；去掉开头的 `/` 与 Windows 盘符；`.`、`..` 会被丢弃，不会向上越级；
/// 去掉控制字符。结果为空时返回 null。
String? sanitizeEntryName(String input) {
  final sb = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    final c = input.codeUnitAt(i);
    if (c < 0x20 || c == 0x7F) continue;
    sb.write(c == 0x5C ? '/' : input[i]);
  }
  var s = sb.toString();
  if (RegExp(r'^[A-Za-z]:').hasMatch(s)) s = s.substring(2);
  final isDir = s.endsWith('/');
  final parts = <String>[];
  for (final seg in s.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  if (parts.isEmpty) return null;
  final out = parts.join('/');
  return isDir ? '$out/' : out;
}

/// 条目校验状态。
enum EntryIntegrity {
  /// 完整读通并核对过大小与 CRC32。
  ok,

  /// 压缩算法不支持，无法校验（不能当作通过）。
  unverified,

  /// 校验失败。
  failed,
}

/// 单条目的校验结果。
class EntryCheck {
  const EntryCheck(this.status, this.reason);

  final EntryIntegrity status;

  /// 通过时为 null；否则为具体原因。
  final String? reason;
}

/// 输出压缩包的整体校验结果。
class ZipVerification {
  ZipVerification({
    required this.entryCount,
    required this.verifiedCount,
    required this.unverifiedNames,
    required this.unverifiedReasons,
    required this.problems,
  });

  /// 非目录条目总数。
  final int entryCount;

  /// 校验通过的条目数。
  final int verifiedCount;

  /// 使用了不支持校验的压缩方式、未经验证的条目名。
  final List<String> unverifiedNames;

  /// 未经验证条目的原因说明。
  final List<String> unverifiedReasons;

  /// 校验失败的具体问题。
  final List<String> problems;

  bool get ok => problems.isEmpty;
}

/// 读取 ZIP 的中央目录，并提供受限制的读取、校验与流式搬运。
///
/// 所有解压读取都会：先检查声明的解压大小是否超过上限，再在解压过程中按实际输出字节数
/// 再次限流，最后核对实际大小与 CRC32，避免被篡改的声明值绕过检查。
class ZipReader {
  ZipReader._(this._raf, this.fileSize, this.entries);

  final RandomAccessFile _raf;
  final int fileSize;

  /// 中央目录里的全部条目。
  final List<ZipEntryInfo> entries;

  static ZipReader open(String path) {
    if (!File(path).existsSync()) {
      throw ArchiveFormatException('找不到文件：$path');
    }
    final raf = File(path).openSync(mode: FileMode.read);
    try {
      final size = raf.lengthSync();
      final list = _readCentralDirectory(raf, size);
      return ZipReader._(raf, size, list);
    } catch (_) {
      raf.closeSync();
      rethrow;
    }
  }

  void close() => _raf.closeSync();

  // ───────────────────────── 中央目录解析（严格校验） ─────────────────────────

  static List<ZipEntryInfo> _readCentralDirectory(
    RandomAccessFile raf,
    int size,
  ) {
    if (size < 22) throw ArchiveFormatException('不是有效的 ZIP 压缩包：文件过小');

    // 从尾部往前找结束记录签名（最多回溯 64 KB 注释区）。
    final tailLen = size < 0x10000 + 22 ? size : 0x10000 + 22;
    raf.setPositionSync(size - tailLen);
    final tail = raf.readSync(tailLen);
    var eocdInTail = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (_u32(tail, i) == 0x06054b50) {
        final commentLen = _u16(tail, i + 20);
        if (i + 22 + commentLen <= tail.length) {
          eocdInTail = i;
          break;
        }
      }
    }
    if (eocdInTail < 0) {
      throw ArchiveFormatException('不是有效的 ZIP 压缩包：找不到中央目录结束记录');
    }
    final eocdAbs = size - tailLen + eocdInTail;

    final diskNo = _u16(tail, eocdInTail + 4);
    final cdDisk = _u16(tail, eocdInTail + 6);
    final entriesOnDisk16 = _u16(tail, eocdInTail + 8);
    var totalEntries = _u16(tail, eocdInTail + 10);
    var cdSize = _u32(tail, eocdInTail + 12);
    var cdOffset = _u32(tail, eocdInTail + 16);
    final commentLen = _u16(tail, eocdInTail + 20);

    if (eocdAbs + 22 + commentLen > size) {
      throw ArchiveFormatException('ZIP 结束记录的注释长度异常');
    }
    if (diskNo != 0 || cdDisk != 0) {
      throw ArchiveFormatException('暂不支持分卷 ZIP 压缩包');
    }

    final needZip64 = entriesOnDisk16 == 0xFFFF ||
        totalEntries == 0xFFFF ||
        cdSize == 0xFFFFFFFF ||
        cdOffset == 0xFFFFFFFF;
    var cdEndLimit = eocdAbs;

    if (needZip64) {
      final locAbs = eocdAbs - 20;
      if (locAbs < 0) {
        throw ArchiveFormatException('ZIP64 定位记录缺失：文件被截断');
      }
      raf.setPositionSync(locAbs);
      final loc = raf.readSync(20);
      if (loc.length < 20 || _u32(loc, 0) != 0x07064b50) {
        throw ArchiveFormatException(
          'ZIP64 定位记录缺失或损坏：结束记录使用了 ZIP64 标记，但找不到定位记录',
        );
      }
      final z64Disk = _u32(loc, 4);
      final z64Offset = _u64Checked(loc, 8);
      final totalDisks = _u32(loc, 16);
      if (z64Disk != 0 || totalDisks != 1) {
        throw ArchiveFormatException('暂不支持分卷 ZIP64 压缩包');
      }
      if (z64Offset < 0 || z64Offset + 56 > locAbs) {
        throw ArchiveFormatException('ZIP64 结束记录位置越界');
      }
      raf.setPositionSync(z64Offset);
      final rec = raf.readSync(56);
      if (rec.length < 56 || _u32(rec, 0) != 0x06064b50) {
        throw ArchiveFormatException('ZIP64 结束记录签名错误');
      }
      final recSize = _u64Checked(rec, 4);
      if (recSize < 44 || z64Offset + 12 + recSize > locAbs) {
        throw ArchiveFormatException('ZIP64 结束记录长度异常');
      }
      final z64DiskNo = _u32(rec, 16);
      final z64CdDisk = _u32(rec, 20);
      if (z64DiskNo != 0 || z64CdDisk != 0) {
        throw ArchiveFormatException('暂不支持分卷 ZIP64 压缩包');
      }
      final onDisk64 = _u64Checked(rec, 24);
      totalEntries = _u64Checked(rec, 32);
      cdSize = _u64Checked(rec, 40);
      cdOffset = _u64Checked(rec, 48);
      if (onDisk64 != totalEntries) {
        throw ArchiveFormatException(
          'ZIP64 中央目录条目数量不一致：本分卷 $onDisk64 个，总计 $totalEntries 个',
        );
      }
      if (totalEntries < 0 || cdSize < 0 || cdOffset < 0) {
        throw ArchiveFormatException('ZIP64 结束记录中的数值超出范围');
      }
      cdEndLimit = z64Offset;
    } else if (entriesOnDisk16 != totalEntries) {
      throw ArchiveFormatException(
        '中央目录条目数量不一致：本分卷 $entriesOnDisk16 个，总计 $totalEntries 个',
      );
    }

    if (totalEntries > kMaxZipEntries) {
      throw ArchiveFormatException('压缩包条目数量过多（共 $totalEntries 个），暂不支持处理');
    }
    if (cdSize > kMaxCentralDirectoryBytes) {
      throw ArchiveFormatException('中央目录过大（${cdSize ~/ (1024 * 1024)} MB），无法解析');
    }
    if (cdOffset < 0 || cdSize < 0 || cdOffset + cdSize > cdEndLimit) {
      throw ArchiveFormatException('中央目录的位置或长度越界，压缩包已损坏');
    }

    raf.setPositionSync(cdOffset);
    final cd = raf.readSync(cdSize);
    if (cd.length != cdSize) {
      throw ArchiveFormatException('中央目录读取不完整，压缩包已损坏或被截断');
    }

    final list = <ZipEntryInfo>[];
    var pos = 0;
    while (pos < cd.length) {
      if (pos + 46 > cd.length) {
        throw ArchiveFormatException('中央目录条目被截断');
      }
      if (_u32(cd, pos) != 0x02014b50) {
        // 中央目录数字签名记录（0x05054b50）只允许出现在全部条目之后。
        if (_u32(cd, pos) == 0x05054b50 && list.length == totalEntries) {
          break;
        }
        throw ArchiveFormatException('中央目录条目签名错误（第 ${list.length + 1} 个条目）');
      }
      final flags = _u16(cd, pos + 8);
      final method = _u16(cd, pos + 10);
      final crc32 = _u32(cd, pos + 16);
      var csize = _u32(cd, pos + 20);
      var usize = _u32(cd, pos + 24);
      final nameLen = _u16(cd, pos + 28);
      final extraLen = _u16(cd, pos + 30);
      final commentLen = _u16(cd, pos + 32);
      final diskStart16 = _u16(cd, pos + 34);
      final modTime = _u16(cd, pos + 12);
      final modDate = _u16(cd, pos + 14);
      var localOffset = _u32(cd, pos + 42);
      final end = pos + 46 + nameLen + extraLen + commentLen;
      if (end > cd.length) {
        throw ArchiveFormatException('中央目录条目长度越界（第 ${list.length + 1} 个条目）');
      }
      if (nameLen == 0) {
        throw ArchiveFormatException('中央目录中存在空文件名的条目');
      }
      final rawName = Uint8List.fromList(cd.sublist(pos + 46, pos + 46 + nameLen));

      final needsZip64 = csize == 0xFFFFFFFF ||
          usize == 0xFFFFFFFF ||
          localOffset == 0xFFFFFFFF ||
          diskStart16 == 0xFFFF;
      if (needsZip64) {
        final extraStart = pos + 46 + nameLen;
        final extraEnd = extraStart + extraLen;
        var ep = extraStart;
        int? z64usize;
        int? z64csize;
        int? z64off;
        var found = false;
        while (ep + 4 <= extraEnd) {
          final id = _u16(cd, ep);
          final len = _u16(cd, ep + 2);
          if (ep + 4 + len > extraEnd) {
            throw ArchiveFormatException(
                '中央目录扩展字段长度越界（第 ${list.length + 1} 个条目）');
          }
          if (id == 0x0001) {
            found = true;
            var q = ep + 4;
            final qEnd = q + len;
            int read8() {
              if (q + 8 > qEnd) {
                throw ArchiveFormatException(
                    'ZIP64 扩展字段长度不足（第 ${list.length + 1} 个条目）');
              }
              final v = _u64Checked(cd, q);
              q += 8;
              return v;
            }

            if (usize == 0xFFFFFFFF) z64usize = read8();
            if (csize == 0xFFFFFFFF) z64csize = read8();
            if (localOffset == 0xFFFFFFFF) z64off = read8();
            if (diskStart16 == 0xFFFF) {
              if (q + 4 > qEnd) {
                throw ArchiveFormatException(
                    'ZIP64 扩展字段长度不足（第 ${list.length + 1} 个条目）');
              }
              final disk = _u32(cd, q);
              if (disk != 0) throw ArchiveFormatException('暂不支持分卷 ZIP 压缩包');
              q += 4;
            }
          }
          ep += 4 + len;
        }
        if (!found) {
          throw ArchiveFormatException('缺少 ZIP64 扩展字段（第 ${list.length + 1} 个条目）');
        }
        usize = z64usize ?? usize;
        csize = z64csize ?? csize;
        localOffset = z64off ?? localOffset;
      }
      if (usize < 0 || csize < 0 || localOffset < 0) {
        throw ArchiveFormatException('条目大小或位置超出支持范围（第 ${list.length + 1} 个条目）');
      }
      if (localOffset + 30 > cdOffset) {
        throw ArchiveFormatException('本地文件头位置越界（${_safeNamePreview(rawName)}）');
      }

      final utf8Flag = (flags & 0x800) != 0;
      final validUtf8 = _isValidUtf8(rawName);
      final name = (utf8Flag || validUtf8)
          ? utf8.decode(rawName, allowMalformed: true)
          : latin1.decode(rawName);

      list.add(ZipEntryInfo(
        name: name,
        rawName: rawName,
        flags: flags,
        method: method,
        crc32: crc32,
        compressedSize: csize,
        uncompressedSize: usize,
        localHeaderOffset: localOffset,
        modTime: modTime,
        modDate: modDate,
        isUtf8: utf8Flag || validUtf8,
      ));
      pos = end;
    }

    if (list.length != totalEntries) {
      throw ArchiveFormatException(
        '中央目录条目数量不符：结束记录声明 $totalEntries 个，实际读到 ${list.length} 个',
      );
    }
    return list;
  }

  // ───────────────────────── 读取与校验 ─────────────────────────

  /// 定位条目数据区的绝对偏移，并检查边界。
  int _dataOffset(ZipEntryInfo e) {
    _raf.setPositionSync(e.localHeaderOffset);
    final h = _raf.readSync(30);
    if (h.length < 30 || _u32(h, 0) != 0x04034b50) {
      throw ArchiveFormatException(
        '本地文件头签名错误（${_safeNamePreview(e.rawName)}）',
      );
    }
    final nameLen = _u16(h, 26);
    final extraLen = _u16(h, 28);
    final dataStart = e.localHeaderOffset + 30 + nameLen + extraLen;
    if (dataStart < 0 || dataStart + e.compressedSize > fileSize) {
      throw ArchiveFormatException(
        '条目数据超出文件范围（${_safeNamePreview(e.rawName)}）',
      );
    }
    return dataStart;
  }

  /// 读取单个条目的解压结果（整条放进内存）。
  ///
  /// [maxUncompressedBytes] 是该条目解压后大小的硬上限。
  Uint8List readEntry(
    ZipEntryInfo e, {
    int maxUncompressedBytes = kMaxOtherEntryBytes,
  }) {
    if (e.isDirectory) return Uint8List(0);
    _ensureReadable(e, maxUncompressedBytes);
    // 必须复制每一块：stored 分支会复用 1MB 读缓冲，deflate 过滤器的输出也可能复用内存。
    // 若 copy 为 false，BytesBuilder 只保存切片视图，后续块会覆盖前面的数据。
    final out = BytesBuilder(copy: true);
    _streamInflate(
      e,
      maxUncompressedBytes: maxUncompressedBytes,
      onBytes: out.add,
    );
    return out.takeBytes();
  }

  /// 校验条目完整性：返回 `null` 表示通过，否则返回失败原因。
  ///
  /// 不支持的压缩方式会返回「无法校验」的说明（调用方应计为未校验，而不是通过）。
  String? verifyEntry(
    ZipEntryInfo e, {
    int maxUncompressedBytes = kMaxOtherEntryBytes,
  }) {
    final result = inspectEntry(e, maxUncompressedBytes: maxUncompressedBytes);
    return result.status == EntryIntegrity.ok ? null : result.reason;
  }

  /// 校验条目完整性，并区分「通过 / 算法不支持无法校验 / 校验失败」。
  EntryCheck inspectEntry(
    ZipEntryInfo e, {
    int maxUncompressedBytes = kMaxOtherEntryBytes,
  }) {
    if (e.isDirectory) return const EntryCheck(EntryIntegrity.ok, null);
    if ((e.flags & 1) != 0) {
      return EntryCheck(
        EntryIntegrity.failed,
        '条目已加密：${_safeNamePreview(e.rawName)}',
      );
    }
    if (e.method != methodStored && e.method != methodDeflate) {
      return EntryCheck(
        EntryIntegrity.unverified,
        '压缩方式（${e.method}）暂不支持校验：${_safeNamePreview(e.rawName)}',
      );
    }
    try {
      _streamInflate(e, maxUncompressedBytes: maxUncompressedBytes, onBytes: null);
      return const EntryCheck(EntryIntegrity.ok, null);
    } on ArchiveFormatException catch (err) {
      return EntryCheck(EntryIntegrity.failed, err.message);
    }
  }

  /// 读取条目未经解压的原始压缩字节（原样搬运时使用，大小受条目自身声明限制）。
  Uint8List readRawCompressed(ZipEntryInfo e) {
    final dataStart = _dataOffset(e);
    if (e.compressedSize < 0 || e.compressedSize > fileSize) {
      throw ArchiveFormatException('条目数据超出文件范围（${_safeNamePreview(e.rawName)}）');
    }
    _raf.setPositionSync(dataStart);
    final bytes = _raf.readSync(e.compressedSize);
    if (bytes.length != e.compressedSize) {
      throw ArchiveFormatException('条目数据不完整（${_safeNamePreview(e.rawName)}）');
    }
    return bytes;
  }

  void _ensureReadable(ZipEntryInfo e, int maxUncompressedBytes) {
    if ((e.flags & 1) != 0) {
      throw ArchiveFormatException('条目已加密，暂不支持（${_safeNamePreview(e.rawName)}）');
    }
    if (e.method != methodStored && e.method != methodDeflate) {
      throw ArchiveFormatException(
        '不支持的压缩方式（${e.method}）：${_safeNamePreview(e.rawName)}',
      );
    }
    if (e.uncompressedSize > maxUncompressedBytes) {
      throw ArchiveFormatException(
        '解压后体积过大（上限 ${_formatLimit(maxUncompressedBytes)}）：'
        '${_safeNamePreview(e.rawName)}',
      );
    }
  }

  /// 把原始压缩数据分块写给 [writer]（不整条读进内存）。
  void _streamRawTo(
    ZipWriter writer,
    ZipEntryInfo e, {
    Uint8List? rawNameOverride,
    bool? utf8Override,
  }) {
    final dataStart = _dataOffset(e);
    _raf.setPositionSync(dataStart);
    writer._beginRawEntry(
      rawName: rawNameOverride ?? e.rawName,
      method: e.method,
      crc32: e.crc32,
      compressedSize: e.compressedSize,
      uncompressedSize: e.uncompressedSize,
      isUtf8: utf8Override ?? e.isUtf8,
    );
    var remaining = e.compressedSize;
    final buf = Uint8List(1024 * 1024);
    while (remaining > 0) {
      final want = remaining < buf.length ? remaining : buf.length;
      final got = _raf.readIntoSync(buf, 0, want);
      if (got != want) {
        throw ArchiveFormatException(
          '源条目数据不完整（${_safeNamePreview(e.rawName)}）',
        );
      }
      writer._appendRawChunk(Uint8List.sublistView(buf, 0, got));
      remaining -= got;
    }
    writer._endRawEntry();
  }

  /// 核心解压流程：分块读取原始数据 → 增量 inflate → 按实际输出字节限流 → 校验大小与 CRC32。
  ///
  /// [onBytes] 为 null 时只校验不保留数据。
  void _streamInflate(
    ZipEntryInfo e, {
    required int maxUncompressedBytes,
    required void Function(Uint8List chunk)? onBytes,
  }) {
    // 解压前先按声明大小拦截一次，确保任何调用路径都不会解压超出上限的“炸弹”。
    if (e.uncompressedSize > maxUncompressedBytes) {
      throw ArchiveFormatException(
        '解压后体积过大（上限 ${_formatLimit(maxUncompressedBytes)}）：'
        '${_safeNamePreview(e.rawName)}',
      );
    }
    final dataStart = _dataOffset(e);
    _raf.setPositionSync(dataStart);

    var crc = 0;
    var total = 0;
    final declared = e.uncompressedSize;

    void consume(List<int> bytes) {
      final len = bytes.length;
      if (len == 0) return;
      total += len;
      if (total > maxUncompressedBytes) {
        throw ArchiveFormatException(
          '解压后体积超过上限（${_formatLimit(maxUncompressedBytes)}），已中止：'
          '${_safeNamePreview(e.rawName)}',
        );
      }
      if (total > declared) {
        throw ArchiveFormatException(
          '解压大小与声明不符（声明 $declared 字节）：${_safeNamePreview(e.rawName)}',
        );
      }
      final piece = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
      crc = getCrc32(piece, crc);
      onBytes?.call(piece);
    }

    if (e.method == methodStored) {
      if (e.compressedSize != declared) {
        throw ArchiveFormatException(
          '存储条目的压缩大小与解压大小不一致：${_safeNamePreview(e.rawName)}',
        );
      }
      final buf = Uint8List(1024 * 1024);
      var remaining = e.compressedSize;
      while (remaining > 0) {
        final want = remaining < buf.length ? remaining : buf.length;
        final got = _raf.readIntoSync(buf, 0, want);
        if (got != want) {
          throw ArchiveFormatException(
            '条目数据不完整（${_safeNamePreview(e.rawName)}）',
          );
        }
        consume(Uint8List.sublistView(buf, 0, got));
        remaining -= got;
      }
    } else if (e.method == methodDeflate) {
      final filter = RawZLibFilter.inflateFilter(raw: true);
      final buf = Uint8List(1024 * 1024);

      void drain({required bool end}) {
        while (true) {
          final out = filter.processed(flush: end, end: end);
          if (out == null || out.isEmpty) break;
          consume(out);
        }
      }

      var remaining = e.compressedSize;
      try {
        while (remaining > 0) {
          final want = remaining < buf.length ? remaining : buf.length;
          final got = _raf.readIntoSync(buf, 0, want);
          if (got != want) {
            throw ArchiveFormatException(
              '条目数据不完整（${_safeNamePreview(e.rawName)}）',
            );
          }
          filter.process(buf, 0, got);
          drain(end: false);
          remaining -= got;
        }
        drain(end: true);
      } on ArchiveFormatException {
        rethrow;
      } catch (_) {
        throw ArchiveFormatException(
          '解压失败（数据已损坏）：${_safeNamePreview(e.rawName)}',
        );
      }
    } else {
      throw ArchiveFormatException(
        '不支持的压缩方式（${e.method}）：${_safeNamePreview(e.rawName)}',
      );
    }

    if (total != declared) {
      throw ArchiveFormatException(
        '解压大小与声明不符（声明 $declared 字节，实际 $total 字节）：'
        '${_safeNamePreview(e.rawName)}',
      );
    }
    if (crc != (e.crc32 & 0xFFFFFFFF)) {
      throw ArchiveFormatException('CRC32 校验失败：${_safeNamePreview(e.rawName)}');
    }
  }

  static String _safeNamePreview(Uint8List rawName) {
    final s = _isValidUtf8(rawName)
        ? utf8.decode(rawName, allowMalformed: true)
        : latin1.decode(rawName);
    final safe = sanitizeEntryName(s) ?? '(无效路径)';
    return safe.length > 60 ? '${safe.substring(0, 60)}…' : safe;
  }
}

// ───────────────────────── 输出包整体校验 ─────────────────────────

/// 对输出压缩包做整体校验：逐条目真实解压核对大小与 CRC32，并检查条目数量。
ZipVerification verifyZipArchiveDetailed(String path, {int? expectedFileCount}) {
  if (!File(path).existsSync()) {
    return ZipVerification(
      entryCount: 0,
      verifiedCount: 0,
      unverifiedNames: const [],
      unverifiedReasons: const [],
      problems: const ['输出文件不存在'],
    );
  }
  final problems = <String>[];
  final unverified = <String>[];
  final unverifiedReasons = <String>[];
  var files = 0;
  var verified = 0;
  ZipReader? reader;
  try {
    reader = ZipReader.open(path);
    final actualSize = File(path).lengthSync();
    for (final e in reader.entries) {
      if (e.isDirectory) continue;
      files++;
      final check = reader.inspectEntry(e);
      switch (check.status) {
        case EntryIntegrity.ok:
          verified++;
        case EntryIntegrity.unverified:
          unverified.add(e.name);
          unverifiedReasons.add(check.reason ?? '条目无法校验：${e.name}');
        case EntryIntegrity.failed:
          problems.add(check.reason ?? '条目损坏：${e.name}');
      }
    }
    if (expectedFileCount != null && files != expectedFileCount) {
      problems.add('条目数量不符：应有 $expectedFileCount 个，实际 $files 个');
    }
    if (actualSize <= 0) problems.add('输出文件为空');
  } on ArchiveFormatException catch (err) {
    problems.add(err.message);
  } catch (err) {
    problems.add('校验输出压缩包时出错：$err');
  } finally {
    reader?.close();
  }
  return ZipVerification(
    entryCount: files,
    verifiedCount: verified,
    unverifiedNames: unverified,
    unverifiedReasons: unverifiedReasons,
    problems: problems,
  );
}

/// 校验输出压缩包：返回 `null` 表示全部条目都通过校验，否则返回原因描述。
///
/// 存在「算法不支持、无法校验」的条目时也会返回说明，不会当成全部通过。
String? verifyZipArchive(String path, {int? expectedFileCount}) {
  final result =
      verifyZipArchiveDetailed(path, expectedFileCount: expectedFileCount);
  if (result.ok && result.unverifiedNames.isEmpty) return null;
  if (result.ok) return result.unverifiedReasons.join('；');
  return result.problems.join('；');
}

// ───────────────────────── 写入 ─────────────────────────

/// 按指定编码规则把条目名编码成写入 ZIP 用的原始字节。
({Uint8List bytes, bool utf8}) encodeEntryName(
  String name, {
  required bool preferUtf8,
}) {
  if (preferUtf8) {
    return (bytes: Uint8List.fromList(utf8.encode(name)), utf8: true);
  }
  try {
    return (bytes: Uint8List.fromList(latin1.encode(name)), utf8: false);
  } on ArgumentError {
    return (bytes: Uint8List.fromList(utf8.encode(name)), utf8: true);
  }
}

class ZipWriter {
  ZipWriter._(this._out, this._path);

  final RandomAccessFile _out;
  final String _path;
  final BytesBuilder _central = BytesBuilder(copy: false);
  int _offset = 0;
  int _count = 0;
  bool _closed = false;
  int _rawRemaining = -1;

  static ZipWriter create(String path) {
    final f = File(path);
    f.parent.createSync(recursive: true);
    return ZipWriter._(f.openSync(mode: FileMode.write), path);
  }

  /// 写入一个不压缩存储的条目，返回写入的数据字节数。
  int addStored(String name, List<int> data, {int modTime = 0, int modDate = 0}) {
    final raw = Uint8List.fromList(utf8.encode(name));
    _validateName(raw);
    _writeEntry(
      rawName: raw,
      flags: 0x800,
      method: methodStored,
      modTime: modTime,
      modDate: modDate,
      crc: getCrc32(data),
      csize: data.length,
      usize: data.length,
    );
    _writeBytes(data);
    return data.length;
  }

  /// 写入一个目录条目。
  void addDirectory(
    ZipEntryInfo e, {
    Uint8List? rawNameOverride,
    bool? utf8Override,
  }) {
    if (rawNameOverride != null) {
      _validateName(rawNameOverride);
      _writeEntry(
        rawName: rawNameOverride,
        flags: (utf8Override ?? e.isUtf8) ? 0x800 : 0,
        method: methodStored,
        modTime: e.modTime,
        modDate: e.modDate,
        crc: 0,
        csize: 0,
        usize: 0,
      );
      return;
    }
    final raw = e.isUtf8
        ? Uint8List.fromList(utf8.encode(e.name))
        : Uint8List.fromList(latin1.encode(e.name));
    _validateName(raw);
    _writeEntry(
      rawName: raw,
      flags: e.isUtf8 ? 0x800 : 0,
      method: methodStored,
      modTime: e.modTime,
      modDate: e.modDate,
      crc: 0,
      csize: 0,
      usize: 0,
    );
  }

  /// 写入一条与源条目同名编码规则（保留 GBK 原始文件名）的条目。
  int addStoredLike(ZipEntryInfo src, String newName, List<int> data) {
    final encoded = encodeEntryName(newName, preferUtf8: src.isUtf8);
    _validateName(encoded.bytes);
    _writeEntry(
      rawName: encoded.bytes,
      flags: encoded.utf8 ? 0x800 : 0,
      method: methodStored,
      modTime: src.modTime,
      modDate: src.modDate,
      crc: getCrc32(data),
      csize: data.length,
      usize: data.length,
    );
    _writeBytes(data);
    return data.length;
  }

  /// 按源条目的压缩风格写回图片：源条目原本是 Deflate 且新数据确实能压小时，
  /// 继续用 Deflate（避免把源包原本省下的体积“还原”成更大文件）；否则原样存储。
  int addCompactLike(ZipEntryInfo src, String newName, List<int> data) {
    if (src.method == methodDeflate) {
      final packed = _deflateRawBytes(data);
      if (packed.length < data.length) {
        final encoded = encodeEntryName(newName, preferUtf8: src.isUtf8);
        _validateName(encoded.bytes);
        _writeEntry(
          rawName: encoded.bytes,
          flags: encoded.utf8 ? 0x800 : 0,
          method: methodDeflate,
          modTime: src.modTime,
          modDate: src.modDate,
          crc: getCrc32(data),
          csize: packed.length,
          usize: data.length,
        );
        _writeBytes(packed);
        return packed.length;
      }
    }
    return addStoredLike(src, newName, data);
  }

  static Uint8List _deflateRawBytes(List<int> data) => deflateZipRaw(data);

  /// 按原压缩方式搬运条目（分块读取，不整条读进内存）。
  void copyRawStreamed(
    ZipReader reader,
    ZipEntryInfo e, {
    Uint8List? rawNameOverride,
    bool? utf8Override,
  }) {
    reader._streamRawTo(
      this,
      e,
      rawNameOverride: rawNameOverride,
      utf8Override: utf8Override,
    );
  }

  /// 把源包里的条目原样（已压缩字节）搬过来：GIF、说明文件等。
  void copyRaw(
    ZipEntryInfo e,
    Uint8List compressedBytes, {
    Uint8List? rawNameOverride,
    bool? utf8Override,
  }) {
    final rawName = rawNameOverride ?? e.rawName;
    _validateName(rawName);
    if (compressedBytes.length != e.compressedSize) {
      throw ArchiveFormatException('原始条目数据不完整（${e.name}）');
    }
    _writeEntry(
      rawName: rawName,
      // 去掉「数据描述符」标记：新写入的本地头里已经写好真实大小和 CRC。
      flags: ((utf8Override ?? e.isUtf8) ? 0x800 : 0),
      method: e.method,
      modTime: e.modTime,
      modDate: e.modDate,
      crc: e.crc32,
      csize: e.compressedSize,
      usize: e.uncompressedSize,
    );
    _writeBytes(compressedBytes);
  }

  void _beginRawEntry({
    required Uint8List rawName,
    required int method,
    required int crc32,
    required int compressedSize,
    required int uncompressedSize,
    required bool isUtf8,
  }) {
    if (_rawRemaining >= 0) throw StateError('上一条原始条目尚未结束');
    _validateName(rawName);
    _writeEntry(
      rawName: rawName,
      flags: isUtf8 ? 0x800 : 0,
      method: method,
      modTime: 0,
      modDate: 0,
      crc: crc32,
      csize: compressedSize,
      usize: uncompressedSize,
    );
    _rawRemaining = compressedSize;
  }

  void _appendRawChunk(Uint8List chunk) {
    if (_rawRemaining < 0) throw StateError('没有正在写入的原始条目');
    if (chunk.length > _rawRemaining) {
      throw ArchiveFormatException('原始条目数据超出声明的压缩大小');
    }
    _rawRemaining -= chunk.length;
    _writeBytes(chunk);
  }

  void _endRawEntry() {
    if (_rawRemaining < 0) throw StateError('没有正在写入的原始条目');
    if (_rawRemaining != 0) {
      throw ArchiveFormatException('原始条目数据不完整，缺少 $_rawRemaining 字节');
    }
    _rawRemaining = -1;
  }

  void _validateName(Uint8List rawName) {
    if (rawName.isEmpty || rawName.length > 0xFFFF) {
      throw ArchiveFormatException('条目文件名长度不合法（${rawName.length} 字节）');
    }
  }

  void _checkSize(int value, String what) {
    if (value < 0 || value > _kLimit32) {
      throw ArchiveFormatException('$what超出 32 位 ZIP 上限：$value 字节');
    }
  }

  void _writeEntry({
    required Uint8List rawName,
    required int flags,
    required int method,
    required int crc,
    required int csize,
    required int usize,
    int modTime = 0,
    int modDate = 0,
  }) {
    if (_closed) throw StateError('ZipWriter 已关闭');
    if (_count >= 0xFFFE) {
      throw ArchiveFormatException('条目数量超过 65534 个上限，无法写入标准 ZIP');
    }
    _checkSize(csize, '条目压缩大小');
    _checkSize(usize, '条目解压大小');
    _checkSize(_offset, '条目写入位置');
    final localHeaderOffset = _offset;
    final next = _offset + 30 + rawName.length + csize;
    if (next > _kLimit32) {
      throw ArchiveFormatException('输出文件超过 4 GB 上限，无法写入标准 ZIP');
    }
    if (_central.length + 46 + rawName.length > _kLimit32) {
      throw ArchiveFormatException('中央目录超过 4 GB 上限，无法写入标准 ZIP');
    }

    final local = ByteData(30);
    local.setUint32(0, 0x04034b50, Endian.little);
    local.setUint16(4, 20, Endian.little);
    local.setUint16(6, flags, Endian.little);
    local.setUint16(8, method, Endian.little);
    local.setUint16(10, modTime, Endian.little);
    local.setUint16(12, modDate, Endian.little);
    local.setUint32(14, crc & 0xFFFFFFFF, Endian.little);
    local.setUint32(18, csize, Endian.little);
    local.setUint32(22, usize, Endian.little);
    local.setUint16(26, rawName.length, Endian.little);
    _writeBytes(local.buffer.asUint8List());
    _writeBytes(rawName);

    final cd = ByteData(46);
    cd.setUint32(0, 0x02014b50, Endian.little);
    cd.setUint16(4, 20, Endian.little);
    cd.setUint16(6, 20, Endian.little);
    cd.setUint16(8, flags, Endian.little);
    cd.setUint16(10, method, Endian.little);
    cd.setUint16(12, modTime, Endian.little);
    cd.setUint16(14, modDate, Endian.little);
    cd.setUint32(16, crc & 0xFFFFFFFF, Endian.little);
    cd.setUint32(20, csize, Endian.little);
    cd.setUint32(24, usize, Endian.little);
    cd.setUint16(28, rawName.length, Endian.little);
    cd.setUint32(42, localHeaderOffset, Endian.little);
    _central.add(cd.buffer.asUint8List());
    _central.add(rawName);
    _count++;
  }

  void _writeBytes(List<int> bytes) {
    _out.writeFromSync(bytes);
    _offset += bytes.length;
  }

  /// 写入中央目录并关闭文件，返回输出文件的总大小。
  int finish() {
    if (_closed) return _offset;
    if (_rawRemaining >= 0) {
      throw ArchiveFormatException('仍有条目数据未写完');
    }
    final cdBytes = _central.takeBytes();
    _checkSize(cdBytes.length, '中央目录大小');
    _checkSize(_offset, '中央目录位置');
    final total = _offset + cdBytes.length + 22;
    if (total > _kLimit32) {
      throw ArchiveFormatException('输出文件超过 4 GB 上限，无法写入标准 ZIP');
    }
    final cdOffset = _offset;
    _writeBytes(cdBytes);

    final eocd = ByteData(22);
    eocd.setUint32(0, 0x06054b50, Endian.little);
    eocd.setUint16(8, _count, Endian.little);
    eocd.setUint16(10, _count, Endian.little);
    eocd.setUint32(12, cdBytes.length, Endian.little);
    eocd.setUint32(16, cdOffset, Endian.little);
    _writeBytes(eocd.buffer.asUint8List());
    _closed = true;
    _out.closeSync();
    return _offset;
  }

  /// 中止写入：关闭文件并删除尚未完成的输出。
  void abort() {
    if (!_closed) {
      _closed = true;
      try {
        _out.closeSync();
      } catch (_) {}
    }
    try {
      final f = File(_path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

// ───────────────────────── 写入前的整体检查 ─────────────────────────

/// 在真正开始处理之前检查输出 ZIP 是否超出格式上限。
void checkZipWriteLimits({
  required int entryCount,
  required int sourceSize,
  int? targetBytes,
}) {
  if (entryCount > 65534) {
    throw ArchiveFormatException(
      '压缩包条目太多（$entryCount 个），超过 65534 个上限，无法写入标准 ZIP',
    );
  }
  if (sourceSize > _kLimit32) {
    throw ArchiveFormatException('源文件解压后超过 4 GB 上限，无法写入标准 ZIP');
  }
  if (targetBytes != null && targetBytes > _kLimit32) {
    throw ArchiveFormatException('目标大小超过 4 GB 上限，无法写入标准 ZIP');
  }
}

// ───────────────────────── 基础数值读取 ─────────────────────────

int _u16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);

int _u32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

/// 读取小端 uint64；超出 Dart 有符号 64 位范围（最高位为 1）时报错。
int _u64Checked(Uint8List b, int o) {
  final lo = _u32(b, o);
  final hi = _u32(b, o + 4);
  if (hi & 0x80000000 != 0) {
    throw ArchiveFormatException('ZIP 中的 64 位数值超出支持范围');
  }
  return lo + hi * 0x100000000;
}

bool _isValidUtf8(Uint8List bytes) {
  var i = 0;
  final n = bytes.length;
  while (i < n) {
    final b = bytes[i];
    if (b < 0x80) {
      i++;
      continue;
    }
    final int need;
    final int min;
    var cp = 0;
    if (b >= 0xC2 && b <= 0xDF) {
      need = 1;
      min = 0x80;
      cp = b & 0x1F;
    } else if (b >= 0xE0 && b <= 0xEF) {
      need = 2;
      min = 0x800;
      cp = b & 0x0F;
    } else if (b >= 0xF0 && b <= 0xF4) {
      need = 3;
      min = 0x10000;
      cp = b & 0x07;
    } else {
      return false;
    }
    if (i + need >= n) return false;
    for (var k = 1; k <= need; k++) {
      final c = bytes[i + k];
      if (c < 0x80 || c > 0xBF) return false;
      cp = (cp << 6) | (c & 0x3F);
    }
    if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
      return false;
    }
    i += need + 1;
  }
  return true;
}

String _formatLimit(int bytes) {
  if (bytes >= 1024 * 1024 * 1024 && bytes % (1024 * 1024 * 1024) == 0) {
    return '${bytes ~/ (1024 * 1024 * 1024)} GB';
  }
  return '${bytes ~/ (1024 * 1024)} MB';
}