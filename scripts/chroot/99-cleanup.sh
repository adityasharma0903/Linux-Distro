#!/usr/bin/env bash
# =============================================================================
# 99-cleanup.sh - make the image small, private, and correct
# =============================================================================
#
# Runs last. Three separate jobs:
#   1. shrink   - caches and package lists inflate the ISO by ~1 GB
#   2. sanitize - build logs and shell history leak into every installed copy
#   3. correct  - machine-id must be regenerated per install, not shipped
#
# NOTE: /tmp/build (the payload) is NOT removed here. The orchestrator does it,
# because this script lives inside that directory and bash reads scripts
# incrementally - deleting it mid-execution can break the running shell. See
# the exec trick at the end of build-in-chroot.sh.
# =============================================================================

set -euo pipefail

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${_SELF_DIR}/../lib/common.sh"

load_distro_conf
require_root
assert_chroot

# -----------------------------------------------------------------------------
# 1. apt caches
# -----------------------------------------------------------------------------
# No-ops in M1 since no packages changed, but harmless and correct to run now
# so the behaviour is already proven when M2 starts installing things.
if command -v apt-get >/dev/null 2>&1; then
    log_info "cleaning apt caches"
    apt-get clean
fi
rm -rf /var/lib/apt/lists/*
rm -rf /var/cache/apt/archives/*.deb
log_ok "apt caches cleared"

# -----------------------------------------------------------------------------
# 2. temporary files and crash reports
# -----------------------------------------------------------------------------
log_info "clearing temp directories and crash reports"
# Guarded so a failure to expand can never turn into `rm -rf /`.
find /tmp -mindepth 1 -maxdepth 1 ! -name 'build' -exec rm -rf {} + 2>/dev/null || true
find /var/tmp -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
rm -rf /var/crash/* 2>/dev/null || true

# -----------------------------------------------------------------------------
# 3. logs
# -----------------------------------------------------------------------------
# Truncate rather than delete: some services expect their log file to exist and
# will not recreate it, which produces silent logging failures after install.
log_info "truncating logs"
find /var/log -type f -exec truncate -s 0 {} + 2>/dev/null || true
rm -rf /var/log/journal/* 2>/dev/null || true

# -----------------------------------------------------------------------------
# 4. shell history and caches
# -----------------------------------------------------------------------------
# Anything typed in the chroot would otherwise ship to every user.
log_info "removing shell history and root caches"
rm -f /root/.bash_history /root/.wget-hsts /root/.lesshst 2>/dev/null || true
rm -rf /root/.cache /root/.local/share/recently-used.xbel 2>/dev/null || true

# -----------------------------------------------------------------------------
# 5. machine-id
# -----------------------------------------------------------------------------
# Must exist but be EMPTY. systemd generates a unique ID on first boot when the
# file is empty; if it is missing entirely, some systemd versions fail early,
# and if it is populated, every machine running your distro shares an identity -
# which breaks DHCP leases, systemd journal identification, and more.
log_info "resetting machine-id"
: > /etc/machine-id
if [[ -e /var/lib/dbus/machine-id && ! -L /var/lib/dbus/machine-id ]]; then
    rm -f /var/lib/dbus/machine-id
    ln -s /etc/machine-id /var/lib/dbus/machine-id
fi
log_ok "machine-id reset (empty, regenerates on first boot)"

# -----------------------------------------------------------------------------
# 6. leftover SSH host keys
# -----------------------------------------------------------------------------
# Shipping host keys would give every install identical SSH fingerprints,
# which is a real security problem. Normally absent from desktop images; this
# is defensive.
if compgen -G "/etc/ssh/ssh_host_*" >/dev/null; then
    log_warn "removing SSH host keys (they must be unique per machine)"
    rm -f /etc/ssh/ssh_host_*
fi

# -----------------------------------------------------------------------------
# 7. sanity check
# -----------------------------------------------------------------------------
if [[ -s /etc/machine-id ]]; then
    die "/etc/machine-id is not empty - every install would share an identity"
fi

log_ok "cleanup complete"
log_info "payload removal is handled by the orchestrator"
