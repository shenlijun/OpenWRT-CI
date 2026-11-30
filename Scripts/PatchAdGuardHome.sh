#!/bin/sh
set -eu

pkg=feeds/luci/applications/luci-app-adguardhome
js="$pkg/htdocs/luci-static/resources/view/adguardhome/config.js"
acl="$pkg/root/usr/share/rpcd/acl.d/luci-app-adguardhome.json"
helper="$pkg/root/usr/libexec/adguardhome-web-port"

[ -f "$js" ] || {
    echo "找不到 LuCI 页面：$js" >&2
    exit 1
}

[ -f "$acl" ] || {
    echo "找不到 LuCI ACL：$acl" >&2
    exit 1
}

# 生成固件内的 /usr/libexec/adguardhome-web-port。
# 浏览器只接收端口号，配置文件路径取自当前 AdGuard Home UCI 配置。
mkdir -p "$(dirname "$helper")"

cat > "$helper" <<'PORT_SCRIPT'
#!/bin/sh

config="$(uci -q get 'adguardhome.@adguardhome[0].config_file')"
config="${config:-/etc/adguardhome/adguardhome.yaml}"
[ -f "$config" ] && [ -r "$config" ] || exit 1

awk '
function scalar(value) {
    sub(/[[:space:]]+#.*/, "", value)
    sub(/^[[:space:]]+/, "", value)
    sub(/[[:space:]]+$/, "", value)

    if (value ~ /^".*"$/ || value ~ /^\047.*\047$/)
        value = substr(value, 2, length(value) - 2)

    return value
}
/^[[:space:]]*(#|$)/ { next }
/^[^[:space:]]/ {
    in_http = ($0 ~ /^http:[[:space:]]*(#.*)?$/)
    child_indent = 0

    if ($0 ~ /^bind_port:/) {
        value = $0
        sub(/^bind_port:/, "", value)
        legacy_port = scalar(value)
    }
    next
}
in_http {
    match($0, /^ +/)
    indent = RLENGTH
    if (!child_indent)
        child_indent = indent
    if (indent != child_indent)
        next

    line = substr($0, indent + 1)
    if (line ~ /^address:/) {
        sub(/^address:/, "", line)
        address = scalar(line)
        has_address = 1
    }
}
END {
    port = legacy_port
    if (has_address) {
        if (address !~ /:[0-9]+$/)
            exit 1
        port = address
        sub(/^.*:/, "", port)
    }

    if (port !~ /^[0-9]+$/ || port + 0 < 1 || port + 0 > 65535)
        exit 1
    print port + 0
}
' "$config"
PORT_SCRIPT

chmod 0755 "$helper"

# Python 只在 GitHub Actions 编译机上运行。
python3 - "$js" "$acl" <<'PYTHON'
import json
import sys
from pathlib import Path

js_path, acl_path = map(Path, sys.argv[1:])
source = js_path.read_text()
acl = json.loads(acl_path.read_text())

helper = "/usr/libexec/adguardhome-web-port"
marker = "// AdGuard Home web button"

if marker not in source:
    anchor = "const rendered = await map.render();"
    if source.count(anchor) != 1:
        sys.exit(
            f"{js_path}: 无法唯一定位 map.render()，"
            "请检查当前 feed 的 AdGuard Home 页面源码"
        )

    old_poll = "poll.add(updateStatus(statusNode), POLL_INTERVAL);"
    if source.count(old_poll) != 1:
        sys.exit(f"{js_path}: 无法唯一定位服务状态轮询")

    widget = r"""
        // AdGuard Home web button
        let webPort = '';
        let webButton;
        let statusText;

        function refreshWebButton() {
            if (!webButton)
                return;

            const sectionId = mainSect.cfgsections()[0];
            const enabled = sectionId != null &&
                enabledOpt.formvalue(sectionId) === '1';
            const available = Boolean(enabled && isRunning && webPort);

            webButton.disabled = !available;
            webButton.style.backgroundColor = available ? '#f0f0f0' : '';
            webButton.style.color = available ? '#647bff' : '';
            webButton.style.borderColor = available ? 'transparent' : '';
        }

        statusOpt.renderWidget = function() {
            statusText = E('output');
            dom.content(statusText, getStatusValue(isRunning));

            webButton = E('button', {
                'type': 'button',
                'class': 'cbi-button',
                'disabled': true,
                'title': '打开 AdGuard Home 管理页面',
                'style': [
                    'display:inline-flex',
                    'align-items:center',
                    'justify-content:center',
                    'box-sizing:border-box',
                    'height:28px',
                    'min-height:0',
                    'padding:0 10px',
                    'line-height:1'
                ].join(';'),
                'click': () => {
                    refreshWebButton();
                    if (webButton.disabled)
                        return;

                    const url = new URL('http://' + window.location.hostname);
                    url.port = webPort;
                    window.open(url.href, '_blank', 'noopener,noreferrer');
                }
            }, '打开 AdGuard Home');

            return E('span', {
                'style': 'display:inline-flex;align-items:center;gap:0.75rem'
            }, [statusText, webButton]);
        };
"""
    poll = r"""
        rendered.addEventListener('change', refreshWebButton);

        fs.exec('/usr/libexec/adguardhome-web-port', []).then(result => {
            const value = (result.stdout || '').trim();
            if (result.code !== 0 || !/^\d+$/.test(value) ||
                Number(value) < 1 || Number(value) > 65535)
                throw new Error('无有效管理端口');

            webPort = value;
            webButton.title = '打开 AdGuard Home，管理端口 ' + webPort;
            refreshWebButton();
        }).catch(error => {
            if (webButton)
                webButton.title = '读取管理端口失败，请检查 AdGuard Home 配置';
            console.error('AdGuard Home:', error);
        });

        poll.add(async () => {
            isRunning = await getStatus();
            if (statusText)
                dom.content(statusText, getStatusValue(isRunning));
            refreshWebButton();
        }, POLL_INTERVAL);
"""
    source = source.replace(anchor, widget + "\n\t\t" + anchor)
    source = source.replace(old_poll, poll)

    # 新的轮询直接更新 renderWidget 创建的元素。
    unused = "const statusNode = map.findElement('data-field', statusOpt.cbid('status_section'));"
    source = source.replace(unused, "")

read_acl = acl["luci-app-adguardhome"]["read"]
read_acl.setdefault("file", {})[helper] = ["exec"]
ubus_file = read_acl.setdefault("ubus", {}).setdefault("file", [])
if "exec" not in ubus_file:
    ubus_file.append("exec")

js_path.write_text(source)
acl_path.write_text(json.dumps(acl, ensure_ascii=False, indent="\t") + "\n")
PYTHON

sh -n "$helper"
echo '已加入 AdGuard Home 状态行按钮、端口读取脚本和 rpcd ACL'
