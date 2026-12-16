# photos-docker-wine-desktop-app

Run the **Amazon Photos Desktop** Windows application on Linux by packaging it
in a Docker container with Wine, a browser-accessible desktop (Selkies), and an
OpenSSH server. Built on
[linuxserver/winegui](https://github.com/linuxserver/docker-winegui), pinned to
upstream release `v4.5.2-ls45` (Wine 11.0, Selkies 2.3.0, Debian trixie).

Amazon Photos has no Linux client. The Windows app is a .NET desktop
application whose sign-in/UI is a Microsoft Edge **WebView2** control, which
does not work out of the box under Wine with current WebView2 runtimes. This
project automates the working setup: it installs the app on first boot, pins
the WebView2 runtime to the last version that renders correctly under Wine,
exposes the desktop in a browser through Selkies, and adds persistent storage
plus SSH access.

## Features

- First-boot automated install of the latest Amazon Photos Windows app from
  Amazon's online installer (`AmazonPhotosSetup.exe`), including Wine prefix
  setup, winetricks prerequisites, Wine Mono and WebView2 109.0.1518.140.
- Browser GUI access via Selkies HTTPS (`https://host:3001`); the app can
  auto-start in the desktop and is also available from a desktop shortcut.
- OpenSSH server enabled by default (`abc` user, default password `winegui`,
  optional authorized keys, persistent host keys).
- Persistent `/config` (Wine prefix, app session/login data, SSH keys, logs) and
  `/photos` (bind-mounted photo storage, exposed in Wine as drive `Y:`).
- Prebuilt image published to GHCR
  (`ghcr.io/alexmi256/photos-docker-wine-desktop-app:latest`) by GitHub Actions
  on merge to `main`, with optional local build overlay.
- `docker compose` setup, optional GPU passthrough override, and no host
  modifications beyond the bind mounts.

## Requirements

- Docker Engine with Compose v2 (Linux x86_64 host).
- Internet access during first boot: the Amazon installer downloads the app and
  its WebView2 runtime (the image itself also downloads Wine Mono and the
  WebView2 bootstrapper at build time).
- Amazon's Windows installer saved as `winapps/AmazonPhotosSetup.exe`. Get it
  from Amazon's official Amazon Photos desktop download page. It is not
  committed here.
- Optional: `/dev/dri` for GPU acceleration (`compose.gpu.yml`).
- Optional: to build the image locally instead of pulling it from GHCR, use the
  build overlay described below (the base image and bundled installers are
  downloaded during the build).

## Quick start

```bash
git clone https://github.com/alexmi256/photos-docker-wine-desktop-app.git
cd photos-docker-wine-desktop-app

cp .env.example .env
# edit .env: set PUID/PGID to your host user, change SSH_PASSWORD, optionally
# set SSH_AUTHORIZED_KEYS

mkdir -p config photos winapps
sudo chown -R "$(id -u):$(id -g)" config photos
cp /path/to/AmazonPhotosSetup.exe winapps/

# Pull the published image from GHCR and start it.
# On a host with /dev/dri, also add: -f compose.gpu.yml
docker compose pull
docker compose up -d
```

The compose file pulls `ghcr.io/alexmi256/photos-docker-wine-desktop-app`
(default `:latest`; pin another tag or digest with `IMAGE_TAG=...` in `.env`).
To build the image locally instead of pulling from GHCR:

```bash
docker compose -f docker-compose.yml -f compose.build.yml up -d --build
```

First boot takes roughly 3 minutes. Follow progress with:

```bash
docker compose logs -f photos
tail -f config/amazon-photos-install.log
# installation is complete when this marker appears:
ls config/.amazon-photos-installed
```

## Using the app

### Browser GUI (Selkies)

Open:

```
https://<docker-host>:3001/
```

The container generates a self-signed certificate in `config/ssl/cert.pem` on
first start, so accept the browser warning once (or trust that certificate / put
a TLS reverse proxy in front). Use **HTTPS**, not HTTP: Selkies uses WebCodecs,
which browsers only enable in a secure context. Port 3000 (plain HTTP) is not
published by default.

Once the desktop loads, Amazon Photos opens automatically (unless
`AUTOSTART_AMAZON_PHOTOS=false`). The WineGUI manager is also running behind
it; you can close the app and relaunch it from the Amazon Photos desktop
shortcut, or run `amazon-photos` from SSH.

### SSH

```bash
ssh -p 2222 abc@<docker-host>        # password: winegui (change SSH_PASSWORD!)
ssh -i ~/.ssh/id_ed25519 -p 2222 abc@<docker-host>
```

- Default user: `abc` (the linuxserver user whose home is `/config`).
- Default password: `winegui`; override with `SSH_PASSWORD`.
- Passwordless login: set `SSH_AUTHORIZED_KEYS` in `.env` (one or more keys,
  newline or `;` separated), or write keys into
  `config/.ssh/authorized_keys` (the container preserves existing entries).
- Root SSH login is disabled. Host keys live in `config/.ssh/` so container
  recreation keeps the same fingerprint.
- Handy commands after login:

```bash
amazon-photos                    # launch/relaunch the app
tail -n 100 /config/amazon-photos-install.log
ps aux | grep -i AmazonPhotos
```

### Photos storage

`./photos` is bind-mounted at `/photos` and exposed inside the Wine prefix as
drive **`Y:`** (`Y:\`). In Amazon Photos dialogs, select `Y:\` (or point
Amazon Photos to it) so downloads/uploads stay on the bind mount. It survives
container recreation; the app only downloads photos once. The directory is
written as the PUID/PGID user, so make sure `photos/` is owned by that user.

### Configuration

Copy `.env.example` to `.env`. Main variables:

| Variable | Default | Purpose |
| --- | --- | --- |
| `PUID` / `PGID` | `1000` / `1000` | UID/GID of container user `abc` and `/config`, `/photos` ownership |
| `TZ` | `Etc/UTC` | Container timezone |
| `SELKIES_HTTPS_PORT` | `3001` | Host port for the Selkies HTTPS web desktop |
| `SSH_HOST_PORT` | `2222` | Host port mapped to container SSH port 22 |
| `SSH_USER` | `abc` | Existing container user allowed to SSH (falls back to `abc` if invalid) |
| `SSH_PASSWORD` | `winegui` | SSH password, reset on every container start |
| `SSH_AUTHORIZED_KEYS` | empty | Optional public key(s) for passwordless SSH |
| `INSTALL_AMAZON_PHOTOS` | `true` | Run first-boot app install automatically |
| `AUTOSTART_AMAZON_PHOTOS` | `true` | Launch the app automatically in the Selkies desktop |
| `CUSTOM_USER` / `PASSWORD` | unset | Optional Selkies web basic-auth login (base image feature; commented in compose) |

Re-run the installer manually (for example after changing the Amazon installer
or repairing WebView2):

```bash
rm -f config/.amazon-photos-installed
docker exec -u abc -e HOME=/config photos-desktop /usr/local/bin/install-amazon-photos.sh
# or force a complete reinstall:
docker exec -u abc -e HOME=/config -e FORCE_REINSTALL=true photos-desktop \
  /usr/local/bin/install-amazon-photos.sh
```

## Image, CI and releases

The image is published to GitHub Container Registry as
`ghcr.io/alexmi256/photos-docker-wine-desktop-app` (`linux/amd64`).

The workflow [`.github/workflows/docker-publish.yml`](.github/workflows/docker-publish.yml):

- **Pull requests:** build the image locally and smoke-test the resulting
  container (checks `sshd`, the `amazon-photos` launcher, the install script,
  and bundled Wine Mono / WebView2 bootstrapper). No registry login or push.
- **Push/merge to `main`:** build and push `:latest` and
  `:sha-<7-character-short-sha>` to GHCR with provenance and SBOM
  attestations, then pull the published `:sha-...` image back from GHCR and
  smoke-test that registry artifact.
- **Tags `v*`:** additionally push semver tags (`:1.2.3`, `:1.2`) for release
  builds, e.g. `git tag v1.0.0 && git push origin v1.0.0`.
- **Manual dispatch:** rebuild and push the `:sha-...` tag (and `:latest` when
  run from the default branch).

It authenticates to GHCR with the workflow's `GITHUB_TOKEN`
(`packages: write`) and uses
`IMAGE: ghcr.io/${{ github.repository }}` rather than a hardcoded image name.
Actions are pinned to current major tags so minor updates arrive automatically:
`actions/checkout@v7`, `docker/setup-buildx-action@v4`,
`docker/metadata-action@v6`, `docker/login-action@v4`,
`docker/build-push-action@v7`.

Compose uses the GHCR image by default:

```yaml
image: ghcr.io/alexmi256/photos-docker-wine-desktop-app:${IMAGE_TAG:-latest}
```

Set `IMAGE_TAG` in `.env` to pin a release tag, a `sha-...` tag, or a digest.
`docker compose pull` fetches the newest image; `compose.build.yml` is the
optional override for local builds (`docker compose -f docker-compose.yml -f
compose.build.yml up -d --build`).

## How it works (and why the Wine fixes are needed)

1. **Base image**: `lscr.io/linuxserver/winegui:v4.5.2-ls45` provides Wine 11,
   the Selkies browser desktop (Wayland labwc + Xwayland on `DISPLAY=:0`) and
   the WineGUI prefix manager.
2. **App architecture**: `AmazonPhotosSetup.exe` (2.1 MB) is an online
   installer. It is a managed .NET executable, so Wine Mono is installed
   silently into the prefix; otherwise Wine shows an interactive "Wine Mono
   Installer" dialog and the installer fails with `mscoree.dll not found`.
   The real app is installed per-user to
   `AppData/Local/Amazon Drive/AmazonPhotos.exe` (version `11.3.0.1d7941b5` at
   time of testing). It is a self-contained .NET 8 desktop app using WebView2
   for its sign-in/UI, **not** Electron.
3. **Wine prefix**: 64-bit prefix at
   `/config/.local/share/winegui/prefixes/Win10AmPo`, set to Windows 10, with
   winetricks `corefonts`, `ucrtbase2019`, `vcrun2019`. Note that winetricks'
   `ucrtbase2019` leaves the prefix reporting Windows 7, so `win10` is applied
   **last** (the app's logs report `DEVICE_PLATFORM=Windows 10.0.19045`).
4. **The critical WebView2 pin**: the current WebView2 159.x runtime crashes
   under Wine (`SubCode=0x80000003`, `Failed to create shared context for
   virtualization`). WebView2 **109.0.1518.140** renders the page into the app
   window correctly. To make the Evergreen bootstrapper fetch 109 instead of
   latest, the installer script sets Wine AppDefaults `Version=win7` for
   `msedgewebview2.exe`, `MicrosoftEdgeWebview2Setup.exe` and
   `MicrosoftEdgeUpdate.exe` **before** running Amazon's installer. The
   installer's own `MicrosoftEdgeWebview2Setup.exe /silent /install` then
   selects 109. The install script verifies the registry value
   `HKLM\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}`
   `pv` equals `109.0.1518.140`, and has a fallback that uninstalls other
   versions and runs the bundled 109 bootstrapper. Do not upgrade WebView2.
   No WebView2 browser flags (`AdditionalBrowserArguments`) are needed; flags
   like `--enable-unsafe-swiftshader --use-angle=swiftshader` were observed to
   blank the WebView2 content under this setup.
5. **Installer automation**: `AmazonPhotosSetup.exe` is a GUI wizard even when
   passed `/S`. The install service (running as `abc`, after Xwayland `:0` is
   up) launches it and uses `xdotool` to click its **Install** button. The
   button position is computed from the 594x288 window geometry
   (`453/594`, `265/288`). The wizard then spawns
   `AmazonPhotosSetupQ.exe --mode unattended`, which downloads and installs
   the app and WebView2. If Amazon changes the wizard geometry, update those
   coordinates in `root/usr/local/bin/install-amazon-photos.sh`.
6. **GUI access**: Selkies streams the Wayland desktop through the browser (its
   own HTTPS server on 3001). Wine draws via the X11 driver on Xwayland. The
   app launches fine with or without `WAYLAND_DISPLAY`; the launcher sets
   `DISPLAY=:0` and unsets `WAYLAND_DISPLAY`.
7. **Services**: s6-overlay runs `svc-sshd` (OpenSSH), `svc-amazon-install`
   (first-boot install) and `svc-amazon-photos` (optional desktop auto-start),
   all under the base image's `s6-overlay` user bundle after `init-services`.

## Verified

At the time of writing (December 2026), this setup was verified end-to-end on
a fresh `/config` with Docker on Linux:

- First-boot auto install completed in ~3 minutes; marker and install info in
  `/config/.amazon-photos-installed` and
  `/config/.amazon-photos-install-info`.
- WebView2 registry version reported `109.0.1518.140`; app process
  `AmazonPhotos.exe --source-startmenu` and `msedgewebview2.exe` children
  running.
- Selkies desktop at `https://host:3001` displayed the Amazon Photos sign-in
  form ("Sign in", "Enter mobile number or email", yellow "Continue" button,
  "Need help?", "Create your Amazon account") with no console/blank window.
- Entering an email address and pressing Continue advanced the WebView2 page
  (an unknown test address produced Amazon's "We cannot find an account with
  that email address" response), confirming the embedded browser is
  interactive.
- OpenSSH accepted both key and password logins for `abc` on port 22; `Y:`
  mapped to `/photos` and showed files created on the host bind mount.
- Versions: base `v4.5.2-ls45`, Wine 11.0, Selkies 2.3.0, Amazon Photos
  `11.3.0.1d7941b5`, Wine Mono `10.4.1`.

## Troubleshooting

### App window shows only the left branding, right side blank / app stuck

The WebView2 runtime is probably not 109. Check from the host:

```bash
docker exec -u abc -e HOME=/config -e WINEPREFIX=/config/.local/share/winegui/prefixes/Win10AmPo \
  photos-desktop wine reg query \
  'HKLM\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}' /v pv
```

It must show `109.0.1518.140`. Also check the AppDefaults exist:

```bash
docker exec -u abc -e HOME=/config -e WINEPREFIX=/config/.local/share/winegui/prefixes/Win10AmPo \
  photos-desktop bash -c 'for a in msedgewebview2.exe MicrosoftEdgeWebview2Setup.exe MicrosoftEdgeUpdate.exe; do
    wine reg query "HKCU\\Software\\Wine\\AppDefaults\\$a" /v Version; done'
```

All three must be `win7`. If the version is wrong, remove the marker and
re-run the installer script (it will replace WebView2 if the app is already
installed):

```bash
rm -f config/.amazon-photos-installed
docker exec -u abc -e HOME=/config photos-desktop /usr/local/bin/install-amazon-photos.sh
```

Finally delete the WebView2 profile so it is recreated by 109, then restart the
app/container:

```bash
rm -rf "config/.local/share/winegui/prefixes/Win10AmPo/drive_c/users/abc/AppData/Local/Amazon Drive/AmazonPhotos.exe.WebView2/EBWebView"
docker restart photos-desktop
```

### Installer fails or log stops early

Read `config/amazon-photos-install.log`. Common causes:

- `AmazonPhotosSetup.exe` missing from `winapps/` (mounted at `/winapps`).
- No internet in the container; the installer downloads the app and WebView2.
- Display `:0` not ready yet — the script waits up to 180 s for Xwayland.
- Wine Mono missing/broken: delete `config/.local/share/winegui/prefixes/Win10AmPo`
  and reinstall (`FORCE_REINSTALL=true` above), which recreates the prefix.

### SSH issues

- Password login: user `abc`, password is `SSH_PASSWORD` (default `winegui`;
  it is reset to that value on every container start if the env is unchanged).
- Key login: check `config/.ssh/authorized_keys` and permissions (`.ssh` 700,
  `authorized_keys` 600, owned by `abc`/PUID). Use `ssh -v -p 2222 abc@host`.
- Port: compose maps `${SSH_HOST_PORT:-2222}` to container port 22. Root login
  is intentionally disabled.

### Browser/automation accessing the Selkies LAN URL

Selkies must be opened over HTTPS with a trusted/self-signed certificate.
If you drive it with an automation browser that blocks private/LAN addresses
(for example Hermes' `crw-camofox` stack), that browser needs permission to
reach private IPs. In camofox, `CAMOFOX_ALLOW_PRIVATE_NETWORK=true` is rejected
while `CAMOFOX_AUTH_MODE=disabled`; it requires auth enabled plus a matching
`CAMOFOX_API_KEY` on the camofox server and on API clients (camofox-mcp and
crw renderer config). Alternatively use a normal browser, reverse proxy this
container onto a name/TLS, or use a Playwright/Chromium browser with HTTPS
certificate errors ignored.

## Repository layout

```
.github/workflows/docker-publish.yml  CI: build, smoke test, publish to GHCR on main
Dockerfile                     image: winegui base + openssh + install scripts
docker-compose.yml             main compose file (GHCR image by default)
compose.build.yml              optional local-build overlay
compose.gpu.yml                optional /dev/dri passthrough
.env.example                   configuration template
root/
  etc/ssh/sshd_config.photos   sshd config (keys/password, root disabled)
  etc/s6-overlay/s6-rc.d/
    svc-sshd/                  OpenSSH service
    svc-amazon-install/        first-boot app installer service
    svc-amazon-photos/         optional app auto-start service
  usr/local/bin/
    install-amazon-photos.sh   Wine prefix + Mono + WebView2 109 + app install
    amazon-photos              launch script (Wine app)
winapps/                       put AmazonPhotosSetup.exe here (gitignored)
config/                        runtime state (gitignored)
photos/                        photo bind mount (gitignored)
AGENTS.md                      notes for AI/automation agents working on repo
```

## Security notes

This is intended for a trusted LAN / home server. Before exposing ports:

- Change `SSH_PASSWORD` and/or configure `SSH_AUTHORIZED_KEYS`; prefer key-only
  access and firewall port 2222.
- Consider enabling Selkies basic auth (`CUSTOM_USER`/`PASSWORD`) or placing a
  reverse proxy with TLS/auth in front of port 3001.
- People with access to the Selkies desktop or the `abc` SSH account can see
  the logged-in Amazon Photos account and the `/config` and `/photos` volumes.

## License

MIT (see `LICENSE`).
