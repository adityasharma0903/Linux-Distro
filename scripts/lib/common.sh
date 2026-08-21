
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
#
# -----------------------------------------------------------------------------
# WHY THE OBVIOUS TEST DOES NOT WORK HERE
# -----------------------------------------------------------------------------
# The textbook chroot test compares `/` against PID 1's root directory. It is
# useless in Cubic, because Cubic does not run a plain chroot(2) - it runs the
# terminal inside a NEW PID + MOUNT NAMESPACE. Your shell shares those
# namespaces with PID 1, so PID 1 really is the namespaced bash and its root
# really is the build root. Measured in Cubic 2026.07 on Ubuntu 24.04.4:
#
#                          Cubic chroot                    booted build VM
#   stat /                 2050:1572865                    2050:2
#   stat /proc/1/root/.    2050:1572865   <- IDENTICAL     2050:2
#   /proc/1/comm           bash                            systemd
#   /proc/{self,1}/ns/pid  same namespace                  differ
#   ischroot               exit 1 ("not a chroot")         exit 1
#   systemd-detect-virt -r exit 1 ("not a chroot")         exit 1
#
# `ischroot` and `systemd-detect-virt -r` both implement that same comparison,
# so all three standard detectors report "not a chroot" inside Cubic. None of
# them may be trusted as a negative signal.
#
# -----------------------------------------------------------------------------
# WHAT WE DO INSTEAD: TWO INDEPENDENT GATES
# -----------------------------------------------------------------------------
# Gate 1 - REFUSE on any positive sign of a booted system. Non-overridable.
#          This is the actual safety property; nothing below can bypass it.
# Gate 2 - REQUIRE at least one positive sign that this is a build root.
#          Ambiguity is treated as unsafe, so the guard fails CLOSED.
#
# Measured signals (see docs/chroot-detection.md for the raw reports):
#
#                          Cubic chroot   booted build VM
#   root mount FSROOT      /home/.../     /                  <- discriminator
#                          custom-root
#   /run/systemd/system    absent         EXISTS
#   /run/udev              absent         EXISTS
#   /run/dbus              absent         EXISTS
#   /run/user/<uid>        absent         /run/user/1000
#   entries in /run        2              44
#
# CAREFUL: test /run/systemd/system, never /run/systemd. The parent directory
# EXISTS in the Cubic chroot - Cubic mounts /run/systemd/resolve/stub-resolv.conf
# to provide DNS - so testing the parent would false-positive and refuse a
# legitimate build.
#
# FSROOT is deliberately NOT used to refuse, only to permit. On a btrfs root
# a booted system reports FSROOT=/@, which would read as "chroot". Gate 1 is
# what protects the host, and it does not consult FSROOT at all.
# -----------------------------------------------------------------------------

# Where the root mount is rooted inside its own filesystem: field 4 of the
# mountinfo line whose mount point (field 5) is "/". Prints nothing when /proc
# is unavailable, which callers must treat as "unknown", not as "/".
_root_fsroot() {
    awk '$5 == "/" { print $4; exit }' /proc/self/mountinfo 2>/dev/null || true
}

assert_chroot() {
    local -a host_signals=()
    local -a evidence=()
    local pid1_comm fsroot root_id init_id s

    # PID 1's name. Unreadable (no /proc, or denied) means UNKNOWN - never
    # treat that as either a refusal or as evidence.
    pid1_comm="$(cat /proc/1/comm 2>/dev/null || true)"

    # =========================================================================
    # GATE 1 - is this a booted system? Any single hit refuses.
    # =========================================================================

    # systemctl itself uses this path to decide whether systemd is the running
    # init. Its presence means a real boot has happened here.
    if [[ -d /run/systemd/system ]]; then
        host_signals+=("/run/systemd/system exists (systemd is the running init)")
    fi

    # udev and the system message bus only appear once userspace has booted.
    if [[ -e /run/udev ]]; then
        host_signals+=("/run/udev exists (device manager is running)")
    fi
    if [[ -e /run/dbus ]]; then
        host_signals+=("/run/dbus exists (system message bus is running)")
    fi

    # A logged-in user session.
    if compgen -G "/run/user/[0-9]*" >/dev/null 2>&1; then
        host_signals+=("/run/user/<uid> exists (a user session is logged in)")
    fi

    # A real init as PID 1 - but ONLY if we also share its root directory.
    #
    # The qualifier matters. In a plain `chroot` with the host's /proc bind
    # mounted, /proc/1/comm reads the HOST's systemd even though we are safely
    # inside a chroot. Refusing on the name alone would reject every
    # debootstrap-style chroot. Requiring that PID 1's root is the same object
    # as our own root means: a real init is running AND we are living in its
    # filesystem. That is the host, and only the host.
    case "$pid1_comm" in
        systemd|init|upstart)
            root_id="$(stat -c '%d:%i' / 2>/dev/null || true)"
            init_id="$(stat -c '%d:%i' /proc/1/root/. 2>/dev/null || true)"
            if [[ -n "$root_id" && -n "$init_id" && "$root_id" == "$init_id" ]]; then
                host_signals+=("PID 1 is '${pid1_comm}' and shares our root directory")
            fi
            ;;
    esac

    if (( ${#host_signals[@]} > 0 )); then
        log_error "this looks like a BOOTED SYSTEM, not a build root."
        for s in "${host_signals[@]}"; do
            log_error "  signal: ${s}"
        done
        log_error "these scripts rewrite /etc, purge packages and truncate logs."
        log_error "running here would damage this machine's own filesystem."
        die "Refusing to continue. Run this inside the Cubic chroot terminal."
    fi

    # =========================================================================
    # GATE 2 - can we positively confirm a build root? No evidence = refuse.
    # =========================================================================

    # Primary discriminator. Proven to separate the two environments.
    fsroot="$(_root_fsroot)"
    if [[ -n "$fsroot" && "$fsroot" != "/" ]]; then
        evidence+=("/ is mounted from '${fsroot}' inside its filesystem")
    fi

    # PID 1 is a shell rather than an init - true in Cubic's namespace, and in
    # containers generally.
    if [[ -n "$pid1_comm" ]]; then
        case "$pid1_comm" in
            systemd|init|upstart) : ;;
            *) evidence+=("PID 1 is '${pid1_comm}', not an init system") ;;
        esac
    fi

    # The classic test, kept because it is still correct for a plain `chroot`
    # with the host's /proc mounted, where PID 1 is genuinely outside. This time
    # the code matches the comment: a match contributes no evidence, it does
    # NOT refuse. Treating a match as proof of a booted system is the bug that
    # broke the first version of this function.
    root_id="$(stat -c '%d:%i' / 2>/dev/null || true)"
    init_id="$(stat -c '%d:%i' /proc/1/root/. 2>/dev/null || true)"
    if [[ -n "$root_id" && -n "$init_id" && "$root_id" != "$init_id" ]]; then
        evidence+=("/ differs from PID 1's root directory")
    fi

    # Debian's standard marker for "this filesystem is a chroot". Safe to honour
    # because Gate 1 has already run and cannot be overridden from here - on a
    # booted host this file changes nothing.
    if [[ -f /etc/debian_chroot ]]; then
        evidence+=("/etc/debian_chroot is present")
    fi

    if command -v ischroot >/dev/null 2>&1 && ischroot 2>/dev/null; then
        evidence+=("ischroot reports a chroot")
    fi

    if (( ${#evidence[@]} == 0 )); then
        log_error "cannot confirm this is a build root."
        log_error "no booted-system signals were found either, so the answer is"
        log_error "ambiguous - and ambiguity here is treated as unsafe."
        log_error "if this really is a chroot, give the guard something to read:"
        log_error "  mount -t proc proc /proc          # then retry"
        log_error "  echo build-root > /etc/debian_chroot"
        die "Refusing to continue without positive evidence."
    fi

    log_ok "confirmed build root, not a booted system"
    for s in "${evidence[@]}"; do
        log_info "  evidence: ${s}"
    done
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

