#!/bin/bash
# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Inside a distribution container, with the source at /src: unpacks the distribution's
# own Plasma Login Manager source, with its patches applied, and checks that
# login-manager/apply.sh fits a Kenning patch to it. Arch doesn't patch it, so there
# the upstream release of the packaged version is used. Prints
# "RESULT <test>: PASS|FAIL|SKIP <detail>".
set -u
result() { echo "RESULT $1: $2${3:+ ($3)}"; }
. /etc/os-release
work=/tmp/plm
mkdir -p "$work" && cd "$work" || exit 1

case "$ID" in
debian | ubuntu)
    export DEBIAN_FRONTEND=noninteractive
    # deb-src entries, in either sources format.
    sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/*.sources 2> /dev/null
    [[ -f /etc/apt/sources.list ]] && sed -n 's/^deb /deb-src /p' /etc/apt/sources.list >> /etc/apt/sources.list
    apt-get update -qq > /tmp/install.log 2>&1 && apt-get install -y -qq --no-install-recommends dpkg-dev patch xz-utils ca-certificates >> /tmp/install.log 2>&1
    if ! apt-cache showsrc plasma-login-manager 2> /dev/null | grep -q '^Version:'; then
        result "source" SKIP "$PRETTY_NAME has no plasma-login-manager"
        exit 0
    fi
    apt-get source -qq plasma-login-manager >> /tmp/install.log 2>&1
    tree=$(find "$work" -maxdepth 1 -type d -name 'plasma-login-manager-*' | head -1)
    ;;
fedora)
    dnf install -y -q --setopt=install_weak_deps=False rpm-build patch 'dnf-command(download)' > /tmp/install.log 2>&1
    if ! dnf download -q --source plasma-login-manager >> /tmp/install.log 2>&1; then
        result "source" SKIP "$PRETTY_NAME has no plasma-login-manager"
        exit 0
    fi
    # -rp unpacks and applies the spec's patches; build dependencies aren't needed for that.
    rpmbuild -rp --nodeps --define "_topdir $work/rpm" ./plasma-login-manager-*.src.rpm >> /tmp/install.log 2>&1
    tree=$(find "$work/rpm/BUILD" -maxdepth 3 -type f -name CMakeLists.txt -path '*plasma-login-manager*' -printf '%h\n' 2> /dev/null | head -1)
    ;;
arch)
    pacman -Syu --noconfirm --needed patch curl > /tmp/install.log 2>&1
    version=$(pacman -Si plasma-login-manager 2> /dev/null | sed -n 's/^Version *: \([0-9.]*\).*/\1/p')
    if [[ -z $version ]]; then
        result "source" SKIP "Arch has no plasma-login-manager"
        exit 0
    fi
    curl -fsSL --retry 3 -o plm.tar.xz "https://download.kde.org/stable/plasma/$version/plasma-login-manager-$version.tar.xz" >> /tmp/install.log 2>&1 &&
        tar -xf plm.tar.xz
    tree=$work/plasma-login-manager-$version
    ;;
*)
    result "source" SKIP "unknown distribution $ID"
    exit 0
    ;;
esac

if [[ -z ${tree:-} || ! -f $tree/CMakeLists.txt ]]; then
    result "source" FAIL "could not unpack plasma-login-manager"
    tail -5 /tmp/install.log | sed 's/^/   /'
    exit 1
fi
result "source" PASS "${tree##*/}"
command -v patch > /dev/null || { result "patch fits" FAIL "patch isn't installed"; tail -5 /tmp/install.log | sed 's/^/   /'; exit 1; }

out=$(bash /src/login-manager/apply.sh "$tree" 2>&1)
if [[ $? -eq 0 ]]; then
    result "patch fits" PASS "${out##*/}"
else
    result "patch fits" FAIL "$out"
    exit 1
fi
