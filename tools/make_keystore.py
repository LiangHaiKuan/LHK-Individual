#!/usr/bin/env python3
"""生成一个**固定**的 Android 签名证书，让每次编译出来的 APK 签名都一样。

为什么必须固定签名
------------------
Android 在安装/覆盖时，会比对「已装 APK 的签名」和「新 APK 的签名」。
只要不一致，无论 versionCode 多大都会拒绝：

    INSTALL_FAILED_UPDATE_INCOMPATIBLE:
    Package com.lhk.xxx signatures do not match previously installed version

以前云端每次编译都在全新 runner 上重新生成 debug.keystore，于是每次签名都不同
→ 手机上永远要「先卸载再装」。把这个证书固定下来之后就正常了。

本脚本生成的是**自用调试签名**，性质等同 debug keystore：
能覆盖安装、能长期使用，但**不能上架应用商店**（商店要求正式证书）。
自己内部用的 App 完全够。

用法
----
    # 1) 生成（只需一次，生成后放进 GitHub Secrets）
    python tools/make_keystore.py --out build/keys

    # 2) 把生成的两个文件的内容塞进 GitHub Secrets（脚本会打印命令）
    #    KEYSTORE_BASE64 / KEYSTORE_PASSWORD / KEY_ALIAS / KEY_PASSWORD

依赖：只用到 Python 标准库 + cryptography（云端有，本地按提示装）。

如果本机装不了 cryptography
--------------------------
改用 Android SDK 自带的 keytool（装了 JDK 就有）：

    keytool -genkeypair -v \\
      -keystore release.jks -storetype JKS \\
      -keyalg RSA -keysize 2048 -validity 10950 \\
      -alias lhk -storepass lhk123456 -keypass lhk123456 \\
      -dname "CN=LHK, OU=Dev, O=LHK, L=CN, ST=CN, C=CN"

本脚本生成的 keystore 与上面命令产出的完全等价，两条路都能用。
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import os
import subprocess
import sys


def main() -> int:
    ap = argparse.ArgumentParser(description="生成固定的 Android 签名证书")
    ap.add_argument("--out", default="build/keys", help="输出目录")
    ap.add_argument("--alias", default="lhk", help="别名（默认 lhk）")
    ap.add_argument("--password", default="lhk123456", help="库密码和 key 密码（默认 lhk123456）")
    ap.add_argument("--validity", type=int, default=10950, help="有效期天数（默认 30 年）")
    ap.add_argument("--dname", default="CN=LHK, OU=Dev, O=LHK, L=CN, ST=CN, C=CN",
                    help="证书主体")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    ks = os.path.join(args.out, "release.jks")

    if os.path.isfile(ks):
        print("已存在 %s（要重造就先删掉它）" % ks)
        _print_secrets(ks, args.alias, args.password)
        return 0

    print("尝试用 keytool 生成（推荐路径，keytool 由 JDK 提供）…")
    keytool = _find_keytool()
    if keytool:
        cmd = [
            keytool, "-genkeypair", "-v",
            "-keystore", ks,
            "-storetype", "JKS",
            "-keyalg", "RSA",
            "-keysize", "2048",
            "-validity", str(args.validity),
            "-alias", args.alias,
            "-storepass", args.password,
            "-keypass", args.password,
            "-dname", args.dname,
        ]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode == 0:
            print("✔ 已生成 %s" % ks)
            _print_secrets(ks, args.alias, args.password)
            return 0
        print("keytool 失败：", r.stderr[-800:])

    print()
    print("这台机器上没有可用的 keytool（没装 JDK）。两个办法：")
    print()
    print("A) 装 JDK 后重跑本脚本：")
    print("   https://adoptium.net/  （下载 Temurin 17，一路下一步）")
    print()
    print("B) **不用本机生成**，直接用云端跑一次 —— 这是最省事的：")
    print("   1. 打开 GitHub 仓库 → Actions → 左侧「生成签名证书」→ Run workflow")
    print("   2. 跑完在 Artifacts 里下载 release.jks")
    print("   3. 按下载包里的 README 把内容贴进 Secrets")
    print()
    print("   （云端那份工作流在 .github/workflows/make-keystore.yml）")
    return 1


def _find_keytool() -> str | None:
    """在常见位置找 keytool。"""
    import shutil

    p = shutil.which("keytool")
    if p:
        return p
    candidates = []
    for base in ("C:/Program Files/Java", "C:/Program Files/Eclipse Adoptium",
                 "C:/Program Files/Microsoft/jdk", "D:/Java", "/usr/lib/jvm"):
        if not os.path.isdir(base):
            continue
        for name in sorted(os.listdir(base)):
            candidates.append(os.path.join(base, name, "bin", "keytool.exe"))
            candidates.append(os.path.join(base, name, "bin", "keytool"))
    for c in candidates:
        if os.path.isfile(c):
            return c
    return None


def _print_secrets(ks: str, alias: str, password: str) -> None:
    raw = open(ks, "rb").read()
    b64 = base64.b64encode(raw).decode("ascii")
    sha256 = hashlib.sha256(raw).hexdigest()

    print()
    print("=" * 66)
    print(" 下一步：把下面 4 个值存进 GitHub Secrets")
    print(" 位置：仓库 → Settings → Secrets and variables → Actions → New repository secret")
    print("=" * 66)
    print()
    print("  KEYSTORE_BASE64   （整个文件的 base64，很长，见下面）")
    print("  KEYSTORE_PASSWORD %s" % password)
    print("  KEY_ALIAS         %s" % alias)
    print("  KEY_PASSWORD      %s" % password)
    print()
    print(" KEYSTORE_BASE64 的内容（从下一行到结束，整段复制）：")
    print("-" * 66)
    for i in range(0, len(b64), 76):
        print(b64[i:i + 76])
    print("-" * 66)
    print()
    print(" 证书文件 SHA256: %s" % sha256)
    print(" 文件: %s（%d 字节）" % (os.path.abspath(ks), len(raw)))
    print()
    print(" ⚠ 这个 .jks 等于你家钥匙：**不要提交进 Git**，不要发群里。")
    print("   它已经被 .gitignore 排除（build/ 和 *.jks）。")
    print()
    print(" 存好 Secrets 后，把 workflow 里「恢复签名证书」那步的")
    print(" key: android-debug-keystore-v3 改成 key: lhk-release-v1，")
    print(" 就会改用固定证书编译，以后覆盖安装再也不用卸载。")


if __name__ == "__main__":
    raise SystemExit(main())
