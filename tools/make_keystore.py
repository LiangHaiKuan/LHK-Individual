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

    print("尝试用 keytool 生成（keytool 由 JDK 提供）…")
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
            print("✔ 已生成 %s（JKS）" % ks)
            _print_secrets(ks, args.alias, args.password)
            return 0
        print("keytool 失败：", r.stderr[-800:])

    print()
    print("没有可用的 keytool，改用 Python 生成 PKCS#12（效果相同）…")
    if _make_p12(ks, args.alias, args.password, args.validity, args.dname):
        print("✔ 已生成 %s（PKCS#12）" % ks)
        _print_secrets(ks, args.alias, args.password, storetype="PKCS12")
        return 0

    print()
    print("两种本机路径都不通（没 JDK，也装不了 cryptography）。三个办法：")
    print()
    print("A) 装 JDK 后重跑本脚本：")
    print("   https://adoptium.net/  （下载 Temurin 17，一路下一步）")
    print()
    print("B) 装 cryptography（需要能访问 pypi）：")
    print("   python -m pip install cryptography")
    print()
    print("C) **不用本机生成**，用云端跑一次 —— 最省事：")
    print("   1. 打开 GitHub 仓库 → Actions → 左侧「生成签名证书」→ Run workflow")
    print("   2. 跑完在 Artifacts 里下载 signing-key")
    print("   3. 按里面的 README 把内容贴进 Secrets")
    return 1


def _make_p12(ks: str, alias: str, password: str,
              validity_days: int, dname: str) -> bool:
    """用 cryptography 生成自签名 RSA 证书，打包成 PKCS#12。

    Android Gradle 完全支持 PKCS12（甚至已把默认 storeType 改成 PKCS12），
    所以不需要 JKS 也能用。文件名仍叫 release.jks，但内容其实是 p12，
    Gradle 会按内容识别，不影响。
    """
    try:
        from cryptography import x509
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import rsa
        from cryptography.hazmat.primitives.serialization import pkcs12
        from cryptography.x509.oid import NameOID
        import datetime
    except ImportError:
        print("  没装 cryptography（python -m pip install cryptography）")
        return False

    # dname "CN=LHK, OU=Dev, ..." -> NameOID 列表
    oid_map = {
        "CN": NameOID.COMMON_NAME,
        "OU": NameOID.ORGANIZATIONAL_UNIT_NAME,
        "O": NameOID.ORGANIZATION_NAME,
        "L": NameOID.LOCALITY_NAME,
        "ST": NameOID.STATE_OR_PROVINCE_NAME,
        "C": NameOID.COUNTRY_NAME,
    }
    attrs = []
    for part in dname.split(","):
        if "=" not in part:
            continue
        k, v = part.split("=", 1)
        k = k.strip().upper()
        if k in oid_map:
            attrs.append(x509.NameAttribute(oid_map[k], v.strip()))

    try:
        # Android 只接受 RSA + SHA256 及以上的签名，2048 位是官方推荐下限
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        subject = issuer = x509.Name(attrs)
        now = datetime.datetime.now(datetime.timezone.utc)
        cert = (
            x509.CertificateBuilder()
            .subject_name(subject)
            .issuer_name(issuer)
            .public_key(key.public_key())
            .serial_number(x509.random_serial_number())
            .not_valid_before(now - datetime.timedelta(days=1))
            .not_valid_after(now + datetime.timedelta(days=validity_days))
            .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
            .sign(key, hashes.SHA256())
        )

        p12 = pkcs12.serialize_key_and_certificates(
            name=alias.encode("utf-8"),
            key=key,
            cert=cert,
            cas=None,
            encryption_algorithm=serialization.BestAvailableEncryption(
                password.encode("utf-8")
            ),
        )
        with open(ks, "wb") as f:
            f.write(p12)
        return True
    except Exception as e:
        print("  生成失败：%s" % e)
        return False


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


def _print_secrets(ks: str, alias: str, password: str,
                   storetype: str = "JKS") -> None:
    raw = open(ks, "rb").read()
    b64 = base64.b64encode(raw).decode("ascii")
    sha256 = hashlib.sha256(raw).hexdigest()

    print()
    print("=" * 66)
    print(" 下一步：把下面 4 个值存进 GitHub Secrets")
    print(" 位置：仓库 → Settings → Secrets and variables → Actions")
    print("       → New repository secret")
    print("=" * 66)
    print()
    print("  证书类型：%s" % storetype)
    print()
    print("  KEYSTORE_BASE64   （整个文件的 base64，从下面整段复制）")
    print("  KEYSTORE_PASSWORD %s" % password)
    print("  KEY_ALIAS         %s" % alias)
    print("  KEY_PASSWORD      %s" % password)
    print()
    print(" KEYSTORE_BASE64 的内容：")
    print("-" * 66)
    for i in range(0, len(b64), 76):
        print(b64[i:i + 76])
    print("-" * 66)
    print()
    print(" 证书文件 SHA256: %s" % sha256)
    print(" 文件: %s（%d 字节）" % (os.path.abspath(ks), len(raw)))
    print()
    print(" ⚠ 这个文件等于你家钥匙：不要提交进 Git，不要发群里。")
    print("   它已被 .gitignore 排除（android_signing/ 和 *.jks）。")
    print()
    print(" 存好 Secrets 之后，下次 push 会自动用固定证书编译，")
    print(" 以后覆盖安装再也不用卸载。workflow 已经写好了判断逻辑，")
    print(" 不需要你手改任何文件。")


if __name__ == "__main__":
    raise SystemExit(main())
