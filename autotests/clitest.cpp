/*
    SPDX-FileCopyrightText: 2026 Majd Abu Diab
    SPDX-License-Identifier: GPL-2.0-or-later
*/
// The kenning command against a fake service: what it asks and what it prints. The test build of
// kenning talks to a socket in /tmp and finds no face models (autotests/CMakeLists.txt). Some
// commands differ for root, so each test says which caller it is for; CI runs them as root.

#include "service.h"

#include <QProcess>
#include <QTest>

#include <atomic>
#include <cstdio>
#include <optional>
#include <poll.h>
#include <pwd.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>

using namespace FaceUnlock;

namespace
{
// Listens where kenning looks for the service, takes one request and sends the given lines.
class FakeService
{
public:
    explicit FakeService(std::vector<std::string> answer)
        : m_answer(std::move(answer))
    {
        ::unlink(socketPath);
        m_listener = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
        sockaddr_un address{};
        address.sun_family = AF_UNIX;
        std::snprintf(address.sun_path, sizeof(address.sun_path), "%s", socketPath);
        if (bind(m_listener, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0 || listen(m_listener, 1) != 0) {
            qFatal("can't listen on %s", socketPath);
        }
        m_thread = std::thread([this] {
            serve();
        });
    }

    ~FakeService()
    {
        stop();
    }

    // The request line kenning sent, once it has finished; nothing if it never connected.
    std::optional<std::string> request()
    {
        stop();
        return m_request;
    }

private:
    void serve()
    {
        while (!m_stopping) {
            pollfd waiting{m_listener, POLLIN, 0};
            if (poll(&waiting, 1, 50) <= 0) {
                continue;
            }
            const int client = accept4(m_listener, nullptr, nullptr, SOCK_CLOEXEC);
            if (client < 0) {
                continue;
            }
            std::string line;
            char c;
            while (read(client, &c, 1) == 1 && c != '\n') {
                line += c;
            }
            m_request = line;
            for (const std::string &answer : m_answer) {
                const std::string text = answer + '\n';
                (void)write(client, text.data(), text.size());
            }
            close(client);
            return;
        }
    }

    void stop()
    {
        if (m_thread.joinable()) {
            m_stopping = true;
            m_thread.join();
            close(m_listener);
            ::unlink(socketPath);
        }
    }

    std::vector<std::string> m_answer;
    int m_listener = -1;
    std::atomic<bool> m_stopping = false;
    std::optional<std::string> m_request;
    std::thread m_thread;
};

struct Run {
    int exitCode = -1;
    QString out;
    QString err;
};

Run kenning(const QStringList &arguments)
{
    QProcess process;
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.remove(QStringLiteral("SUDO_USER")); // kenning would ask about that user
    process.setProcessEnvironment(environment);
    process.start(QStringLiteral(KENNING_TEST_BINARY), arguments);
    if (!process.waitForFinished(30000)) {
        process.kill();
        process.waitForFinished();
    }
    return {.exitCode = process.exitCode(),
            .out = QString::fromUtf8(process.readAllStandardOutput()),
            .err = QString::fromUtf8(process.readAllStandardError())};
}

QString me()
{
    const passwd *entry = getpwuid(geteuid());
    return entry ? QString::fromUtf8(entry->pw_name) : QString();
}

bool asRoot()
{
    return geteuid() == 0;
}
}

class CliTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void init()
    {
        ::unlink(socketPath);
    }

    void compareAsksTheService()
    {
        FakeService service({"11"});

        const Run run = kenning({QStringLiteral("compare"), me()});

        QCOMPARE(service.request(), std::optional<std::string>("compare " + me().toStdString()));
        QCOMPARE(run.out, QStringLiteral("Failure, timeout reached\n"));
        QCOMPARE(run.exitCode, 11);
    }

    void compareWithoutTheService()
    {
        const Run run = kenning({QStringLiteral("compare"), me()});

        QVERIFY2(run.out.contains(QStringLiteral("isn't reachable")), qPrintable(run.out));
        QCOMPARE(run.exitCode, 1);
    }

    void asRootIsOnlyForTest()
    {
        FakeService service({"0"});

        const Run run = kenning({QStringLiteral("list"), QStringLiteral("--as-root")});

        QVERIFY(!service.request());
        QVERIFY2(run.err.contains(QStringLiteral("--as-root only applies to test")), qPrintable(run.err));
        QCOMPARE(run.exitCode, 1);
    }

    void testAsUserAsksForACompare()
    {
        if (asRoot()) {
            QSKIP("for a user other than root; testAsRootAsksForTheReport covers root");
        }
        FakeService service({"10"});

        const Run run = kenning({QStringLiteral("test")});

        QCOMPARE(service.request(), std::optional<std::string>("compare " + me().toStdString()));
        QVERIFY2(run.out.startsWith(QStringLiteral("Failure, no face model known\n")), qPrintable(run.out));
        QVERIFY2(run.out.contains(QStringLiteral("sudo kenning test shows the scores")), qPrintable(run.out));
        QCOMPARE(run.exitCode, 10);
    }

    void asRootNeedsRoot()
    {
        if (asRoot()) {
            QSKIP("for a user other than root; asRootScansItself covers root");
        }
        FakeService service({"0"});

        const Run run = kenning({QStringLiteral("test"), QStringLiteral("--as-root")});

        QVERIFY(!service.request());
        QVERIFY2(run.err.contains(QStringLiteral("needs it")), qPrintable(run.err));
        QCOMPARE(run.exitCode, 1);
    }

    void testAsRootAsksForTheReport()
    {
        if (!asRoot()) {
            QSKIP("for root (CI, or unshare -r); testAsUserAsksForACompare covers other users");
        }
        FakeService service({"# Failure, timeout reached", "#   best score       7.5 (needs 6 or lower)", "! Face recognition failed: boom", "11"});

        const Run run = kenning({QStringLiteral("test")});

        QCOMPARE(service.request(), std::optional<std::string>("test " + me().toStdString()));
        QCOMPARE(run.out, QStringLiteral("Failure, timeout reached\n  best score       7.5 (needs 6 or lower)\n"));
        QCOMPARE(run.err, QStringLiteral("Face recognition failed: boom\n"));
        QCOMPARE(run.exitCode, 11);
    }

    void testAsRootWithoutTheService()
    {
        if (!asRoot()) {
            QSKIP("for root (CI, or unshare -r); compareWithoutTheService covers other users");
        }

        const Run run = kenning({QStringLiteral("test")});

        QVERIFY2(run.out.contains(QStringLiteral("isn't reachable")), qPrintable(run.out));
        QCOMPARE(run.exitCode, 1);
    }

    void asRootScansItself()
    {
        if (!asRoot()) {
            QSKIP("for root (CI, or unshare -r); asRootNeedsRoot covers other users");
        }
        FakeService service({"0"});

        const Run run = kenning({QStringLiteral("test"), QStringLiteral("--as-root")});

        QVERIFY(!service.request());
        QVERIFY2(run.err.contains(QStringLiteral("outside the Kenning service's sandbox")), qPrintable(run.err));
        QVERIFY2(run.out.startsWith(QStringLiteral("Failure, no face model known\n  best score")), qPrintable(run.out));
        QCOMPARE(run.exitCode, 10);
    }
};

QTEST_GUILESS_MAIN(CliTest)
#include "clitest.moc"
