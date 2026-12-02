/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

// Files as they were before a save, so a save that fails part way can be undone.

#include <QByteArray>
#include <QList>
#include <QString>
#include <QStringList>

#include <sys/types.h>

namespace FaceUnlock
{
class FileSnapshot
{
public:
    explicit FileSnapshot(const QStringList &paths);

    // Puts every file back as it was, removing ones that didn't exist. Paths that weren't
    // plain files are skipped. Returns the paths that couldn't be restored.
    QStringList restore() const;

private:
    struct Saved {
        QString path;
        bool existed = false;
        QByteArray contents;
        mode_t mode = 0;
        uid_t owner = 0;
        gid_t group = 0;
    };
    QList<Saved> m_files;
};
}
