/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "filesnapshot.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QTemporaryDir>
#include <QTest>

#include <unistd.h>

using namespace FaceUnlock;

class FileSnapshotTest : public QObject
{
    Q_OBJECT

private:
    QTemporaryDir m_directory;

    QString path(const QString &name) const
    {
        return m_directory.filePath(name);
    }

    static void write(const QString &path, const QByteArray &contents)
    {
        QFile file(path);
        QVERIFY(file.open(QIODevice::WriteOnly | QIODevice::Truncate));
        file.write(contents);
    }

    static QByteArray read(const QString &path)
    {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
    }

private Q_SLOTS:
    void restoresChangedFiles()
    {
        write(path(QStringLiteral("config.ini")), "[core]\ndisabled = false\n");
        QFile::setPermissions(path(QStringLiteral("config.ini")), QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ReadOther);
        const FileSnapshot before({path(QStringLiteral("config.ini"))});

        write(path(QStringLiteral("config.ini")), "[core]\ndisabled = true\n");
        QFile::setPermissions(path(QStringLiteral("config.ini")), QFileDevice::ReadOwner | QFileDevice::WriteOwner);
        QVERIFY(before.restore().isEmpty());

        QCOMPARE(read(path(QStringLiteral("config.ini"))), QByteArray("[core]\ndisabled = false\n"));
        QVERIFY(QFile::permissions(path(QStringLiteral("config.ini"))) & QFileDevice::ReadOther);
    }

    void removesFilesThatWereNew()
    {
        const FileSnapshot before({path(QStringLiteral("kde-face"))});
        write(path(QStringLiteral("kde-face")), "auth required pam_deny.so\n");
        QVERIFY(before.restore().isEmpty());
        QVERIFY(!QFile::exists(path(QStringLiteral("kde-face"))));
    }

    void bringsBackRemovedFiles()
    {
        write(path(QStringLiteral("sudo")), "auth include system-auth\n");
        const FileSnapshot before({path(QStringLiteral("sudo"))});
        QVERIFY(QFile::remove(path(QStringLiteral("sudo"))));
        QVERIFY(before.restore().isEmpty());
        QCOMPARE(read(path(QStringLiteral("sudo"))), QByteArray("auth include system-auth\n"));
    }

    void leavesLinksAlone()
    {
        write(path(QStringLiteral("target")), "original\n");
        QVERIFY(QFile::link(path(QStringLiteral("target")), path(QStringLiteral("polkit-1"))));
        const FileSnapshot before({path(QStringLiteral("polkit-1"))});
        QVERIFY(before.restore().isEmpty());
        QVERIFY(QFileInfo(path(QStringLiteral("polkit-1"))).isSymLink());
    }

    void reportsWhatCouldNotBeRestored()
    {
        const QString directory = path(QStringLiteral("locked"));
        QVERIFY(QDir().mkpath(directory));
        write(directory + QStringLiteral("/kenningrc"), "a\n");
        const FileSnapshot before({directory + QStringLiteral("/kenningrc")});
        write(directory + QStringLiteral("/kenningrc"), "b\n");
        QFile::setPermissions(directory, QFileDevice::ReadOwner | QFileDevice::ExeOwner);
        const QStringList failed = before.restore();
        QFile::setPermissions(directory, QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner);
        if (geteuid() == 0) {
            QSKIP("root can write anywhere");
        }
        QCOMPARE(failed, QStringList{directory + QStringLiteral("/kenningrc")});
    }
};

QTEST_GUILESS_MAIN(FileSnapshotTest)
#include "filesnapshottest.moc"
