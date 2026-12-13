#!/usr/bin/env python3
"""从 APK 里读出包名，给 bat 脚本用（adb uninstall 需要包名）。

做法：AndroidManifest.xml 是二进制 AXML，但**字符串池里一定有真实包名**。
先解析字符串池（比瞎扫准得多），再从候选里挑：

  1. 优先挑和「应用自身」相关的那一个 —— Manifest 里 package 属性
     通常排在最前面几个字符串里；
  2. 排除 android.*、androidx.*、com.google.*、kotlin.* 这类库包名；
  3. 排除形如 XxxActivity / XxxProvider 的类名。
"""
from __future__ import annotations

import re
import struct
import sys
import zipfile

# 库里常见的包名前缀，直接排除
LIB_PREFIXES = (
    "android.", "androidx.", "com.google.", "com.android.", "kotlin.",
    "kotlinx.", "java.", "javax.", "org.jetbrains.", "org.intellij.",
    "dalvik.", "ch.qos.", "io.flutter.",
)


def read_string_pool(raw: bytes) -> list[str]:
    """解析 AXML 的字符串池（chunk type 0x0001）。"""
    if len(raw) < 8:
        return []

    # 找第一个 STRING_POOL chunk
    off = 8  # 跳过 XML 文件头
    while off + 8 <= len(raw):
        ctype, header_size, chunk_size = struct.unpack_from("<HHI", raw, off)
        if chunk_size == 0 or off + chunk_size > len(raw):
            break
        if ctype == 0x0001:  # RES_STRING_POOL_TYPE
            return _parse_pool(raw, off, header_size)
        off += chunk_size
    return []


def _parse_pool(raw: bytes, base: int, header_size: int) -> list[str]:
    try:
        string_count, _style_count, flags, strings_start, _styles_start = struct.unpack_from(
            "<IIIII", raw, base + 8
        )
    except struct.error:
        return []

    utf8 = bool(flags & (1 << 8))
    offsets = []
    for i in range(min(string_count, 20000)):
        try:
            (o,) = struct.unpack_from("<I", raw, base + header_size + i * 4)
            offsets.append(o)
        except struct.error:
            break

    data_base = base + strings_start
    out: list[str] = []
    for o in offsets:
        p = data_base + o
        try:
            if utf8:
                # UTF-8 变长：utf16len(varint), bytelen(varint), bytes, 0
                def varint(pp):
                    v = 0
                    shift = 0
                    while True:
                        b = raw[pp]
                        v |= (b & 0x7F) << shift
                        pp += 1
                        if not (b & 0x80):
                            return v, pp
                        shift += 7
                        if shift > 28:
                            return v, pp
                _, p = varint(p)
                blen, p = varint(p)
                s = raw[p:p + blen].decode("utf-8", "ignore")
            else:
                (slen,) = struct.unpack_from("<H", raw, p)
                p += 2
                s = raw[p:p + slen * 2].decode("utf-16-le", "ignore")
            out.append(s)
        except Exception:
            continue
    return out


def package_of(apk: str) -> str | None:
    try:
        with zipfile.ZipFile(apk) as z:
            raw = z.read("AndroidManifest.xml")
    except Exception:
        return None

    pool = read_string_pool(raw)

    # 候选：形如 a.b.c 的小写标识符
    pat = re.compile(r"^[a-zA-Z][a-zA-Z0-9_]*(?:\.[a-zA-Z][a-zA-Z0-9_]*){1,5}$")
    cands: list[str] = []
    for s in pool:
        if not pat.match(s):
            continue
        low = s.lower()
        if any(low.startswith(p) for p in LIB_PREFIXES):
            continue
        # 排除类名（首字母大写的最后一段）
        last = s.rsplit(".", 1)[-1]
        if last[:1].isupper():
            continue
        if s not in cands:
            cands.append(s)

    if not cands:
        return None

    # Manifest 里 package 属性往往在字符串池前部，按出现顺序优先
    # 其次优先段数少的（com.lhk.rx_receiver 比 com.lhk.rx_receiver.something 更像包名）
    cands.sort(key=lambda s: (s.count("."), len(s)))
    return cands[0]


def main() -> int:
    if len(sys.argv) < 2:
        return 1
    p = package_of(sys.argv[1])
    if p:
        print(p)
        return 0
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
