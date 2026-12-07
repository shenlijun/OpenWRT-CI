#!/bin/sh
set -eu

python3 - <<'PYTHON'
import json
import os
import tempfile
from pathlib import Path

pkg = Path('feeds/luci/applications/luci-app-adguardhome')
js = pkg / 'htdocs/luci-static/resources/view/adguardhome/config.js'
acl = pkg / 'root/usr/share/rpcd/acl.d/luci-app-adguardhome.json'
helper = pkg / 'root/usr/libexec/adguardhome-web-port'
if not js.is_file():
    raise SystemExit(f'找不到 {js}，请从已更新 feeds 的固件源码根目录执行')

helper_source = r'''#!/bin/sh
config="$(uci -q get 'adguardhome.@adguardhome[0].config_file')"
config="${config:-/etc/adguardhome/adguardhome.yaml}"
[ -f "$config" ] && [ -r "$config" ] || exit 1

# Read the web listener from the block-style YAML written by AdGuard Home.
awk '
function scalar(s) {
    sub(/[[:space:]]+#.*/, "", s)
    sub(/^[[:space:]]+/, "", s)
    sub(/[[:space:]]+$/, "", s)
    if (s ~ /^".*"$/ || s ~ /^\047.*\047$/) s = substr(s, 2, length(s)-2)
    return s
}
/^[[:space:]]*(#|$)/ { next }
/^[^[:space:]]/ {
    http = ($0 ~ /^http:[[:space:]]*(#.*)?$/)
    depth = 0
    if (sub(/^bind_port:/, "")) legacy = scalar($0)
    next
}
http {
    match($0, /^ +/)
    if (!depth) depth = RLENGTH
    if (RLENGTH == depth && sub(/^ +address:/, "")) {
        addr = scalar($0)
        found = 1
    }
}
END {
    port = legacy
    if (found) {
        if (addr !~ /:[0-9]+$/) exit 1
        sub(/^.*:/, "", addr)
        port = addr
    }
    if (port !~ /^[0-9]+$/ || port+0 < 1 || port+0 > 65535) exit 1
    print port+0
}' "$config"
'''
widget = r'''		let port = '';
		let button, status;
		function refreshButton() {
			const enabled = enabledOpt.formvalue(mainSect.cfgsections()[0]) === '1';
			button.disabled = !(enabled && isRunning && port);
			button.style.color = button.disabled ? '' : '#647bff';
			button.style.backgroundColor = button.disabled ? '' : '#f0f0f0';
			button.style.borderColor = button.disabled ? '' : 'transparent';
		}

		statusOpt.renderWidget = function() {
			status = E('output');
			dom.content(status, getStatusValue(isRunning));
			button = E('button', {
				type: 'button', class: 'cbi-button', disabled: true,
				style: 'display:inline-flex;align-items:center!important;justify-content:center!important;font:inherit!important;line-height:1!important;box-sizing:border-box!important;height:1.85em!important;min-height:0!important;max-height:none!important;padding:0 0.65em!important;border-width:1px!important;margin-block:0!important',
				click: () => {
					refreshButton();
					if (button.disabled) return;
					const url = new URL('http://' + window.location.hostname);
					url.port = port;
					window.open(url.href, '_blank', 'noopener,noreferrer');
				}
			}, '打开 AdGuard Home');
			return E('span', { style: 'display:inline-flex;align-items:center;gap:0.75rem' }, [status, button]);
		};

		const rendered = await map.render();
		rendered.addEventListener('change', refreshButton);
		try {
			const result = await fs.exec('/usr/libexec/adguardhome-web-port', []);
			const value = (result.stdout || '').trim();
			if (result.code === 0 && /^[0-9]+$/.test(value) && +value > 0 && +value <= 65535)
				port = value;
		} catch (err) {
			console.error(err);
		}
		button.title = port ? '管理端口 ' + port : '无法读取管理端口';
		refreshButton();
		poll.add(async () => {
			isRunning = await getStatus();
			dom.content(status, getStatusValue(isRunning));
			refreshButton();
		}, POLL_INTERVAL);

'''
source = js.read_text()
# Upgrade the previous generated widget in place.
for old_style in ('display:inline-flex;align-items:center;justify-content:center;height:auto;min-height:0;box-sizing:border-box;padding:0.2em 0.65em;line-height:1.25', 'display:inline-flex;align-items:center;justify-content:center;height:28px;min-height:0;box-sizing:border-box;padding:0 10px;line-height:normal', "height:28px;min-height:0;box-sizing:border-box;padding:0 10px;line-height:1"):
    previous_widget = widget.replace('display:inline-flex;align-items:center!important;justify-content:center!important;font:inherit!important;line-height:1!important;box-sizing:border-box!important;height:1.85em!important;min-height:0!important;max-height:none!important;padding:0 0.65em!important;border-width:1px!important;margin-block:0!important', old_style)
    source = source.replace(previous_widget, widget, 1)
if widget not in source:
    start = '\t\tconst rendered = await map.render();'
    end = '\t\treturn rendered;'
    if source.count(start) != 1 or source.count(end) != 1:
        raise SystemExit('无法定位 LuCI 渲染入口，请检查 feed 版本')
    a, b = source.index(start), source.index(end)
    if 'poll.add(updateStatus(statusNode), POLL_INTERVAL);' not in source[a:b]:
        raise SystemExit('服务状态轮询代码已变化，请检查 feed 版本')
    source = source[:a] + widget + source[b:]

rules = json.loads(acl.read_text())
read = rules['luci-app-adguardhome']['read']
for methods in (read['file'].setdefault('/usr/libexec/adguardhome-web-port', []),
                read['ubus'].setdefault('file', [])):
    if 'exec' not in methods:
        methods.append('exec')

def install(path, content, mode):
    if path.exists() and path.read_text() == content:
        path.chmod(mode)
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=path.parent, delete=False) as f:
        f.write(content)
    os.chmod(f.name, mode)
    os.replace(f.name, path)

install(helper, helper_source, 0o755)
install(acl, json.dumps(rules, ensure_ascii=False, indent='\t') + '\n', 0o644)
install(js, source, 0o644)
print('AdGuard Home 状态行按钮、端口脚本和 ACL 已就绪')
PYTHON
