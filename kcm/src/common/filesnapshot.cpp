/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "filesnapshot.h"

#include <QFile>
#include <QSaveFile>

#include <sys/stat.h>
#include <unistd.h>

namespace FaceUnlock
{
FileSnapshot::FileSnapshot(const QStringList &paths)
{
    for (const QString &path : paths) {
        Saved saved;
        saved.path = path;
        struct stat info{};
        QFile file(path);
        const bool found = lstat(QFile::encodeName(path).constData(), &info) == 0;
        // A link or anything else that isn't a plain file is never removed or replaced.
        if (found && !S_ISREG(info.st_mode)) {
            continue;
        }
        if (found) {
            if (!file.open(QIODevice::ReadOnly)) {
                continue;
            }
            saved.existed = true;
            saved.contents = file.readAll();
            saved.mode = info.st_mode & 07777;
            saved.owner = info.st_uid;
            saved.group = info.st_gid;
        }
        m_files.append(saved);
    }
}

QStringList FileSnapshot::restore() const
{
    QStringList failed;
    for (const Saved &saved : m_files) {
        if (!saved.existed) {
            if (QFile::exists(saved.path) && !QFile::remove(saved.path)) {
                failed.append(saved.path);
            }
            continue;
        }
        QFile current(saved.path);
        if (current.open(QIODevice::ReadOnly) && current.readAll() == saved.contents) {
            current.close();
            chmod(QFile::encodeName(saved.path).constData(), saved.mode);
            continue;
        }
        current.close();
        QSaveFile file(saved.path);
        bool restored = file.open(QIODevice::WriteOnly) && file.write(saved.contents) == saved.contents.size() && file.commit();
        const QByteArray name = QFile::encodeName(saved.path);
        restored = restored && chmod(name.constData(), saved.mode) == 0;
        // Only root may give a file away; tests run as the owner already.
        if (restored && geteuid() == 0) {
            restored = chown(name.constData(), saved.owner, saved.group) == 0;
        }
        if (!restored) {
            failed.append(saved.path);
        }
    }
    return failed;
}
}
