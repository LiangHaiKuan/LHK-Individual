import 'package:flutter/material.dart';

import 'audio_generator.dart';
import 'mode_page.dart';
import 'script.dart';
import 'sleep_widgets.dart';

/// 身体感受模块。
///
/// 左/右侧部位交替，**左侧部位走左声道，右侧走右声道**。
/// 用户原话："左手最好在左边的音频出现，右手就在右边的音频出现"。
class BodyPage extends SleepModePage {
  const BodyPage({super.key})
      : super(title: '身体感受', modeKey: 'body');

  @override
  State<BodyPage> createState() => _BodyPageState();
}

class _BodyPageState extends SleepModePageState<BodyPage> {
  NumOption _gap = const NumOption.fixed(4);
  NumOption _linesPerSide = const NumOption.fixed(1);
  int _minutes = 1;
  bool _useFullList = false; // 默认"固定四个"
  NumOption _reminderEvery = const NumOption.fixed(6);
  int _stylePreset = 1;

  static const List<String> _reminderPool = <String>[
    '你还在吗',
    '请不要走神',
    '感觉到它了吗',
    '跟着我的声音走',
    '你乖',
    '别想别的，只管感觉',
    '注意力回到身体上',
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
    return ScriptBuilder().body(BodyConfig(
      gap: _gap,
      linesPerSide: _linesPerSide,
      minutes: _minutes,
      useFullList: _useFullList,
      reminderEvery: _reminderEvery,
      reminders: _reminderPool,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final List<BodyPair> pairs = _useFullList ? bodyFull : bodySimple;

    return buildScaffold(
      subtitle: '左侧走左耳，右侧走右耳',
      settingCards: <Widget>[
        SettingCard(
          title: '扫描范围',
          note: _useFullList
              ? '完整 15 对（30 个部位），从脚趾一路扫到耳朵'
              : '固定 4 个：脚 + 手，反复循环',
          children: <Widget>[
            OptionRow<bool>(
              label: '部位',
              value: _useFullList,
              options: const <bool>[false, true],
              display: (bool v) => v ? '完整 15 对' : '固定 4 个',
              onPick: (bool v) => setState(() => _useFullList = v),
            ),
            const SizedBox(height: 14),
            // 15 对用 "→" 连成一串会很长，改成每对一行、带序号。
            // 这样用户能一眼看出扫描顺序是"从下往上"。
            ...List<Widget>.generate(pairs.length, (int i) {
              final BodyPair p = pairs[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 22,
                      child: Text(
                        '${i + 1}',
                        style: const TextStyle(
                          color: SleepTheme.textDim,
                          fontSize: 10.5,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                    Text(
                      p.left,
                      style: const TextStyle(
                        color: SleepTheme.dim,
                        fontSize: 11.5,
                      ),
                    ),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        '→',
                        style: TextStyle(
                          color: SleepTheme.textDim,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    Text(
                      p.right,
                      style: const TextStyle(
                        color: SleepTheme.dim,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
        const SizedBox(height: 12),
        SettingCard(
          title: '节奏',
          children: <Widget>[
            OptionRow<NumOption>(
              label: '句后停顿',
              hint: '随机时 2~6 秒',
              value: _gap,
              options: numOptions(<int>[1, 2, 3, 4, 5, 6]),
              display: (NumOption o) =>
                  o.isRandom ? '随机' : '${o.value} 秒',
              onPick: (NumOption o) => setState(() => _gap = o),
            ),
            const SizedBox(height: 16),
            OptionRow<NumOption>(
              label: '每侧连报',
              hint: '同一侧连报几句再换边',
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
