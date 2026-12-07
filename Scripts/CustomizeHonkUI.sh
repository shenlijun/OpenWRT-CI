#!/bin/sh
set -eu

python3 - <<'PY'
from pathlib import Path

feed = Path('package/dae-packages')
service = feed / 'luci-lib-daeuniverse/htdocs/luci-static/resources/daeuniverse/service.js'
recipe = feed / 'honk/build.sh'
css = """
/* OpenWRT-CI: compact honk status controls */
[data-field="cbid.honk.config._status"] button.btn,
[data-field="cbid.honk.config._version"] button.btn,
[data-field="cbid.honk.config._web_ui"] .du-web-ui a.btn {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    vertical-align: middle;
    box-sizing: border-box;
    height: auto;
    min-height: 0;
    padding: 0.2em 0.65em;
    line-height: 1.25;
}
"""

alignment = """
/* OpenWRT-CI: align honk status rows */
@media (min-width: 769px) {
    :is([data-field="cbid.honk.config._status"],
        [data-field="cbid.honk.config._version"],
        [data-field="cbid.honk.config._web_ui"]):not(:has(.du-web-ui:empty)) {
        display: flex;
        align-items: center;
    }
    :is([data-field="cbid.honk.config._status"],
        [data-field="cbid.honk.config._version"],
        [data-field="cbid.honk.config._web_ui"]) > .cbi-value-title {
        align-self: center;
        margin-block: 0;
        padding-block: 0;
        line-height: normal;
    }
}
[data-field="cbid.honk.config._status"] div:has(> #honk-status),
[data-field="cbid.honk.config._version"] div:has(> button.btn),
[data-field="cbid.honk.config._web_ui"] .du-web-ui:not(:empty) {
    display: flex;
    align-items: center;
    flex-wrap: wrap;
    gap: 4px;
}
[data-field="cbid.honk.config._version"] [aria-live]:empty { display: none; }
[data-field="cbid.honk.config._version"] [aria-live]:not(:empty),
[data-field="cbid.honk.config._web_ui"] .cbi-value-description { flex-basis: 100%; }
"""

palette = """
# OpenWRT-CI: default doona palette
python3 - "$HONK_DOONA_DIR" <<'DOONA_PY'
from pathlib import Path
import re
import sys

standard = Path(sys.argv[1])
filename = 'openwrt-default-palette.js'
script = '''try {
    if (localStorage.getItem('doona-palette') === null)
        localStorage.setItem('doona-palette', 'glass/frosted');
} catch {
    // Browser storage may be unavailable.
}
'''
for edition in (standard, standard.with_name(standard.name + '-lite')):
    index = edition / 'index.html'
    html = index.read_text()
    tag = f'<script src="./{filename}"></script>'
    if tag not in html:
        first = re.search(r'<script\\b', html, re.IGNORECASE)
        if first is None:
            sys.exit(f'Cannot locate the first script in {index}')
        html = html[:first.start()] + tag + '\\n' + html[first.start():]
    (edition / filename).write_text(script)
    index.write_text(html)
DOONA_PY
"""

def insert(path, anchor, marker, block):
    source = path.read_text()
    if marker in source:
        return source
    if source.count(anchor) != 1:
        sys.exit(f'Cannot uniquely locate {anchor!r} in {path}')
    return source.replace(anchor, anchor + block, 1)

import sys
if not service.is_file() or not recipe.is_file():
    sys.exit('Run from the firmware source root after ExtraSettings.sh has fetched dae-packages.')
changes = {
    service: insert(service, 'const STYLE = `', '/* OpenWRT-CI: compact honk status controls */', css),
    recipe: insert(recipe, 'export HONK_DOONA_DIR\n', '# OpenWRT-CI: default doona palette', palette),
}
old_css = css.replace('    height: auto;\n    min-height: 0;\n    padding: 0.2em 0.65em;\n    line-height: 1.25;', '    height: 28px;\n    min-height: 0;\n    padding: 0 10px;\n    line-height: normal;')
changes[service] = changes[service].replace(old_css, css, 1)
if '/* OpenWRT-CI: align honk status rows */' not in changes[service]:
    changes[service] = changes[service].replace(css, css + alignment, 1)
    if alignment not in changes[service]:
        sys.exit('Cannot locate the existing honk button CSS')
spacing = """
[data-field="cbid.honk.config._web_ui"]:has(.du-web-ui a.btn) {
    padding-block-end: 0.35em;
}
"""
if spacing not in changes[service]:
    if alignment not in changes[service]:
        sys.exit('Cannot locate the honk row alignment rules')
    changes[service] = changes[service].replace(alignment, alignment + spacing, 1)
# Normalize the outer box even when action and disabled styles differ.
metrics = """
[data-field="cbid.honk.config._status"] button.btn,
[data-field="cbid.honk.config._version"] button.btn,
[data-field="cbid.honk.config._web_ui"] .du-web-ui a.btn {
    font: inherit !important;
    line-height: 1 !important;
    box-sizing: border-box !important;
    height: 1.85em !important;
    min-height: 0 !important;
    max-height: none !important;
    padding: 0.125em 0.65em 0 !important;
    border-width: 1px !important;
    align-items: center !important;
    justify-content: center !important;
    margin-block: 0 !important;
}
"""
previous_metrics = metrics.replace('padding: 0.125em 0.65em 0 !important;', 'padding: 0 0.65em !important;')
changes[service] = changes[service].replace(previous_metrics, metrics, 1)
old_metrics = metrics
metrics = metrics.replace('height: 1.85em', 'height: 1.75em').replace(
    'line-height: 1 !important', 'line-height: normal !important'
).replace('padding: 0.125em 0.65em 0', 'padding: 0 0.625em')
changes[service] = changes[service].replace(old_metrics, metrics, 1)
if metrics not in changes[service]:
    changes[service] = changes[service].replace(spacing, spacing + metrics, 1)
for path, content in changes.items():
    if path.read_text() != content:
        path.write_text(content)
print('Honk status buttons: adaptive height; doona default palette: glass/frosted')
PY
