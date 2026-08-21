#!/usr/bin/env bash
# =============================================================================
# 40-branding.sh - TEXT identity only (Milestone 1 scope)
# =============================================================================
#
# In scope: os-release, lsb-release, /etc/issue, motd, and a build-info record.
# NOT in scope for M1: wallpapers, Plymouth boot splash, GRUB theme, login
# screen, icons. Those are Milestone 3, once the name is final - artwork with a
# provisional name baked in is work you would throw away.
#
# LEGAL: Canonical's IP policy requires removing Ubuntu trademarks from a
# redistributed modified image. Rewriting these files is the text half of that
# obligation. The graphical half (logos, Plymouth) comes in M3.
# See https://ubuntu.com/legal/intellectual-property-policy
#
# Every value here comes from distro.conf. Do not hardcode the distro name.
# =============================================================================

set -euo pipefail

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/common.sh
source "${_SELF_DIR}/../lib/common.sh"

load_distro_conf
require_root
assert_chroot

BUILD_DATE="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

# Record which commit produced this image. With a git payload this is detected
# automatically; with a tarball payload there is no .git, so it can be supplied
# explicitly:   PAYLOAD_COMMIT=abc1234 bash build-in-chroot.sh
BUILD_COMMIT="${PAYLOAD_COMMIT:-}"
if [[ -z "$BUILD_COMMIT" ]]; then
    if command -v git >/dev/null 2>&1 && \
       git -C "$REPO_ROOT" rev-parse --short HEAD >/dev/null 2>&1; then
        BUILD_COMMIT="$(git -C "$REPO_ROOT" rev-parse --short HEAD)"
    else
        BUILD_COMMIT="unknown"
    fi
fi
log_info "build commit: ${BUILD_COMMIT}"

# -----------------------------------------------------------------------------
# os-release
# -----------------------------------------------------------------------------
# On Ubuntu, /etc/os-release is a SYMLINK to ../usr/lib/os-release. Write the
# real file at /usr/lib and leave the symlink intact - clobbering the symlink
# with a regular file causes subtle disagreements between tools that read one
# path or the other.
#
# UBUNTU_CODENAME is preserved on purpose: add-apt-repository and PPA tooling
# read it to pick the upstream suite. Dropping it breaks PPAs confusingly.
log_info "writing /usr/lib/os-release"
cat > /usr/lib/os-release <<EOF
PRETTY_NAME="${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME})"
NAME="${DISTRO_NAME}"
VERSION_ID="${DISTRO_VERSION}"
VERSION="${DISTRO_VERSION} (${DISTRO_CODENAME})"
VERSION_CODENAME=${DISTRO_CODENAME}
ID=${DISTRO_ID}
ID_LIKE="ubuntu debian"
HOME_URL="${DISTRO_URL}"
SUPPORT_URL="${DISTRO_SUPPORT_URL:-$DISTRO_URL}"
BUG_REPORT_URL="${DISTRO_BUG_URL:-$DISTRO_URL}"
PRIVACY_POLICY_URL="${DISTRO_URL}"
UBUNTU_CODENAME=${UBUNTU_BASE_CODENAME}
LOGO=${DISTRO_ID}-logo
EOF

if [[ ! -L /etc/os-release ]]; then
    log_warn "/etc/os-release was not a symlink - restoring the Ubuntu layout"
    rm -f /etc/os-release
    ln -s ../usr/lib/os-release /etc/os-release
fi

# -----------------------------------------------------------------------------
# lsb-release
# -----------------------------------------------------------------------------
# Older scripts and some installers still read this instead of os-release.
log_info "writing /etc/lsb-release"
cat > /etc/lsb-release <<EOF
DISTRIB_ID=${DISTRO_NAME}
DISTRIB_RELEASE=${DISTRO_VERSION}
DISTRIB_CODENAME=${DISTRO_CODENAME}
DISTRIB_DESCRIPTION="${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME})"
EOF

# -----------------------------------------------------------------------------
# console login banner
# -----------------------------------------------------------------------------
# \n and \l are getty escapes (hostname, tty name) and must reach the file
# literally, so they are escaped as \\n and \\l inside this heredoc.
log_info "writing /etc/issue and /etc/issue.net"
cat > /etc/issue <<EOF
${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME}) \\n \\l

EOF

cat > /etc/issue.net <<EOF
${DISTRO_NAME} ${DISTRO_VERSION}
EOF

# -----------------------------------------------------------------------------
# message of the day
# -----------------------------------------------------------------------------
# Ubuntu assembles the motd from /etc/update-motd.d/ snippets. Several of those
# advertise Ubuntu Pro and Canonical services, which must not appear in a
# rebranded image - both for trademark reasons and because they point users at
# support we cannot provide.
log_info "writing /etc/motd"
cat > /etc/motd <<EOF

Welcome to ${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME})
${DISTRO_TAGLINE:-}

Documentation: ${DISTRO_URL}

EOF

for snippet in 10-help-text 50-motd-news 88-esm-announce 91-contract-ua-esm-status \
               91-release-upgrade 92-unattended-upgrades; do
    if [[ -f "/etc/update-motd.d/${snippet}" ]]; then
        chmod -x "/etc/update-motd.d/${snippet}"
        log_info "disabled motd snippet: ${snippet}"
    fi
done

# -----------------------------------------------------------------------------
# build provenance
# -----------------------------------------------------------------------------
# The other half of the reproducibility loop: docs/build-log.md records the ISO
# checksum against a commit, and this file lets anyone inspect a running system
# and learn which build it came from. Invaluable in bug reports.
log_info "writing build provenance to /usr/lib/${DISTRO_ID}/build-info"
install -d -m 0755 "/usr/lib/${DISTRO_ID}"
cat > "/usr/lib/${DISTRO_ID}/build-info" <<EOF
# Generated by 40-branding.sh - do not edit by hand
DISTRO_NAME="${DISTRO_NAME}"
DISTRO_VERSION="${DISTRO_VERSION}"
DISTRO_CODENAME="${DISTRO_CODENAME}"
DISTRO_NAME_PROVISIONAL="${DISTRO_NAME_PROVISIONAL:-unknown}"
BUILD_DATE="${BUILD_DATE}"
BUILD_COMMIT="${BUILD_COMMIT}"
BASE_DISTRO="Ubuntu ${UBUNTU_BASE_POINT:-$UBUNTU_BASE_VERSION} (${UBUNTU_BASE_CODENAME})"
MILESTONE="M1 - text identity only"
EOF

# -----------------------------------------------------------------------------
# verify
# -----------------------------------------------------------------------------
# Assert rather than assume. A silent no-op here would not surface until the
# ISO is built and booted, half an hour later.
log_info "verifying branding was applied"
grep -q "^NAME=\"${DISTRO_NAME}\"$" /usr/lib/os-release \
    || die "os-release does not contain the expected NAME"
grep -q "^UBUNTU_CODENAME=${UBUNTU_BASE_CODENAME}$" /usr/lib/os-release \
    || die "UBUNTU_CODENAME missing from os-release - PPAs would break"

remaining="$(grep -ric 'ubuntu' /etc/lsb-release /etc/issue /etc/motd 2>/dev/null | \
             awk -F: '$2>0 {print $1}' || true)"
if [[ -n "$remaining" ]]; then
    log_warn "the word 'ubuntu' still appears in: ${remaining}"
    log_warn "review these before release for trademark compliance"
fi

warn_if_provisional
log_ok "text branding applied"
