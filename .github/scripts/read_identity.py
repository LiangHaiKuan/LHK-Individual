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
        with io.open(env_file, 'a', encoding='utf-8') as f:
            f.write('APP_NAME=%s\n' % cfg['name'])
            f.write('APP_PKG=%s\n' % cfg['package'])
            f.write('APP_ORG=%s\n' % cfg['org'])
            f.write('APP_VERSION=%s\n' % version)

    print('APP_NAME    =', cfg['name'])
    print('APP_ID      =', cfg['org'] + '.' + cfg['package'])
    print('APP_VERSION =', version)
    return 0


if __name__ == '__main__':
    sys.exit(main())
