# To do

- **Close-up photo still gets in.** On the Fedora 45 laptop (IR camera, strictness
  4.7), a printed photo held right up to the camera still unlocks, even with the
  too-close check (`video/max_face_width = 0.5`, exit code 20) installed. Find out
  why: run `sudo kenning test` with the photo close and read the widest face it
  reports against the 0.5 limit. The photo may sit just under the limit, or
  YuNet may not see the whole face that close. Then decide whether to lower
  the limit or use something else, such as IR brightness against face size.
- **Photo at normal distance.** The owner will retry with a different photo, held
  back so it looks about face-sized, and record the score it gets at 4.8.
