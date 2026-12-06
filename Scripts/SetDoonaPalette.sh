#!/bin/sh
set -eu

recipe=package/dae-packages/honk/build.sh

python3 - "$recipe" <<'PY'
from pathlib import Path
import sys

recipe = Path(sys.argv[1])
if not recipe.is_file():
    sys.exit(f"找不到 {recipe}，请在 ExtraSettings.sh 拉取 dae-packages 后运行")

source = recipe.read_text()
marker = "# OpenWRT-CI: default doona palette"
anchor = "export HONK_DOONA_DIR"

if marker in source:
    print("doona 毛玻璃默认配色已配置")
    sys.exit(0)

if source.splitlines().count(anchor) != 1:
    sys.exit(f"{recipe}: 无法定位唯一的 {anchor}，请检查上游构建脚本")

block = r'''
# OpenWRT-CI: default doona palette
python3 - "$HONK_DOONA_DIR" <<'DOONA_PY'
from pathlib import Path
import re
import sys

standard = Path(sys.argv[1])
editions = (standard, standard.with_name(standard.name + "-lite"))
filename = "openwrt-default-palette.js"

script = """\
try {
    if (localStorage.getItem('doona-palette') === null) {
        localStorage.setItem('doona-palette', 'glass/frosted');
    }
} catch {
    // Storage may be unavailable in a restricted browser.
}
"""

for edition in editions:
    index = edition / "index.html"
    html = index.read_text()
    tag = f'<script src="./{filename}"></script>'

    if tag not in html:
        # 在 doona 自己的首次绘制脚本之前设置配色。
        first_script = re.search(r"<script\b", html, re.IGNORECASE)
        if first_script is None:
            sys.exit(f"{index}: 找不到前端脚本入口")
        pos = first_script.start()
        html = html[:pos] + tag + "\n" + html[pos:]

    (edition / filename).write_text(script)
    index.write_text(html)
    print(f"doona 默认配色：glass/frosted ({edition.name})")
DOONA_PY
'''

lines = source.splitlines(keepends=True)
position = next(i for i, line in enumerate(lines) if line.rstrip("\r\n") == anchor)
lines.insert(position + 1, block + "\n")
recipe.write_text("".join(lines))
print(f"已更新 {recipe}")
PY
