# Linux-Distro

A beginner-friendly Ubuntu-based Linux distribution, aimed at people
switching from Windows.

**Status:** early development. Not yet usable.

## Base

- Ubuntu 24.04 LTS (Noble Numbat)
- Desktop: Cinnamon
- Built with [Cubic](https://github.com/PJ-Singh-001/Cubic)

## Repository layout

| Directory   | Contents                                              |
|-------------|-------------------------------------------------------|
| `scripts/`  | Build and chroot customization scripts                |
| `configs/`  | Config files copied into the image                    |
| `packages/` | Package lists (what to install, what to remove)       |
| `branding/` | Wallpapers, logos, boot splash, theme sources         |
| `docs/`     | Roadmap, build instructions, notes                    |

ISO images are **not** stored in this repository. Released builds are
published under GitHub Releases.

## Building

See `docs/` for the build process.

## License

Ubuntu and its trademarks are property of Canonical Ltd. This project is an
independent derivative and is not affiliated with or endorsed by Canonical.
