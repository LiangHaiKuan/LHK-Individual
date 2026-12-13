import 'package:flutter/material.dart';

import 'audio_generator.dart';
import 'mode_page.dart';
import 'script.dart';
import 'sleep_widgets.dart';

/// 随机数字模块。
///
/// 0~10 之间走，**伪随机但可以猜**。用户原话：
/// "假设你这一次说了五下一次你就说七，我就在你这段空四秒钟空余的时间，
///  我就去猜你可能下一个数据说什么。然后你是有一定的规律的。"
///
/// 所以这里的随机不是均匀分布，而是"大部分小步走、偶尔跳一下"。
/// 听的人能摸到走向，但算不准具体数字 —— 正好需要动一下脑。
class RandomNumberPage extends SleepModePage {
  const RandomNumberPage({super.key})
      : super(title: '随机数字', modeKey: 'random');

  @override
  State<RandomNumberPage> createState() => _RandomNumberPageState();
}

class _RandomNumberPageState
    extends SleepModePageState<RandomNumberPage> {
  NumOption _gap = const NumOption.fixed(4);
  NumOption _linesPerSide = const NumOption.fixed(1);
  int _minutes = 1;
  int _stepMax = 3;
  int _jumpPercent = 15;
  NumOption _reminderEvery = const NumOption.fixed(6);
  int _stylePreset = 1;

  static const List<String> _reminderPool = <String>[
    '猜到了吗',
    '下一个是几',
    '你还在想吗',
    '请不要走神',
    '跟着猜',
    '认真一点',
    '别放弃',
  ];

  @override
  ChannelStyle get channelStyle => switch (_stylePreset) {
        0 => ChannelStyle.soft,
        2 => ChannelStyle.hard,
        _ => ChannelStyle.medium,
      };

  @override
  List<String> get reminders => _reminderPool;

  @override
  ScriptResult buildScript() {
    return ScriptBuilder().randomNumbers(RandomConfig(
      gap: _gap,
      linesPerSide: _linesPerSide,
      minutes: _minutes,
      stepMax: _stepMax,
      jumpChance: _jumpPercent / 100.0,
      reminderEvery: _reminderEvery,
      reminders: _reminderPool,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return buildScaffold(
      subtitle: '0~10 之间走，试着猜下一个',
      settingCards: <Widget>[
        SettingCard(
          title: '猜数字',
          note: '数字在 0~10 之间变化。大部分时候小步跳（±1~3），'
              '偶尔突变一下，让你摸得到规律但算不准。',
          children: <Widget>[
            OptionRow<int>(
              label: '每次变动幅度',
              value: _stepMax,
              options: const <int>[1, 2, 3, 4],
              display: (int v) => '±$v',
              onPick: (int v) => setState(() => _stepMax = v),
            ),
            const SizedBox(height: 16),
            OptionRow<int>(
              label: '突变概率',
              hint: '偶尔完全跳到另一个数',
              value: _jumpPercent,
              options: const <int>[0, 10, 15, 25],
              display: (int v) => v == 0 ? '不突变' : '$v%',
              onPick: (int v) => setState(() => _jumpPercent = v),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '节奏',
          note: '停顿这段时间就是留给你猜的。',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '句后停顿',
              hint: '越长，思考时间越充裕',
              value: _gap,
              options: numOptions(<int>[2, 3, 4, 5, 6, 8]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 秒',
              onPick: (NumOption o) => setState(() => _gap = o),
            ),
            const SizedBox(height: 16),
            OptionRow<NumOption>(
              label: '每侧连报',
              value: _linesPerSide,
              options: numOptions(<int>[1, 2]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 句',
              onPick: (NumOption o) => setState(() => _linesPerSide = o),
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
        SettingCard(
          title: '提醒',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '提醒间隔',
              value: _reminderEvery,
              options: <NumOption>[
                NumOption.fixed(0),
                ...numOptions(<int>[4, 6, 8]),
              ],
              display: (NumOption o) {
                if (o.isRandom) return '随机';
                if (o.value == 0) return '关闭';
                return '每 ${o.value} 句';
              },
              onPick: (NumOption o) => setState(() => _reminderEvery = o),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '左右强度',
          children: <Widget>[
            OptionRow<int>(
              label: '强度',
              value: _stylePreset,
              options: const <int>[0, 1, 2],
              display: (int v) => const <String>['轻', '中', '重'][v],
              onPick: (int v) => setState(() => _stylePreset = v),
            ),
          ],
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}
