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

  /// 背景：**半黑，不是纯黑**。
  ///
  /// 之前用 0xFF08090C（几乎纯黑），用户反馈"太难受了，都找不到东西了"。
  /// 原因是纯黑背景下，深灰的卡片、边框、未选中的选项**全都糊成一片**，
  /// 眼睛找不到边界。辅助功能上这叫"缺少表面层次"。
  ///
  /// 改成 0xFF15181F（偏蓝的深灰）：
  ///   · 仍然是深色，夜里看不刺眼
  ///   · 但和卡片、边框拉开了层次，东西"浮"得出来
  static const Color bg = Color(0xFF15181F);

  /// 更暗的一层（用于输入框、内嵌区域），比背景再深一点。
  static const Color bgDeep = Color(0xFF0E1016);

  /// 卡片/分组底色。比背景**亮一点**，这样卡片能"浮起来"。
  ///
  /// 实测对比度：背景 15181F vs 卡片 1E2229 只有 1.11，
  /// 纯靠底色区分几乎看不出来（深色背景的通病）。
  /// 所以卡片能否"看出来"主要靠**边框**，底色只做轻微辅助。
  static const Color surface = Color(0xFF1E2229);

  /// 选中态底色。
  static const Color selected = Color(0xFF2C3A4E);

  /// 主文字。
  static const Color text = Color(0xFFE8EDF4);

  /// 次要文字（说明、标签）。
  ///
  /// 从原来的 0xFF5A6070 提到 0xFFA8B2C2：
  /// 纯黑背景下这是"勉强能看见"，换到半黑背景后必须跟着提亮，
  /// 否则对比度不够，看起来还是糊。
  static const Color dim = Color(0xFFA8B2C2);

  /// 更暗的次要文字（长说明、提示）。
  static const Color textDim = Color(0xFF8A94A6);

  /// 强调色（冷灰蓝，不刺眼）。
  static const Color accent = Color(0xFF8FAAD0);

  /// 更亮的强调色（选中文字用）。
  static const Color accentBright = Color(0xFFB8CCE8);

  /// 未选中选项的底色。必须比 surface 亮一点点，
  /// 否则在卡片里"看不出那里有东西可以点"。
  static const Color chipIdle = Color(0xFF323A47);

  /// 未选中选项的边框。
  ///
  /// 提亮到 5E6878：深色界面上"能不能看出那里有个按钮"几乎全靠这条边框。
  /// 原来的 3A4150 在卡片上对比度只有 1.4 左右，太糊。
  static const Color chipBorder = Color(0xFF5E6878);

  /// 卡片外框。
  ///
  /// 比 [chipBorder] **暗**一档：卡片是大面积的容器，边框太亮会显得"框很粗"；
  /// 而 chipBorder 是给小按钮用的，必须够亮才能看出"那里能点"。
  /// 两者分工不同，别混用。
  static const Color cardBorder = Color(0xFF3E4656);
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
                  // 用实色 textDim，不再叠加透明度：
                  // 半黑背景上再降透明度就到眼睛看不见的程度了。
                  style: const TextStyle(
                    color: SleepTheme.textDim,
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
            // 用 Material + InkWell 而不是 GestureDetector：
            //
            // GestureDetector 默认 behavior 是 deferToChild，只有点到
            // **文字本身**才算数，点到内边距（padding）上会直接穿透，
            // 表现就是"看着像个按钮，但经常点不动"。这是之前选项
            // 点不掉的真正原因。
            //
            // InkWell 自带水波纹反馈，点中时能看到涟漪，
            // 半夜摸黑也能确认自己点上了。
            return Material(
              color: on
                  ? SleepTheme.selected
                  : SleepTheme.chipIdle,
              borderRadius: BorderRadius.circular(7),
              child: InkWell(
                onTap: () => onPick(o),
                borderRadius: BorderRadius.circular(7),
                splashColor: SleepTheme.accent.withOpacity(0.18),
                highlightColor: SleepTheme.accent.withOpacity(0.10),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    // 选中和未选中的区别必须**一眼看得出**。
                    //
                    // 原来的问题：两个底色对比度只有 1.01，
                    // 等于完全一样，用户根本不知道哪个被选中了，
                    // 感觉就像"点了没反应"。
                    //
                    // 现在靠三件事一起区分：
                    //   · 选中边框用亮强调色 + 1.6px（明显更粗更亮）
                    //   · 选中文字用 accentBright（更亮）
                    //   · 选中底色 selected（略深，形成"按下去了"的感觉）
                    border: Border.all(
                      color: on
                          ? SleepTheme.accentBright
                          : SleepTheme.chipBorder,
                      width: on ? 1.6 : 1.0,
                    ),
                  ),
                  child: Text(
                    display(o),
                    style: TextStyle(
                      // 未选中用 dim（比 textDim 亮一档）：
                      // 未选中的选项也必须是"看得清的字"，
                      // 否则用户不知道那里有选项可选。
                      color: on ? SleepTheme.accentBright : SleepTheme.dim,
                      fontSize: 12.5,
                      fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                    ),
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
          style: const TextStyle(
            color: SleepTheme.textDim,
            fontSize: 11,
          ),
        ),
        const Spacer(),
        SizedBox(
          width: 78,
          child: TextField(
            controller: _c,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: SleepTheme.text,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
            ),
            cursorColor: SleepTheme.accent,
            // 给输入框一个明显的底色，让它一眼看出"这里能打字"。
            // 之前是透明白色下划线，在半黑背景上几乎看不出是个输入框。
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: SleepTheme.chipIdle,
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide:
                    const BorderSide(color: SleepTheme.chipBorder, width: 0.9),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(7),
                borderSide:
                    const BorderSide(color: SleepTheme.accent, width: 1.2),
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
        // 不透明，不用 withOpacity：
        // 半透明叠加在背景上会变成"更深"的一层，卡片反而比背景还暗，
        // 层次就反了。这里直接用比背景亮的实色。
        color: SleepTheme.surface,
        borderRadius: BorderRadius.circular(12),
        // 边框加粗到 1.0 + 用更亮的 cardBorder：
        // 深色背景上"卡片边界"能不能看见，九成靠这条线。
        border: Border.all(color: SleepTheme.cardBorder, width: 1.0),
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
              fontWeight: FontWeight.w500,
            ),
          ),
          if (note != null) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              note!,
              style: const TextStyle(
                color: SleepTheme.textDim,
                fontSize: 11,
                height: 1.6,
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
              minHeight: 4,
              backgroundColor: SleepTheme.chipIdle,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(SleepTheme.accent),
            ),
          ),
          const SizedBox(height: 16),
        ],
        SizedBox(
          width: double.infinity,
          height: 54,
          child: ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              // 按钮要醒目一点：用 accent 做底，不刺眼但明显是主操作。
              backgroundColor: SleepTheme.selected,
              foregroundColor: SleepTheme.accentBright,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: const BorderSide(
                  color: SleepTheme.accent,
                  width: 1.1,
                ),
              ),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 15,
                letterSpacing: 3,
                fontWeight: FontWeight.w500,
              ),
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
