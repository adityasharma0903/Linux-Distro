#!/usr/bin/env bash
# =============================================================================
# 00-preflight.sh - validate the environment. Changes nothing.
# =============================================================================
#
# This stage is deliberately READ-ONLY. Its whole job is to fail loudly before
# any modification happens, because a build that dies halfway through leaves an
# image in a state that is hard to reason about.
# =============================================================================

set -euo pipefail

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${_SELF_DIR}/../lib/common.sh"

load_distro_conf

log_info "checking we are root"
require_root

log_info "checking we are in a chroot and not on your live build VM"
assert_chroot

log_info "checking required commands exist"
require_cmd sed grep tr date stat find

# --- confirm the base is what distro.conf was written against ----------------
# Catches pointing Cubic at the wrong ISO, which otherwise surfaces much later
# as mysterious package or repo failures.
if [[ -r /usr/lib/os-release ]]; then
    base_id="$(grep -oP '^ID=\K.*' /usr/lib/os-release | tr -d '"' || true)"
    base_ver="$(grep -oP '^VERSION_ID=\K.*' /usr/lib/os-release | tr -d '"' || true)"
    base_code="$(grep -oP '^UBUNTU_CODENAME=\K.*' /usr/lib/os-release | tr -d '"' || true)"

    log_info "base image reports: ID=${base_id:-?} VERSION_ID=${base_ver:-?} CODENAME=${base_code:-?}"

    if [[ "$base_id" == "${DISTRO_ID}" ]]; then
        log_warn "this image has ALREADY been branded as ${DISTRO_NAME}."
        log_warn "re-running on a previously customized image is supported but"
        log_warn "not reproducible - prefer starting from a clean Ubuntu ISO."
    elif [[ -n "$base_id" && "$base_id" != "ubuntu" ]]; then
        log_warn "expected an Ubuntu base but found ID='${base_id}'"
    fi

    if [[ -n "$base_ver" && "$base_ver" != "${UBUNTU_BASE_VERSION}" ]]; then
        log_warn "base is Ubuntu ${base_ver} but distro.conf expects ${UBUNTU_BASE_VERSION}"
        log_warn "this is allowed, but package names and defaults may differ"
    fi

    if [[ -n "$base_code" && "$base_code" != "${UBUNTU_BASE_CODENAME}" ]]; then
        log_warn "base codename '${base_code}' != expected '${UBUNTU_BASE_CODENAME}'"
    fi
else
    log_warn "/usr/lib/os-release not readable - cannot verify the base image"
fi

# --- network check (advisory for M1, required from M2) -----------------------
# M1 changes no packages, so a missing network is not fatal yet.
if getent hosts archive.ubuntu.com >/dev/null 2>&1; then
    log_ok "DNS resolves archive.ubuntu.com"
else
    log_warn "cannot resolve archive.ubuntu.com - no network in the chroot?"
    log_warn "harmless for Milestone 1, but Milestone 2 needs apt to work"
fi

# --- writability -------------------------------------------------------------
for d in /etc /usr/lib /usr/share; do
    [[ -w "$d" ]] || die "${d} is not writable - is this really the chroot?"
done
log_ok "target directories are writable"

warn_if_provisional
log_ok "preflight passed - no changes were made"
