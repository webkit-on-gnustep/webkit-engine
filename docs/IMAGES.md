# Build images

The engine for a Linux target is built inside a container image made from that
target's own distribution, so the engine links against exactly the libraries
it will run with. This page covers the Devuan 6 (excalibur) amd64 image.

## Why not a stock CI host plus packages

Building on a generic host (for example Ubuntu LTS) and installing packages on
every run would link the engine against that host's libraries: Ubuntu's GLib,
ICU, libsoup and GStreamer differ from Devuan's in version and library names
(ICU 74 against 76, for example), so the result wouldn't run on Devuan. It
also isn't reproducible, and costs several minutes per job.

## The two layers

| Layer | Image | Contents |
|---|---|---|
| 1 | `ghcr.io/webkit-on-gnustep/devuan:6-amd64` | A bare Devuan 6 root filesystem (`debootstrap --variant=minbase`) |
| 2 | `ghcr.io/webkit-on-gnustep/build-devuan6-amd64:latest` | Layer 1 plus exactly the packages in `targets/devuan6-amd64/deps.list` |

Both images record what they contain:

- `/etc/webkit-on-gnustep/packages-base.txt`: every package in layer 1
- `/etc/webkit-on-gnustep/packages-build.txt`: every package in layer 2
- `/etc/webkit-on-gnustep/deps.list`: the list layer 2 was built from

## How layer 1 is made

`targets/devuan6-amd64/image/mkrootfs.sh`, configured by `image/image.env`:

1. Downloads Devuan's keyring package from Devuan's pool and checks its
   SHA-256 against `image.env`.
2. Checks that the keyring holds excalibur's release signing key
   (`9F8D 6C74 DE66 1075 FD17 1BE3 B398 2868 D104 092C`, as published at
   <https://www.devuan.org/os/keyring>), when `gpg` is available.
3. Downloads Devuan's own `debootstrap` package the same way (it knows
   excalibur; other distributions' copies may not), and runs it from where it
   was unpacked.
4. Bootstraps excalibur from `http://deb.devuan.org/merged`, with every
   package checked against Devuan's keyring.
5. Records the package list and writes a tarball under `out/images/`.

The machine running this only hosts the tools: nothing from it ends up inside
the image. No Debian or Ubuntu image is underneath.

When Devuan publishes a new keyring or debootstrap package, the old file
leaves the pool and the download fails: update the path and the SHA-256 in
`image.env` together, from excalibur's `Packages` index.

## How layer 2 is made

`targets/devuan6-amd64/image/Containerfile` starts from layer 1 and installs
`deps.list` with `--no-install-recommends`. Every line of `deps.list` says why
the package is there. The engine is always built with media and WebRTC on, so
every package in the list is needed; nothing is installed per build.

## Building it yourself

On any Linux machine with Docker or Podman:

```sh
git clone https://github.com/webkit-on-gnustep/webkit-engine
cd webkit-engine
./scripts/image.sh devuan6-amd64          # asks for sudo for the debootstrap step
docker run --rm -it ghcr.io/webkit-on-gnustep/build-devuan6-amd64   # look inside
```

Options: `--engine podman` to use Podman, `--push` to push both layers (after
`docker login ghcr.io`).

`mkrootfs.sh` needs root, `curl` or `wget`, `tar`, and `dpkg-deb` or `ar`. It
never deletes anything: each run leaves its work directory
(`out/images/rootfs-work.<time>.<pid>`, owned by root) and tarball behind.
Remove old ones when you no longer need them.

NextBSD doesn't use this image: its builds use the `nextbsd-toolchain` image
or run natively.

## In CI

`.github/workflows/image-devuan6.yml` runs `scripts/image.sh`:

- on pull requests that touch the target, the script or the workflow: builds
  both layers and shows the package list in the job summary; no push
- on merges to `main` and by hand: also pushes both layers to GitHub Packages
  and shows their digests

Build jobs (a later stage) will use layer 2 by digest, so every build uses the
same package set until the image is deliberately rebuilt.

## Open points

- Refresh schedule for security updates: weekly, or only when `deps.list`
  changes.
- Whether to keep pinning Devuan's keyring by SHA-256 (current) or commit the
  keyring file itself.
