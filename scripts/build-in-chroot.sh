#!/usr/bin/env bash
# =============================================================================
# build-in-chroot.sh - the orchestrator
# =============================================================================
#
# Run this INSIDE the Cubic chroot terminal. It executes every stage in
# scripts/chroot/ in numeric order and stops at the first failure.
#
#   bash /tmp/build/scripts/build-in-chroot.sh
#
# Options:
#   --only NN         run just one stage, matched by its number prefix
#                     e.g. --only 40   runs only 40-branding.sh
#   --keep-payload    do not delete /tmp/build afterwards (for debugging)
#   --list            show the stages that would run, then exit
#
# Running a single stage is the main debugging tool: when stage 40 breaks you
# fix it and re-run only 40, instead of sitting through the whole build.
# =============================================================================

set -euo pipefail

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${_SELF_DIR}/lib/common.sh"

ONLY=""
KEEP_PAYLOAD="no"
LIST_ONLY="no"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --only)         ONLY="${2:-}"; [[ -n "$ONLY" ]] || die "--only needs a stage number"; shift 2 ;;
        --keep-payload) KEEP_PAYLOAD="yes"; shift ;;
        --list)         LIST_ONLY="yes"; shift ;;
        -h|--help)      sed -n '2,25p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *)              die "unknown option: $1" ;;
    esac
done

STAGE_DIR="${REPO_ROOT}/scripts/chroot"
[[ -d "$STAGE_DIR" ]] || die "stage directory not found: ${STAGE_DIR}"

# Collect stages. The NN- prefix means plain lexical globbing gives correct
# numeric order, which is exactly why the naming convention exists.
stages=()
for f in "${STAGE_DIR}"/[0-9][0-9]-*.sh; do
    [[ -e "$f" ]] || die "no stage scripts found in ${STAGE_DIR}"
    if [[ -n "$ONLY" ]]; then
        [[ "$(basename "$f")" == "${ONLY}"* ]] || continue
    fi
    stages+=("$f")
done

[[ ${#stages[@]} -gt 0 ]] || die "no stages matched${ONLY:+ --only ${ONLY}}"

if [[ "$LIST_ONLY" == "yes" ]]; then
    log_step "Stages that would run"
    for f in "${stages[@]}"; do echo "  $(basename "$f")"; done
    exit 0
fi

load_distro_conf

log_step "${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME}) - chroot build"
log_info "distro id .... ${DISTRO_ID}"
log_info "repo root .... ${REPO_ROOT}"
log_info "stages ....... ${#stages[@]}"
warn_if_provisional

START_TS=$(date +%s)

for f in "${stages[@]}"; do
    name="$(basename "$f")"
    log_step "STAGE ${name}"
    # Each stage runs in its own bash process and re-sources common.sh itself.
    # That isolation is what makes stages independently runnable, and it stops
    # one stage's stray variable from silently changing another's behaviour.
    if ! bash "$f"; then
        log_error "stage ${name} FAILED"
        log_error "fix it, then re-run just that stage:"
        log_error "  bash ${BASH_SOURCE[0]} --only ${name%%-*}"
        exit 1
    fi
    log_ok "stage ${name} complete"
done

ELAPSED=$(( $(date +%s) - START_TS ))

log_step "BUILD COMPLETE"
log_info "${DISTRO_NAME} ${DISTRO_VERSION} (${DISTRO_CODENAME}) in ${ELAPSED}s"
warn_if_provisional
log_info "Next: leave the chroot terminal and continue Cubic's wizard to generate the ISO."

# =============================================================================
# PAYLOAD REMOVAL
# =============================================================================
# The payload must not ship inside the image - otherwise every installed copy
# of the distro contains your build system, including the repo URL and scripts.
#
# Deleting /tmp/build is awkward because THIS SCRIPT LIVES THERE. Bash reads
# scripts incrementally, so removing the file mid-execution can make the shell
# fail on its next read. `exec` solves it: it replaces this process with a new
# one whose command is held entirely in memory, so nothing is read from disk
# afterwards. Nothing below the exec line will ever run - by design.
if [[ "$KEEP_PAYLOAD" == "yes" ]]; then
    log_warn "payload kept at ${REPO_ROOT} (--keep-payload)"
    log_warn "DELETE IT MANUALLY before generating a release ISO:  rm -rf /tmp/build"
    exit 0
fi

log_info "removing build payload from the image"
cd /
exec bash -c '
    rm -rf /tmp/build
    if [[ -e /tmp/build ]]; then
        echo "ERROR: /tmp/build still exists - remove it before generating the ISO" >&2
        exit 1
    fi
    echo "Payload removed. Chroot customization finished."
'
