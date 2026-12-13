import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'log_bus.dart';

/// 长按定位：**不用改任何界面代码**，按住屏幕就能把控件"名字"打到日志里。
///
/// - 按住 **3 秒** → 把这块控件上的文字复制到剪贴板（系统复制）
/// - 按住 **5 秒** → 把控件位置、类型、父子链打成日志，并复制到剪贴板
///
/// 为什么要做这个：以前你要跟 AI 描述"左上角那个蓝按钮下面的第二行"，
/// 现在长按 5 秒，剪贴板里就是一段结构化描述，直接粘给 AI，
/// 它拿着「文字 + 控件链」去 `lib/` 里搜一下就能定位到源码行。
///
/// 原理：Flutter 的每个 RenderObject 在 debug 模式下都记着"我是哪个
/// Element 创建的"（[RenderObject.debugCreator]），而 Element 又知道自己的
/// 父级链。所以只要在按下的坐标上做一次命中测试，就能反查出整条控件链。
/// 这也是 Flutter 官方 Inspector 的做法，只是我们把它做成"长按触发"，
/// 不需要连电脑、不需要开 DevTools。
class WidgetLocator {
  WidgetLocator._();

  static final WidgetLocator instance = WidgetLocator._();

  /// 3 秒：复制文字。
  static const Duration copyAfter = Duration(seconds: 3);

  /// 5 秒：定位。
  static const Duration locateAfter = Duration(seconds: 5);

  /// 手指移动超过这个距离就当"滑动"，不算长按。
  static const double _moveSlop = 24;

  bool enabled = true;

  bool _installed = false;

  final Map<int, _Hold> _holds = <int, _Hold>{};

  /// 最近一次定位结果（调试页可以看、也可以再复制一次）。
  String? lastReport;

  void install() {
    if (_installed) return;
    _installed = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    L.i('LOC', '长按定位已启用：按住 3 秒复制文字，按住 5 秒输出控件定位');
  }

  /// 手动定位一次（比如给"调试"页的按钮用）。
  Future<String> locateAt(Offset position) async {
    final Element? el = _elementAt(position);
    final String report = _buildReport(el, position);
    lastReport = report;
    await _copy(report);
    L.i('LOC', report);
    return report;
  }

  // ───────────────────────── 指针跟踪 ─────────────────────────

  void _onPointer(PointerEvent e) {
    if (!enabled) return;

    if (e is PointerDownEvent) {
      _cancel(e.pointer);
      final _Hold h = _Hold(e.position);
      h.timer3 = Timer(copyAfter, () => _doCopy(h));
      h.timer5 = Timer(locateAfter, () => _doLocate(h));
      _holds[e.pointer] = h;
      return;
    }

    if (e is PointerMoveEvent) {
      final _Hold? h = _holds[e.pointer];
      if (h != null && (e.position - h.start).distance > _moveSlop) {
        _cancel(e.pointer);
      }
      return;
    }

    if (e is PointerUpEvent || e is PointerCancelEvent) {
      _cancel(e.pointer);
    }
  }

  /// 取消计时（已经触发过的结果保留，不撤销）。
  void _cancel(int pointer) {
    final _Hold? h = _holds.remove(pointer);
    if (h == null) return;
    h.timer3?.cancel();
    h.timer5?.cancel();
  }

  Future<void> _doCopy(_Hold h) async {
    final Element? el = _elementAt(h.start);
    final String? text = el == null ? null : _textOf(el);
    if (text == null || text.isEmpty) {
      L.d('LOC', '长按 3 秒：这个位置没有可复制的文字');
      return;
    }
    await _copy(text);
    HapticFeedback.selectionClick();
    L.i('LOC', '已复制文字：「${_clip(text, 60)}」');
  }

  Future<void> _doLocate(_Hold h) async {
    await locateAt(h.start);
    HapticFeedback.heavyImpact();
    L.i('LOC', '定位结果已复制到剪贴板，直接粘给 AI 用');
  }

  // ───────────────────────── 反查控件 ─────────────────────────

  int get _viewId =>
      WidgetsBinding.instance.platformDispatcher.implicitView?.viewId ?? 0;

  Element? _elementAt(Offset position) {
    try {
      final HitTestResult result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(result, position, _viewId);

      // 快路：debug 包里每个 RenderObject 都记着创建它的 Element
      for (final HitTestEntry entry in result.path) {
        final HitTestTarget target = entry.target;
        if (target is RenderObject) {
          final Object? creator = target.debugCreator;
          if (creator is DebugCreator) {
            return creator.element;
          }
        }
      }

      // 慢路：release 包没有 debugCreator，就按 renderObject 反查一遍元素树。
      // 只在长按 5 秒时走一次（几千个节点，几十毫秒），不影响正常使用。
      for (final HitTestEntry entry in result.path) {
        final HitTestTarget target = entry.target;
        if (target is RenderObject) {
          final Element? found = _findByRenderObject(target);
          if (found != null) return found;
        }
      }
    } catch (e, s) {
      L.e('LOC', '命中测试失败：$e', null, s);
    }
    return null;
  }

  /// 从根节点往下找「这个 RenderObject 属于哪个 Element」。
  Element? _findByRenderObject(RenderObject target) {
    Element? found;
    void visit(Element e) {
      if (found != null) return;
      if (identical(e.renderObject, target)) {
        found = e;
        return;
      }
      e.visitChildElements(visit);
    }

    final Element? root = WidgetsBinding.instance.rootElement;
    if (root == null) return null;
    visit(root);
    return found;
  }

  String _buildReport(Element? el, Offset pos) {
    final StringBuffer b = StringBuffer();
    b.writeln('════════ 长按定位（5 秒）════════');
    b.writeln('时间: ${_now()}');
    b.writeln('坐标: (${pos.dx.round()}, ${pos.dy.round()})');

    if (el == null) {
      b.writeln('控件: 这里没有可识别控件（空白区域 / 被遮挡）');
      b.writeln('提示: 换一个位置再长按');
      return b.toString();
    }

    final String? text = _textOf(el);
    final Widget w = el.widget;

    String sizeText = '?';
    String originText = '?';
    final RenderObject? ro = el.renderObject;
    if (ro is RenderBox && ro.hasSize) {
      final Size s = ro.size;
      final Offset o = ro.localToGlobal(Offset.zero);
      sizeText = '${s.width.toStringAsFixed(1)}×${s.height.toStringAsFixed(1)}';
      originText = '(${o.dx.round()}, ${o.dy.round()})';
    }

    b.writeln('控件: ${w.runtimeType}');
    if (text != null && text.isNotEmpty) {
      b.writeln('文字: 「${_clip(text, 80)}」');
    }
    final Key? key = w.key;
    if (key != null) b.writeln('Key : ${_keyText(key)}');
    b.writeln('尺寸: $sizeText   左上角: $originText');

    final String? sem = _semantics(el);
    if (sem != null && sem.isNotEmpty) b.writeln('语义: $sem');

    b.writeln('链条: ${_chain(el, 10)}');

    // debug 模式下 Flutter 还记着"这个控件是在哪个 dart 文件第几行 new 的"
    final String? loc = _creationLocation(el);
    if (loc != null && loc.isNotEmpty) b.writeln('源码: $loc');

    if (text != null && text.isNotEmpty) {
      b.writeln('搜法: 在 lib/ 里搜「${_clip(text, 30)}」即可定位到源码');
    }
    b.writeln('（这段已经复制到剪贴板，直接粘给 AI）');
    return b.toString();
  }

  String _chain(Element el, int max) {
    final List<String> parts = <String>[];
    Element? cur = el;
    int i = 0;
    while (cur != null && i < max) {
      parts.add(_short(cur));
      Element? parent;
      cur.visitAncestorElements((Element a) {
        parent = a;
        return false; // 只要最近的一个
      });
      cur = parent;
      i++;
    }
    return parts.isEmpty ? '?' : parts.join(' ← ');
  }

  String _short(Element e) {
    final Widget w = e.widget;
    final StringBuffer b = StringBuffer(w.runtimeType.toString());
    final Key? k = w.key;
    if (k != null) b.write('[${_keyText(k)}]');
    final String? t = _textOfWidget(w);
    if (t != null && t.trim().isNotEmpty) b.write('「${_clip(t, 24)}」');
    return b.toString();
  }

  String? _textOfWidget(Widget w) {
    if (w is Text) {
      return w.data ?? w.textSpan?.toPlainText();
    }
    if (w is RichText) {
      return w.text.toPlainText();
    }
    if (w is EditableText) {
      return w.controller.text;
    }
    if (w is Tooltip) {
      return w.message;
    }
    if (w is Icon) {
      final int? cp = w.icon?.codePoint;
      return cp == null ? null : 'icon:${cp.toRadixString(16)}';
    }
    return null;
  }

  /// 先看自己，再往子级找第一个带文字的控件。
  String? _textOf(Element el) {
    final String? own = _textOfWidget(el.widget);
    if (own != null && own.trim().isNotEmpty) return own.trim();

    String? found;
    int visited = 0;

    void visit(Element e) {
      if (found != null || visited > 300) return;
      visited++;
      final String? t = _textOfWidget(e.widget);
      if (t != null && t.trim().isNotEmpty) {
        found = t.trim();
        return;
      }
      e.visitChildElements(visit);
    }

    el.visitChildElements(visit);
    return found;
  }

  String? _semantics(Element el) {
    try {
      final SemanticsNode? node = el.renderObject?.debugSemantics;
      if (node == null) return null;
      // 不同 Flutter 版本里 label/hint 的可空性不一样，这里统一按可空处理
      final String label = node.label ?? '';
      final String hint = node.hint ?? '';
      final StringBuffer b = StringBuffer();
      if (label.isNotEmpty) b.write(label);
      if (hint.isNotEmpty) {
        if (b.isNotEmpty) b.write(' / ');
        b.write(hint);
      }
      return b.toString();
    } catch (_) {
      return null;
    }
  }

  /// 取"这个控件是在哪个文件第几行创建的"。不同 Flutter 版本格式略有差异，
  /// 拿不到就返回 null，不影响主流程。
  String? _creationLocation(Element el) {
    try {
      final Object? creator = el.renderObject?.debugCreator;
      if (creator == null) return null;
      final String s = creator.toString();
      final RegExp re = RegExp(r'(file:[^\s]+|package:[^\s]+|lib[/\\][^\s]+):(\d+)');
      final RegExpMatch? m = re.firstMatch(s);
      if (m != null) {
        final String path = m.group(1)!.split('/').last;
        return '$path:${m.group(2)}';
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  String _keyText(Key k) {
    if (k is ValueKey) return '${k.value}';
    return k.toString();
  }

  String _clip(String s, int max) {
    final String one = s.replaceAll('\n', ' ⏎ ').trim();
    return one.length <= max ? one : '${one.substring(0, max)}…';
  }

  String _now() {
    final DateTime t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
        '${t.millisecond.toString().padLeft(3, '0')}';
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (e) {
      L.w('LOC', '复制失败：$e');
    }
  }
}

class _Hold {
  _Hold(this.start);

  final Offset start;
  Timer? timer3;
  Timer? timer5;
}
