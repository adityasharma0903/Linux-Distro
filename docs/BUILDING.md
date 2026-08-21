# Building the ISO

Reproducible build procedure. The goal is that the chroot session consists of
**pasting two blocks of commands** — no manual editing inside Cubic, ever.

If you find yourself typing configuration by hand in the chroot, stop: that
change won't survive the next build. Put it in a script instead.

## Prerequisites

- Ubuntu build VM with Cubic installed
- Base ISO recorded in [base-iso.md](base-iso.md)
- Changes committed **and pushed** — the chroot fetches from GitHub, so
  uncommitted local edits will not be included

## 1. Start the Cubic project

Launch Cubic, point it at the base ISO, and accept the defaults until you reach
the **chroot terminal** page. If Cubic asks which squashfs layer to customize,
accept its suggestion.

## 2. Fetch the payload into the chroot

In the Cubic terminal. Replace `YOUR_GITHUB_USERNAME`:

```bash
cd /tmp
wget -O /tmp/payload.tar.gz \
  https://github.com/YOUR_GITHUB_USERNAME/Linux-Distro/archive/refs/heads/main.tar.gz
mkdir -p /tmp/build
tar -xzf /tmp/payload.tar.gz --strip-components=1 -C /tmp/build
rm -f /tmp/payload.tar.gz
ls /tmp/build/scripts/
```

A tarball is used rather than `git clone` because `git` is not present in the
Ubuntu live image, and installing it would add a package to your ISO. This adds
nothing.

If `wget` is missing, substitute `curl -fsSL <url> -o /tmp/payload.tar.gz`.

**From Milestone 2 onward** `git` is preinstalled (developer-ready), so you may
prefer the clone — it records the commit hash automatically:

```bash
git clone --depth 1 https://github.com/YOUR_GITHUB_USERNAME/Linux-Distro.git /tmp/build
```

Never use an SSH remote here. That would require putting your private key inside
the image.

## 3. Run the build

```bash
bash /tmp/build/scripts/build-in-chroot.sh
```

With the tarball method there's no `.git`, so pass the commit explicitly to keep
provenance accurate — get the short hash from `git log --oneline -1` on your host:

```bash
PAYLOAD_COMMIT=abc1234 bash /tmp/build/scripts/build-in-chroot.sh
```

Useful flags:

```bash
bash /tmp/build/scripts/build-in-chroot.sh --list           # preview stages
bash /tmp/build/scripts/build-in-chroot.sh --only 40        # re-run one stage
bash /tmp/build/scripts/build-in-chroot.sh --keep-payload   # keep /tmp/build
```

`--only` is the main debugging tool: fix a stage, re-run just that stage,
instead of sitting through the whole build.

## 4. Confirm the payload is gone

The orchestrator deletes `/tmp/build` on success. Verify, because shipping it
would embed your build system in every installed copy:

```bash
ls /tmp/build      # must report: No such file or directory
```

If you used `--keep-payload`, remove it manually: `rm -rf /tmp/build`

## 5. Generate the ISO

Continue Cubic's wizard. Generation takes 15–40 minutes.

## 6. Record the build

Append to [build-log.md](build-log.md): date, git commit, base ISO, output ISO
filename and SHA256, and the test result. Then commit and push.

This is what makes an ISO traceable to a commit. Without it, "which code
produced this image?" becomes guesswork within about three builds.

```bash
sha256sum ~/cubic-projects/*/output.iso
```

## 7. Test

Copy the ISO to the Windows host and boot it in a **fresh** VMware VM. Don't
test with QEMU inside the build VM — nested virtualization has no KVM there, so
QEMU falls back to software emulation and appears to hang at the splash screen.

## Milestone 1 acceptance criteria

Inside the installed system:

```bash
cat /etc/os-release           # NAME must be your distro
lsb_release -a                # Distributor ID must be your distro
cat /usr/lib/*/build-info     # provenance recorded
ls /tmp/build                 # must NOT exist
cat /etc/machine-id           # must be non-empty (regenerated at first boot)
```

The image must boot, install, and reach a desktop. And the whole thing must have
been produced by running one script — not by typing commands into Cubic.
