import 'package:flutter/material.dart';

import 'audio_generator.dart';
import 'mode_page.dart';
import 'script.dart';
import 'sleep_widgets.dart';

/// 数数模块。
///
/// 核心是"1 → 100 → 倒回来 → 1，往复"。
/// 用户原话："现在改成一句两句三句随机" + "数到 100 又从 100 数回来"。
class CountPage extends SleepModePage {
  const CountPage({super.key})
      : super(title: '数数', modeKey: 'count');

  @override
  State<CountPage> createState() => _CountPageState();
}

class _CountPageState extends SleepModePageState<CountPage> {
  // 默认值：和用户现在听的习惯一致
  NumOption _gap = const NumOption.fixed(4);
  NumOption _linesPerSide = const NumOption.random(); // 用户要的"一二三句随机"
  int _peak = 100;
  int _minutes = 1; // 调试默认 1 分钟
  NumOption _reminderEvery = const NumOption.fixed(6);
  int _stylePreset = 1; // 0轻 1中 2重

  static const List<String> _reminderPool = <String>[
    '你还在吗',
    '请不要走神',
    '请你认真听一下',
    '跟着数字走',
    '你乖',
    '不要想别的事情',
    '别想了，跟着数',
    '回到刚才的数上',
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
    return ScriptBuilder().count(CountConfig(
      gap: _gap,
      linesPerSide: _linesPerSide,
      peak: _peak,
      minutes: _minutes,
      reminderEvery: _reminderEvery,
      reminders: _reminderPool,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return buildScaffold(
      subtitle: '数到上限再倒回来，往复',
      settingCards: <Widget>[
        SettingCard(
          title: '节奏',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '句后停顿',
              hint: '随机时 3~6 秒',
              value: _gap,
              options: numOptions(<int>[3, 4, 5, 6]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 秒',
              onPick: (NumOption o) => setState(() => _gap = o),
            ),
            const SizedBox(height: 16),
            OptionRow<NumOption>(
              label: '每侧连报',
              hint: '每只耳朵连报到几句再换边',
              value: _linesPerSide,
              options: numOptions(<int>[1, 2, 3]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 句',
              onPick: (NumOption o) => setState(() => _linesPerSide = o),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '计数',
          note: '数到上限后往回数，数到 1 再往上。往复不停。',
          children: <Widget>[
            OptionRow<int>(
              label: '上限',
              value: _peak,
              options: const <int>[20, 50, 100],
              display: (int v) => '$v',
              onPick: (int v) => setState(() => _peak = v),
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
          note: '每几句插一句"请不要走神"，把注意力拉回来。',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '提醒间隔',
              hint: '随机时 4~8 句',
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
          note: '弱侧越轻，方向感越强；完全单耳在深夜会显得刺。',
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
        const SizedBox(height: 12),
        _PrepTip(minutes: _minutes),
      ],
    );
  }
}

/// 生成时长提示。
///
/// 用户明确说"我接受生成要十分钟"，但不知道具体多久会等着急。
/// 这里给一个粗略预估，让他心里有数。
class _PrepTip extends StatelessWidget {
  const _PrepTip({required this.minutes});

  final int minutes;

  @override
  Widget build(BuildContext context) {
    // 粗略估算：合成一批（1~100 共 100 句）大约 2~4 分钟，
    // 之后拼接很快。所以 1 分钟和 60 分钟的"合成"部分差不多，
    // 差别主要在拼接时长。
    final int roughly = minutes <= 5 ? 3 : 5;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        '生成 $minutes 分钟音频，大约要 $roughly 分钟准备。'
        '系统 TTS 要先逐句合成，再拼接。',
        style: TextStyle(
          color: SleepTheme.dim.withOpacity(0.7),
          fontSize: 11,
          height: 1.7,
        ),
      ),
    );
  }
}
