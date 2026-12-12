# To do

- **Liveness check on IR cameras (2.0).** Revisits the 2026-10-31 roadmap decision
  ("IR already rejects prints"). Printed photos didn't get in on the Fedora laptop at
  the 4.8 default (2026-12-12), so this is a second line of defence, not a fix. Blink and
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
  Ideas from others (2026-12-12):
  - A setting, like Windows Hello's Enhanced Anti-Spoofing, which is off by default
    because it fails more in the dark: liveness on IR cameras that support it.
  - Eyes open, like Face ID's attention check: refuse a face whose eyes are shut,
    so it can't be unlocked while asleep. Passive, from the detector's eye
    landmarks; no blink prompt.
  - A local anti-spoof model (MiniFASNet, as Biopass and Gaze use) stays last:
    Biopass's developers call theirs "quite inaccurate".
- **Password after time away (1.x).** Like Face ID after 48 hours: a
  `core/password_after_hours` setting that asks for the password once when face
  unlock hasn't been used for that long, as after a restart. No image data
  involved.
- **Fedora login screen (#9), what's left.** The rebuilt `plasma-login-manager`,
  the SELinux rule and the CI test are merged and ship in 1.2. Still to do:
  - rebuild it automatically when Fedora updates theirs (COPR; `.copr/Makefile`
    is there, the COPR project isn't set up), or users get the stock login screen
    back on the next Fedora update;
  - confirm on the Fedora laptop, with SELinux enforcing, that face unlock works
    on the login screen with the 1.2 packages, then close #9.
