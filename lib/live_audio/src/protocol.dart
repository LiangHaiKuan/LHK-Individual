/// 与发送端 `发送端/core/proto.py` 严格对齐的协议常量。
///
/// ★ 改这里等于改协议，两端必须一致。
library;

/// XOR 循对口令（发送端 `proto.py: XOR_KEY`）。
/// 发送端 config.ini 的 `xor_key` 可以覆盖它，两边要保持一致。
const String kXorKey = 'q65ljpag7zdvzwbe3mgxeswoeeuwnxuc';

/// 访问令牌（发送端 token 认证用）。
///
/// ## 怎么来的
/// 不额外配置，从 [kXorKey] 派生：
/// ```
/// token = sha256(xor_key).hexdigest()[:16]
/// ```
/// 与发送端 `proto.derive_token()` 同一算法，所以只要口令一致，
/// 两端 token 自动一致，不会出现"配错了连不上"。
///
/// ## 现值说明
/// 这里写死了 `kXorKey` 对应的结果：sha256(kXorKey).hexdigest()[:16]
/// 如果以后要改口令，必须同步改这个值（或者改成运行时计算）。
const String kToken = 'a21214b38b0c7530';

/// 采样率（发送端 `proto.py: SAMPLE_RATE`）。
const int kSampleRate = 16000;

/// 声道数。
const int kChannels = 1;

/// 每帧毫秒数。
const int kFrameMs = 20;

/// 每帧采样点。
const int kFrameSamples = kSampleRate * kFrameMs ~/ 1000; // 320

/// 每帧字节数（16bit 单声道）。
const int kFrameBytes = kFrameSamples * 2; // 640

/// WAV 头固定 44 字节。
const int kWavHeaderSize = 44;

// ── 端口（发送端 config.py 默认值） ──────────────────────────────
/// UDP 实时广播端口。
const int kRtPort = 47800;

/// TCP 文件服务端口。
const int kFilePort = 47801;

/// HTTP 下载端口（手机 App 用这个）。
const int kHttpPort = 47803;

// ── UDP 包类型（实时部分预留） ──────────────────────────────────
const int kTypeProbe = 0x01;
const int kTypeAnnounce = 0x02;
const int kTypeAudio = 0x10;
const int kTypeStart = 0x11;
const int kTypeStop = 0x12;

/// UDP magic。
const String kUdpMagic = 'LKV1';

// ── flags 位 ───────────────────────────────────────────────────
/// 该包 payload 是否 XOR 加密。
const int kFlagXor = 0x01;
