import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'script.dart';

/// 睡眠 App 的共用配色与控件。
///
/// 为什么单独抽一个文件
/// -------------------
/// 三个模块（数数 / 身体 / 随机数字）的配置页长得几乎一样，只是项目不同。
/// 如果把颜色和行控件各写三份，改一次配色要改三个地方，迟早会不一致。
/// 抽出来之后：**改配色只改这里。**
class SleepTheme {
  const SleepTheme._();

  /// 近黑背景。不用纯黑：OLED 上纯黑和刘海区域融在一起，边缘看不出来。
  static const Color bg = Color(0xFF08090C);

  /// 卡片/分组底色。
  static const Color surface = Color(0xFF11141A);

  /// 选中态底色。
  static const Color selected = Color(0xFF1E2530);

  /// 主文字（低亮度灰白）。半夜看白字会刺眼，故意压暗。
  static const Color text = Color(0xFFD8DEE8);

  /// 次要文字。
  static const Color dim = Color(0xFF5A6070);

  /// 强调色（冷灰蓝，不刺眼）。
  static const Color accent = Color(0xFF7C8CA8);

  /// 更亮的强调色（选中文字用）。
  static const Color accentBright = Color(0xFF9AA8BE);
}

/// 一行"标签 + 一组选项"。
///
/// 支持两种形态：
///   · 普通单选（固定值 + 最后一个"随机"）
///   · 开关（[options] 只给两项）
class OptionRow<T> extends StatelessWidget {
  const OptionRow({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.display,
    required this.onPick,
    this.hint,
  });

  final String label;
  final T value;
  final List<T> options;
  final String Function(T) display;
  final void Function(T) onPick;

  /// 右侧小字提示，比如"随机时 1~3 句"。
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              label,
              style: const TextStyle(
                color: SleepTheme.dim,
                fontSize: 12,
                letterSpacing: 0.5,
              ),
            ),
            if (hint != null) ...<Widget>[
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  hint!,
                  style: TextStyle(
                    color: SleepTheme.dim.withOpacity(0.65),
                    fontSize: 11,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: options.map((T o) {
            final bool on = o == value;
            return GestureDetector(
              onTap: () => onPick(o),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  color: on
                      ? SleepTheme.selected
                      : Colors.white.withOpacity(0.03),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: on
                        ? SleepTheme.accent.withOpacity(0.5)
                        : Colors.white.withOpacity(0.06),
                    width: 0.5,
                  ),
                ),
                child: Text(
                  display(o),
                  style: TextStyle(
                    color: on ? SleepTheme.accentBright : SleepTheme.dim,
                    fontSize: 12.5,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}

/// 时长输入框。
///
/// 用户的原话："可以从一写到 60，甚至 170 都可以写，通过一个文本框输入进去"。
/// 所以这里是真·输入框，不是滑杆。默认 1 分钟（调试用，生成快）。
class MinutesField extends StatefulWidget {
  const MinutesField({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max = 170,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;

  @override
  State<MinutesField> createState() => _MinutesFieldState();
}

class _MinutesFieldState extends State<MinutesField> {
  late final TextEditingController _c =
      TextEditingController(text: '${widget.value}');

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _commit(String raw) {
    final int? v = int.tryParse(raw.trim());
    if (v == null) {
      // 输错就退回原值，不要清空 —— 半夜看不清数字很容易打错
      _c.text = '${widget.value}';
      return;
    }
    final int clamped = v.clamp(widget.min, widget.max);
    if (clamped != v) _c.text = '$clamped';
    widget.onChanged(clamped);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        const Text(
          '时长',
          style: TextStyle(
            color: SleepTheme.dim,
            fontSize: 12,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${widget.min}~${widget.max} 分钟',
          style: TextStyle(
            color: SleepTheme.dim.withOpacity(0.65),
            fontSize: 11,
          ),
        ),
        const Spacer(),
        SizedBox(
          width: 74,
          child: TextField(
            controller: _c,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: SleepTheme.text,
              fontSize: 15,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
            cursorColor: SleepTheme.accent,
            decoration: const InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(vertical: 8),
              enabledBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: Color(0xFF2A303C), width: 0.8),
              ),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: SleepTheme.accent, width: 1),
              ),
            ),
            onSubmitted: _commit,
            onTapOutside: (_) {
              _commit(_c.text);
              FocusScope.of(context).unfocus();
            },
          ),
        ),
        const SizedBox(width: 6),
        const Text(
          '分',
          style: TextStyle(color: SleepTheme.dim, fontSize: 12),
        ),
      ],
    );
  }
}

/// 配置分组卡片。带标题和说明。
class SettingCard extends StatelessWidget {
  const SettingCard({
    super.key,
    required this.title,
    required this.children,
    this.note,
  });

  final String title;
  final List<Widget> children;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: SleepTheme.surface.withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.05), width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              color: SleepTheme.accentBright,
              fontSize: 13,
              letterSpacing: 1.5,
            ),
          ),
          if (note != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              note!,
              style: TextStyle(
                color: SleepTheme.dim.withOpacity(0.75),
                fontSize: 11,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

/// 生成按钮（拉到底才看得到）。
class GenerateButton extends StatelessWidget {
  const GenerateButton({
    super.key,
    required this.onPressed,
    required this.busy,
    required this.label,
    this.progress,
    this.stage,
  });

  final VoidCallback? onPressed;
  final bool busy;
  final String label;
  final double? progress;
  final String? stage;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        if (busy && stage != null) ...<Widget>[
          Text(
            stage!,
            style: const TextStyle(color: SleepTheme.dim, fontSize: 12),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: progress == null || progress == 0 ? null : progress,
              minHeight: 3,
              backgroundColor: Colors.white.withOpacity(0.05),
              valueColor:
                  const AlwaysStoppedAnimation<Color>(SleepTheme.accent),
            ),
          ),
          const SizedBox(height: 16),
        ],
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: SleepTheme.selected,
              foregroundColor: SleepTheme.accentBright,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: SleepTheme.accent.withOpacity(0.4),
                  width: 0.8,
                ),
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(fontSize: 15, letterSpacing: 3),
            ),
          ),
        ),
      ],
    );
  }
}

/// 把 NumOption 编成一组可选的档位。
///
/// 用法：`numOptions(<int>[2,3,4,5], current)` 返回
/// `[fixed(2), fixed(3), fixed(4), fixed(5), random()]`，
/// 界面上就是「2 句 / 3 句 / 4 句 / 5 句 / 随机」。
List<NumOption> numOptions(List<int> fixedValues) {
  return <NumOption>[
    // 用 NumOption.fixed(v) 而不是 const NumOption.fixed(v)：
    // 这个列表本身不是 const（里面有 ...map 展开），
    // 里面再写 const 会在部分 SDK 版本上报
    // "The constructor 'NumOption.fixed' is a const constructor and the
    //  invocation is not a constant expression"。
    // 不写 const 一样能跑，只是每次新建一个小对象，开销可忽略。
    for (final int v in fixedValues) NumOption.fixed(v),
    NumOption.random(),
  ];
}

/// 判断某个 NumOption 是不是"随机"那一档（UI 高亮用）。
bool isRandomOption(NumOption o) => o.isRandom;
