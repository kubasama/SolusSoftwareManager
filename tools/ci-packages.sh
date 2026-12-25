#!/bin/sh
# Installs what building and testing needs on Ubuntu or Debian. Run as root.
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -qy --no-install-recommends \
    build-essential valac meson ninja-build pkg-config python3 gettext git \
    libgtk-3-dev libjson-glib-dev libflatpak-dev \
    flatpak ostree dbus xvfb xauth desktop-file-utils libglib2.0-bin shared-mime-info adwaita-icon-theme librsvg2-common
