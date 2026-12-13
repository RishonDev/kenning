# How Kenning works, and what it trusts

This is the design written down for review. If you can find a way around it, please
say so: in the design review discussion, or privately as [SECURITY.md](../SECURITY.md)
explains.

## Goal

Signing in by looking at the computer, as a convenience next to the password, on the
lock screen, the login screen, `sudo` and administrator prompts.

**Kenning tries to stop:**

- someone who has your laptop but not your password, including after it was stolen
  while switched off;
- a housemate or colleague signing in as you while you're away;
- someone using a printed photo or a screen, when the camera is an infrared (IR) one;
- someone connected over SSH getting a face scan approved by whoever sits at the
  computer;
- other local users and programs reading your face data.

**Kenning doesn't try to stop (non-goals):**

- a photo or video held up to an ordinary webcam: there is no liveness check;
- identical twins and close look-alikes, beyond the match threshold;
- masks, 3D models, or attacks on the camera hardware or its driver;
- anyone with root, or with your unlocked session;
- anyone with the disk who can read `/etc/kenning/models` (use disk encryption).

Face unlock never replaces the password: the password works everywhere, always, and it
alone unlocks KWallet and disk encryption.

## The parts

```
 sudo, login screen, lock screen, polkit        System Settings › Face & Fingerprint
          │ PAM                                          │ D-Bus (KAuth)
          ▼                                              ▼
   pam_kenning.so  ──  /run/kenning.sock  ──►  kenning daemon      settings helper (root)
   (in the caller's      (Unix socket,         (user "kenning",    edits config, PAM files,
    process)              peer credentials)     camera + models)   themes; asks for Set Up
                               ▲                     │ system bus
   Kenning's polkit dialog ────┘                     ▼
   (the user, finger or face → token)              fprintd (fingerprint reader)
```

| Part                                    | Runs as                                                                | Does                                                                                                                                                         |
|-----------------------------------------|------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `pam_kenning.so`                        | whatever loads it (root for login, sudo; the user for the lock screen) | decides whether a scan is allowed here, asks the service, maps its answer to a PAM result                                                                    |
| `kenning daemon`                        | the `kenning` system user, socket-activated                            | owns the camera and the face models, runs detection, recognition and Set Up's capture, asks fprintd for fingers, keeps the rate limits and the polkit tokens |
| settings helper                         | root, through KAuth/polkit                                             | writes `/etc/kenning/config.ini`, adds or removes `pam_kenning.so` in `/etc/pam.d`, asks the service for Set Up, installs themes                             |
| Kenning's polkit dialog                 | the user, under their service manager                                  | Plasma's polkit-kde-agent-1 with Fingerprint and Face beside the password; passes a token from the service to `pam_kenning.so grant`                         |
| System Settings page                    | the user                                                               | the interface; never touches face data itself                                                                                                                |
| lock screen add-on, login manager patch | Plasma's own processes                                                 | show the scan; they read PAM messages, they don't decide anything                                                                                            |

**Why a service:** OpenCV (image decoding, neural networks) never loads into programs
that authenticate, such as `sudo` or the login manager, and the face models can belong
to one unprivileged user instead of being readable by everyone. It follows fprintd's
design.

## A sign-in, step by step

1. A program authenticates through PAM, and `pam_kenning.so` runs before the password.
2. The module gives up at once (PAM falls through to the password) if:
   - the login manager is checking a typed password (`FACEUNLOCK_SKIP=1`);
   - face unlock is turned off in the config;
   - the request may come from somewhere else (see [Who counts as at the computer](#who-counts-as-at-the-computer));
   - the lid is closed.
3. It asks the service `has-model <user>`. The service answers:
   - 16 if the user hasn't signed in with a password since boot (see [After a restart](#after-a-restart));
   - 14 if the user is locked out;
   - 10 if they have no face model.

   The module gives up on any of these, saying why.
4. It asks `compare <user>`. The service opens the camera and looks for up to 4 seconds
   (`video/timeout`). For each face found (YuNet), it computes a feature vector (SFace)
   and compares it with the user's saved ones. A score of (1 − cosine similarity) × 10
   at or below 4.8 (`video/certainty`) is a match.
5. A match returns `PAM_SUCCESS`, and the caller signs you in. Anything else returns
   failure or "unavailable", and PAM asks for the password.

## Fingerprints

fprintd reads the finger; Kenning decides where it may be used, as for the face.

- `pam_kenning.so fingerprint` asks the service `fingerprint <user>`. The service claims
  fprintd's default reader for the user, passes on "Place your finger…" and retries, and
  gives up after `fingerprint/max_tries` fingers that weren't the user's. Each counts
  towards a rate limit of its own (`/run/kenning/fingerprint-failures`).
  VerifyStatus signals are only believed from fprintd's own bus connection.
- The service has no session, so fprintd would refuse it. A polkit rule
  (`50-kenning.rules`) lets the `kenning` user verify any user's finger, never enrol or
  delete one, as pam_fprintd running as root may. The service only asks for root or for
  the user's own account.
- **Lock screen (Plasma 6.8):** kscreenlocker runs `kde-fingerprint` twice: as the
  Fingerprint method when chosen, and unasked beside every other method, which is what
  made fingerprints part of the password prompt. Kenning's `kde-fingerprint` uses
  `pam_kenning.so fingerprint explicit`, which first asks the PAM conversation a question
  (`kenning-start-fingerprint`). Plasma never passes on prompts from the unasked run, so
  that one waits until the lock screen closes; the lock screen add-on answers it for the
  chosen method. pam-tidy only installs this while the add-on is applied.
- **Login screen:** the greeter's Use Fingerprint button sends the method with the login
  request; the helper sets `KENNING_METHOD=fingerprint` in the PAM environment. The same
  `pam_kenning.so` line reads the face otherwise, so fingerprints there need the face line.
- Fingerprints don't wait for a password after a restart: the first sign-in may use one.
- Where the distribution puts `pam_fprintd.so` in a shared stack (Fedora's `system-auth`,
  Debian's `common-auth`), pam-tidy writes its own `kde` and `polkit-1` with the includes
  inlined and `pam_fprintd.so` taken out, so the password never waits for a finger. The
  distribution's files are kept and put back.
- `sudo` has no buttons to choose with, so the order of its lines is the order of methods.
  `pam-tidy sudo-fingerprint on` puts `pam_kenning.so fingerprint` after the face line, if
  there is one, and `first` puts it in front of the face line; both in front of the
  password (inlining `sudo` as above where its stack reaches `pam_fprintd.so`). The settings
  page asks for `first` when Start with is Fingerprint, as the user pressing Apply has it:
  `/etc/pam.d/sudo` is the same for everyone. It also asks again whenever the face line for
  `sudo` changes, since that goes in front of the first auth line. In this
  mode the module asks only with a terminal (`PAM_TTY`), so a password piped to `sudo -S`
  never waits for the reader; asks the service `has-fingerprint` first, so a user without
  one, or locked out, goes straight to the password; and catches Ctrl+C while the reader
  waits, which moves on to the password instead of ending `sudo` (also when the program
  holds SIGINT back during PAM).

## Administrator prompts

polkit's helper uses one PAM service, `polkit-1`, so a method of its own needs the dialog
to take part. Kenning's dialog shows Password, Fingerprint and Face:

1. Choosing Fingerprint or Face, the dialog asks the service `grant <user> <method>`.
   Only the user's own account may ask, only for a method switched on in `[polkit]`, and
   with `abort_if_ssh`, only from a local session or for a user signed in at this computer.
2. On a match the service answers with a random 128-bit token, kept for 15 seconds.
3. The dialog starts polkit's PAM conversation again. `pam_kenning.so grant`, first in
   `polkit-1`, asks the service `has-grant` (root only); only then does it ask the
   conversation for the token, which it checks with `use-grant` (root only). Any attempt
   uses the token up.
4. Without a pending token the line passes at once, so the password prompt never waits
   and other polkit agents (pkexec's) never see the question.

`run0` and `pkexec` are polkit requests like any other and get the same dialog. The dialog
shows a button for each method that is switched on and set up (`has-fingerprint`,
`has-model`), also while it can't be used: locked out, the camera away, the face waiting
for a password after a restart, the lid closed, or the face outside a sign-in session
(below). It starts with the preferred method if that one is usable, else with the other,
and a method chosen while unusable says why and moves on as after a failure (below). The
face's two refusals the dialog can tell itself (outside a sign-in session, the lid closed)
are checked when it is chosen and said at once, without asking the service.

On Plasma 6 the dialog runs under the user's service manager, outside any sign-in session,
so with `abort_if_ssh` the service gives a face no token unless `allow_outside_session` is
on. The dialog asks logind the same question about itself (`sd_pid_get_session`) and
doesn't count the face as usable then, so the finger starts instead of a scan that can only
be refused.

## When a method fails

Everywhere a face and a finger may both be used, they fall back to each other: the method
the user starts with (Start with in the settings), then the other one if it can be used
there and hasn't failed yet, then the password. A method that can't be used at all, being
switched off for that place or refused by a rule below, is skipped, and the other one is
the first. An explicit retry (Try Face Again) or another user starts over.

- **Lock screen (add-on, Plasma 6.8):** Plasma reports a failed method (`failed`), or marks
  it as not working when its PAM service answers "unavailable"; the add-on then switches
  to the other method's button, or to the password. Typing while a face or finger is
  awaited switches to the password at once, which doesn't count as a failure. Plasma 6.8.4
  stops the reader when the screen goes dark; if the finger had only taken over from a
  failed face, waking the screen starts with the face again.
- **Administrator prompts:** the dialog moves on 1.5 seconds after a failure, once the
  animation has said why, to the first usable method that hasn't failed for this request.
- **`sudo`:** each `pam_kenning.so` line that can't be used returns
  `PAM_AUTHINFO_UNAVAIL` at once, so PAM goes on to the next line. A face refused outside a
  sign-in session (Konsole on Plasma 6) is skipped this way, and the finger comes first.
- **Login screen:** a login attempt there can't be cancelled; the form stays locked until
  PAM answers. A failed face therefore offers the finger ("Use your fingerprint or type
  your password") instead of starting it, where a reader waiting on its own would keep the
  password box locked for up to `fingerprint/timeout`. A failed finger starts the face scan
  1.5 seconds later (it lasts `video/timeout`, 4 seconds by default), unless the face failed already, the user
  hasn't signed in since the computer started, or the face isn't used there by itself (face
  unlock or "Look for my face right away" is off). The login screen can't read the user's
  settings before sign-in, so it always starts with the face.

## Trust boundaries

**The socket** is world-writable (`0666`), so any local program can connect. The
service reads the caller's identity from the kernel (`SO_PEERCRED`) and answers only:
- root, which is how the login manager, `sudo`, polkit's helper and the settings helper ask;
- the user asking about their own face or finger.

Set Up (`enroll`) and the polkit token checks (`has-grant`, `use-grant`) are root only;
asking for a token (`grant`) is for the user's own account only.

`test` (`sudo kenning test`) is root only too. It sends back the score and timings, and a
score would tell anyone else how close a photo comes. As a scan for debugging, it ignores
the password after a restart and lockouts, and a failure isn't counted. `kenning compare`
is an ordinary `compare`, with sign-in's rules. Every scan therefore runs in the
service's sandbox, and OpenCV never handles camera frames as root, unless an administrator
asks for it with `sudo kenning test --as-root`: that runs the engine in the command itself,
for when the service won't start or a debugger needs the scan in its own process.

A request about another user is refused (code 12), except `password-first <user>`: the
login screen asks it so it can go straight to the password after a restart, and it only
says whether that user has signed in since boot, which `last` shows anyone anyway. It reads one short line per
connection and serves each in a thread of its own (at most 32 at once); a client that
says nothing is dropped after 2 seconds. Scans queue for the camera, and fingers for the
reader, in the order they came, with at most one waiting or running per user (root is not
limited).

**The service** runs in a tight systemd sandbox:
- no network devices at all (`PrivateNetwork=yes`), and only Unix sockets (which the
  system bus, for fprintd, is);
- no capabilities, and a read-only system except the face models;
- no home directories;
- only video devices;
- the system calls of an ordinary service, without changing owners or identities or tuning
  the scheduler (`~@privileged @resources`), except pinning threads to CPUs, which
  OpenCV's thread pool does;
- no memory that is both writable and executable, so no code can be written and run;
- only the process entries of `/proc` (`ProcSubset=pid`). Other processes' entries stay
  visible (no `ProtectProc=invisible`): the service reads the asker's to find its session.

A bug in OpenCV's image handling would be contained there.

**The face models** are in `/etc/kenning/models/<user>.dat`. The directory is `0700`
and both it and the files belong to `kenning`. Each holds the SFace feature vectors
(128 numbers per face) with a label and a time. No pictures are kept. A vector that
isn't 128 finite numbers is skipped when the file is read, with a line in the journal:
comparing one would fail every scan.

**The settings helper** runs as root, but never runs OpenCV: Set Up asks the service to
capture the face in its sandbox, and the service saves the model it owns. Each action is a
polkit action:
- listing faces needs nothing and returns only labels and times, never the vectors;
- adding or removing faces, changing settings and themes need an administrator password.

It validates every setting against a fixed list of keys and value ranges, and checks
theme archives before unpacking: at most 64 MB, 1,000 files and 16 levels of
folders, only plain files and folders (no links), and no absolute paths or `..`.

**The login and lock screens** decide nothing. They show the scan from PAM's
informational messages, so a wrong message could only change what's displayed.

## Rules

### Who counts as at the computer

The camera sees whoever sits in front of it, so a request must come from that person.
The module refuses (`abort_if_ssh`, on by default) when:
- PAM was given a remote host;
- the environment shows an SSH login;
- logind says the caller's session is remote, or can't tell;
- the caller is outside any session (as programs started by the user's service manager
  are on Plasma 6), isn't root, and either is setuid root (`sudo`, `su`, polkit's helper:
  refused for the face unless `allow_outside_session` is on) or its user has no active,
  local session. A finger isn't refused for being outside a session: the person at the
  computer would have to touch the reader for a request they can't see, as the request for
  a finger shows where the program runs.

Any program of the user can run outside a session, including one started over SSH with
`systemd-run --user`, so outside a session nothing says who asked. Refusing only programs
that raise the user to root keeps the lock screen working (on Plasma 6 it runs under the
service manager too) while a remote shell can't borrow the face of whoever sits at the
camera for `sudo`.

The service applies the same rule to Kenning's polkit dialog when it asks for a token. It
finds the dialog's session through a pidfd the kernel gives it with the connection
(`SO_PEERPIDFD`), not through the process ID, which could belong to another process by the
time it is looked up. Without a pidfd (Linux before 6.5), or once the asker has exited, the
dialog doesn't count as at the computer: face and fingerprint are refused there, and the password still works.

### After a restart

Like a phone, face unlock waits for one sign-in by another method after each boot
(`password_after_boot`, on by default). The service allows a user only once logind
reports a local session of class `user` for them. The login screen can only create
one with the password, a fingerprint or automatic login, because it refuses face
unlock until then.

Users seen signed in are remembered in `/run/kenning/signed-in`, so signing out
doesn't undo it, and `/run` is emptied at every boot. `sudo` and the lock screen always
run inside a session, so they are never affected. The login screen asks
`password-first <user>` before its automatic scan and skips the scan while the answer
is 16, so after a restart it opens on the password box.

### Rate limit

Like `pam_faillock`: once both 3 faces that were seen and not recognized and 3 wrong
passwords fall within 15 minutes, face unlock is locked for that user for 10 minutes
(`max_failures`, `max_password_failures`, `failure_window`, `lockout_minutes`;
`max_password_failures = 0` lets faces alone lock). A scan counts once it has seen a face,
however it ends, so a client that hangs up just before the timeout gets no extra tries.
Frames with no face, or too dark or bright, don't count.

The service never sees passwords. `pam_kenning`, first in the stack, leaves PAM data whose
cleanup `pam_end` calls with the application's final result; when that is a failure and a
password was typed (`PAM_AUTHTOK` is set), the module sends `password-failed <user>`.
Face-only stacks (`kde-face`) and the login screen's automatic attempt type no password,
so they aren't counted. An application that doesn't pass its result to `pam_end` isn't
counted either. The record is kept in `/run/kenning/failures`, so restarting the service
doesn't clear it.

Requests are read side by side with a 2 second deadline for the whole request, at most 4
unfinished per user and 64 in all, so a client sending slowly only holds up itself.

### Ordinary webcams

An IR camera sees a photo or a screen very differently from a face. An ordinary webcam
doesn't. With a webcam:
- Set Up warns about this;
- `sudo` is left out by default;
- the README tells users to keep it off administrator prompts.

## Known weaknesses and open questions

These are where review would help most.

- **No liveness check.** On a webcam, a photo or video can get in. Blink and head-turn
  checks were tried and rejected; ROADMAP.md explains why.
- **A photo held close to an IR camera** seemed to get in on one laptop (2026-12-12),
  but those tries had the owner in view too, and the best face in the picture counts.
  Retried with only the photo in view at the 4.8 default, close up and at a normal
  distance, it didn't get in: about half the scans found no usable face, the rest
  scored above 4.8. Faces filling more than half the picture's width
  (`video/max_face_width`, about 25 cm from a laptop camera) are refused as too close.
  There's still no liveness check, so a better photo isn't ruled out.
- **Accuracy hasn't been measured** beyond the developer's laptop: false accepts and
  false rejects across people, cameras, glasses and lighting are unknown. The 4.8
  threshold (cosine similarity 0.52) is well stricter than the 0.363 in OpenCV's
  SFace sample. It was lowered from 6.0 after a printed photo got in, and was tested
  on one person; it doesn't stop that photo on its own.
- **`sudo kenning test --as-root` runs the engine as root**, outside the sandbox, so
  OpenCV handles camera frames with root rights there. It is only for debugging, and
  only when asked for: without the flag, the test scans in the service.
- **A polkit token isn't tied to one request.** It is tied to the dialog that got it (only
  that dialog knows it) and lasts 15 seconds. PAM modules in polkit's helper can't see
  which request they are checking, so the token can't name one.
- **The lock screen's Fingerprint method relies on the add-on.** Without it the method
  would wait forever (fails safe: the password works); pam-tidy then hands fingerprints
  back to Plasma. Plasma running `kde-fingerprint` unasked is worth an upstream option.
- **The service may verify any user's finger** through fprintd (its polkit rule). It only
  does for root or the user's own account.
- **Signed in at the computer and over SSH at once:** a program started from the SSH
  login outside any session still passes the "at the computer" rule for the lock screen,
  which only unlocks a session the SSH login can use already. Face unlock for `sudo` and
  administrator prompts is refused there unless `allow_outside_session` is on; a finger
  isn't, but has to be put on the reader by someone at the computer.
- **The world-writable socket** relies entirely on the kernel's peer credentials and
  the service's request parsing.
- **Automatic login** counts as signing in after a restart.
- **The lock screen add-on** patches Plasma's own lock screen files on Plasma before
  6.8, and the login screen needs a patched Plasma Login Manager. Both are replaced
  when Plasma updates and re-applied by package hooks.
- **Root or the disk can read face models.** They're feature vectors, not pictures,
  but they are biometric data.

## Code map

| Where                                               | What                                                                              |
|-----------------------------------------------------|-----------------------------------------------------------------------------------|
| `engine/native/src/pam_kenning.cpp`                 | the PAM module and the "at the computer" rule                                     |
| `engine/native/src/lid.h`                           | the closed-lid check, shared by the PAM module and the dialog                     |
| `engine/native/src/service.h`                       | the socket protocol                                                               |
| `engine/native/src/daemon.cpp`                      | the service's socket: connections, request deadline                               |
| `engine/native/src/server.cpp`                      | the service's answers: who may ask, after a restart, rate limit                   |
| `autotests/servertest.cpp`, `autotests/clitest.cpp` | the service's answers and the `kenning` command, with paths inside the build tree |
| `engine/native/src/engine.cpp`, `pipeline.cpp`      | camera, detection, recognition                                                    |
| `engine/native/src/fingerprint.cpp`                 | fingerprints through fprintd                                                      |
| `engine/native/src/grants.h`                        | polkit tokens                                                                     |
| `engine/native/polkit/`                             | the rule that lets the service ask fprintd                                        |
| `polkit-agent/`                                     | Kenning's polkit dialog                                                           |
| `engine/native/systemd/`                            | the service's sandbox                                                             |
| `kcm/src/auth/`                                     | the root helper and its polkit actions                                            |
| `kcm/src/common/settingsschema.cpp`                 | accepted settings and their ranges                                                |
| `packaging/pam-tidy`                                | how `pam_kenning.so` is added to and removed from PAM files                       |
| `ROADMAP.md`                                        | decisions with their measurements                                                 |
