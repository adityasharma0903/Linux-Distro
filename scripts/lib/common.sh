#!/usr/bin/env bash
# =============================================================================
# lib/common.sh - shared helpers for all build scripts
# =============================================================================
#
# This is a LIBRARY. Source it, never execute it:
#     source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
#
# Deliberately does NOT call `set -e`. A `set` inside a sourced file changes the
# CALLER's shell options, which makes behaviour depend on include order - a
# genuinely confusing class of bug. Each executable script sets its own options.
# =============================================================================

# --- refuse direct execution -------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "common.sh is a library and must be sourced, not run." >&2
    exit 1
fi

# --- locate the repo root from THIS file's position ---------------------------
# common.sh lives at <repo>/scripts/lib/common.sh, so the repo root is two
# levels up. Deriving it here means callers only need to find common.sh, and
# nothing breaks if scripts are invoked from an unexpected working directory.
_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${_COMMON_DIR}/../.." && pwd)"
export REPO_ROOT

# =============================================================================
# LOGGING
# =============================================================================
# Colour only when stderr is a real terminal, so piping to a file or `tee`
# does not fill it with escape sequences.
if [[ -t 2 ]]; then
    _C_RESET=$'\e[0m'
    _C_RED=$'\e[1;31m'
    _C_YELLOW=$'\e[1;33m'
    _C_GREEN=$'\e[1;32m'
    _C_BLUE=$'\e[1;34m'
    _C_DIM=$'\e[2m'
else
    _C_RESET='' _C_RED='' _C_YELLOW='' _C_GREEN='' _C_BLUE='' _C_DIM=''
fi

_ts() { date '+%H:%M:%S'; }

log_step() { printf '\n%s=== %s ===%s\n' "$_C_BLUE" "$*" "$_C_RESET"; }
log_info() { printf '%s[%s]%s %s\n' "$_C_DIM" "$(_ts)" "$_C_RESET" "$*"; }
log_ok()   { printf '%s[%s] OK%s %s\n' "$_C_GREEN" "$(_ts)" "$_C_RESET" "$*"; }
log_warn() { printf '%s[%s] WARN%s %s\n' "$_C_YELLOW" "$(_ts)" "$_C_RESET" "$*"; }
log_error() { printf '%s[%s] ERROR%s %s\n' "$_C_RED" "$(_ts)" "$_C_RESET" "$*" >&2; }

# Print an error and stop the build. Use for conditions that must not be
# worked around - a half-built image is worse than no image.
die() { log_error "$*"; exit 1; }

# =============================================================================
# GUARDS
# =============================================================================

require_root() {
    [[ ${EUID} -eq 0 ]] || die "must run as root (inside the Cubic chroot you already are)"
}

# Refuse to run on a live, booted system.
#
# This is the most important safety check in the project. These scripts purge
# packages, rewrite /etc/os-release, and truncate logs. Running them in the
# wrong terminal window would damage your working build VM, and it is genuinely
# easy to do - the chroot prompt looks almost identical.
assert_chroot() {
    if [[ -d /run/systemd/system ]]; then
        log_error "/run/systemd/system exists, which means systemd is running here."
        log_error "This appears to be a BOOTED SYSTEM, not a chroot."
        die "Refusing to continue. Run this inside the Cubic chroot terminal."
    fi

    # Secondary signal: in a chroot, / differs from PID 1's root directory.
    # Advisory only - /proc may not be mounted, which makes this inconclusive
    # rather than negative, so we must not treat silence as failure.
    local root_id init_id
    root_id="$(stat -c '%d:%i' / 2>/dev/null || true)"
    init_id="$(stat -c '%d:%i' /proc/1/root/. 2>/dev/null || true)"
    if [[ -n "$root_id" && -n "$init_id" && "$root_id" == "$init_id" ]]; then
        log_error "/ and PID 1's root are the same filesystem object."
        die "Refusing to continue - this is almost certainly not a chroot."
    fi
}

require_cmd() {
    local missing=""
    local c
    for c in "$@"; do
        command -v "$c" >/dev/null 2>&1 || missing="${missing} ${c}"
    done
    [[ -z "$missing" ]] || die "required command(s) not found:${missing}"
}

# =============================================================================
# CONFIGURATION
# =============================================================================

# Load distro.conf, validate that required values are present, and compute
# derived values. Called by every script so each stage can also be run
# standalone while debugging.
load_distro_conf() {
    local conf="${REPO_ROOT}/scripts/distro.conf"
    [[ -r "$conf" ]] || die "cannot read ${conf}"

    # shellcheck source=/dev/null
    source "$conf"

    local missing="" v
    for v in DISTRO_NAME DISTRO_VERSION DISTRO_CODENAME DISTRO_URL \
             UBUNTU_BASE_VERSION UBUNTU_BASE_CODENAME; do
        [[ -n "${!v:-}" ]] || missing="${missing} ${v}"
    done
    [[ -z "$missing" ]] || die "distro.conf is missing required value(s):${missing}"

    # Derive a machine-safe identifier: lowercase, only a-z 0-9 and hyphen.
    # This becomes ID= in os-release, so it must be a clean token - scripts and
    # package tooling parse it.
    DISTRO_ID="$(printf '%s' "$DISTRO_NAME" \
        | tr '[:upper:]' '[:lower:]' \
        | tr -cd 'a-z0-9-')"
    [[ -n "$DISTRO_ID" ]] || die "DISTRO_NAME='${DISTRO_NAME}' produced an empty DISTRO_ID"

    export DISTRO_NAME DISTRO_VERSION DISTRO_CODENAME DISTRO_ID
    export DISTRO_URL UBUNTU_BASE_CODENAME
}

# Loud, repeated warning while the name is a placeholder. Cheap insurance
# against a provisional build being mistaken for a releasable one.
warn_if_provisional() {
    if [[ "${DISTRO_NAME_PROVISIONAL:-yes}" == "yes" ]]; then
        log_warn "-------------------------------------------------------------"
        log_warn "DISTRO NAME '${DISTRO_NAME}' IS PROVISIONAL - DO NOT PUBLISH"
        log_warn "Replace it in scripts/distro.conf before Milestone 3."
        log_warn "-------------------------------------------------------------"
    fi
}
