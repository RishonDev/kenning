# To do

- **Printed photo on an IR camera.** On the Fedora 45 laptop a printed photo held
  close to the camera measures under the too-close limit (`video/max_face_width =
  0.5`), so that check doesn't catch it. At strictness 4.8 the photo mostly fails,
  but now and then it still gets in. What bounds it today is a lockout after
  failed faces alone (`max_password_failures = 0`), which isn't the default yet.
  Next: measure how wide the photo and a real face read across tries, and whether
  IR brightness against face size tells them apart (a real face at that size is
  further from the IR light than a close photo).
- **Photo at normal distance.** The owner will retry with a different photo, held
  back so it looks about face-sized, and record the score it gets at 4.8.
- **Liveness check on IR cameras (2.0).** Reverses the 2026-10-31 roadmap decision,
  whose premise ("IR already rejects prints") the photo above disproved. Blink and
  head turn stay out, for the reasons in ROADMAP.md. Two passive checks, using the
  frames with the emitter on and off:
  - the emitter's reflection in each eye, present only in the lit frames;
  - how unevenly the emitter brightens the face (nose and forehead more than the
    cheeks on a real face, nearly even on paper).
  Privacy comes first: frames stay in memory inside the sandboxed service and are
  thrown away as today. Nothing is stored or sent, and no new permissions or
  network access. First step: `kenning test` prints these measurements as numbers
  only, no images saved, to compare a real face with the photo on the laptop. A
  trained anti-spoof model only if both checks fail to separate them, shipped as
  a local file and never downloaded at runtime. Webcams can't do either check, and
  stay warned about and kept off sudo. Ships as 2.0, not 1.2, on its own branch.
- **Fedora login screen (#9), what's left.** The rebuilt `plasma-login-manager`,
  the SELinux rule and the CI test are merged and ship in 1.2. Still to do:
  - rebuild it automatically when Fedora updates theirs (COPR; `.copr/Makefile`
    is there, the COPR project isn't set up), or users get the stock login screen
    back on the next Fedora update;
  - confirm on the Fedora laptop, with SELinux enforcing, that face unlock works
    on the login screen with the 1.2 packages, then close #9.
