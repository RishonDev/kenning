/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-License-Identifier: GPL-2.0-or-later
*/
// kenning daemon: face checks for pam_kenning, so the face models stay root-only.

#include "daemon.h"
#include "server.h"
#include "service.h"

#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <map>
#include <mutex>
#include <optional>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>

// Linux 6.5; older C library headers lack it.
#ifndef SO_PEERPIDFD
#define SO_PEERPIDFD 77
#endif

namespace FaceUnlock
{
namespace
{
// Socket activated: exits after this long without a request.
constexpr int idleExitMs = 5 * 60 * 1000;
// A request must arrive whole within this time, however slowly it trickles in. Each
// connection has a thread, so a slow client only holds up itself.
constexpr auto requestDeadline = std::chrono::seconds(2);
constexpr std::size_t maxRequestLength = 255;
// Each connection has a thread; more than this at once are turned away.
constexpr int maxConnections = 32;
// Connections of one user still sending their request, so a slow sender can't take them all.
constexpr std::size_t maxArrivingPerUser = 4;

// The listening socket from systemd (LISTEN_FDS, fd 3), or -1.
int activatedSocket()
{
    const char *pid = std::getenv("LISTEN_PID");
    const char *fds = std::getenv("LISTEN_FDS");
    if (pid && fds && std::atoi(pid) == getpid() && std::atoi(fds) >= 1) {
        return 3;
    }
    return -1;
}

// For running by hand: create the socket ourselves.
int ownSocket()
{
    const int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    std::strncpy(address.sun_path, socketPath, sizeof(address.sun_path) - 1);
    unlink(socketPath);
    if (fd < 0 || bind(fd, reinterpret_cast<sockaddr *>(&address), sizeof(address)) != 0 || listen(fd, 8) != 0) {
        return -1;
    }
    chmod(socketPath, 0666);
    return fd;
}

using Clock = std::chrono::steady_clock;

// The request line, which must arrive whole before the deadline however slowly it trickles in.
std::optional<Request> receiveRequest(int client, Clock::time_point deadline)
{
    char buffer[maxRequestLength] = {};
    std::size_t received = 0;
    while (received < maxRequestLength && !std::memchr(buffer, '\n', received)) {
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - Clock::now()).count();
        if (left <= 0) {
            return std::nullopt;
        }
        pollfd state{client, POLLIN, 0};
        const int ready = poll(&state, 1, int(left));
        if (ready < 0 && errno == EINTR) {
            continue;
        }
        if (ready <= 0) {
            return std::nullopt;
        }
        const ssize_t count = recv(client, buffer + received, maxRequestLength - received, MSG_DONTWAIT);
        if (count < 0 && (errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK)) {
            continue;
        }
        if (count <= 0) {
            return std::nullopt;
        }
        received += std::size_t(count);
    }
    return parseRequest(std::string_view(buffer, received));
}

// Connections still sending their request, per user.
class Arrivals
{
public:
    bool enter(uid_t uid)
    {
        const std::lock_guard lock(m_mutex);
        std::size_t &count = m_counts[uid];
        if (count >= maxArrivingPerUser) {
            return false;
        }
        ++count;
        return true;
    }

    void leave(uid_t uid)
    {
        const std::lock_guard lock(m_mutex);
        if (--m_counts[uid] == 0) {
            m_counts.erase(uid);
        }
    }

private:
    std::mutex m_mutex;
    std::map<uid_t, std::size_t> m_counts;
};
}

int runDaemon()
{
    int listener = activatedSocket();
    const bool activated = listener >= 0;
    if (!activated) {
        listener = ownSocket();
    }
    if (listener < 0) {
        std::cerr << "kenning daemon: can't listen on " << socketPath << '\n';
        return Error;
    }

    // OpenCV waits this many seconds for a frame (10 unless set): a camera that stops delivering
    // must not hold a scan, and everyone queued behind it, for long past video/timeout.
    setenv("OPENCV_VIDEOIO_V4L_SELECT_TIMEOUT", "3", 0);

    Service service;
    Arrivals arriving;
    std::atomic<int> connections = 0;
    for (;;) {
        pollfd waiting{listener, POLLIN, 0};
        const int ready = poll(&waiting, 1, activated ? idleExitMs : -1);
        if (ready == 0) {
            if (connections == 0 && service.canExit()) {
                return 0;
            }
            continue;
        }
        if (ready < 0) {
            if (errno == EINTR) {
                continue;
            }
            return Error;
        }
        const int client = accept4(listener, nullptr, nullptr, SOCK_CLOEXEC);
        if (client < 0) {
            continue;
        }
        const auto deadline = Clock::now() + requestDeadline;
        ucred peer{};
        socklen_t peerSize = sizeof(peer);
        if (getsockopt(client, SOL_SOCKET, SO_PEERCRED, &peer, &peerSize) != 0 || !arriving.enter(peer.uid)) {
            close(client);
            continue;
        }
        // A scan takes seconds; questions such as has-model must not wait for it.
        if (++connections > maxConnections) {
            --connections;
            arriving.leave(peer.uid);
            reply(client, Aborted);
            close(client);
            continue;
        }
        // Taken when the asker connected, so it stays theirs even if they exit; -1 before Linux 6.5.
        int pidfd = -1;
        socklen_t pidfdSize = sizeof(pidfd);
        if (getsockopt(client, SOL_SOCKET, SO_PEERPIDFD, &pidfd, &pidfdSize) != 0) {
            pidfd = -1;
        }
        std::thread([&service, &arriving, &connections, client, peer, pidfd, deadline] {
            const std::optional<Request> request = receiveRequest(client, deadline);
            arriving.leave(peer.uid);
            // Nothing a request does may end the service for everyone else.
            try {
                service.serve(client, Peer{.uid = peer.uid, .pidfd = pidfd}, request);
            } catch (const std::exception &error) {
                std::cerr << "kenning daemon: request failed: " << error.what() << std::endl;
                reply(client, Error);
            } catch (...) {
                std::cerr << "kenning daemon: request failed" << std::endl;
                reply(client, Error);
            }
            if (pidfd >= 0) {
                close(pidfd);
            }
            close(client);
            --connections;
        }).detach();
    }
}
}
