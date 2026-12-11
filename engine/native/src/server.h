/*
    SPDX-FileCopyrightText: 2026 Rishon Jonathan R
    SPDX-FileCopyrightText: 2026 Majd Abu Diab
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

// The service's answers: who may ask what, scans, fingers, lockouts and polkit tokens. daemon.cpp
// listens on the socket and hands each connection here; tests call serve() over a socket pair.

#include "service.h"

#include <memory>
#include <optional>
#include <sys/types.h>

namespace FaceUnlock
{
// Who asked, as the kernel saw them when they connected.
struct Peer {
    uid_t uid = 0;
    // The asker's process, to find its login session. A pidfd, not a process ID: a process ID
    // can belong to another process by the time it is looked up. -1 when the kernel gave none.
    int pidfd = -1;
};

class Service
{
public:
    Service();
    ~Service();
    Service(const Service &) = delete;
    Service &operator=(const Service &) = delete;

    // Answers one request on client, which stays open; nullopt when it didn't arrive in time.
    void serve(int client, const Peer &peer, const std::optional<Request> &request);
    // Nothing would be forgotten by exiting: no failed attempts, lockouts or tokens.
    bool canExit();

private:
    class Handler;
    std::unique_ptr<Handler> m_handler;
};

// The final line of an answer.
void reply(int client, int code);
}
