#!/usr/bin/env bash
# Helper for the DMS Proton Pass launcher plugin.
#   ppass.sh list                         -> JSON list of logins (no secrets); exit 3 if session locked
#   ppass.sh check                        -> exit 0 if the session works, 3 if locked (prints nothing)
#   ppass.sh copy SHARE_ID ITEM_ID FIELD  -> copy user|password|totp (asks for lock code if locked)
#   ppass.sh unlock                       -> ask for lock code and unlock the session
#   ppass.sh lock                         -> lock the session now
set -euo pipefail

CLEAR_AFTER="${PPASS_CLEAR_AFTER:-45}"
[[ "$CLEAR_AFTER" =~ ^[0-9]+$ ]] && (( CLEAR_AFTER >= 1 && CLEAR_AFTER <= 3600 )) || CLEAR_AFTER=45
EXIT_LOCKED=3

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# Translate a term using translations/<locale>.json (same files DMS uses), English fallback.
# Usage: t "Term with %1" ARG...
t() {
    local term=$1 out loc f
    shift
    out=$term
    loc=${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}
    loc=${loc%%.*}
    for f in "$HERE/translations/$loc.json" "$HERE/translations/${loc%%_*}.json"; do
        if [[ -n "$loc" && -r "$f" ]]; then
            out=$(jq -r --arg k "$term" '.[$k][$k] // empty' "$f" 2>/dev/null) || out=""
            [[ -n "$out" ]] && break
        fi
    done
    [[ -n "$out" ]] || out=$term
    local i=1 a
    local pat
    for a in "$@"; do pat="%$i"; out=${out//"$pat"/"$a"}; i=$((i + 1)); done
    printf '%s' "$out"
}

die() { printf '%s\n' "$*" >&2; exit 1; }

command -v pass-cli >/dev/null || die "pass-cli not found"

# Whole words only: "clock" or "block" in another error is not a lock.
is_lock_error() { grep -qiwE 'locked|lock|unlock' <<<"$1"; }

# Ask for the lock code in a DMS prompt and feed it to `pass-cli session unlock`
# through a pseudo-terminal (pass-cli reads the code from the tty, not stdin).
unlock() {
    local code out
    code=$(dms dmenu --prompt-only --password --disable-history \
        -p "Proton Pass" --icon lock --placeholder "$(t "Session lock code")") || die "$(t "Unlock cancelled")"
    [[ -n "$code" ]] || die "$(t "Unlock cancelled")"
    if ! out=$( { sleep 1; printf '%s\n' "$code"; } |
            script -qec "pass-cli session unlock" /dev/null 2>&1 ); then
        unset code
        die "$(t "Unlock failed: %1" "$(tr -d '\r' <<<"$out" | grep -v -i 'enter lock code' | tail -n 3)")"
    fi
    unset code
}

# Run pass-cli; on a lock error either prompt for the code and retry once,
# or (PPASS_NO_PROMPT=1) exit with EXIT_LOCKED.
pp() {
    local errf out err
    errf=$(mktemp)
    if out=$(pass-cli "$@" 2>"$errf"); then
        rm -f "$errf"
        printf '%s' "$out"
        return 0
    fi
    err=$(<"$errf")
    rm -f "$errf"
    if is_lock_error "$err"; then
        if [[ "${PPASS_NO_PROMPT:-0}" == 1 ]]; then
            printf 'LOCKED: %s\n' "$err" >&2
            exit "$EXIT_LOCKED"
        fi
        unlock
        pass-cli "$@"
        return
    fi
    printf '%s\n' "$err" >&2
    return 1
}

list() {
    local vaults rc=0
    vaults=$(PPASS_NO_PROMPT=1 pp vault list --output json) || rc=$?
    [[ $rc -eq $EXIT_LOCKED ]] && exit "$EXIT_LOCKED"
    [[ $rc -eq 0 ]] || die "$(t "pass-cli: not logged in? Run: pass-cli login")"
    jq -r '.vaults[] | [.share_id, .name] | @tsv' <<<"$vaults" |
        while IFS=$'\t' read -r share vname; do
            # --show-secrets is required: without it pass-cli returns only ids,
            # titles and dates (no username, websites or TOTP flag). Passwords
            # exist only inside the jq filters below and never reach stdout.
            PPASS_NO_PROMPT=1 pp item list --share-id="$share" --filter-type login \
                --filter-state active --output json --show-secrets |
                jq -c --arg vault "$vname" '
                    .items[] | (.content.content.Login // {}) as $l | {
                        share: .share_id,
                        id: .id,
                        title: .content.title,
                        vault: $vault,
                        user: (if ($l.username // "") != "" then $l.username else ($l.email // "") end),
                        hasTotp: (($l.totp_uri // "") != ""),
                        hasNote: ((.content.note // "") != ""),
                        lastUse: (.last_use_time // ""),
                        urls: [($l.urls // [])[] | sub("^[a-z]+://"; "") | sub("/.*$"; "")],
                        _pw: ($l.password // "")
                    }'
        done | jq -s '
            # Merge duplicates (same title, user, vault AND identical password),
            # e.g. left over from an import, keeping the richest item. Comparing
            # passwords ensures an item with a different password is never hidden.
            # The password is deleted here and never leaves this filter.
            group_by([.title, .user, .vault, ._pw])
            | map(max_by([.hasTotp, (.urls | length), .hasNote, .lastUse]))
            | map(del(._pw, .hasNote, .lastUse))
            | sort_by(.title | ascii_downcase)'
}

# One authenticated API call that returns no item data: `pass-cli info` does
# not reach the API state and keeps working while the session is locked.
check() {
    PPASS_NO_PROMPT=1 pp vault list --output json >/dev/null
}

copy() {
    local share=$1 id=$2 field=$3 value
    case "$field" in
        user)
            value=$(pp item view --share-id="$share" --item-id="$id" --output json |
                jq -r '.item.content.content.Login as $l
                       | if ($l.username // "") != "" then $l.username else ($l.email // "") end') ;;
        password)
            value=$(pp item view --share-id="$share" --item-id="$id" --output json |
                jq -r '.item.content.content.Login.password // ""') ;;
        totp)
            # Only a code of 6-8 digits is taken: never an otpauth:// address,
            # which would carry the 2FA secret itself.
            value=$(pp item totp --share-id="$share" --item-id="$id" --output json |
                jq -r '[.. | strings | select(test("^[0-9]{6,8}$"))] | first // ""') ;;
        *) die "unknown field: $field" ;;
    esac
    [[ -n "$value" ]] || die "$(t "Field is empty: %1" "$field")"

    if [[ "$field" == user ]]; then
        printf '%s' "$value" | wl-copy
        return
    fi

    printf '%s' "$value" | wl-copy --sensitive
    local hash
    hash=$(printf '%s' "$value" | sha256sum | cut -d' ' -f1)
    unset value
    # Clear the clipboard later, but only if it still holds the secret. The
    # hash goes through stdin: command lines are readable by every user.
    printf '%s\n' "$hash" | setsid -f bash -c '
        read -r want
        sleep "$1"
        cur=$(wl-paste -n 2>/dev/null | sha256sum | cut -d" " -f1)
        [[ "$cur" == "$want" ]] && wl-copy --clear
    ' _ "$CLEAR_AFTER" >/dev/null 2>&1
}

case "${1:-}" in
    list) list ;;
    check) check ;;
    copy) [[ $# -eq 4 ]] || die "usage: $0 copy SHARE_ID ITEM_ID FIELD"; copy "$2" "$3" "$4" ;;
    unlock) unlock ;;
    lock) pass-cli session lock ;;
    *) die "usage: $0 list | check | copy SHARE_ID ITEM_ID FIELD | unlock | lock" ;;
esac
