# syntax=docker/dockerfile:1
# Amazon Photos Desktop in a web-accessible WINE container, plus OpenSSH.
#
# Base: linuxserver/winegui v4.5.2-ls45 (Selkies 2.3.0, Debian trixie, Wine 11.0)
# Pinned to the upstream release the project was built and verified against.
FROM lscr.io/linuxserver/winegui:v4.5.2-ls45

# WebView2 109.0.1518.140 is the last build that renders its window correctly
# under Wine. The Evergreen bootstrapper selects that build when the Wine
# AppDefaults Version=win7 rules are present (see install-amazon-photos.sh).
ARG MONO_VERSION=10.4.1
ARG WEBVIEW2_BOOTSTRAPPER_URL=https://go.microsoft.com/fwlink/p/?LinkId=2124703

ENV \
    INSTALL_AMAZON_PHOTOS=true \
    AUTOSTART_AMAZON_PHOTOS=true \
    SSH_USER=abc \
    SSH_PORT=22

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      openssh-server \
      curl \
      ca-certificates \
      x11-utils \
      xdotool \
      nano \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /opt/amazon-photos /run/sshd \
 && curl -fsSL -o "/opt/amazon-photos/wine-mono-${MONO_VERSION}-x86.msi" \
      "https://dl.winehq.org/wine/wine-mono/${MONO_VERSION}/wine-mono-${MONO_VERSION}-x86.msi" \
 && curl -fsSL -o /opt/amazon-photos/MicrosoftEdgeWebview2Setup.exe \
      "${WEBVIEW2_BOOTSTRAPPER_URL}"

# Generate en_US.UTF-8 (the locales package and source data are already in the
# base image); adds ~2.9 MiB for /usr/lib/locale/locale-archive.
RUN localedef -i en_US -f UTF-8 en_US.UTF-8

COPY root/ /

RUN chmod +x \
      /usr/local/bin/install-amazon-photos.sh \
      /usr/local/bin/amazon-photos \
      /etc/s6-overlay/s6-rc.d/svc-sshd/run \
      /etc/s6-overlay/s6-rc.d/svc-amazon-install/run \
      /etc/s6-overlay/s6-rc.d/svc-amazon-photos/run \
 && for svc in svc-sshd svc-amazon-install svc-amazon-photos; do \
      mkdir -p "/etc/s6-overlay/s6-rc.d/${svc}/dependencies.d"; \
      touch "/etc/s6-overlay/s6-rc.d/${svc}/dependencies.d/init-services"; \
      touch "/etc/s6-overlay/s6-rc.d/user/contents.d/${svc}"; \
    done
