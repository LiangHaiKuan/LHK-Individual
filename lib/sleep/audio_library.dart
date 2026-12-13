import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../debug/log_bus.dart';

/// 一条已生成的音频记录。
///
/// 为什么要有这个类
/// ----------------
/// 用户的原话："每一次合成的音频都要保存记录下来，推送到播放列表里面，
/// 然后播放列表就可以多曲循环、随机播放。"
///
/// 所以生成完**不能删**。旧版本每次生成都会把上一版删掉
/// （audio_generator 里那段清理逻辑），只留最新一个，
/// 就没法做播放列表了。现在改成：
///   生成 → 存到 app 文档目录 → 写一条索引 → 播放列表里多一条
class AudioTrack {
  const AudioTrack({
    required this.id,
    required this.fileName,
    required this.modeKey,
    required this.modeName,
    required this.summary,
    required this.durationMs,
    required this.createdAt,
    required this.sizeBytes,
  });

  /// 唯一 id（文件名里的时间戳部分）。
  final String id;

  /// 只存文件名，不存绝对路径。
  ///
  /// 为什么：iOS 上 app 沙盒的绝对路径**每次启动都可能变**
  /// （容器 UUID 会换）。存了绝对路径的旧记录，下次启动就找不到文件了。
  /// 只存文件名，读的时候拼上当前目录，永远有效。
  final String fileName;

  /// 哪个模块生成的：count / body / random。
  final String modeKey;

  /// 模块的中文名，列表里直接显示。
  final String modeName;

  /// 参数摘要，比如"4秒 · 每侧2句 · 100"。
  final String summary;

  final int durationMs;
  final DateTime createdAt;
  final int sizeBytes;

  Duration get duration => Duration(milliseconds: durationMs);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'fileName': fileName,
        'modeKey': modeKey,
        'modeName': modeName,
        'summary': summary,
        'durationMs': durationMs,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'sizeBytes': sizeBytes,
      };

  static AudioTrack? fromJson(Map<String, dynamic> m) {
    try {
      return AudioTrack(
        id: m['id'] as String,
        fileName: m['fileName'] as String,
        modeKey: (m['modeKey'] as String?) ?? '',
        modeName: (m['modeName'] as String?) ?? '未命名',
        summary: (m['summary'] as String?) ?? '',
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.fromMillisecondsSinceEpoch(
            (m['createdAt'] as num?)?.toInt() ?? 0),
        sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null; // 单条坏掉不影响其他记录
    }
  }

  /// "3:25" 这种格式。
  String get durationText {
    final int m = duration.inMinutes;
    final int s = duration.inSeconds.remainder(60);
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// "12-13 21:45" 这种格式。
  String get createdText {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(createdAt.month)}-${two(createdAt.day)} '
        '${two(createdAt.hour)}:${two(createdAt.minute)}';
  }

  /// "3.2 MB"。
  String get sizeText {
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 音频库：管理所有生成过的音频文件 + 索引。
///
/// 索引存在 `<文档目录>/sleep_library/index.json`，
/// 音频文件存在 `<文档目录>/sleep_library/`，扁平放，不分子目录
/// （文件数不会有几百个，扁平更简单，出问题好排查）。
class AudioLibrary {
  AudioLibrary._();

  static final AudioLibrary instance = AudioLibrary._();

  Directory? _dir;
  final List<AudioTrack> _tracks = <AudioTrack>[];
  bool _loaded = false;

  /// 内存里的列表（按生成时间倒序，最新的在前）。
  List<AudioTrack> get tracks => List<AudioTrack>.unmodifiable(_tracks);

  bool get isEmpty => _tracks.isEmpty;

  Future<Directory> _ensureDir() async {
    if (_dir != null) return _dir!;
    final Directory docs = await getApplicationDocumentsDirectory();
    final Directory d = Directory('${docs.path}/sleep_library');
    if (!await d.exists()) {
      await d.create(recursive: true);
    }
    _dir = d;
    return d;
  }

  File _indexFile(Directory d) => File('${d.path}/index.json');

  /// 读索引。第一次调用时执行，之后走内存。
  Future<void> load() async {
    if (_loaded) return;
    try {
      final Directory d = await _ensureDir();
      final File f = _indexFile(d);
      if (await f.exists()) {
        final String raw = await f.readAsString();
        final dynamic parsed = jsonDecode(raw);
        _tracks.clear();
        if (parsed is List) {
          for (final dynamic item in parsed) {
            // 逐条保护：一条坏了不能连累整个列表
            if (item is! Map) continue;
            final AudioTrack? t =
                AudioTrack.fromJson(Map<String, dynamic>.from(item));
            if (t == null) continue;
            // 文件不在了（比如用户清了 app 数据）就跳过这条
            if (await File('${d.path}/${t.fileName}').exists()) {
              _tracks.add(t);
            }
          }
        }
      }
      // 最新的排前面
      _tracks.sort((AudioTrack a, AudioTrack b) =>
          b.createdAt.compareTo(a.createdAt));
      _loaded = true;
      L.i('LIB', '音频库载入 ${_tracks.length} 条');
    } catch (e) {
      L.w('LIB', '音频库载入失败：$e');
      _loaded = true; // 失败也算载入过，避免每次重建都重试
    }
  }

  Future<void> _saveIndex() async {
    try {
      final Directory d = await _ensureDir();
      final String raw = jsonEncode(
        _tracks.map((AudioTrack t) => t.toJson()).toList(),
      );
      await _indexFile(d).writeAsString(raw, flush: true);
    } catch (e) {
      L.w('LIB', '写索引失败：$e');
    }
  }

  /// 完整路径。
  Future<String> pathOf(AudioTrack t) async {
    final Directory d = await _ensureDir();
    return '${d.path}/${t.fileName}';
  }

  /// 新音频应该存到哪。
  Future<String> newFilePath(String fileName) async {
    final Directory d = await _ensureDir();
    return '${d.path}/$fileName';
  }

  /// 加一条记录。
  Future<void> add(AudioTrack t) async {
    _tracks.insert(0, t);
    await _saveIndex();
    L.i('LIB', '加入播放列表：${t.fileName} ${t.summary}');
  }

  /// 删一条（连文件一起删）。
  Future<void> remove(AudioTrack t) async {
    _tracks.removeWhere((AudioTrack x) => x.id == t.id);
    try {
      final Directory d = await _ensureDir();
      final File f = File('${d.path}/${t.fileName}');
      if (await f.exists()) await f.delete();
    } catch (e) {
      L.w('LIB', '删文件失败：$e');
    }
    await _saveIndex();
  }

  /// 批量删。返回真正删掉的条数。
  ///
  /// 逐个删而不是批量删目录：删到一半失败时，
  /// 已经删掉的能从列表里去掉，剩下的还留着，不会整体报废。
  Future<int> removeMany(List<AudioTrack> list) async {
    if (list.isEmpty) return 0;
    final Set<String> ids = list.map((AudioTrack t) => t.id).toSet();
    final Directory d = await _ensureDir();

    int ok = 0;
    for (final AudioTrack t in list) {
      try {
        final File f = File('${d.path}/${t.fileName}');
        if (await f.exists()) await f.delete();
        _tracks.removeWhere((AudioTrack x) => x.id == t.id);
        ok++;
      } catch (e) {
        L.w('LIB', '删 ${t.fileName} 失败：$e');
      }
    }
    await _saveIndex();
    L.i('LIB', '批量删除 $ok/${ids.length}');
    return ok;
  }

  /// 把外部音频文件导入播放列表。
  ///
  /// 用户要求："播放列表里面可以导入音频，我有一些好的背景噪声、
  /// 纯音乐，可以导入进来混着一起听。"
  ///
  /// 注意这是**导入**不是引用：
  /// 把文件**复制**进库目录，而不是记住原路径。
  /// 因为手机相册/下载目录里的原文件随时可能被用户删掉或移动，
  /// 记住原路径的话，下次打开就播不了了。
  ///
  /// 返回导入成功的记录；失败返回 null（调用方负责提示）。
  Future<AudioTrack?> importFile({
    required String sourcePath,
    required String displayName,
  }) async {
    try {
      final File src = File(sourcePath);
      if (!await src.exists()) {
        L.w('LIB', '导入失败：源文件不存在 $sourcePath');
        return null;
      }

      final Directory d = await _ensureDir();

      // 用时间戳 + 原扩展名做新文件名，避免重名覆盖
      final String stamp =
          DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      final String ext = _extOf(displayName);
      final String fileName = 'import_$stamp$ext';

      await src.copy('${d.path}/$fileName');
      final int size = await File('${d.path}/$fileName').length();

      final AudioTrack t = AudioTrack(
        id: 'imp_$stamp',
        fileName: fileName,
        modeKey: 'import',
        modeName: _prettyName(displayName),
        summary: '导入 · $ext',
        durationMs: 0, // 导入的拿不到时长，播的时候由播放器补
        createdAt: DateTime.now(),
        sizeBytes: size,
      );

      await add(t);
      L.i('LIB', '导入成功 $displayName → $fileName ($size bytes)');
      return t;
    } catch (e) {
      L.e('LIB', '导入失败', e);
      return null;
    }
  }

  /// 取扩展名（带点）。取不到就用 .mp3。
  static String _extOf(String name) {
    final int i = name.lastIndexOf('.');
    if (i < 0 || i == name.length - 1) return '.mp3';
    final String e = name.substring(i).toLowerCase();
    // 只接受常见音频扩展名，其他一律当 mp3
    const List<String> ok = <String>[
      '.mp3', '.wav', '.m4a', '.aac', '.ogg', '.flac', '.opus', '.wma',
    ];
    return ok.contains(e) ? e : '.mp3';
  }

  /// 去掉文件后缀，当显示名用。
  static String _prettyName(String name) {
    final int i = name.lastIndexOf('.');
    final String base = i > 0 ? name.substring(0, i) : name;
    // 太长会撑破列表，截断
    return base.length > 20 ? '${base.substring(0, 20)}…' : base;
  }

  /// 清空整个列表和所有文件。
  Future<void> clear() async {
    try {
      final Directory d = await _ensureDir();
      if (await d.exists()) {
        await d.delete(recursive: true);
      }
      _dir = null;
    } catch (e) {
      L.w('LIB', '清空失败：$e');
    }
    _tracks.clear();
    await _saveIndex();
  }

  /// 总占用空间，用于在 UI 上提示"要不要清理"。
  int get totalBytes =>
      _tracks.fold(0, (int sum, AudioTrack t) => sum + t.sizeBytes);

  String get totalSizeText {
    final int b = totalBytes;
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}
