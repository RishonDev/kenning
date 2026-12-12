# To do

- **Printed photo on an IR camera.** On the Fedora 45 laptop a printed photo held
  close to the camera measures under the too-close limit (`video/max_face_width =
  0.5`), so that check doesn't catch it. Earlier tries at strictness 4.8 had it get
  in now and then, but those may have had the owner in view too: the best face in
  the picture counts, so they could have matched the owner. At normal distance,
  with the photo alone in view in a lit room (2026-12-12), about half the tests
  found no usable face (score 99), the rest scored above 4.8, and none got in.
  Next: repeat the close-up with nobody else in view. If it still gets in, measure
  how wide the photo and a real face read across tries, and whether IR brightness
  against face size tells them apart (a real face at that size is further from the
  IR light than a close photo). Until then what bounds it is a lockout after
  failed faces alone (`max_password_failures = 0`), which isn't the default yet.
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
