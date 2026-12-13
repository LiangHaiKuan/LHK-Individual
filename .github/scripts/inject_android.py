#!/usr/bin/env python3
"""云端编译前的 Android 工程注入。

仓库里没有 android/ 目录（每次由 `flutter create` 现场生成），
所以网络权限、明文 HTTP 许可这类「Flutter 不会自动加」的东西在这里补。

只做两件事，越少越不容易在云端编译翻车：
  1. INTERNET / 网络状态 / WiFi 状态 / 组播
  2. usesCleartextTraffic="true"（Android 9+ 默认禁 http://）
"""
import io
import os
import sys

MANIFEST = 'android/app/src/main/AndroidManifest.xml'


def log(*a):
    print('[inject]', *a)


def read(p):
    with io.open(p, encoding='utf-8') as f:
        return f.read()


def write(p, s):
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(s)
    log('已写入', p)


def main():
    if not os.path.isfile(MANIFEST):
        sys.exit('找不到 AndroidManifest.xml: ' + MANIFEST)

    s = read(MANIFEST)

    perms = (
        '    <uses-permission android:name="android.permission.INTERNET"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n'
        '    <uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>\n'
    )
    if 'android.permission.INTERNET' not in s:
        s = s.replace('<application', perms + '\n    <application', 1)
        log('已注入网络权限')

    # Android 9+ 默认禁止明文 http，以后对接发送端/局域网服务必须开
    if 'usesCleartextTraffic' not in s:
        s = s.replace(
            '<application',
            '<application\n        android:usesCleartextTraffic="true"',
            1,
        )
        log('已允许明文 HTTP')

    write(MANIFEST, s)
    log('全部完成')


if __name__ == '__main__':
    main()
