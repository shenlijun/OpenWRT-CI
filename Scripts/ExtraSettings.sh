#!/bin/bash

# Modify default theme
sed -i 's/bootstrap/argon/' feeds/luci/modules/luci-base/root/etc/config/luci
sed -i 's/bootstrap/argon/' feeds/luci/collections/luci/Makefile
sed -i 's/bootstrap/argon/' feeds/luci/collections/luci-light/Makefile

##Openwrt-Passwall
#rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}
#if [ -d "package/passwall-packages" ]; then
#  git -C package/passwall-packages pull
#else
#  git clone https://github.com/Openwrt-Passwall/openwrt-passwall-packages package/passwall-packages
#fi

#rm -rf feeds/luci/applications/luci-app-passwall
#if [ -d "package/passwall-luci" ]; then
#  git -C package/passwall-luci pull
#else
#  git clone https://github.com/Openwrt-Passwall/openwrt-passwall package/passwall-luci
#fi
##End of Openwrt-Passwall

##golang
sudo snap install --classic go
#rm -rf feeds/packages/lang/golang
#git clone https://github.com/kenzok8/golang -b 1.27 feeds/packages/lang/golang
## End of golang

##dae/honk
rm -rf feeds/luci/applications/luci-app-dae
rm -rf feeds/luci/applications/luci-app-honk
rm -rf feeds/packages/net/dae
rm -rf feeds/packages/net/honk
if [ -d "package/dae-packages" ]; then
  git -C package/dae-packages pull
  git -C package/dae-packages/dae/src pull
  git -C package/dae-packages/honk/src pull
else
  git clone https://github.com/daeuniverse/openwrt-packages package/dae-packages
  git clone --recurse-submodules https://github.com/daeuniverse/dae package/dae-packages/dae/src
  git clone --recurse-submodules https://github.com/daeuniverse/honk package/dae-packages/honk/src
fi
# Prepare host Rust from the checked-out honk source requirements.
# Isolate strict error handling and upstream pins from the rest of this script.
(
  set -euo pipefail
  src="$(realpath package/dae-packages/honk/src)"
  # The pinned bpf-linker checksum describes the x86_64 Linux host asset.
  [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 ]] || {
    echo 'This script requires an x86_64 Linux build host' >&2; exit 1;
  }
  # Install every Rust userspace target declared by the OpenWrt honk recipe.
  # Several OpenWrt CPU variants can share the same Rust target.
  target_text="$(python3 - package/dae-packages/honk/build.sh <<'PY_TARGETS'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text()
section = re.search(r'case[^\n]*HONK_ARCH_PACKAGES[^\n]*\bin\s*\n(.*?)\besac\b', text, re.S)
if section is None:
    sys.exit("Cannot locate the honk architecture mapping in build.sh")
targets = sorted(set(re.findall(r"\btarget\s*=\s*[\"']?([A-Za-z0-9_]+(?:-[A-Za-z0-9_.]+){2,})", section.group(1))))
if not targets:
    sys.exit("No literal Rust targets found; review the upstream honk architecture mapping")
print("\n".join(targets))
PY_TARGETS
  )"
  mapfile -t targets <<< "$target_text"
  printf 'Preparing honk Rust target: %s\n' "${targets[@]}"
  # Must run as the same ordinary user that runs OpenWrt make.
  export CARGO_HOME="${CARGO_HOME:-$HOME/.cargo}"
  export RUSTUP_HOME="${RUSTUP_HOME:-$HOME/.rustup}"
  export PATH="$CARGO_HOME/bin:$PATH"
  if ! command -v rustup >/dev/null 2>&1; then
    installer="$(mktemp)"
    curl --proto '=https' --tlsv1.2 -fLsS --retry 3 https://sh.rustup.rs -o "$installer"
    sh "$installer" -y --profile minimal --default-toolchain none --no-modify-path
    rm -f "$installer"
  fi
  stable="$(python3 -c 'import sys,tomllib;print(tomllib.load(open(sys.argv[1],"rb"))["toolchain"]["channel"])' "$src/rust-toolchain.toml")"
  nightly="$(python3 -c 'import sys,tomllib;print(tomllib.load(open(sys.argv[1],"rb"))["toolchain"]["channel"])' "$src/crates/honk-ebpf/rust-toolchain.toml")"
  rustup toolchain install "$stable" --profile minimal --component rustfmt,clippy
  rustup target add --toolchain "$stable" "${targets[@]}"
  rustup toolchain install "$nightly" --profile minimal --component rust-src,llvm-tools
  # Same trusted pins file and same host binary as the upstream package workflow.
  source "$src/.github/ci/pins.env"
  bin_dir="$CARGO_HOME/bin"
  linker="$bin_dir/bpf-linker"
  stamp="$bin_dir/.honk-bpf-linker.sha256"
  pin="$BPF_LINKER_VERSION $BPF_LINKER_SHA256"
  current=''
  if [[ -x "$linker" && -f "$stamp" ]]; then
    digest="$(sha256sum < "$linker")"
    current="$pin ${digest%% *}"
  fi
  if [[ -z "$current" || "$(< "$stamp")" != "$current" ]]; then
    mkdir -p "$bin_dir"
    stage="$(mktemp -d "$bin_dir/.honk-linker.XXXXXX")"
    trap 'rm -rf -- "$stage"' EXIT
    archive="$stage/linker.tar.zst"
    curl -fLsS --retry 3 -o "$archive" \
      "https://github.com/aya-rs/bpf-linker/releases/download/v${BPF_LINKER_VERSION}/bpf-linker-x86_64-unknown-linux-musl.tar.zst"
    printf '%s  %s\n' "$BPF_LINKER_SHA256" "$archive" | sha256sum -c -
    tar --zstd -xf "$archive" -C "$stage"
    [[ -f "$stage/bpf-linker" && -x "$stage/bpf-linker" ]]
    "$stage/bpf-linker" --version
    digest="$(sha256sum < "$stage/bpf-linker")"
    printf '%s %s\n' "$pin" "${digest%% *}" > "$stage/stamp"
    mv -fT "$stage/bpf-linker" "$linker"
    mv -fT "$stage/stamp" "$stamp"
    rm -rf -- "$stage"
    trap - EXIT
  fi
  printf 'Using honk-pinned bpf-linker v%s (%s)\n' "$BPF_LINKER_VERSION" "$linker"
  (cd "$src"; cargo --version; rustc --version; bpf-linker --version)
  rustup target list --installed --toolchain "$stable"
  # Resolve the source pins to the same names rustup lists on this host.
  resolve_toolchain() {
    local active
    active="$(RUSTUP_TOOLCHAIN="$1" rustup show active-toolchain)" || return 1
    printf '%s\n' "${active%% *}"
  }
  keep_userspace="$(resolve_toolchain "$stable")"
  keep_ebpf="$(resolve_toolchain "$nightly")"
  installed="$(rustup toolchain list)"
  toolchain_names="$(awk 'NF {print $1}' <<< "$installed")"
  for required in "$keep_userspace" "$keep_ebpf"; do
    if [[ -z "$required" ]] || ! grep -Fxq -- "$required" <<< "$toolchain_names"; then
      echo "Cannot verify required Rust toolchain: $required" >&2
      exit 1
    fi
  done

  rustup default "$keep_userspace"
  while IFS= read -r toolchain; do
    case "$toolchain" in
      "$keep_userspace"|"$keep_ebpf") continue ;;
    esac
    printf 'Removing unused Rust toolchain: %s\n' "$toolchain"
    rustup toolchain uninstall "$toolchain"
  done <<< "$toolchain_names"
  rustup toolchain list
  # GitHub Actions starts a new shell for every step.
  if [[ -n "${GITHUB_ENV:-}" && -n "${GITHUB_PATH:-}" ]]; then
    printf 'CARGO_HOME=%s\nRUSTUP_HOME=%s\n' "$CARGO_HOME" "$RUSTUP_HOME" >> "$GITHUB_ENV"
    printf '%s\n' "$CARGO_HOME/bin" >> "$GITHUB_PATH"
  fi
)
honk_rust_status=$?
if [ "$honk_rust_status" -ne 0 ]; then
  echo "honk Rust environment preparation failed" >&2
  exit "$honk_rust_status"
fi

##End of dae/honk

##Add x550 2.5G
if [ -d "package/openwrt-x550-nbase-t" ]; then
  git -C package/openwrt-x550-nbase-t pull
else
  git clone https://github.com/shenlijun/openwrt-x550-nbase-t package/openwrt-x550-nbase-t
fi

##packages from the master branch
#wget https://github.com/immortalwrt/packages/archive/refs/heads/master.tar.gz

#Rust
#tar -xzf master.tar.gz -C feeds/packages/lang/ --strip=2 "packages-master/lang/rust"
#sed -i 's/ci-llvm=true/ci-llvm=false/g' feeds/packages/lang/rust/Makefile

#Xray
#tar -xzf master.tar.gz -C feeds/packages/net/ --strip=2 "packages-master/net/xray-core"
#rm -rf ./feeds/packages/lang/golang
#tar -xzf master.tar.gz -C feeds/packages/lang/ --strip=2 "packages-master/lang/golang"
#sed -i 's/^PKG_VERSION.*/PKG_VERSION:=26.3.27/' feeds/packages/net/xray-core/Makefile
#sed -i 's/^PKG_HASH.*/PKG_HASH:=992a4997e6bb846d11469435d687f99ef812fcde1e0a009bb8e95189ea20331d/' feeds/packages/net/xray-core/Makefile

#OpenVPN
#rm -rf ./feeds/packages/net/openvpn
#tar -xzf master.tar.gz -C feeds/packages/net/ --strip=2 "packages-master/net/openvpn"

#rm master.tar.gz
##End of packages from the master branch
