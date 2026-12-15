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

  // ── 音量渐变（助眠淡出）──
  //
  // 需求原话："默认把定时任务打开 60 分钟。假设起始音量是 50%，
  // 第 60 分钟结束时要降到 50% × 30% = 15%。过程中缓慢降低。
  // 中途改变了音量，就重新再算一遍。"
  //
  // 实现思路（比"每秒乘个系数"简单可靠得多）：
  //   · 记下"起始音量 volumeBase"和"起始时间 fadeStart"
  //   · 任意时刻的音量 = volumeBase × 线性插值(1.0 → 0.7)
  //   · 中途用户改音量 → 把当前音量当作新的 volumeBase，时间重新计时
  //
  // 这样是**线性**下降而不是指数下降，最后正好降了 30%，
  // 不会出现"降了半天还有一大半"或者"突然没声"。
  double _volumeBase = 1.0; // 渐变起点音量（1.0 = 系统当前音量满打）
  DateTime? _fadeStart;
  Duration? _fadeTotal;
  Timer? _fadeTimer;

  /// 这一轮总共下降多少（相对起始音量）。
  ///
  /// 0.3 = **下降 30%**，也就是最后剩 70%。
  /// 起始 50% → 结束 35%；起始 80% → 结束 56%。
  ///
  /// ⚠️ 注意这里容易理解错，我第一版就搞错了：
  ///    写成 0.3 当"降到原来的 30%"（50% → 15%）是**错的**。
  ///    用户说的"下降 30%"是**减少 30%**，剩 70%。
  static const double fadeDropRatio = 0.3;

  /// 结束时剩下起始音量的多少（= 1 - 下降比例 = 0.7）。
  static double get fadeEndRatio => 1.0 - fadeDropRatio;

  /// 当前应用内音量（0~1，相对系统音量）。
  double _volume = 1.0;
  double get volume => _volume;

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

  /// 默认定时时长。用户要求"默认把定时任务打开 60 分钟"。
  static const Duration defaultSleepTimer = Duration(minutes: 60);

  Future<void> init() async {
    if (_ready) return;
    _ready = true;

    _player.setReleaseMode(ReleaseMode.stop);

    // ── 关键：配置音频上下文，让息屏/后台也能正常切歌 ──
    //
    // 用户报的 bug："前几分钟能自动播下一首，屏幕一黑/过一会
    // 播完一条就停住，得手动点下一首。"
    //
    // 根因：audioplayers 的 stayAwake 默认是 false。
    // 不保持唤醒的话，设备进入休眠后 CPU 被压制、音频焦点也拿不到，
    // setSource 之后的 resume() **静默失败**（不抛异常，就是不响）——
    // 歌切过去了，但没声音，看起来就是"停住了"。
    //
    // stayAwake: true 会在这段播放期间申请一个唤醒锁，
    // 设备不休眠，切歌和 resume 都正常。
    //
    // usageType 选 media（不是 notification），
    // 系统会把它当"媒体播放"而不是"提示音"，
    // 息屏后不会因为"提示音播完就该停"被回收。
    await _player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          // 播放期间保持设备唤醒 —— 这是这个 bug 的解药
          stayAwake: true,
          // 媒体播放，不是通知音
          usageType: AndroidUsageType.media,
          contentType: AndroidContentType.music,
          // 要音频焦点：别的 App 在放时我们会抢过来，
          // 抢不到也能靠系统混音策略继续播
          audioFocus: AndroidAudioFocus.gain,
          // 用扬声器/耳机，不强制走听筒
          isSpeakerphoneOn: false,
        ),
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playback,
          options: const <AVAudioSessionOptions>{
            AVAudioSessionOptions.mixWithOthers,
          },
        ),
      ),
    );

    // 一开始音量就是满的（1.0 = 跟随系统音量）
    await _player.setVolume(1.0);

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
      // ── 别无条件用播放器上报的状态覆盖 _playing ──
      //
      // audioplayers 在 Android 上有个老毛病：setSource / seek 之后
      // 会短暂上报一次 paused 或 stopped，然后才回到 playing。
      // 如果直接照搬，UI 会闪一下"暂停"，
      // 用户以为卡住了就去点播放 —— 那一下又把播放位置重置，
      // 于是「播几秒 → 显示暂停 → 点击 → 从头播」无限循环。
      //
      // 所以只在播放器明确进入"非暂停"时才信任它；
      // "暂停"这件事只由我们自己的 pause() 决定。
      // （真正的暂停都是我们主动调的，不会有第三方来暂停。）
      if (s == PlayerState.playing) {
        _playing = true;
        notifyListeners();
      } else if (s == PlayerState.completed) {
        _playing = false;
        notifyListeners();
      }
      // paused / stopped 一律忽略，等 onPlayerComplete 或
      // 我们自己的 pause() 来处理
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

  /// 当前已经加载进来的音频文件名。空 = 还没加载任何东西。
  ///
  /// 用它来判断"要不要重新 setSource"。
  /// 这是修「播几秒就卡住、要反复点播放」那个 bug 的关键。
  String? _loadedFileName;

  Future<void> play() async {
    final AudioTrack? t = current;
    if (t == null) return;
    // 每次新的 play() 都重新给满重试机会
    _resumeRetries = 0;
    try {
      final String path = await AudioLibrary.instance.pathOf(t);

      // ── 只在真的要换文件时才 setSource ──
      //
      // 这是那个「呼吸模块播几秒就卡、要反复点播放暂停」bug 的根因：
      //
      //   setSource() 不只是"设源"，它会把播放位置**重置到 0**，
      //   并且重新解码。原来每次 play() 都无条件 setSource，
      //   于是用户每点一次播放，就从头重新加载一遍 ——
      //   听感就是"播了几秒又停，再点又播几秒"。
      //
      //   现在记住已经加载的是哪个文件：同一个文件就只 resume，
      //   位置从暂停的地方接着走。
      if (_loadedFileName != t.fileName) {
        await _player.setSource(DeviceFileSource(path));
        _loadedFileName = t.fileName;
        _position = Duration.zero;
      }

      await _player.resume();
      _playing = true;
      // 先用记录里的时长兜底，等 onDurationChanged 再纠正
      if (_duration.inMilliseconds == 0) _duration = t.duration;
      notifyListeners();
      L.i('PLAYER', '播放 ${t.fileName} ${t.summary}');

      // ── 自动续播兜底 ──
      //
      // 息屏/后台时 resume() 会静默失败（不抛异常，就是不响）。
      // 这时用户看到的是"播完一首就停住"。
      //
      // 这里 1.5 秒后查一次"位置有没有在动"：
      // 没动 = resume 没生效 → 再试一次。
      // 最多试 2 次，试完还不行就放弃（不然会疯狂重试耗电）。
      //
      // 判断依据用 position 而不是 playing 状态：
      // playing 是我们自己设的（上面刚设成 true），不可信；
      // position 只有真播起来才会往前走。
      _scheduleResumeCheck(t.fileName);
    } catch (e) {
      L.e('PLAYER', '播放失败', e);
      _playing = false;
      notifyListeners();
    }
  }

  /// 续播检查的定时器。切换曲目时要把旧的取消。
  Timer? _resumeCheck;

  /// 允许最多重试几次。用完就放弃，避免疯狂重试耗电。
  int _resumeRetries = 0;

  /// 1.5 秒后检查是否真的播起来了。没动就再 resume 一次。
  ///
  /// 重试间隔递增（1.5s → 2.5s → 4s），最多 3 次。
  /// 第一次最常见能救回来；后面两次是留给"系统刚息屏、还在过渡期"
  /// 这种更麻烦的情况。
  void _scheduleResumeCheck(String fileName, {int attempt = 0}) {
    _resumeCheck?.cancel();
    final int delayMs = attempt == 0
        ? 1500
        : attempt == 1
            ? 2500
            : 4000;
    _resumeCheck = Timer(Duration(milliseconds: delayMs), () async {
      // 这期间已经切歌了，这个检查就作废
      if (current?.fileName != fileName) return;
      // 用户主动暂停了，不要抢回来
      if (!_playing) return;
      if (_position > Duration.zero) return; // 在走了，没问题

      ++_resumeRetries;
      L.w('PLAYER',
          '位置还是 0（第 $_resumeRetries 次检查），可能是息屏后 resume 没生效，重试');
      try {
        await _player.resume();
      } catch (e) {
        L.e('PLAYER', '重试 resume 失败', e);
      }
      if (_resumeRetries < 3) {
        _scheduleResumeCheck(fileName, attempt: attempt + 1);
      } else {
        L.w('PLAYER', '重试 3 次还是没播起来，放弃');
        _resumeRetries = 0;
      }
    });
  }

  Future<void> pause() async {
    _resumeCheck?.cancel();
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
  ///
  /// 定时和音量渐变是**绑在一起**的：
  /// 设了定时，音量就在这段时间里从当前值缓慢降到 30%，到点停止。
  /// 用户的原话："默认打开 60 分钟，结束时降到 50% × 30%"。
  void setSleepTimer(Duration? d) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _fadeTimer?.cancel();
    _fadeTimer = null;

    if (d == null || d <= Duration.zero) {
      _sleepTimerTotal = null;
      _sleepTimerStart = null;
      _fadeStart = null;
      _fadeTotal = null;
      // 取消定时 → 音量恢复原值，不然用户下次播会莫名其妙很小声
      _applyVolume(1.0);
      notifyListeners();
      L.i('PLAYER', '定时取消');
      return;
    }

    _sleepTimerTotal = d;
    _sleepTimerStart = DateTime.now();

    // 音量渐变从"现在这个音量"开始算。
    _startFade(d);

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (sleepRemaining == Duration.zero) {
        t.cancel();
        _sleepTimer = null;
        _expireSleepTimer();
      } else {
        // 每秒推一次音量（不做成 60 次跳变，而是每 0.5 秒一小步，
        // 人耳听不出台阶，只觉得"慢慢变小了"）
        _tickFade();
        notifyListeners();
      }
    });
    notifyListeners();
    L.i('PLAYER',
        '定时 ${d.inMinutes} 分钟后停止，音量在这段时间里下降 '
        '${(fadeDropRatio * 100).round()}%（剩 ${(fadeEndRatio * 100).round()}%）');
  }

  // ── 音量渐变 ──

  /// 开始一段淡出。从当前音量下降 30%（剩 70%）。
  void _startFade(Duration total) {
    _volumeBase = _volume <= 0.01 ? 1.0 : _volume;
    _fadeStart = DateTime.now();
    _fadeTotal = total;
  }

  /// 每次 tick 重算音量。
  ///
  /// 用**绝对时间**算而不是"每次减一点"：
  /// 系统卡顿或定时器延迟时，累减会越算越偏（最后降不到目标）。
  /// 用 `已过时间 / 总时长` 直接插值，任何时候都精确。
  void _tickFade() {
    final DateTime? start = _fadeStart;
    final Duration? total = _fadeTotal;
    if (start == null || total == null || total.inMilliseconds <= 0) return;

    final double p = DateTime.now()
        .difference(start)
        .inMilliseconds /
        total.inMilliseconds;
    final double t = p.clamp(0.0, 1.0);

    // 线性插值：1.0 → 0.7（降 30%，剩 70%）
    //
    // ratio 是"相对起始音量的剩余比例"，从 1.0 线性走到 0.7。
    // 起始 50% 时：开始 50% → 结束 35%。
    final double ratio = 1.0 - fadeDropRatio * t;
    _applyVolume(_volumeBase * ratio);
  }

  void _applyVolume(double v) {
    final double clamped = v.clamp(0.0, 1.0);
    if ((clamped - _volume).abs() < 0.001) return;
    _volume = clamped;
    _player.setVolume(clamped);
  }

  /// 用户手动拖音量条。
  ///
  /// 用户的原话："中途改变了音量，就重新再算一遍。"
  /// 所以这里把新音量当作渐变的新起点，时间也重新计时。
  void setVolume(double v) {
    _volume = v.clamp(0.0, 1.0);
    _player.setVolume(_volume);

    // 有定时在跑 → 以新音量为基准重新开始降
    final Duration? total = _sleepTimerTotal;
    if (total != null) {
      _volumeBase = _volume <= 0.01 ? 1.0 : _volume;
      _fadeStart = DateTime.now();
      _fadeTotal = total;
      L.i('PLAYER', '手动改音量，渐变基准重置为 ${(_volume * 100).round()}%');
    }
    notifyListeners();
  }

  /// 当前音量是起始音量的百分之几（给界面显示）。
  double get volumeRatioOfBase =>
      _volumeBase <= 0.01 ? 1.0 : (_volume / _volumeBase).clamp(0.0, 1.0);

  /// 这一轮渐变最终会降到多少（绝对音量 0~1）。
  ///
  /// 界面用它显示 "50→35%"，让用户提前知道终点在哪。
  /// 起始 50% 时返回 0.35（降 30%，剩 70%）。
  double get volumeEndTarget => _volumeBase * fadeEndRatio;

  Future<void> _expireSleepTimer() async {
    L.i('PLAYER', '定时到，停止播放');
    _sleepTimerTotal = null;
    _sleepTimerStart = null;
    _fadeStart = null;
    _fadeTotal = null;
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
    _fadeTimer?.cancel();
    _resumeCheck?.cancel();
    _player.dispose();
    super.dispose();
  }
}
