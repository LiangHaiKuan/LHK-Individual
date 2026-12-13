#!/usr/bin/env python3
"""把固定签名证书注入到生成的 Android 工程里。

`flutter create` 产出的 build.gradle 默认用 debug 签名。这里在
`signingConfigs` 里加一个 release 配置，指向还原出来的 release.jks，
并让 buildTypes.release 用它签名。

为什么必须这么做
----------------
Android 覆盖安装时比对签名。签名一变就报：

    INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match

固定证书 + 递增 versionCode = 直接覆盖安装，永远不用卸载。

环境变量
--------
    KEYSTORE_PATH        keystore 文件路径（默认 android_signing/release.jks）
    KEYSTORE_PASSWORD    库密码
    KEY_ALIAS            别名
    KEY_PASSWORD         key 密码（JKS 通常与库密码相同）

同时支持 Kotlin DSL（build.gradle.kts，新版 Flutter 默认）
和 Groovy DSL（build.gradle，老版 Flutter）。
"""
from __future__ import annotations

import io
import os
import re
import sys

GRADLE_KTS = 'android/app/build.gradle.kts'
GRADLE = 'android/app/build.gradle'


def log(*a) -> None:
    print('[sign]', *a)


def read(p: str) -> str:
    with io.open(p, encoding='utf-8') as f:
        return f.read()


def write(p: str, s: str) -> None:
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(s)
    log('已写入', p)


def main() -> int:
    ks_path = os.environ.get('KEYSTORE_PATH', 'android_signing/release.jks')
    ks_pass = os.environ.get('KEYSTORE_PASSWORD', 'lhk123456')
    alias = os.environ.get('KEY_ALIAS', 'lhk')
    key_pass = os.environ.get('KEY_PASSWORD', ks_pass)

    if not os.path.isfile(ks_path):
        log('找不到证书 %s，跳过（用默认 debug 签名）' % ks_path)
        return 0

    # keystore 用绝对路径，避免 Gradle 工作目录不同导致找不到
    abs_ks = os.path.abspath(ks_path).replace('\\', '/')

    if os.path.isfile(GRADLE_KTS):
        patch_kts(abs_ks, ks_pass, alias, key_pass)
    elif os.path.isfile(GRADLE):
        patch_groovy(abs_ks, ks_pass, alias, key_pass)
    else:
        log('既没有 %s 也没有 %s，工程结构不对' % (GRADLE_KTS, GRADLE))
        return 1

    return 0


def patch_kts(ks: str, ks_pass: str, alias: str, key_pass: str) -> None:
    s = read(GRADLE_KTS)

    if 'releaseConfig' in s:
        log('Kotlin DSL 里已有 releaseConfig，跳过')
        return

    # 1) 在 signingConfigs { ... } 里插入 release 配置
    signing_block = f'''
        create("releaseConfig") {{
            storeFile = file("{ks}")
            storePassword = "{ks_pass}"
            keyAlias = "{alias}"
            keyPassword = "{key_pass}"
        }}'''

    m = re.search(r'signingConfigs\s*\{', s)
    if not m:
        log('build.gradle.kts 里没有 signingConfigs 块，放弃注入')
        sys.exit(1)
    s = s[:m.end()] + signing_block + s[m.end():]

    # 2) 让 release buildType 用它
    #    Flutter 生成的是：
    #      release {
    #          signingConfig = signingConfigs.getByName("debug")
    #      }
    s = s.replace(
        'signingConfig = signingConfigs.getByName("debug")',
        'signingConfig = signingConfigs.getByName("releaseConfig")',
    )

    write(GRADLE_KTS, s)
    log('Kotlin DSL 注入完成：release 用固定证书签名')


def patch_groovy(ks: str, ks_pass: str, alias: str, key_pass: str) -> None:
    s = read(GRADLE)

    if 'releaseConfig' in s:
        log('Groovy DSL 里已有 releaseConfig，跳过')
        return

    signing_block = f'''
        releaseConfig {{
            storeFile file("{ks}")
            storePassword "{ks_pass}"
            keyAlias "{alias}"
            keyPassword "{key_pass}"
        }}'''

    m = re.search(r'signingConfigs\s*\{', s)
    if not m:
        log('build.gradle 里没有 signingConfigs 块，放弃注入')
        sys.exit(1)
    s = s[:m.end()] + signing_block + s[m.end():]

    s = re.sub(r'signingConfig\s+signingConfigs\.debug',
               'signingConfig signingConfigs.releaseConfig', s)

    write(GRADLE, s)
    log('Groovy DSL 注入完成：release 用固定证书签名')


if __name__ == '__main__':
    raise SystemExit(main())
