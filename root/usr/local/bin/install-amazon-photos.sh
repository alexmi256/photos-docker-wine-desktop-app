#!/usr/bin/env bash
# First-boot installer for the Amazon Photos Desktop app in the Wine prefix.
#
# Verified recipe (see README.md):
#   * Wine prefix is Windows 10 (the app requires it) with corefonts,
#     ucrtbase2019 and vcrun2019 installed.
#   * Wine Mono 10.4.1 is required because the outer AmazonPhotosSetup.exe is a
#     managed (.NET) downloader/installer, not a native Win32 binary.
#   * Wine AppDefaults Version=win7 for msedgewebview2.exe (and its installers)
#     makes the WebView2 Evergreen bootstrapper fetch 109.0.1518.140 instead of
#     the current 159.x runtime, which crashes under Wine. WebView2 109 renders
#     its page in the app window correctly; newer builds stay blank/crash.
#   * The installer is a GUI wizard even with /S; it is advanced by clicking its
#     Install button with xdotool. The inner setup then runs unattended.
#
# This script is designed to run as the container user abc (HOME=/config).
set -euo pipefail

export HOME="${HOME:-/config}"
export DISPLAY="${DISPLAY:-:0}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/config/.XDG}"
export WINEPREFIX="${WINEPREFIX:-/config/.local/share/winegui/prefixes/Win10AmPo}"
export WINEDEBUG="${WINEDEBUG:--all}"

LOG_PREFIX="[install-amazon-photos]"
log() { printf '%s %s\n' "$LOG_PREFIX" "$*"; }

MARKER="/config/.amazon-photos-installed"
APP="$WINEPREFIX/drive_c/users/abc/AppData/Local/Amazon Drive/AmazonPhotos.exe"
WEBVIEW2_KEY='HKLM\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
WEBVIEW2_VERSION="109.0.1518.140"
MONO_MSI='Z:\opt\amazon-photos\wine-mono-10.4.1-x86.msi'
WEBVIEW2_BOOTSTRAPPER='Z:\opt\amazon-photos\MicrosoftEdgeWebview2Setup.exe'

wv_version() {
  wine reg query "$WEBVIEW2_KEY" /v pv 2>/dev/null | tr -d '\r' | awk '/pv/{print $3; exit}' || true
}

if [ "${FORCE_REINSTALL:-false}" != "true" ] && [ -f "$MARKER" ] && [ -f "$APP" ]; then
  log "already installed ($MARKER); nothing to do"
  exit 0
fi

log "waiting for X display ${DISPLAY}"
for _ in $(seq 1 180); do
  if xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
if ! xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
  log "ERROR: display ${DISPLAY} did not become available"
  exit 1
fi

mkdir -p "$(dirname "$WINEPREFIX")"

# 1. Create and prepare the Wine prefix if needed.
if [ ! -d "$WINEPREFIX/drive_c" ]; then
  log "creating Wine prefix at $WINEPREFIX"
  # Suppress the interactive Wine Mono/Gecko dialogs while bootstrapping.
  WINEDLLOVERRIDES="mscoree,mshtml=" wineboot -u
  log "installing winetricks prerequisites (corefonts, ucrtbase2019, vcrun2019)"
  # NOTE: ucrtbase2019 leaves the prefix at Windows 7, so set win10 afterwards.
  WINEDLLOVERRIDES="mscoree,mshtml=" winetricks -q corefonts ucrtbase2019 vcrun2019
  WINEDLLOVERRIDES="mscoree,mshtml=" winetricks -q win10
fi

# Make sure the prefix is Windows 10 even when reusing an older prefix.
CURRENT_PRODUCT=$(wine reg query 'HKLM\Software\Microsoft\Windows NT\CurrentVersion' /v ProductName 2>/dev/null | tr -d '\r' | awk '/ProductName/{$1=""; $2=""; sub(/^[ \t]+/,""); print}' || true)
if [ "$CURRENT_PRODUCT" != "Microsoft Windows 10" ]; then
  log "setting prefix Windows version to win10 (was: ${CURRENT_PRODUCT:-unknown})"
  WINEDLLOVERRIDES="mscoree,mshtml=" winetricks -q win10
fi

# 2. Wine Mono: the outer AmazonPhotosSetup.exe is a managed .NET program.
if [ ! -d "$WINEPREFIX/drive_c/windows/mono/mono-2.0" ]; then
  log "installing Wine Mono 10.4.1"
  wine msiexec /i "$MONO_MSI" /qn
fi

# 3. WebView2 109 selection: run MicrosoftEdgeWebview2Setup.exe/msedgewebview2.exe
#    as Windows 7 so the Evergreen bootstrapper installs WebView2 109.
log "setting Wine AppDefaults Version=win7 for WebView2 executables"
for app in MicrosoftEdgeWebview2Setup.exe MicrosoftEdgeUpdate.exe msedgewebview2.exe; do
  wine reg add "HKCU\\Software\\Wine\\AppDefaults\\${app}" /v Version /t REG_SZ /d win7 /f >/dev/null
done

# 4. Run the Amazon Photos installer wizard and click Install.
INSTALLER="${AMAZON_PHOTOS_SETUP:-}"
if [ -z "$INSTALLER" ]; then
  for candidate in /winapps/AmazonPhotosSetup.exe /config/winapps/AmazonPhotosSetup.exe "$HOME/AmazonPhotosSetup.exe"; do
    if [ -f "$candidate" ]; then
      INSTALLER="$candidate"
      break
    fi
  done
fi
if [ -z "$INSTALLER" ] || [ ! -f "$INSTALLER" ]; then
  log "ERROR: AmazonPhotosSetup.exe not found. Mount it at /winapps/AmazonPhotosSetup.exe (see README)."
  exit 1
fi

# If the app is not installed yet, run the Amazon Photos installer wizard.
if [ ! -f "$APP" ]; then
  log "launching installer: $INSTALLER"
  wine "$INSTALLER" >/tmp/amazon-photos-setup.log 2>&1 &
  setup_pid=$!

  wid=""
  for _ in $(seq 1 120); do
    wid=$(xdotool search --name '^Amazon Photos Installer$' 2>/dev/null | head -n1 || true)
    if [ -n "$wid" ]; then
      break
    fi
    if ! kill -0 "$setup_pid" 2>/dev/null && [ -z "$wid" ]; then
      # wine may have returned while start.exe keeps the window process alive; keep polling briefly
      :
    fi
    sleep 1
  done
  if [ -z "$wid" ]; then
    log "ERROR: Amazon Photos installer window did not appear"
    tail -n 30 /tmp/amazon-photos-setup.log || true
    exit 1
  fi
  sleep 1
  eval "$(xdotool getwindowgeometry --shell "$wid")"
  click_x=$((X + WIDTH * 453 / 594))
  click_y=$((Y + HEIGHT * 265 / 288))
  log "clicking Install at ${click_x},${click_y} (window ${WIDTH}x${HEIGHT}+${X}+${Y})"
  xdotool mousemove "$click_x" "$click_y" click 1

  log "waiting for AmazonPhotos.exe to be installed (inner setup runs unattended)"
  for _ in $(seq 1 600); do
    if [ -f "$APP" ]; then
      break
    fi
    sleep 1
  done
  if [ ! -f "$APP" ]; then
    log "ERROR: AmazonPhotos.exe did not appear after installer run"
    tail -n 30 /tmp/amazon-photos-setup.log || true
    exit 1
  fi
  sleep 10
fi

# 5. Verify/force WebView2 109. With the AppDefaults above the installer
#    normally installs 109 directly; this is a safety net if it did not.
wv="$(wv_version)"
if [ "$wv" != "$WEBVIEW2_VERSION" ]; then
  log "WebView2 version is '${wv:-missing}', replacing with ${WEBVIEW2_VERSION}"
  shopt -s nullglob
  for setup in "$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/"*/Installer/setup.exe; do
    win_setup=$(winepath -w "$setup" 2>/dev/null | tr -d '\r' || true)
    if [ -n "$win_setup" ]; then
      log "uninstalling $setup"
      wine "$win_setup" --force-uninstall --uninstall --msedgewebview --system-level >/tmp/webview2-uninstall.log 2>&1 || true
    fi
  done
  shopt -u nullglob
  rm -rf "$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/"[0-9]* 2>/dev/null || true
  rm -rf "$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/SetupMetrics" 2>/dev/null || true
  log "installing WebView2 ${WEBVIEW2_VERSION} from bundled bootstrapper"
  wine "$WEBVIEW2_BOOTSTRAPPER" /silent /install >/tmp/webview2-install.log 2>&1 || true
  sleep 5
  wv="$(wv_version)"
fi

if [ "$wv" != "$WEBVIEW2_VERSION" ]; then
  log "ERROR: WebView2 version is still '${wv:-missing}' (need ${WEBVIEW2_VERSION})"
  exit 1
fi
log "WebView2 runtime OK: ${wv}"

# 6. Stop the app instance the installer may have launched; svc-amazon-photos
#    (or the user) starts a clean instance.
pkill -u "$(id -u)" -f 'AmazonPhotos.exe' 2>/dev/null || true
pkill -u "$(id -u)" -f 'msedgewebview2.exe' 2>/dev/null || true
sleep 2

# 7. Expose /photos (bind-mounted by compose) as drive Y: in the prefix.
if [ -d /photos ]; then
  mkdir -p "$WINEPREFIX/dosdevices"
  ln -sfn /photos "$WINEPREFIX/dosdevices/y:"
  mkdir -p "$HOME/Desktop" "$HOME/.local/share/applications"
  cat > "$HOME/Desktop/Amazon Photos.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Amazon Photos
Comment=Amazon Photos Desktop (Wine)
Exec=/usr/local/bin/amazon-photos
Terminal=false
Categories=Graphics;Photography;
EOF
  chmod +x "$HOME/Desktop/Amazon Photos.desktop"
  cp "$HOME/Desktop/Amazon Photos.desktop" "$HOME/.local/share/applications/amazon-photos.desktop"
fi

printf 'installed_at=%s\nwebview2=%s\namazon_photos=%s\n' \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$wv" "$(dirname "$APP")" > "$HOME/.amazon-photos-install-info"
touch "$MARKER"
log "installation complete"
