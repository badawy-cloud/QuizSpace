# quiz-space-audio

Files our own domain hands out, for Cosmo: a member's upload, the audio Cosmo sends back, and the
file a deferred explanation is about.

- `POST /upload` — the shared key in the `x-upload-key` header, raw bytes as the body. Returns
  `{key, url, expiresAt}`. Allowed types: pdf, docx, txt, png, jpg, webp, mp3, m4a, ogg, wav, webm.
  Up to 10 MB.
- `GET /f/<key>` — no auth, serves the bytes while the key is alive. 404 after that.
- `GET /healthz` — `{ok:true}`.

Rules: the key never appears in a URL, a key is never overwritten, there is no listing, and every
file dies after an hour (its own expiry plus an hourly sweep).

The old single-file worker of the same name (the one that served the sample audio) is replaced by
this project. Its `/cell-sample.mp3` and `/coins.mp3` paths are not part of this spec.
