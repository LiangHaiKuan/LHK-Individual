import 'package:flutter/material.dart';

import 'audio_generator.dart';
import 'mode_page.dart';
import 'script.dart';
import 'sleep_widgets.dart';

/// 呼吸训练模块。
///
/// 用户原话："引导我训练呼吸，什么呼气吸气，呼气吸气。
/// 这个配置是可以选择的。呼气隔多少秒？假设吸气两秒，吸气呼气两秒，
/// 这个两秒钟可以改，可以改成吸气一秒、呼气两秒，或者随机都可以。
/// 一秒两秒三秒，再久了就憋不住了。"
///
/// 所以设计上：
///   · 吸气和呼气分开设，各 1~3 秒 + 随机
///   · 屏息可选（吸满后 / 呼完后），上限 2 秒（再久憋不住）
///   · 不需要"句后停顿"，呼吸本身就是节奏
class BreathPage extends SleepModePage {
  const BreathPage({super.key})
      : super(title: '呼吸训练', modeKey: 'breath');

  @override
  State<BreathPage> createState() => _BreathPageState();
}

class _BreathPageState extends SleepModePageState<BreathPage> {
  NumOption _inhale = const NumOption.fixed(2);
  NumOption _exhale = const NumOption.fixed(2);
  NumOption _holdIn = const NumOption.fixed(0);
  NumOption _holdOut = const NumOption.fixed(0);
  int _minutes = 1;

  /// 呼吸不做左右交替（两边一样响），但强度参数沿用。
  /// 选"中"：不压任何声道，等于原声。
  @override
  ChannelStyle get channelStyle => ChannelStyle.medium;

  @override
  ScriptResult buildScript() {
    return ScriptBuilder().breath(BreathConfig(
      inhale: _inhale,
      exhale: _exhale,
      holdAfterInhale: _holdIn,
      holdAfterExhale: _holdOut,
      minutes: _minutes,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return buildScaffold(
      subtitle: '吸气、呼气，跟着节奏走',
      settingCards: <Widget>[
        SettingCard(
          title: '呼吸节律',
          note: '吸气两秒、呼气两秒是很自然的节奏。'
              '睡不着时先别急着放慢，跟着走顺了自然就慢了。',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '吸气',
              hint: '随机时 1~3 秒',
              value: _inhale,
              options: numOptions(<int>[1, 2, 3]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 秒',
              onPick: (NumOption o) => setState(() => _inhale = o),
            ),
            const SizedBox(height: 16),
            OptionRow<NumOption>(
              label: '呼气',
              hint: '随机时 1~3 秒',
              value: _exhale,
              options: numOptions(<int>[1, 2, 3]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 秒',
              onPick: (NumOption o) => setState(() => _exhale = o),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '屏息（可选）',
          note: '吸满后或呼完后停一下。2 秒是上限 —— 再长会憋得慌，'
              '助眠时憋气反而更清醒。',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '吸满后停',
              value: _holdIn,
              options: <NumOption>[
                NumOption.fixed(0),
                ...numOptions(<int>[1, 2]),
              ],
              display: (NumOption o) {
                if (o.isRandom) return '随机';
                return o.value == 0 ? '不停' : '${o.value} 秒';
              },
              onPick: (NumOption o) => setState(() => _holdIn = o),
            ),
            const SizedBox(height: 16),
            OptionRow<NumOption>(
              label: '呼完后停',
              value: _holdOut,
              options: <NumOption>[
                NumOption.fixed(0),
                ...numOptions(<int>[1, 2]),
              ],
              display: (NumOption o) {
                if (o.isRandom) return '随机';
                return o.value == 0 ? '不停' : '${o.value} 秒';
              },
              onPick: (NumOption o) => setState(() => _holdOut = o),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '时长',
          children: <Widget>[
            MinutesField(
              value: _minutes,
              onChanged: (int v) => setState(() => _minutes = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _BreathTip(
          inhale: _inhale,
          exhale: _exhale,
          holdIn: _holdIn,
          holdOut: _holdOut,
          minutes: _minutes,
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

/// 显示"一轮多久、一分钟几轮"。
///
/// 呼吸训练最怕节奏算不清，所以直接把换算结果摆出来，
/// 不用用户自己在脑子里加。
class _BreathTip extends StatelessWidget {
  const _BreathTip({
    required this.inhale,
    required this.exhale,
    required this.holdIn,
    required this.holdOut,
    required this.minutes,
  });

  final NumOption inhale;
  final NumOption exhale;
  final NumOption holdIn;
  final NumOption holdOut;
  final int minutes;

  @override
  Widget build(BuildContext context) {
    final bool anyRandom =
        inhale.isRandom || exhale.isRandom || holdIn.isRandom || holdOut.isRandom;

    String line;
    if (anyRandom) {
      line = '有一项设了随机，每口呼吸长度会略有不同 —— '
          '跟着听就好，不用自己算。';
    } else {
      final int cycle = inhale.value +
          exhale.value +
          (holdIn.isOff ? 0 : holdIn.value) +
          (holdOut.isOff ? 0 : holdOut.value);
      final int rounds = cycle > 0 ? (minutes * 60 / cycle).floor() : 0;
      line = '一轮 $cycle 秒：吸气 ${inhale.value} 秒'
          '${holdIn.isOff ? '' : ' → 停 ${holdIn.value} 秒'}'
          ' → 呼气 ${exhale.value} 秒'
          '${holdOut.isOff ? '' : ' → 停 ${holdOut.value} 秒'}。\n'
          '$minutes 分钟大约 $rounds 轮。';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        line,
        style: const TextStyle(
          color: SleepTheme.textDim,
          fontSize: 11.5,
          height: 1.8,
        ),
      ),
    );
  }
}
