#!/bin/bash
# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Inside a Fedora container, with the source at /src: Fedora's Plasma Login Manager with
# Kenning's patch.
#   build   build the package into /out
#   test    install it from /out, and run the login screen's own test mode
# Prints "RESULT <test>: PASS|FAIL <detail>".
set -u
result() { echo "RESULT $1: $2${3:+ ($3)}"; }

build() {
    { dnf install -y -q 'dnf-command(download)' 'dnf-command(builddep)' rpm-build patch python3 &&
        dnf builddep -y -q plasma-login-manager; } > /tmp/plm-tools.log 2>&1 ||
        { result "login manager build dependencies" FAIL; tail -5 /tmp/plm-tools.log; return 1; }
    if bash /src/packaging/rpm/login-manager.sh rpm /out > /tmp/plm.log 2>&1; then
        result "build login manager package" PASS "$(cd /out && echo plasma-login-manager-*.rpm)"
    else
        result "build login manager package" FAIL
        tail -8 /tmp/plm.log | sed 's/^/   /'
        return 1
    fi
}

test_package() {
    # With Plasma, whose QML modules the login screen loads.
    if ! dnf install -y -q --setopt=install_weak_deps=False /out/plasma-login-manager-*.rpm plasma-workspace plasma-desktop > /tmp/plm-install.log 2>&1; then
        result "login manager install" FAIL "$(tail -2 /tmp/plm-install.log | tr '\n' ' ')"
        return 1
    fi
    result "login manager install" PASS "$(rpm -q plasma-login-manager)"
    [[ -f /usr/share/kenning/login-manager ]] && result "login manager marked for the settings" PASS ||
        result "login manager marked for the settings" FAIL
    if out=$(dnf check 2>&1); then result "dnf check" PASS; else result "dnf check" FAIL "$(tail -2 <<< "$out" | tr '\n' ' ')"; fi

    # Compiling doesn't show that a page of the login screen can't be created, which leaves
    # nothing to sign in with. It runs until stopped, unless it crashes. A user shown on it
    # gets the mock face sign-in, which would quit on success, so that fails here.
    local log code problems
    log=$(PLASMALOGIN_MOCK_FACE=fail QT_QPA_PLATFORM=offscreen QT_FORCE_STDERR_LOGGING=1 XDG_RUNTIME_DIR=$(mktemp -d) \
        timeout 15 /usr/libexec/plasma-login-greeter --test 2>&1)
    code=$?
    problems=$(grep -E "\.qml:[0-9]+.*(not installed|unavailable|[Cc]annot assign|not a type|ReferenceError|TypeError|non-existent)" <<< "$log")
    if [[ $code -eq 124 && -z $problems ]]; then
        result "login screen loads" PASS
    else
        result "login screen loads" FAIL "exit $code"
        sed 's/^/   /' <<< "${problems:-$(tail -5 <<< "$log")}" | head -5
    fi
}

case "${1:-}" in
build) build ;;
test) test_package ;;
*) echo "usage: $0 build|test"; exit 1 ;;
esac
