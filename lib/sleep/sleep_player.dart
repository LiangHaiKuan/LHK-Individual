import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../debug/log_bus.dart';
import 'audio_library.dart';

/// 循环模式。
enum LoopMode {
  /// 播完这一首就停。
  none,

  /// 单曲循环：一直重复当前这一首。
  one,

  /// 列表循环：播完一首接下一首，到末尾回到第一首。
  all,

  /// 随机播放：随机挑一首，不和当前这首重复。
  shuffle,
}

extension LoopModeText on LoopMode {
  String get label => switch (this) {
        LoopMode.none => '播完停',
        LoopMode.one => '单曲循环',
        LoopMode.all => '列表循环',
        LoopMode.shuffle => '随机播放',
      };
}

/// 统一播放器：管理播放列表、循环模式、定时关闭。
///
/// 为什么单独一个类而不是写在页面里
/// ------------------------------
/// 定时关闭要在**页面退出后**仍然生效（用户可能切到别的界面，
/// 甚至锁屏）。播放器如果绑在页面 State 上，页面一销毁计时就没了。
/// 所以做成全局单例，生命周期跟 app 走。
///
/// 用 ChangeNotifier 而不是 setState：播放页和列表页都要跟着变，
/// 一个通知能让两边同时刷新。
class SleepPlayer extends ChangeNotifier {
  SleepPlayer._();

  static final SleepPlayer instance = SleepPlayer._();

  final AudioPlayer _player = AudioPlayer();
  final Random _rnd = Random();

  // ── 状态 ──
  List<AudioTrack> _queue = <AudioTrack>[];
  int _index = -1;
  LoopMode _loopMode = LoopMode.all;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _ready = false;

  // ── 定时关闭 ──
  Duration? _sleepTimerTotal;
  DateTime? _sleepTimerStart;
  Timer? _sleepTimer;

  // ── Getters ──
  List<AudioTrack> get queue => List<AudioTrack>.unmodifiable(_queue);
  int get index => _index;
  LoopMode get loopMode => _loopMode;
  bool get playing => _playing;
  Duration get position => _position;
  Duration get duration => _duration;

  AudioTrack? get current =>
      _index >= 0 && _index < _queue.length ? _queue[_index] : null;

  bool get hasPrevious => _queue.length > 1;
  bool get hasNext => _queue.length > 1;

  /// 定时剩余时间。没设定时返回 null。
  Duration? get sleepRemaining {
    if (_sleepTimerTotal == null || _sleepTimerStart == null) return null;
    final Duration elapsed = DateTime.now().difference(_sleepTimerStart!);
    final Duration left = _sleepTimerTotal! - elapsed;
    return left.isNegative ? Duration.zero : left;
  }

  Duration? get sleepTotal => _sleepTimerTotal;

  // ── 初始化 ──

  Future<void> init() async {
    if (_ready) return;
    _ready = true;

    _player.setReleaseMode(ReleaseMode.stop);

    _player.onPositionChanged.listen((Duration p) {
      _position = p;
      notifyListeners();
    });

    _player.onDurationChanged.listen((Duration d) {
      // 有些格式拿不到时长，这时用记录里的
      if (d.inMilliseconds > 0) {
        _duration = d;
        notifyListeners();
      }
    });

    _player.onPlayerStateChanged.listen((PlayerState s) {
      _playing = s == PlayerState.playing;
      notifyListeners();
    });

    _player.onPlayerComplete.listen((_) {
      _onTrackFinished();
    });

    L.i('PLAYER', '播放器初始化完成');
  }

  /// 用某个列表替换队列。默认从第一首开始（最新的那个）。
  void setQueue(List<AudioTrack> tracks, {int startIndex = 0}) {
    _queue = List<AudioTrack>.from(tracks);
    if (_queue.isEmpty) {
      _index = -1;
      _duration = Duration.zero;
      _position = Duration.zero;
    } else {
      _index = startIndex.clamp(0, _queue.length - 1);
    }
    notifyListeners();
  }

  /// 一条新音频生成好了，插到队首并立刻播。
  Future<void> playNew(AudioTrack track) async {
    // 已经在列表里就不重复加（按 id 判重）
    _queue.removeWhere((AudioTrack t) => t.id == track.id);
    _queue.insert(0, track);
    _index = 0;
    notifyListeners();
    await play();
  }

  // ── 播放控制 ──

  Future<void> play() async {
    final AudioTrack? t = current;
    if (t == null) return;
    try {
      final String path = await AudioLibrary.instance.pathOf(t);
      // setSource + resume 而不是直接 play(url)：
      //   · play() 内部也会 setSource，但某些平台版本上会偶发
      //     "还没准备好就 resume"导致开头发闷
      //   · 分开写可以确保 source 真的设好了再播
      await _player.setSource(DeviceFileSource(path));
      await _player.resume();
      _playing = true;
      // 先用记录里的时长兜底，等 onDurationChanged 再纠正
      _duration = t.duration;
      _position = Duration.zero;
      notifyListeners();
      L.i('PLAYER', '播放 ${t.fileName} ${t.summary}');
    } catch (e) {
      L.e('PLAYER', '播放失败', e);
      _playing = false;
      notifyListeners();
    }
  }

  Future<void> pause() async {
    await _player.pause();
    _playing = false;
    notifyListeners();
  }

  Future<void> toggle() async {
    if (_playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seek(Duration to) async {
    final Duration target = to.isNegative
        ? Duration.zero
        : (to > _duration ? _duration : to);
    await _player.seek(target);
    _position = target;
    notifyListeners();
  }

  /// 进度比例 0~1。
  double get progress {
    if (_duration.inMilliseconds <= 0) return 0;
    return (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0);
  }

  Future<void> next() async {
    if (_queue.isEmpty) return;
    if (_loopMode == LoopMode.shuffle) {
      _index = _randomOtherIndex();
    } else {
      if (_index >= _queue.length - 1) {
        if (_loopMode == LoopMode.all) {
          _index = 0;
        } else {
          return; // 列表到头且不是循环，就不动
        }
      } else {
        _index++;
      }
    }
    await play();
  }

  Future<void> previous() async {
    if (_queue.isEmpty) return;
    // 播了超过 3 秒，先回到本曲开头（和主流播放器一致）
    if (_position.inSeconds >= 3) {
      await seek(Duration.zero);
      return;
    }
    if (_loopMode == LoopMode.shuffle) {
      _index = _randomOtherIndex();
    } else {
      if (_index <= 0) {
        if (_loopMode == LoopMode.all) {
          _index = _queue.length - 1;
        } else {
          return;
        }
      } else {
        _index--;
      }
    }
    await play();
  }

  /// 跳到队列里指定的某一首。
  Future<void> playAt(int i) async {
    if (i < 0 || i >= _queue.length) return;
    _index = i;
    await play();
  }

  int _randomOtherIndex() {
    if (_queue.length <= 1) return 0;
    // 用 dart:math 的 Random 而不是时间戳取模：
    // 时间戳取模在快速连点时容易拿到同样的值，感觉"随机不动"。
    int i = _rnd.nextInt(_queue.length);
    for (int k = 0; k < 20 && i == _index; k++) {
      i = _rnd.nextInt(_queue.length);
    }
    return i;
  }

  /// 一首播完。
  Future<void> _onTrackFinished() async {
    // 定时到了就别续播
    if (_sleepTimerTotal != null && sleepRemaining == Duration.zero) {
      await _expireSleepTimer();
      return;
    }
    switch (_loopMode) {
      case LoopMode.one:
        // 单曲循环：重播同一首
        await seek(Duration.zero);
        await play();
      case LoopMode.none:
        // 播完停：列表里还有下一首就播下一首，到末尾才真停。
        // 用户选了"播完停"通常是"别一直循环"，不是"只听一首"。
        if (_index < _queue.length - 1) {
          _index++;
          await play();
        } else {
          _playing = false;
          _position = Duration.zero;
          await seek(Duration.zero);
          notifyListeners();
        }
      case LoopMode.all:
      case LoopMode.shuffle:
        // 两种循环模式行为一样：切下一首。
        // （上面那个空 case 落到这里，Dart 允许空 case 共享实现。）
        await next();
    }
  }

  // ── 循环模式 ──

  void setLoopMode(LoopMode m) {
    _loopMode = m;
    notifyListeners();
    L.i('PLAYER', '循环模式：${m.label}');
  }

  /// 点一下在四种模式里轮换。
  void cycleLoopMode() {
    const List<LoopMode> order = <LoopMode>[
      LoopMode.all,
      LoopMode.one,
      LoopMode.shuffle,
      LoopMode.none,
    ];
    final int i = order.indexOf(_loopMode);
    setLoopMode(order[(i + 1) % order.length]);
  }

  // ── 定时关闭 ──

  /// 设定 X 分钟后停止播放。传 null 取消。
  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepTimer = null;

    if (d == null || d <= Duration.zero) {
      _sleepTimerTotal = null;
      _sleepTimerStart = null;
      notifyListeners();
      L.i('PLAYER', '定时取消');
      return;
    }

    _sleepTimerTotal = d;
    _sleepTimerStart = DateTime.now();
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (sleepRemaining == Duration.zero) {
        t.cancel();
        _sleepTimer = null;
        _expireSleepTimer();
      } else {
        notifyListeners(); // 让界面上的倒计时跟着走
      }
    });
    notifyListeners();
    L.i('PLAYER', '定时 ${d.inMinutes} 分钟后停止');
  }

  Future<void> _expireSleepTimer() async {
    L.i('PLAYER', '定时到，停止播放');
    _sleepTimerTotal = null;
    _sleepTimerStart = null;
    _playing = false;
    try {
      await _player.pause();
    } catch (_) {
      // 忽略
    }
    notifyListeners();
  }

  /// 剩余时间文本，比如 "23:45"。没设定时返回 null。
  String? get sleepRemainingText {
    final Duration? r = sleepRemaining;
    if (r == null) return null;
    final int m = r.inMinutes;
    final int s = r.inSeconds.remainder(60);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _player.dispose();
    super.dispose();
  }
}
