#!/usr/bin/env python3
"""云端编译前的 Android 工程注入脚本。

仓库里没有 android/ 目录（由 `flutter create` 现场生成），所以：
- 网络权限
- 明文 HTTP 许可
- 文件分享通道（FileProvider + MainActivity）

都在这里一次性注入。放在独立文件里，避免 workflow 里 heredoc 的转义地狱
（尤其 `${...}` 会被 GitHub Actions 当表达式解析）。
"""
import io
import os
import sys

MANIFEST = 'android/app/src/main/AndroidManifest.xml'

# Kotlin 版 MainActivity（带 rx/exporter 分享通道）
KT_PLACEHOLDER = '__PKG__'


def log(*a):
    print('[inject]', *a)


def read(p):
    with io.open(p, encoding='utf-8') as f:
        return f.read()


def write(p, s):
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(s)
    log('已写入', p)


# ───────────────────────── 1) 权限 ─────────────────────────
def inject_permissions():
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

    # Android 9+ 默认禁 http://，发送端是纯 HTTP，必须开
    if 'usesCleartextTraffic' not in s:
        s = s.replace(
            '<application',
            '<application\n        android:usesCleartextTraffic="true"',
            1,
        )

    write(MANIFEST, s)
    log('网络权限 + 明文HTTP 已注入')


# ───────────────────────── 2) FileProvider ─────────────────────────
def inject_fileprovider():
    s = read(MANIFEST)
    if 'fileprovider' in s.lower():
        log('FileProvider 已存在，跳过')
        return

    # 注意：这里必须用 ${applicationId} 原样写进 XML，
    # 所以不能用 f-string 或 .format()
    provider = (
        '\n        <provider\n'
        '            android:name="androidx.core.content.FileProvider"\n'
        '            android:authorities="${applicationId}.fileprovider"\n'
        '            android:exported="false"\n'
        '            android:grantUriPermissions="true">\n'
        '            <meta-data\n'
        '                android:name="android.support.FILE_PROVIDER_PATHS"\n'
        '                android:resource="@xml/file_paths" />\n'
        '        </provider>\n'
    )
    s = s.replace('</application>', provider + '    </application>', 1)
    write(MANIFEST, s)

    xml_dir = 'android/app/src/main/res/xml'
    os.makedirs(xml_dir, exist_ok=True)
    write(
        os.path.join(xml_dir, 'file_paths.xml'),
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<paths>\n'
        '    <files-path name="files" path="."/>\n'
        '    <external-files-path name="ext" path="."/>\n'
        '    <cache-path name="cache" path="."/>\n'
        '</paths>\n',
    )
    log('FileProvider 已注册')


# ───────────────────────── 3) MainActivity ─────────────────────────
KOTLIN_TEMPLATE = '''package __PKG__

import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * 接收 App 的 MainActivity。
 *
 * 唯一额外职责：给 Dart 侧提供 rx/exporter 通道，
 * 用系统分享面板导出录音文件（Android 10+ 沙盒限制，直接写 /sdcard 很麻烦）。
 */
class MainActivity : FlutterActivity() {
    private val CHANNEL = "rx/exporter"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareFiles" -> shareFiles(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun shareFiles(
        call: io.flutter.plugin.common.MethodCall,
        result: MethodChannel.Result
    ) {
        try {
            val paths = call.argument<List<String>>("paths") ?: emptyList()
            val title = call.argument<String>("title") ?: "导出录音"
            if (paths.isEmpty()) {
                result.error("EMPTY", "没有文件", null)
                return
            }

            val authority = applicationContext.packageName + ".fileprovider"
            val uris = ArrayList<Uri>()
            for (p in paths) {
                val f = File(p)
                if (!f.exists()) continue
                uris.add(FileProvider.getUriForFile(this, authority, f))
            }
            if (uris.isEmpty()) {
                result.error("NOFILE", "文件不存在", null)
                return
            }

            val intent = if (uris.size == 1) {
                Intent(Intent.ACTION_SEND).apply {
                    type = "audio/wav"
                    putExtra(Intent.EXTRA_STREAM, uris[0])
                }
            } else {
                Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                    type = "audio/wav"
                    putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                }
            }
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            startActivity(Intent.createChooser(intent, title))
            result.success(true)
        } catch (e: Exception) {
            result.error("SHARE_FAIL", e.message, null)
        }
    }
}
'''


def find_main_activity():
    for base in ('android/app/src/main/kotlin', 'android/app/src/main/java'):
        if not os.path.isdir(base):
            continue
        for root, _dirs, files in os.walk(base):
            for f in files:
                if f in ('MainActivity.kt', 'MainActivity.java'):
                    return os.path.join(root, f)
    return None


def pkg_of(path):
    """从 MainActivity 的绝对/相对路径推出包名。

    必须先把分隔符统一成 `/`，否则 Windows 下 `\\` 匹配不上，
    包名会变成 `android.app.src.main.kotlin\\com...` 这种垃圾。
    """
    p = path.replace('\\\\', '/').replace('\\', '/')
    for marker in ('android/app/src/main/kotlin/', 'android/app/src/main/java/'):
        i = p.find(marker)
        if i >= 0:
            rel = p[i + len(marker):]
            d = rel.rsplit('/', 1)[0] if '/' in rel else ''
            return d.replace('/', '.')
    return ''


def inject_main_activity():
    target = find_main_activity()
    if not target:
        sys.exit('找不到 MainActivity（kotlin/java 都没有）')
    log('MainActivity:', target)

    pkg = pkg_of(target)
    log('package:', pkg)
    if not pkg:
        sys.exit('包名解析失败: ' + target)

    if not target.endswith('.kt'):
        log('警告：工程是 Java 版，跳过 Kotlin 注入（分享功能不可用）')
        return

    write(target, KOTLIN_TEMPLATE.replace(KT_PLACEHOLDER, pkg))
    log('MainActivity 已换成带分享通道的版本')


def main():
    log('开始注入...')
    inject_permissions()
    inject_fileprovider()
    inject_main_activity()
    log('全部完成')


if __name__ == '__main__':
    main()
