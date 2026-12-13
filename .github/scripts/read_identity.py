#!/usr/bin/env python3
"""把 app_identity.json / pubspec.yaml 里的信息写进 GITHUB_ENV。

单独成文件而不是写在 workflow 的 heredoc 里，纯粹是为了少踩 YAML 缩进的坑。
"""
import io
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def main():
    with io.open(os.path.join(ROOT, 'app_identity.json'), encoding='utf-8') as f:
        cfg = json.load(f)

    version = '0.0.0'
    with io.open(os.path.join(ROOT, 'pubspec.yaml'), encoding='utf-8') as f:
        for line in f:
            if line.startswith('version:'):
                version = line.split()[1].split('+')[0]
                break

    env_file = os.environ.get('GITHUB_ENV')
    if not env_file:
        print('不在 Actions 环境里，只打印结果')
    else:
        # 关键：newline='' 防止 Windows 上写成 CRLF。
        # GitHub Actions 按 \n 拆行，行尾多一个 \r 会被当成值的一部分，
        # 后面 shell 里用这个变量就会出现各种诡异结果（文件名丢前
        # 缀、判断为空等）。这个坑踩过，别改成 newline='\n' 以外的东西。
        with io.open(env_file, 'a', encoding='utf-8', newline='') as f:
            f.write('APP_NAME=%s\n' % cfg['name'])
            f.write('APP_PKG=%s\n' % cfg['package'])
            f.write('APP_ORG=%s\n' % cfg['org'])
            f.write('APP_VERSION=%s\n' % version)
            f.write('APP_ID=%s.%s\n' % (cfg['org'], cfg['package']))
            # asset_slug：编译产物的文件名（纯 ASCII）。
            # 不配的话，name_artifact.py 会用 app 兜底。
            # 为什么不用中文名做文件名：GitHub 会把非 ASCII 的 asset 名
            # 处理成 "-1.2.2-b50.apk" 这种残缺样子，下载链接很难看。
            slug = (cfg.get('asset_slug') or '').strip()
            if slug:
                f.write('APP_ASSET_SLUG=%s\n' % slug)

    print('APP_NAME    =', cfg['name'])
    print('APP_ID      =', cfg['org'] + '.' + cfg['package'])
    print('APP_VERSION =', version)
    print('APP_SLUG    =', cfg.get('asset_slug') or '(未配，用 app)')
    return 0


if __name__ == '__main__':
    sys.exit(main())
