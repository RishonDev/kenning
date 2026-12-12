#!/bin/bash
# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Fedora's own Plasma Login Manager with Kenning's patch, as a source or binary package:
#   packaging/rpm/login-manager.sh srpm | rpm <output dir> [fedora release]
#
# It keeps Fedora's name and version, and adds ".kenning<version>" to the release. So it
# replaces Fedora's package, and Fedora's next update replaces it: the login screen then
# asks for the password until Kenning's build of that version is installed, and is never
# held back from a security update.
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$(dirname "$(dirname "$here")")
what=${1:-}
out=${2:-}
release=${3:-}
[[ $what =~ ^(srpm|rpm)$ && -d $out ]] || { echo "usage: $0 srpm|rpm <output dir>" >&2; exit 1; }
out=$(readlink -f "$out")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
top=$work/rpmbuild
mkdir -p "$top"/{SOURCES,SPECS}

# Plain "dnf download --source" takes the newest, updates included. A release takes that
# Fedora's instead, as COPR does: one source package for all its Fedora releases.
(cd "$work" && dnf download -q --source ${release:+--releasever="$release"} plasma-login-manager)
rpm -i --define "_topdir $top" "$work"/plasma-login-manager-*.src.rpm 2> /dev/null
spec=$top/SPECS/plasma-login-manager.spec
version=$(awk '/^Version:/ { print $2 }' "$here/kenning.spec")
stock=$(awk '/^Release:/ { print $2; exit }' "$spec")

# The patches and the scan animation they add, as login-manager/apply.sh expects them.
tar -C "$root" -czf "$top/SOURCES/kenning-login-manager.tar.gz" login-manager kcm/src/ui/FaceScanIndicator.qml

python3 -I - "$spec" "$version" "$stock" <<'PY'
import re
import sys

path, version, stock = sys.argv[1:]
text = open(path).read()


def edit(pattern, replacement):
    global text
    text, count = re.subn(pattern, lambda match: match.expand(replacement), text, count=1, flags=re.M)
    if not count:
        sys.exit(f"kenning: Fedora's plasma-login-manager.spec has no line matching {pattern}")


edit(r"^(Release:\s*\S+)$", rf"\g<1>.kenning{version}")
# Fedora's kcm-plasmalogin asks for exactly Fedora's release, and needn't be replaced.
edit(
    r"^(Source0:.*)$",
    "\\g<1>\nSource9000: kenning-login-manager.tar.gz\n"
    f"Provides: plasma-login-manager = %{{version}}-{stock}\n"
    f"Provides: plasma-login-manager%{{?_isa}} = %{{version}}-{stock}\n"
    f"Provides: plasma-login-manager-kenning = {version}",
)
edit(
    r"^(%autosetup.*)$",
    "\\g<1>\nmkdir ../kenning-login-manager && tar -xf %{SOURCE9000} -C ../kenning-login-manager\n"
    "bash ../kenning-login-manager/login-manager/apply.sh .",
)
# Tells Kenning's settings page that this login manager supports face unlock.
edit(
    r"^(%cmake_install)$",
    "\\g<1>\nmkdir -p %{buildroot}%{_datadir}/kenning\n"
    "echo 'plasma-login-manager-kenning %{version}' > %{buildroot}%{_datadir}/kenning/login-manager",
)
edit(r"^(%files -f plasma_login\.lang)$", r"\g<1>" + "\n%dir %{_datadir}/kenning\n%{_datadir}/kenning/login-manager")
open(path, "w").write(text)
PY

if [[ $what == srpm ]]; then
    rpmbuild -bs --define "_topdir $top" "$spec" > "$work/log" 2>&1 || { cat "$work/log" >&2; exit 1; }
    cp "$top"/SRPMS/*.src.rpm "$out/"
else
    rpmbuild -bb --define "_topdir $top" --define "debug_package %{nil}" "$spec" > "$work/log" 2>&1 || { tail -30 "$work/log" >&2; exit 1; }
    cp "$top"/RPMS/*/plasma-login-manager-*.rpm "$out/"
fi
