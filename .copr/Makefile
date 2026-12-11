# SPDX-FileCopyrightText: 2026 Rishon Jonathan R
# SPDX-License-Identifier: CC0-1.0
#
# COPR's "make srpm" for plasma-login-manager: Fedora's package with Kenning's patch.
srpm:
	dnf install -y 'dnf-command(download)' rpm-build python3
	bash packaging/rpm/login-manager.sh srpm "$(outdir)"
