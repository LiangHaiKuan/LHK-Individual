#!/usr/bin/env python3
"""云端编译前的 Android 工程注入。

仓库里没有 android/ 目录（每次由 `flutter create` 现场生成），
所以下面这些「Flutter 不会自动加」的东西在这里补：

  1. 网络权限 / WiFi 状态 / 组播
  2. usesCleartextTraffic="true"（Android 9+ 默认禁 http://）
  3. 桌面显示名（读 app_identity.json，不写死在 manifest 里）
  4. 启动图标（读 build/app_icons 里 make_icon.py 画好的全套 PNG）
  5. 自适应图标（Android 8+ 不被塞白圈）

只做这几件事，越少越不容易在云端编译翻车。
"""
import io
import json
import os
import re
import shutil
import sys

MANIFEST = 'android/app/src/main/AndroidManifest.xml'
RES = 'android/app/src/main/res'
IDENTITY = 'app_identity.json'
ICON_SRC = os.path.join('build', 'app_icons')


def log(*a):
    print('[inject]', *a)


def read(p):
    with io.open(p, encoding='utf-8') as f:
        return f.read()


def write(p, s):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(s)
    log('已写入', p)


def main():
    if not os.path.isfile(MANIFEST):
        sys.exit('找不到 AndroidManifest.xml: ' + MANIFEST)

    s = read(MANIFEST)

    # ── 1. 权限 ──
    perms = (
        '    <uses-permission android:name="android.permission.INTERNET"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n'
        '    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n'
        '    <uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>\n'
    )
    if 'android.permission.INTERNET' not in s:
        s = s.replace('<application', perms + '\n    <application', 1)
        log('已注入网络权限')

    # ── 1.1 唤醒锁 + 后台播放权限 ──
    #
    # 为什么需要 WAKE_LOCK：
    #
    #   睡眠 APP 的播放器在修复"息屏后播完一首就停住"时，
    #   给 audioplayers 设了 stayAwake: true（播放期间不让设备休眠）。
    #   但 Android 上拿唤醒锁必须有 WAKE_LOCK 权限，
    #   没有权限的话 stayAwake 就是个空设置，设备照样休眠 ——
    #   然后 resume() 静默失败，看起来就是"卡住不切歌"。
    #
    # FOREGROUND_SERVICE（Android 9+）让播放能在后台活更久；
    # FOREGROUND_SERVICE_MEDIA_PLAYBACK（Android 14+）是为了
    # 满足新版本对"媒体类前台服务"的细分要求。
    # 这两个不会弹权限窗口（不是运行时权限），只是让系统知道用途。
    extra_perms = (
        '    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\n'
        '    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>\n'
    )
    if 'android.permission.WAKE_LOCK' not in s:
        s = s.replace('<application', extra_perms + '\n    <application', 1)
        log('已注入 WAKE_LOCK / 前台服务权限')

    # ── 1.2 TTS 服务查询（Android 11+ 必须声明）──
    #
    # flutter_tts 的官方文档明确要求：targetSdk 30+ 的 App 想在 Android 11+
    # 上用系统 TTS，必须在 manifest 里声明要"看见" TTS 服务，
    # 否则 TextToSpeech 初始化直接失败，synthesizeToFile 一个字节都不写。
    # 表现就是"合成出来是 0 字节"，排查起来很费劲，所以提前加。
    if 'android.intent.action.TTS_SERVICE' not in s:
        queries = (
            '    <queries>\n'
            '        <intent>\n'
            '            <action android:name="android.intent.action.TTS_SERVICE" />\n'
            '        </intent>\n'
            '    </queries>\n'
        )
        # <queries> 必须是 <manifest> 的直接子元素，且要在 <application> 之前
        s = s.replace('<application', queries + '\n    <application', 1)
        log('已注入 TTS 服务查询')

    # ── 2. 明文 HTTP ──
    if 'usesCleartextTraffic' not in s:
        s = s.replace(
            '<application',
            '<application\n        android:usesCleartextTraffic="true"',
            1,
        )
        log('已允许明文 HTTP')

    # ── 3. 桌面显示名 ──
    name = None
    if os.path.isfile(IDENTITY):
        with io.open(IDENTITY, encoding='utf-8') as f:
            name = (json.load(f).get('name') or '').strip()
    if name:
        s, n = re.subn(r'android:label="[^"]*"',
                       'android:label="%s"' % name.replace('"', '&quot;'),
                       s, count=1)
        log('已设置显示名 %r（替换 %d 处）' % (name, n))

    write(MANIFEST, s)

    # ── 3.2 抬高 compileSdk ──
    #
    # 为什么要动这个
    # -------------
    # 新插件会要求更高的 compileSdk。典型报错：
    #
    #   Dependency ':flutter_plugin_android_lifecycle' requires libraries
    #   and applications that depend on it to compile against version 36
    #   or later of the Android APIs.
    #   :file_picker is currently compiled against android-34.
    #
    # `flutter create` 生成的默认值是 flutter.compileSdkVersion（当前 34），
    # 装上 file_picker 就炸了。
    #
    # compileSdk 只影响"编译时能调用哪些新 API"，
    # 不影响能装到哪些手机（那是 minSdk 管的），所以抬上去没有副作用。
    # targetSdk 不动 —— 那个才会改变用户手机上的实际行为。
    want_sdk = '36'
    for gf in ('android/app/build.gradle.kts', 'android/app/build.gradle'):
        if not os.path.isfile(gf):
            continue
        g = read(gf)
        before = g
        for old, new in (
            ('compileSdk = flutter.compileSdkVersion', 'compileSdk = %s' % want_sdk),
            ('compileSdkVersion flutter.compileSdkVersion',
             'compileSdkVersion %s' % want_sdk),
            ('compileSdk = 34', 'compileSdk = %s' % want_sdk),
            ('compileSdkVersion 34', 'compileSdkVersion %s' % want_sdk),
            ('compileSdk = 35', 'compileSdk = %s' % want_sdk),
            ('compileSdkVersion 35', 'compileSdkVersion %s' % want_sdk),
        ):
            g = g.replace(old, new)
        if g != before:
            write(gf, g)
            log('已把 compileSdk 抬到 %s（%s）' % (want_sdk, gf))

    # 插件的 compileSdk 由 workflow 里的「抬高插件 compileSdk」一步处理
    # （直接改插件源码的 build.gradle，比在这里用 Gradle 反射可靠）。
    # 这里只负责 app 自己的 compileSdk。

    # ── 4. 图标 ──
    if not os.path.isdir(ICON_SRC):
        log('没有 %s（跳过图标，先用 Flutter 默认图标）' % ICON_SRC)
        log('全部完成')
        return

    copied = 0
    for folder in sorted(os.listdir(ICON_SRC)):
        src_dir = os.path.join(ICON_SRC, folder)
        if not os.path.isdir(src_dir):
            continue
        dst_dir = os.path.join(RES, folder)
        os.makedirs(dst_dir, exist_ok=True)
        for fn in os.listdir(src_dir):
            shutil.copyfile(os.path.join(src_dir, fn), os.path.join(dst_dir, fn))
            copied += 1
    log('已放入图标文件 %d 个' % copied)

    # ── 5. 自适应图标 ──
    anydpi_xml = os.path.join(ICON_SRC, 'mipmap-anydpi-v26', 'ic_launcher.xml')
    if os.path.isfile(anydpi_xml):
        log('自适应图标已就位')
    else:
        stale = os.path.join(RES, 'mipmap-anydpi-v26', 'ic_launcher.xml')
        if os.path.isfile(stale):
            os.remove(stale)
            log('没有自适应图标，删掉残留声明，回退成普通图标')

    log('全部完成')


if __name__ == '__main__':
    main()
