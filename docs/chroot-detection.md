# Chroot detection: why the obvious test fails in Cubic

`assert_chroot()` in `scripts/lib/common.sh` is the most dangerous function in
this project to get wrong. It is the only thing standing between a mistyped
command and a wrecked build VM, since the build stages rewrite `/etc`, purge
packages and truncate logs.

This document records the measurements the guard is built on, so nobody has to
rediscover them.

## The failure

The first version compared `/` against PID 1's root directory — the standard
chroot test. It aborted inside a genuine Cubic chroot:

```
[17:34:55] ERROR / and PID 1's root are the same filesystem object.
[17:34:55] ERROR Refusing to continue - this is almost certainly not a chroot.
```

The comparison was not malfunctioning. It was reporting the truth about an
environment I had assumed wrongly.

## Why

**Cubic does not run a plain `chroot(2)`.** It runs its terminal inside a new
**PID and mount namespace**. The shell shares those namespaces with PID 1, so
PID 1 genuinely *is* the namespaced `bash`, and its root genuinely *is* the
build root. Measured in the chroot:

```
self mnt/pid: mnt:[4026532597] pid:[4026532600]
pid1 mnt/pid: mnt:[4026532597] pid:[4026532600]     <- identical namespaces
```

Because `ischroot(1)` and `systemd-detect-virt -r` implement that same
comparison, **all three standard detectors report "not a chroot" inside Cubic.**
None may be trusted as a negative signal.

## Measured comparison

Cubic 2026.07.107, Ubuntu 24.04.4 base, ext4 root, on an Ubuntu 24.04.4 build VM.

| Probe | Cubic chroot | Booted build VM |
|---|---|---|
| root mount FSROOT | `/home/<user>/cubic-projects/custom-root` | `/` |
| `stat -c %d:%i /` | `2050:1572865` | `2050:2` |
| `stat -c %d:%i /proc/1/root/.` | `2050:1572865` (**same**) | `2050:2` (same) |
| `/proc/1/comm` | `bash` | `systemd` |
| `/proc/{self,1}/ns/pid` | identical | differ |
| `ischroot` | exit 1 ("not a chroot") | exit 1 |
| `systemd-detect-virt -r` | exit 1 | exit 1 |
| `/run/systemd/system` | absent | EXISTS |
| `/run/systemd` | **EXISTS** | EXISTS |
| `/run/udev` | absent | EXISTS |
| `/run/dbus` | absent | EXISTS |
| `/run/user/<uid>` | absent | `/run/user/1000` |
| entries in `/run` | 2 (`host`, `systemd`) | 44 |
| `/etc/debian_chroot` | absent | absent |
| `/usr/sbin/policy-rc.d` | absent | absent |

Cubic-specific mounts observed inside the chroot:

```
/dev/sda2[/home/<user>/cubic-projects/custom-root]  /
tmpfs                                              /run/host
/dev/sda2                                          /run/host/os-release
tmpfs                                              /run/systemd/resolve/stub-resolv.conf
```

## The two traps

**Do not test `/run/systemd`.** It **exists in the Cubic chroot**, because Cubic
mounts `/run/systemd/resolve/stub-resolv.conf` to give the chroot working DNS.
Only `/run/systemd/system` is absent. Testing the parent directory refuses
legitimate builds.

**`stat` does not follow symlinks.** GNU `stat` uses `lstat` by default. The
trailing `/.` in `/proc/1/root/.` is load-bearing — it forces resolution through
the magic symlink. Dropping it makes the comparison meaningless. This bit the
test harness before it could bite the guard.

## The design that resulted

Two gates, evaluated in order.

**Gate 1 — refuse on any positive sign of a booted system.** Non-overridable;
nothing later can bypass it. Signals: `/run/systemd/system`, `/run/udev`,
`/run/dbus`, `/run/user/<uid>`, and PID 1 being a real init *while sharing our
root directory*.

That last qualifier matters. In a plain debootstrap chroot with the host's
`/proc` bind-mounted, `/proc/1/comm` reads the host's `systemd` even though we
are safely inside a chroot. Refusing on the name alone would reject every such
chroot. Requiring that PID 1's root is the same object as ours means "a real
init is running *and* we live in its filesystem" — which is the host, and only
the host.

**Gate 2 — require at least one positive sign that this is a build root.** No
evidence means refuse, so the guard fails **closed**. Signals: root FSROOT is
not `/`, PID 1 is not an init, `/` differs from PID 1's root, `/etc/debian_chroot`
exists, or `ischroot` reports a chroot.

FSROOT is used **only to permit, never to refuse.** A booted btrfs system
reports `FSROOT=/@`, which would read as "chroot". Gate 1 protects the host and
does not consult FSROOT at all.

Both gates print the signals they matched, so the decision is auditable rather
than magic.

## Verification

`test-guard.sh` replays both measured environments against a fixture filesystem,
plus the regressions and edge cases: 11 cases, all passing. Notably it asserts
that a booted host is still refused when `FSROOT=/@` (btrfs), when
`/etc/debian_chroot` has been planted, and when only a single signal is visible;
and that the guard fails closed when `/proc` is unavailable and no marker is set.
