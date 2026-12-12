# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: CC0-1.0
#
# COPR's "make srpm" for plasma-login-manager: Fedora's package with Kenning's patch.
# COPR builds one source package for every Fedora release, so it comes from the newest:
# an older release then gets a newer release number than its own package. Raise it with
# the project's Fedora releases; the weekly check in login-manager.yml uses the same.
fedora := 45

srpm:
	dnf install -y 'dnf-command(download)' rpm-build python3
	bash packaging/rpm/login-manager.sh srpm "$(outdir)" $(fedora)
