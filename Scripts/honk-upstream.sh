#!/usr/bin/env bash
set -euo pipefail
umask 077
export LC_ALL=C GH_HOST=github.com GH_PROMPT_DISABLED=1 GIT_TERMINAL_PROMPT=0
state="$HOME/.local/state/honk-upstream"
mkdir -p "$state"
cd "$state"
exec 9>lock
flock -w 150 9 || exit 1
log() { printf '[%s] %s\n' "$(date -Is)" "$*"; }
trap 'rm -f snapshot added pending.tmp' EXIT
trap 'log "ERROR at line $LINENO" >&2' ERR
filter_tags() {
    awk 'tolower($0) !~ /(^|[._+\/-])debug([._+\/-]|$)/'
}
dispatch() {
    [[ -f pending ]] || return 0
    local due
    read -r due < pending
    # Recheck snapshots queued before debug filtering was introduced.
    tail -n +2 pending | filter_tags > snapshot
    comm -13 tags snapshot > added
    if [[ ! -s added ]]; then
        rm pending
        log "Skipped pending event without new non-debug tags"
        return 0
    fi
    if (( $(date +%s) < due )); then return 0; fi
    timeout 60 gh api --method POST repos/shenlijun/OpenWRT-CI/dispatches \
        -f event_type=honk-upstream-update
    mv snapshot tags
    rm pending
    log "Dispatch accepted"
}
case "${1:-check}" in
    send) dispatch; exit 0 ;;
    check) dispatch; if [[ -f pending ]]; then exit 0; fi ;;
    *) echo "Usage: $0 [check|send]" >&2; exit 2 ;;
esac
delay=${DELAY_SECONDS:-0}
[[ $delay =~ ^[0-9]{1,8}$ ]] || exit 2
timeout 90 git ls-remote --tags --refs --exit-code https://github.com/daeuniverse/honk.git |
    awk '$2 ~ /^refs\/tags\// {print substr($2,11)}' | filter_tags | sort -u > snapshot
[[ -s snapshot ]] || { log "Empty tag list" >&2; exit 1; }
if [[ ! -f tags ]]; then
    mv snapshot tags
    log "Initialized $(wc -l < tags) tags, no dispatch"
    exit 0
fi
comm -13 tags snapshot > added
if [[ ! -s added ]]; then
    mv snapshot tags
    log "No new tags"
    exit 0
fi
log "New tags: $(paste -sd, added)"
{ echo $(( $(date +%s) + 10#$delay )); cat snapshot; } > pending.tmp
mv pending.tmp pending
dispatch
