#!/bin/bash
# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Builds and tests Kenning inside a distribution container (see run.sh). The
# source is mounted read-only at /src. Covers building, loading the networks with
# the distribution's OpenCV, the service protocol and access rules, the PAM module
# and pam-tidy; with KENNING_CAMERA (fake-camera.sh), also Set Up and signing in. Prints "RESULT <test>: PASS|FAIL|SKIP <detail>".
set -u

result() { echo "RESULT $1: $2${3:+ ($3)}"; }
. /etc/os-release
echo "== $PRETTY_NAME"

# --- dependencies ---------------------------------------------------------------
# A cached image (run.sh) has them already, along with the last run's build.
if [[ ${KENNING_DEPS_INSTALLED:-} == 1 ]]; then
    rm -rf /tmp/build /tmp/kenning /tmp/pamcopy /tmp/kdir
    true
else
case "$ID" in
debian | ubuntu)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y -qq --no-install-recommends \
        build-essential cmake extra-cmake-modules pkg-config gettext python3 \
        qt6-base-dev qt6-declarative-dev libopencv-dev libpam0g-dev libsystemd-dev systemd libarchive-dev \
        libkf6auth-dev libkf6config-dev libkf6coreaddons-dev libkf6i18n-dev libkf6kcmutils-dev libkirigami-dev \
        libkf6dbusaddons-dev libkf6windowsystem-dev libpolkit-qt6-1-dev \
        > /tmp/deps.log 2>&1
    ;;
fedora)
    dnf install -y -q --setopt=install_weak_deps=False gcc-c++ cmake extra-cmake-modules pkgconf gettext python3 util-linux \
        qt6-qtbase-devel qt6-qtdeclarative-devel opencv-devel pam-devel systemd systemd-devel libarchive-devel \
        kf6-kauth-devel kf6-kconfig-devel kf6-kcoreaddons-devel kf6-ki18n-devel kf6-kcmutils-devel kf6-kirigami-devel \
        kf6-kdbusaddons-devel kf6-kwindowsystem-devel polkit-qt6-1-devel \
        > /tmp/deps.log 2>&1
    ;;
opensuse-tumbleweed | opensuse*)
    zypper -n -q install -y --no-recommends gcc-c++ cmake kf6-extra-cmake-modules pkgconf gettext-tools python3 \
        qt6-base-devel qt6-declarative-devel opencv-devel pam-devel systemd-devel \
        kf6-kauth-devel kf6-kconfig-devel kf6-kcoreaddons-devel kf6-ki18n-devel kf6-kcmutils-devel kf6-kirigami-devel \
        kf6-kdbusaddons-devel kf6-kwindowsystem-devel polkit-qt6-1-devel \
        > /tmp/deps.log 2>&1
    ;;
arch)
    pacman -Syu --noconfirm --needed base-devel cmake extra-cmake-modules python \
        qt6-base qt6-declarative opencv pam systemd libarchive kauth kconfig kcoreaddons ki18n kcmutils kirigami \
        kdbusaddons kwindowsystem polkit-qt6 \
        > /tmp/deps.log 2>&1
    ;;
*)
    result dependencies FAIL "unknown distribution $ID"
    exit 1
    ;;
esac
fi
deps=$?
[[ $deps -eq 0 ]] && result dependencies PASS || { result dependencies FAIL "see deps.log"; tail -15 /tmp/deps.log; exit 1; }
opencv=$(for m in opencv5 opencv4 opencv; do pkg-config --modversion $m 2>/dev/null && break; done)
echo "   OpenCV ${opencv:-unknown}, Qt $(pkg-config --modversion Qt6Core 2>/dev/null)"

# --- build ----------------------------------------------------------------------
T=/tmp/kenning
mkdir -p $T/etc/models $T/share/models $T/pam
# One top-level build, as the packages do; the engine is built and checked first.
if cmake -S /src -B /tmp/build -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DKENNING_NETWORKS_DIR=/src \
        -DKENNING_SYSCONFDIR=$T/etc -DKENNING_DATADIR=$T/share -DKENNING_SOCKET=$T/k.sock > /tmp/build.log 2>&1 &&
    cmake --build /tmp/build -j"$(nproc)" --target kenning pam_kenning >> /tmp/build.log 2>&1; then
    result "build engine" PASS
else
    result "build engine" FAIL
    grep -m5 -E "error|Error" /tmp/build.log
fi

if cmake --build /tmp/build -j"$(nproc)" >> /tmp/build.log 2>&1; then
    result "build settings page" PASS
else
    result "build settings page" FAIL
    grep -m5 -E "error|Error|Could not find" /tmp/build.log
fi

# Unit tests, in their own build so the one above stays as the packages build it.
if cmake -S /src -B /tmp/build-tests -DBUILD_TESTING=ON -DKENNING_NETWORKS_DIR=/src > /tmp/tests.log 2>&1 &&
    cmake --build /tmp/build-tests -j"$(nproc)" >> /tmp/tests.log 2>&1 &&
    (cd /tmp/build-tests && QT_QPA_PLATFORM=offscreen ctest --output-on-failure >> /tmp/tests.log 2>&1); then
    result "unit tests" PASS "$(grep -o '[0-9]*% tests passed.*' /tmp/tests.log | tail -1)"
else
    result "unit tests" FAIL "$(grep -E 'FAIL|Failed|error' /tmp/tests.log | head -3 | tr '\n' ' ')"
fi

# The settings page looks for pam_kenning.so where a /usr build installs it, which must be
# where this distribution's PAM loads modules from.
pam_unix=$(find /usr/lib /usr/lib64 /lib /lib64 -name pam_unix.so 2>/dev/null | head -1)
if [[ -z $pam_unix ]]; then
    result "PAM module directory" SKIP "no pam_unix.so"
elif cmake -S /src -B /tmp/build-usr -DCMAKE_INSTALL_PREFIX=/usr -DKENNING_BUILD_SETTINGS=OFF -DKENNING_NETWORKS_DIR=/src > /tmp/build-usr.log 2>&1; then
    pam_dir=$(sed -n 's/^KENNING_PAM_DIR:PATH=//p' /tmp/build-usr/CMakeCache.txt)
    [[ $(readlink -f "$pam_dir") == $(readlink -f "$(dirname "$pam_unix")") ]] &&
        result "PAM module directory" PASS "$pam_dir" ||
        result "PAM module directory" FAIL "built for $pam_dir, PAM modules are in $(dirname "$pam_unix")"
else
    result "PAM module directory" FAIL "configure failed"
fi

K=/tmp/build/engine/native/kenning
[[ -x $K ]] || exit 1
cp /src/engine/native/config.ini $T/etc/config.ini
cp /src/*.onnx $T/share/models/ 2>/dev/null

# --- networks ---------------------------------------------------------------------
# No camera, so the scan stops at opening it; the networks still load in parallel.
# A scan only starts for someone with a face model: use a dummy one for root.
# --as-root: the service isn't running yet, so the scan runs in this process.
python3 -c "import json; print(json.dumps([{'id': 0, 'label': 'dummy', 'time': 0, 'data': [[0.0] * 128]}]))" > $T/etc/models/root.dat
out=$($K test --as-root 2>&1)
code=$? # before rm, which would replace it
rm -f $T/etc/models/root.dat
if [[ $code -lt 128 ]] && grep -q "not possible to open camera" <<< "$out"; then
    result "load networks" PASS "OpenCV $opencv"
else
    result "load networks" FAIL "$(tail -2 <<< "$out" | tr '\n' ' ')"
fi

# --- service ----------------------------------------------------------------------
ask() { # user-to-run-as request
    runuser -u "$1" -- python3 -I -c "
import socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect('$T/k.sock')
s.sendall(sys.argv[1].encode()); print(s.recv(16).decode().strip())" "$2" 2>&1
}
chmod 755 /tmp $T
mkdir -p /run/kenning
rm -f /run/kenning/failures /run/kenning/signed-in
$K daemon & daemon=$!
sleep 1
chmod 666 $T/k.sock 2>/dev/null
check() { # name expected actual
    [[ $3 == "$2" ]] && result "$1" PASS || result "$1" FAIL "expected $2, got $3"
}
# No login session here, as right after a restart: refused until a password sign-in. (has-model
# answers "no model" first, and root has none here.)
check "service: password first after a restart" 16 "$(ask root $'password-first root\n')"
check "service: login screen asks password-first" 16 "$(ask nobody $'password-first root\n')"
check "service: password-first, unknown user" 12 "$(ask nobody $'password-first no-such-user\n')"
sed -i 's/^password_after_boot *=.*/password_after_boot = false/' $T/etc/config.ini
check "service: password-first when not required" 0 "$(ask nobody $'password-first root\n')"
check "service: has-model, no model" 10 "$(ask root $'has-model root\n')"
check "service: compare, no model" 10 "$(ask root $'compare root\n')"
check "service: malformed request" 12 "$(ask root $'bogus\n')"
check "service: other user's face refused" 12 "$(ask nobody $'has-model root\n')"

# A client sending its request a byte at a time must not hold up anyone else.
out=$(python3 -I - "$T/k.sock" <<'PY'
import socket, sys, threading, time
path = sys.argv[1]
def trickle(times):
    s = socket.socket(socket.AF_UNIX); s.connect(path); start = time.monotonic()
    try:
        for ch in "has-model root":
            s.send(ch.encode()); time.sleep(0.4)
    except OSError:
        pass
    times.append(time.monotonic() - start)
times = []
thread = threading.Thread(target=trickle, args=(times,)); thread.start(); time.sleep(0.3)
s = socket.socket(socket.AF_UNIX); s.settimeout(10); s.connect(path); start = time.monotonic()
s.sendall(b"has-model root\n"); s.recv(16)
waited = time.monotonic() - start
thread.join()
print(f"{waited:.2f} {times[0]:.1f}")
PY
)
read -r waited trickled <<< "$out"
python3 -c "import sys; sys.exit(0 if $waited < 0.5 and $trickled < 4 else 1)" 2>/dev/null &&
    result "service: slow client doesn't block others" PASS "answered in ${waited}s; slow one cut off after ${trickled}s" ||
    result "service: slow client doesn't block others" FAIL "answered in ${waited:-?}s; slow one held ${trickled:-?}s"

# --- PAM module -------------------------------------------------------------------
cat > /tmp/pamharness.c <<'C'
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>
static int conv(int n, const struct pam_message **msg, struct pam_response **resp, void *d) {
    *resp = calloc(n, sizeof(struct pam_response));
    for (int i = 0; i < n; i++) printf("message: %s\n", msg[i]->msg);
    return PAM_SUCCESS;
}
int main(int argc, char **argv) {
    struct pam_conv c = {conv, NULL}; pam_handle_t *h;
    if (pam_start_confdir("kenning-test", argv[1], &c, argv[2], &h) != PAM_SUCCESS) return 2;
    int r = pam_authenticate(h, 0);
    printf("result: %s\n", pam_strerror(h, r)); pam_end(h, r); return 0;
}
C
if gcc -o /tmp/pamharness /tmp/pamharness.c -lpam 2> /tmp/harness.log; then
    printf 'auth sufficient /tmp/build/engine/native/pam_kenning.so\nauth required pam_deny.so\n' > $T/pam/kenning-test
    sed -i 's/^disabled *=.*/disabled = false/' $T/etc/config.ini
    out=$(/tmp/pamharness root $T/pam)
    grep -q "Attempting" <<< "$out" && result "PAM: no face model, no scan" FAIL "$out" || result "PAM: no face model, no scan" PASS

    # Wrong typed passwords are reported to the service when PAM ends; face-only stacks and
    # attempts without a typed password are not. Like Plasma's lock screen, it sets a
    # PAM_FAIL_DELAY function, which must get the application's own appdata_ptr (#10).
    cat > /tmp/pamtries.c <<'C'
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static const char *password;
static int mine;
static void fail_delay(int status, unsigned delay, void *d) {
    printf("fail delay: %s\n", d == &mine ? "own appdata" : "wrong appdata");
}
static int conv(int n, const struct pam_message **msg, struct pam_response **resp, void *d) {
    *resp = calloc(n, sizeof(struct pam_response));
    for (int i = 0; i < n; i++)
        if (msg[i]->msg_style == PAM_PROMPT_ECHO_OFF) (*resp)[i].resp = strdup(password);
    return PAM_SUCCESS;
}
int main(int argc, char **argv) { /* confdir service user password tries */
    struct pam_conv c = {conv, &mine}; pam_handle_t *h; password = argv[4];
    if (pam_start_confdir(argv[2], argv[3], &c, argv[1], &h) != PAM_SUCCESS) return 2;
    pam_set_item(h, PAM_FAIL_DELAY, (const void *)fail_delay);
    int r = PAM_AUTH_ERR;
    for (int i = 0; i < atoi(argv[5]) && r != PAM_SUCCESS; i++) r = pam_authenticate(h, 0);
    pam_end(h, r); return r == PAM_SUCCESS ? 0 : 1;
}
C
    if gcc -o /tmp/pamtries /tmp/pamtries.c -lpam 2>> /tmp/harness.log &&
        { id kt > /dev/null 2>&1 || { useradd -m kt && echo 'kt:right-password' | chpasswd; } 2>> /tmp/harness.log; }; then
        printf 'auth sufficient /tmp/build/engine/native/pam_kenning.so\nauth required pam_unix.so\n' > $T/pam/kenning-password
        printf 'auth [success=done default=die] /tmp/build/engine/native/pam_kenning.so\nauth required pam_deny.so\n' > $T/pam/kenning-face
        passwords() { python3 -I -c "
import sys
for line in open('/run/kenning/failures'):
    f = line.split()
    if f and f[0] == sys.argv[1]: print(len(f) - 1 - f.index('p')); break
else: print(0)" "$(id -u kt)" 2>/dev/null || echo 0; }
        delays=$(/tmp/pamtries $T/pam kenning-password kt wrong 1)
        check "PAM: wrong password counted" 1 "$(passwords)"
        delays+=$'\n'$(/tmp/pamtries $T/pam kenning-face kt '' 1)
        if grep -q "wrong appdata" <<< "$delays"; then
            result "PAM: fail delay gets the application's appdata (#10)" FAIL "$(sort <<< "$delays" | uniq -c | tr '\n' ' ')"
        elif grep -q "own appdata" <<< "$delays"; then
            result "PAM: fail delay gets the application's appdata (#10)" PASS
        else
            result "PAM: fail delay gets the application's appdata (#10)" FAIL "never called"
        fi
        /tmp/pamtries $T/pam kenning-password kt wrong 3
        check "PAM: three tries on one handle (sudo) counted" 4 "$(passwords)"
        /tmp/pamtries $T/pam kenning-password kt right-password 1
        check "PAM: right password not counted" 4 "$(passwords)"
        /tmp/pamtries $T/pam kenning-password kt '' 1
        check "PAM: no typed password not counted" 4 "$(passwords)"
        /tmp/pamtries $T/pam kenning-face kt wrong 1
        check "PAM: face-only stack not counted" 4 "$(passwords)"
    else
        result "PAM: wrong passwords" SKIP "no test user or harness: $(tail -1 /tmp/harness.log)"
    fi

    kill $daemon 2>/dev/null; wait $daemon 2>/dev/null
    out=$(/tmp/pamharness root $T/pam)
    grep -q "Authentication failure" <<< "$out" && result "PAM: service down, password fallback" PASS || result "PAM: service down, password fallback" FAIL "$out"
else
    result "PAM harness" SKIP "pam_start_confdir unavailable: $(head -1 /tmp/harness.log)"
    kill $daemon 2>/dev/null
fi

# --- signing in with a camera -------------------------------------------------------
# With a fake camera from the host (fake-camera.sh): the service started by socket
# activation, Set Up through the service, and PAM's face stack against a real picture.
if [[ -z ${KENNING_CAMERA:-} ]]; then
    result "sign-in with a camera" SKIP "no KENNING_CAMERA; see fake-camera.sh"
elif [[ ! -c $KENNING_CAMERA || ! -x /tmp/pamtries ]] || ! id kt > /dev/null 2>&1; then
    result "sign-in with a camera" SKIP "no camera device, PAM harness or test user"
else
    kill $daemon 2> /dev/null; wait $daemon 2> /dev/null
    id kenning > /dev/null 2>&1 || useradd -r -M -s /usr/sbin/nologin kenning 2> /dev/null || useradd -r kenning
    sed -i -e "s|^device_path *=.*|device_path = $KENNING_CAMERA|" -e 's/^colour *=.*/colour = true/' \
        -e 's/^abort_if_lid_closed *=.*/abort_if_lid_closed = false/' -e 's/^password_after_boot *=.*/password_after_boot = false/' \
        -e 's/^max_failures *=.*/max_failures = 2/' -e 's/^max_password_failures *=.*/max_password_failures = 0/' \
        -e 's/^disabled *=.*/disabled = false/' $T/etc/config.ini
    rm -f $T/k.sock /run/kenning/failures /run/kenning/signed-in $T/etc/models/*.dat
    if command -v systemd-socket-activate > /dev/null; then
        systemd-socket-activate -l $T/k.sock $K daemon 2> /tmp/activated.log & daemon=$!
        how="socket-activated"
    else
        $K daemon 2> /tmp/activated.log & daemon=$!
        how="started by hand: no systemd-socket-activate"
    fi
    sleep 1
    check "camera: service answers ($how)" 10 "$(ask root $'has-model kt\n')"

    out=$($K -U kt add Astronaut 2>&1)
    if [[ $? -eq 0 && $out == *"Face model saved"* ]]; then
        encodings=$(python3 -I -c "import json, sys; m = json.load(open(sys.argv[1])); print(len(m[0]['data']))" $T/etc/models/kt.dat 2> /dev/null)
        result "camera: Set Up through the service" PASS "${encodings:-?} encodings; $(grep -c Skipped <<< "$out") turns skipped (a still picture)"
    else
        result "camera: Set Up through the service" FAIL "$(tail -3 <<< "$out" | tr '\n' ' ')"
    fi
    [[ $(stat -c %U $T/etc/models/kt.dat 2> /dev/null) == kenning ]] &&
        result "camera: model belongs to the service user" PASS || result "camera: model belongs to the service user" FAIL

    /tmp/pamtries $T/pam kenning-face kt '' 1
    check "camera: face sign-in (PAM)" 0 $?

    # Someone else's face model: the picture is seen and not recognized, which counts.
    python3 -I -c "
import json, random
v = [random.gauss(0, 1) for _ in range(128)]; n = sum(x * x for x in v) ** 0.5
print(json.dumps([{'id': 0, 'label': 'other', 'time': 0, 'data': [[x / n for x in v]]}]))" > $T/etc/models/root.dat
    /tmp/pamtries $T/pam kenning-face root '' 1
    check "camera: wrong face refused" 1 $?
    /tmp/pamtries $T/pam kenning-face root '' 1
    check "camera: locked after max_failures" 14 "$(ask root $'has-model root\n')"

    # Hanging up during Set Up stops the scan; the service carries on.
    out=$(python3 -I - "$T/k.sock" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.settimeout(30); s.connect(sys.argv[1])
s.sendall(b"enroll kt Hangup\n")
first = s.makefile().readline().strip()
s.close(); start = time.monotonic()
s = socket.socket(socket.AF_UNIX); s.settimeout(30); s.connect(sys.argv[1])
s.sendall(b"has-model kt\n"); reply = s.recv(16).decode().strip()
print(f"{first[:1]} {reply} {time.monotonic() - start:.1f}")
PY
)
    read -r first reply waited <<< "$out"
    [[ $first == '#' && $reply == 0 ]] && python3 -c "import sys; sys.exit(0 if $waited < 3 else 1)" 2> /dev/null &&
        result "camera: hanging up cancels Set Up" PASS "next answer after ${waited}s" ||
        result "camera: hanging up cancels Set Up" FAIL "got '${out}'"
    kill $daemon 2> /dev/null; wait $daemon 2> /dev/null
    rm -f $T/etc/models/*.dat
fi

# --- pam-tidy against this distribution's PAM layout --------------------------------
mkdir -p /tmp/pamcopy /tmp/kdir/models
cp -a /etc/pam.d/. /tmp/pamcopy/ 2>/dev/null
touch /tmp/kdir/models/someone.dat
vendor=/usr/lib/pam.d
[[ -d $vendor ]] || vendor=/etc/pam.d
out=$(PAM_DIR=/tmp/pamcopy VENDOR_PAM_DIR=$vendor KENNING_DIR=/tmp/kdir bash /src/packaging/pam-tidy migrate 2>&1)
enabled=$(grep -l "pam_kenning.so" /tmp/pamcopy/* 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
if [[ -n $enabled ]]; then
    result "pam-tidy migrate" PASS "face enabled in: $enabled"
elif ! ls /etc/pam.d/{plasmalogin,kde,sudo} $vendor/{plasmalogin,kde,sudo} > /dev/null 2>&1; then
    result "pam-tidy migrate" SKIP "no plasmalogin, kde or sudo PAM file in this container"
else
    result "pam-tidy migrate" FAIL "$out"
fi
PAM_DIR=/tmp/pamcopy bash /src/packaging/pam-tidy remove > /dev/null 2>&1
grep -lq "pam_kenning.so" /tmp/pamcopy/* 2>/dev/null && result "pam-tidy remove" FAIL || result "pam-tidy remove" PASS

# Howdy stays wherever this distribution keeps PAM modules, and goes when it's gone.
pam_dir=$(dirname "$(find /usr/lib /usr/lib64 /lib /lib64 -name pam_unix.so 2>/dev/null | head -1)")
rm -rf /tmp/pamhowdy && mkdir -p /tmp/pamhowdy
printf 'auth sufficient pam_howdy.so\nauth include system-auth\n' > /tmp/pamhowdy/sudo
touch "$pam_dir/pam_howdy.so"
PAM_DIR=/tmp/pamhowdy LOCKSCREEN_DIR=/nonexistent bash /src/packaging/pam-tidy tidy > /dev/null 2>&1
grep -q pam_howdy.so /tmp/pamhowdy/sudo && result "pam-tidy keeps installed Howdy" PASS "$pam_dir" || result "pam-tidy keeps installed Howdy" FAIL "$pam_dir"
rm -f "$pam_dir/pam_howdy.so"
PAM_DIR=/tmp/pamhowdy LOCKSCREEN_DIR=/nonexistent bash /src/packaging/pam-tidy tidy > /dev/null 2>&1
grep -q pam_howdy.so /tmp/pamhowdy/sudo && result "pam-tidy drops removed Howdy" FAIL || result "pam-tidy drops removed Howdy" PASS

# Debian and Ubuntu keep auth lines in common-auth: face unlock goes in front of the include.
rm -rf /tmp/pamdeb && mkdir -p /tmp/pamdeb
printf '#%%PAM-1.0\nsession required pam_limits.so\n@include common-auth\n@include common-account\n' > /tmp/pamdeb/kde
printf '#%%PAM-1.0\nsession required pam_limits.so\n' > /tmp/pamdeb/kde-noauth
PAM_DIR=/tmp/pamdeb LOCKSCREEN_DIR=/nonexistent bash /src/packaging/pam-tidy lockscreen on > /dev/null 2>&1
[[ $(grep -v '^#' /tmp/pamdeb/kde | sed -n 2p) == *pam_kenning.so* && $(grep -v '^#' /tmp/pamdeb/kde | sed -n 3p) == "@include common-auth" ]] &&
    result "pam-tidy: before @include common-auth" PASS || result "pam-tidy: before @include common-auth" FAIL "$(tr '\n' '|' < /tmp/pamdeb/kde)"
# Plasma 6.8's Face method: kde-face is built from kde-fingerprint, which names pam_fprintd.so
# (Arch) or reaches it through a substack of fingerprint-auth (Fedora's authselect layout).
rm -rf /tmp/pamface && mkdir -p /tmp/pamface/ls /tmp/pamface/arch /tmp/pamface/fedora /tmp/pamface/vendor
echo AuthenticatorModel > /tmp/pamface/ls/LockScreenUi.qml
echo kde-face > /tmp/pamface/greeter
printf '#%%PAM-1.0\nauth requisite pam_nologin.so\n-auth required pam_fprintd.so\nauth required pam_env.so\naccount include system-local-login\n' > /tmp/pamface/arch/kde-fingerprint
printf '#%%PAM-1.0\nauth substack fingerprint-auth\nauth include postlogin\naccount include fingerprint-auth\nsession include postlogin\n' > /tmp/pamface/fedora/kde-fingerprint
for layout in arch fedora; do
    printf 'auth include system-auth\n' > /tmp/pamface/$layout/kde
    PAM_DIR=/tmp/pamface/$layout VENDOR_PAM_DIR=/tmp/pamface/vendor LOCKSCREEN_DIR=/tmp/pamface/ls GREETER=/tmp/pamface/greeter \
        bash /src/packaging/pam-tidy lockscreen on > /dev/null 2>&1
    face=$(grep -v '^#' /tmp/pamface/$layout/kde-face 2> /dev/null | awk '{ print $NF }' | tr '\n' ' ')
    case $layout in
    arch) expected="pam_nologin.so pam_kenning.so pam_deny.so pam_env.so system-local-login " ;;
    fedora) expected="pam_kenning.so pam_deny.so postlogin fingerprint-auth postlogin " ;;
    esac
    [[ $face == "$expected" ]] && ! grep -q pam_kenning.so /tmp/pamface/$layout/kde &&
        result "pam-tidy: kde-face from $layout's kde-fingerprint" PASS ||
        result "pam-tidy: kde-face from $layout's kde-fingerprint" FAIL "got '$face'"
done
# sudo's finger after the face ("on", Start with Face) or in front of it ("first", Start with
# Fingerprint), on this distribution's sudo: both in front of the password, either way round.
if [[ -f /etc/pam.d/sudo || -f $vendor/sudo ]]; then
    rm -rf /tmp/pamsudo /tmp/pamsudo-originals && mkdir -p /tmp/pamsudo
    cp -a /etc/pam.d/. /tmp/pamsudo/ 2> /dev/null
    [[ -f /tmp/pamsudo/sudo ]] || cp "$vendor/sudo" /tmp/pamsudo/sudo
    # Face unlock as the settings page adds it, on its own: in front of the first auth line.
    awk '!($0 !~ /^[[:space:]]*#/ && /pam_kenning\.so/)' /tmp/pamsudo/sudo > /tmp/pamsudo/sudo.new && mv /tmp/pamsudo/sudo.new /tmp/pamsudo/sudo
    awk '!done && /^[[:space:]]*(-?auth[[:space:]]|@include[[:space:]]+common-auth)/ { print "auth       sufficient                  pam_kenning.so"; done = 1 } { print }' \
        /tmp/pamsudo/sudo > /tmp/pamsudo/sudo.new && mv /tmp/pamsudo/sudo.new /tmp/pamsudo/sudo
    sudo_finger() { PAM_DIR=/tmp/pamsudo VENDOR_PAM_DIR=$vendor KENNING_PAM_ORIGINALS=/tmp/pamsudo-originals bash /src/packaging/pam-tidy sudo-fingerprint "$1" 2>&1; }
    # Kenning's lines in order, then whether they come before every other auth line.
    sudo_order() {
        local auth
        auth=$(grep -Ev '^[[:space:]]*#' /tmp/pamsudo/sudo | grep -E '^[[:space:]]*(-?auth[[:space:]]|@include[[:space:]]+common-auth)')
        echo "$(grep -o 'pam_kenning\.so\( fingerprint\)\?' <<< "$auth" | tr '\n' ' ')$(head -n "$(grep -c pam_kenning <<< "$auth")" <<< "$auth" | grep -vc pam_kenning)"
    }
    sudo_finger on > /dev/null
    [[ $(sudo_order) == "pam_kenning.so pam_kenning.so fingerprint 0" ]] &&
        result "pam-tidy: sudo finger after the face" PASS || result "pam-tidy: sudo finger after the face" FAIL "$(tr '\n' '|' < /tmp/pamsudo/sudo)"
    sudo_finger first > /dev/null
    [[ $(sudo_order) == "pam_kenning.so fingerprint pam_kenning.so 0" ]] &&
        result "pam-tidy: sudo finger in front of the face" PASS || result "pam-tidy: sudo finger in front of the face" FAIL "$(tr '\n' '|' < /tmp/pamsudo/sudo)"
    cp /tmp/pamsudo/sudo /tmp/pamsudo-before
    out=$(sudo_finger first)
    [[ "$(cat /tmp/pamsudo/sudo; echo x)" == "$(cat /tmp/pamsudo-before; echo x)" ]] && [[ -z $out ]] &&
        result "pam-tidy: sudo finger already in place" PASS || result "pam-tidy: sudo finger already in place" FAIL "$out"
    sudo_finger on > /dev/null
    [[ $(sudo_order) == "pam_kenning.so pam_kenning.so fingerprint 0" ]] &&
        result "pam-tidy: sudo finger back after the face" PASS || result "pam-tidy: sudo finger back after the face" FAIL "$(tr '\n' '|' < /tmp/pamsudo/sudo)"
    # Without face unlock for sudo: the finger alone, in front of the password.
    sudo_finger off > /dev/null
    awk '!($0 !~ /^[[:space:]]*#/ && /pam_kenning\.so/)' /tmp/pamsudo/sudo > /tmp/pamsudo/sudo.new && mv /tmp/pamsudo/sudo.new /tmp/pamsudo/sudo
    sudo_finger first > /dev/null
    [[ $(sudo_order) == "pam_kenning.so fingerprint 0" ]] &&
        result "pam-tidy: sudo finger without the face" PASS || result "pam-tidy: sudo finger without the face" FAIL "$(tr '\n' '|' < /tmp/pamsudo/sudo)"
    sudo_finger off > /dev/null
    grep -Eq '^[^#]*pam_kenning\.so' /tmp/pamsudo/sudo &&
        result "pam-tidy: sudo finger off" FAIL "$(tr '\n' '|' < /tmp/pamsudo/sudo)" || result "pam-tidy: sudo finger off" PASS
else
    result "pam-tidy: sudo finger order" SKIP "no sudo PAM file in this container"
fi
echo "   PAM files here: $(ls /etc/pam.d | tr '\n' ' ')"
