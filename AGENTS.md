# AGENTS.md

Guidance for AI/automation agents working on `photos-docker-wine-desktop-app`.

## What this repo is

A Docker wrapper around `lscr.io/linuxserver/winegui` that installs and runs
the Windows **Amazon Photos Desktop** app under Wine, exposes its GUI through
Selkies (browser desktop), persists `/config` and `/photos`, and runs OpenSSH.

Key paths inside the container:

- `/config` — persistent: Wine prefix
  (`/config/.local/share/winegui/prefixes/Win10AmPo`), app data/login session,
  SSH host keys and `authorized_keys`, logs, install marker
  `/config/.amazon-photos-installed`.
- `/photos` — bind-mounted photo storage; symlinked as Wine drive `Y:`
  (`.../prefix/dosdevices/y:`).
- `/winapps/AmazonPhotosSetup.exe` — mounted read-only installer (not
  committed).
- `/opt/amazon-photos/` — baked into the image: `wine-mono-10.4.1-x86.msi`
  and `MicrosoftEdgeWebview2Setup.exe`.
- `/usr/local/bin/install-amazon-photos.sh` — first-boot installer logic.
- `/usr/local/bin/amazon-photos` — app launcher (sets env, runs Wine).
- `/etc/s6-overlay/s6-rc.d/svc-sshd`, `svc-amazon-install`,
  `svc-amazon-photos` — s6 longrun services (wired into
  `user/contents.d` and dependent on `init-services` in the Dockerfile).

## Invariants — do not break these

1. **WebView2 must be 109.0.1518.140.** Current 159.x crashes under Wine
   (0x80000003 / DComposition failure); 109 renders into the app window.
   The install script sets Wine AppDefaults `Version=win7` for
   `msedgewebview2.exe`, `MicrosoftEdgeWebview2Setup.exe`,
   `MicrosoftEdgeUpdate.exe` *before* running Amazon's installer, so the
   installer's internal Evergreen bootstrapper downloads 109. Do not remove
   those AppDefaults, do not "upgrade" WebView2, and do not add WebView2
   `AdditionalBrowserArguments` policy flags. Software-GPU flags such as
   `--enable-unsafe-swiftshader --use-angle=swiftshader` were tested and blank
   the WebView2 content; default args render the sign-in form.
2. **Prefix must be Windows 10.** `winetricks ucrtbase2019` leaves the prefix
   at Windows 7; apply `winetricks -q win10` *after* corefonts/ucrtbase2019/
   vcrun2019. Verify `HKLM\Software\Microsoft\Windows NT\CurrentVersion`
   ProductName is `Microsoft Windows 10`.
3. **Wine Mono is required** because `AmazonPhotosSetup.exe` is a managed
   (.NET) executable. Install Wine Mono 10.4.1 silently via
   `wine msiexec /i Z:\opt\amazon-photos\wine-mono-10.4.1-x86.msi /qn`
   (do not suppress mscoree for that command). During initial `wineboot`/
   `winetricks` use `WINEDLLOVERRIDES="mscoree,mshtml="` to suppress Wine's
   interactive Mono/Gecko prompt dialogs.
4. **Run Wine as `abc`** (PUID-mapped user, HOME=/config), not root. All Wine
   commands need `HOME=/config`, `DISPLAY=:0`, `XDG_RUNTIME_DIR=/config/.XDG`,
   `WINEPREFIX=/config/.local/share/winegui/prefixes/Win10AmPo`.
5. **Installer is GUI even with `/S`.** `install-amazon-photos.sh` launches it
   and clicks the Install button with xdotool at relative coordinates
   `453/594, 265/288` in the 594x288 "Amazon Photos Installer" window; the
   inner `AmazonPhotosSetupQ.exe --mode unattended` then installs unattended.
   If Amazon changes the wizard, update those coordinates. Do not replace this
   with a blind `wine Installer.exe /S` (it hangs).
6. **OpenSSH** listens on port 22 in-container (compose publishes 2222 by
   default), allows the existing `abc` user only, password auth + pubkey,
   root login disabled, `UsePAM no`, host keys persistent in `/config/.ssh`,
   password reset from `SSH_PASSWORD` on every start (default `winegui`).
   Compose env `SSH_AUTHORIZED_KEYS` (newline or `;` separated) is merged into
   `/config/.ssh/authorized_keys` without overwriting existing keys.
7. **Display wait in s6 services must run as `abc`** (use
   `s6-setuidgid abc env ... xdpyinfo`), not as root: root does not have the
   Xwayland auth cookie and the check stalls for 120 s before launching.
8. **Base image pin**: `lscr.io/linuxserver/winegui:v4.5.2-ls45`. Bump only
   when the upstream release is intentional and re-test the whole fresh-install
   flow; keep Dockerfile/compose/README in sync.
9. Do not commit `winapps/AmazonPhotosSetup.exe`, `config/`, `photos/`, `.env`,
   or logs (`.gitignore`/`.dockerignore` handle these).
10. **CI publishing** (`.github/workflows/docker-publish.yml`): pull requests
    build + smoke-test only (no registry login/push); push/merge to `main`
    publishes `ghcr.io/${{ github.repository }}` tags `:latest` and
    `:sha-<7-char-short-sha>` with provenance + SBOM, then pulls that published
    `:sha-...` image and smoke-tests it; `v*` tags also publish semver tags.
    Use `IMAGE: ghcr.io/${{ github.repository }}` (never a hardcoded image) and
    pin current action major tags: `actions/checkout@v7`,
    `docker/setup-buildx-action@v4`, `docker/metadata-action@v6`,
    `docker/login-action@v4`, `docker/build-push-action@v7`. Verify latest
    action releases/major tags before changing any `uses:`. Compose defaults to
    the GHCR image (`${IMAGE_TAG:-latest}`); local builds use `compose.build.yml`
    (`docker compose -f docker-compose.yml -f compose.build.yml ...`).

## Build and test workflow

Build (local; the default compose file pulls the published GHCR image):

```bash
docker compose -f docker-compose.yml -f compose.build.yml build
# or: docker build -t photos-docker-wine-desktop-app:test .
```

Fresh-install test (use a disposable config/photos dir and mount the installer):

```bash
mkdir -p /tmp/pp-test/config /tmp/pp-test/photos
chown -R 1000:1000 /tmp/pp-test
docker run -d --name pp-test -e PUID=1000 -e PGID=1000 \
  -e SSH_PASSWORD=testpass123 \
  -e SSH_AUTHORIZED_KEYS="$(cat ~/.ssh/id_ed25519.pub)" \
  -v /tmp/pp-test/config:/config -v /tmp/pp-test/photos:/photos \
  -v "$PWD/winapps:/winapps:ro" -p 3021:3001 -p 2222:22 --shm-size=1gb \
  [--device /dev/dri] photos-docker-wine-desktop-app:test
# wait ~2-4 min
tail -f /tmp/pp-test/config/amazon-photos-install.log
test -f /tmp/pp-test/config/.amazon-photos-installed
```

Verification checklist:

- `config/amazon-photos-install.log` ends with `WebView2 runtime OK:
  109.0.1518.140` and `installation complete`.
- Log files show install service ran as abc and created marker; `ps` in the
  container shows `AmazonPhotos.exe --source-startmenu` plus
  `msedgewebview2.exe --embedded-browser-webview=1 ...109.0.1518.140...`.
- SSH key and password logins work:
  `ssh -i ~/.ssh/id_ed25519 -p 2222 abc@HOST 'id; test -f /config/.amazon-photos-installed && echo installed'`
  (password test: `SSH_ASKPASS` + `SSH_ASKPASS_REQUIRE=force`, no key).
- Selkies: open `https://HOST:3001/` in a browser (accept self-signed cert),
  confirm the Amazon Photos window shows the sign-in form (email input, yellow
  Continue button), not a blank right pane; optionally type a fake email and
  click Continue to see Amazon's response.
- Photos drive: `docker exec -u abc ... wine cmd /c "dir Y:\"` shows `/photos`
  contents.
- No console window/black overlay from WebView2 logging (this means no
  `--enable-logging` policy was left behind).

If the test environment is a Docker-in-Docker Hermes container, bind-mount
sources passed to `docker run`/compose must be host-valid paths (e.g.
`/flashcache/...`), not `/opt/data/...`, and containers may need
`--device /dev/dri` only if the host has it. Check `docker-host` helper if the
socket is stale.

## Debugging tips

- Inspect WebView2 version:
  `docker exec -u abc -e HOME=/config -e WINEPREFIX=... pp-test wine reg query 'HKLM\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}' /v pv`
- For remote debugging, temporarily set the HKCU
  `Software\Policies\Microsoft\Edge\WebView2\AdditionalBrowserArguments`
  value `AmazonPhotos.exe` to `--remote-debugging-port=9222
  --remote-allow-origins=*` (remove logging flags to avoid a console window).
  CDP screenshot (`Page.captureScreenshot`) shows the WebView2 page but not the
  native window; use Selkies/desktop screenshot for on-screen verification.
- Capture the Selkies desktop from automation by navigating a browser with
  the container's self-signed cert trusted (e.g. Firefox NSS `certutil
  -A -d sql:<profile> -n Selkies -t "C,," -i cert.pem` and a `/etc/hosts`
  entry for the cert SAN hostname pointing at the published host IP). Do not
  rely on top-level `xwd` of the Wine window: WebView2 paints in a child/foreign
  window and xwd may show only the left branding panel even when the desktop is
  correct.
- Watch installer windows via `xwininfo -root -tree` and `xdotool search
  --name '^Amazon Photos Installer$' getwindowgeometry --shell`.

## Style / repo conventions

- Shell scripts: bash, `set -euo pipefail`, log with `[install-amazon-photos]`
  prefix; keep idempotent (marker check, existing prefix reuse).
- Keep README user-facing and AGENTS.md operational; update both when changing
  recipes, ports, env vars or invariants.
- Public repo: `alexmi256/photos-docker-wine-desktop-app`.
