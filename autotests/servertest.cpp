/*
    SPDX-FileCopyrightText: 2026 Majd Abu Diab
    SPDX-License-Identifier: GPL-2.0-or-later
*/
// The service's answers, asked over a socket pair with a made-up caller, so root-only requests
// are tested without root. Built with paths inside the build tree (autotests/CMakeLists.txt):
// the camera is /dev/null and the recognition networks are missing, so no scan sees anything.

#include "server.h"
#include "facemodels.h"
#include "failurelimiter.h"

#include <QTest>

#include <filesystem>
#include <fstream>
#include <pwd.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

using namespace FaceUnlock;

namespace
{
const std::string user = "nobody"; // on every distribution, and never signed in
constexpr Peer root{.uid = 0};

uid_t userUid()
{
    const passwd *entry = getpwnam(user.c_str());
    return entry ? entry->pw_uid : 0;
}

void writeConfig(const std::string &core, const std::string &more = {})
{
    std::ofstream(configPath) << "[core]\n"
                              << core << "\n[video]\n"
                              << "device_path = /dev/null\n"
                              << "timeout = 1\n"
                              << more;
}

void writeFaceModel()
{
    const FaceModel model{.id = 0, .label = "Test", .time = 0, .encodings = {cv::Mat::zeros(1, 128, CV_32F)}};
    QVERIFY(writeModels(modelPath(user), {model}));
}

void lockOut()
{
    const FailureLimits limits = FailureLimits::fromConfig(Config());
    FailureLimiter limiter;
    const auto now = FailureLimiter::Clock::now();
    for (int i = 0; i < limits.maxFailures; ++i) {
        limiter.recordFailure(userUid(), FailureLimiter::Kind::Face, limits, now);
    }
    for (int i = 0; i < limits.maxPasswordFailures; ++i) {
        limiter.recordFailure(userUid(), FailureLimiter::Kind::Password, limits, now);
    }
    QVERIFY(limiter.isLockedOut(userUid(), limits, now));
    std::ofstream(failuresPath) << limiter.save();
}

// Every line the service sends for one request, without the newlines.
std::vector<std::string> ask(Service &service, const Peer &peer, const std::string &request)
{
    int ends[2];
    if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, ends) != 0) {
        return {};
    }
    service.serve(ends[0], peer, parseRequest(request + '\n'));
    close(ends[0]);
    std::string text;
    char buffer[4096];
    for (ssize_t n; (n = read(ends[1], buffer, sizeof(buffer))) > 0;) {
        text.append(buffer, std::size_t(n));
    }
    close(ends[1]);
    std::vector<std::string> lines;
    for (std::size_t start = 0, end; (end = text.find('\n', start)) != std::string::npos; start = end + 1) {
        lines.push_back(text.substr(start, end - start));
    }
    return lines;
}

bool startsWith(const std::string &text, const std::string &prefix)
{
    return text.rfind(prefix, 0) == 0;
}
}

class ServerTest : public QObject
{
    Q_OBJECT

private Q_SLOTS:
    void initTestCase()
    {
        QVERIFY2(userUid() != 0, "the tests need the user nobody");
    }

    // Each test starts with a fresh config, no face models and no records.
    void init()
    {
        std::filesystem::remove_all(modelsDir);
        std::filesystem::create_directories(modelsDir);
        for (const char *record : {failuresPath, fingerprintFailuresPath, signedInPath}) {
            std::filesystem::remove(record);
        }
        writeConfig("password_after_boot = false");
    }

    void refusesTestFromAnyoneButRoot()
    {
        Service service;
        // Even the user asking about their own face: the score would tell them how close a photo comes.
        const Peer ownAccount{.uid = userUid()};

        QCOMPARE(ask(service, ownAccount, "test " + user), std::vector<std::string>{"12"});
    }

    void testReportsTheScan()
    {
        Service service;

        const std::vector<std::string> lines = ask(service, root, "test " + user);

        QVERIFY(lines.size() > 2);
        QCOMPARE(lines.front(), std::string("# Failure, no face model known"));
        QVERIFY(startsWith(lines[1], "#   best score"));
        QCOMPARE(lines.back(), std::string("10"));
    }

    void testSendsTheEngineError()
    {
        writeFaceModel();
        Service service;

        const std::vector<std::string> lines = ask(service, root, "test " + user);

        QCOMPARE(lines.size(), std::size_t(2));
        QVERIFY2(startsWith(lines[0], "! Face recognition failed: "), lines[0].c_str());
        QCOMPARE(lines[1], std::string("1"));
    }

    void testIgnoresThePasswordAfterARestart()
    {
        writeConfig("password_after_boot = true");
        Service service;

        QCOMPARE(ask(service, root, "compare " + user), std::vector<std::string>{"16"});
        QCOMPARE(ask(service, root, "test " + user).back(), std::string("10"));
    }

    void testIgnoresALockout()
    {
        writeFaceModel();
        lockOut();
        Service service;

        QCOMPARE(ask(service, root, "compare " + user), std::vector<std::string>{"14"});
        // Scans regardless: here the missing networks make it fail, after the lockout would have stopped it.
        QCOMPARE(ask(service, root, "test " + user).back(), std::string("1"));
    }

    // Without a pidfd the service can't tell where the asker runs (an old kernel), so the asker
    // doesn't count as at the computer, whatever its process ID or its user's other sessions say.
    void grantFailsClosedWithoutAPidfd()
    {
        writeConfig("password_after_boot = false\nallow_outside_session = true", "[polkit]\nface = true\n");
        Service service;
        const passwd *me = getpwuid(geteuid());
        QVERIFY(me);
        const Peer asker{.uid = me->pw_uid, .pidfd = -1};

        QCOMPARE(ask(service, asker, std::string("grant ") + me->pw_name + " face"), std::vector<std::string>{"12"});
    }

    // Nor when the asker has exited, whoever still holds its connection.
    void grantFailsClosedOnceTheAskerExited()
    {
        writeConfig("password_after_boot = false\nallow_outside_session = true", "[polkit]\nface = true\n");
        Service service;
        const passwd *me = getpwuid(geteuid());
        QVERIFY(me);
        const pid_t child = fork();
        QVERIFY(child >= 0);
        if (child == 0) {
            _exit(0);
        }
        const int pidfd = int(syscall(SYS_pidfd_open, child, 0));
        waitpid(child, nullptr, 0);
        QVERIFY(pidfd >= 0);

        QCOMPARE(ask(service, Peer{.uid = me->pw_uid, .pidfd = pidfd}, std::string("grant ") + me->pw_name + " face"), std::vector<std::string>{"12"});
        close(pidfd);
    }
};

QTEST_GUILESS_MAIN(ServerTest)
#include "servertest.moc"
