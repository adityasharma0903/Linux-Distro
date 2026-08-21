# Build log

One entry per ISO build. This is what makes an image traceable back to a commit —
without it, "which code produced this ISO?" becomes guesswork within about three
builds.

Newest entries at the top. Record failures too; a failed build with a diagnosed
cause is more useful later than a gap.

---

## Template — copy this for each build

```
## <version> — <YYYY-MM-DD>

- Milestone:     M1 / M2 / M3 / M4
- Git commit:    <short hash>
- Git tag:       <tag, or "none">
- Base ISO:      ubuntu-24.04.4-desktop-amd64.iso
- Output ISO:    <filename>
- ISO size:      <size>
- ISO SHA256:    <hash>
- Built on:      Cubic <version>, Ubuntu <version> build VM
- Result:        PASS / FAIL
- Tested on:     VMware (host) / bare metal <model>
- Notes:         <what changed, what broke, what to check next time>
```

---

## Builds

### baseline — 2026-08-21

- Milestone:     none (toolchain validation)
- Git commit:    n/a — no customization applied
- Base ISO:      ubuntu-24.04.4-desktop-amd64.iso
- Output ISO:    ubuntu-24.04.4-2026.08.21-desktop-amd64.iso
- ISO size:      ~5.7 GB
- ISO SHA256:    _to record_
- Built on:      Cubic 2026.07.107, Ubuntu 24.04.4 build VM
- Result:        BUILT — **boot test still outstanding**
- Tested on:     QEMU attempt inconclusive. Nested virtualization inside VMware
                 leaves no KVM available, so QEMU fell back to TCG software
                 emulation and appeared to hang at the splash screen. This is
                 almost certainly emulation slowness, not a defective image.
                 Must be retested by booting the ISO in a fresh VMware VM on the
                 Windows host.
- Notes:         Purpose was to prove the Cubic toolchain end to end before any
                 customization. Cubic generated the ISO without errors. Baseline
                 must be confirmed bootable before M1 output is trusted, since
                 every later build inherits it.
