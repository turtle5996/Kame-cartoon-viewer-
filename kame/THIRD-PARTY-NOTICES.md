# Third-Party Notices (Kame Server & Web)

Kame server (`src/`) and web UI (`web/`) are licensed under the [MIT License](LICENSE).
The Kame turtle brand marks (`web/logo.png`, `web/favicon.png`, `web/icon-192.png`, `web/apple-touch-icon.png`) were created specifically for this project.

## 1. Web Bundled Software

### PDF.js (Mozilla)
- Version: 4.10.38 (`web/vendor/pdf.mjs`, `web/vendor/pdf.worker.mjs`)
- License: Apache License 2.0
- Full license text: [`web/vendor/PDFJS-LICENSE`](web/vendor/PDFJS-LICENSE)

## 2. Rust Crates (`Cargo.toml` / `Cargo.lock`)

Direct dependencies (see `Cargo.lock` for complete transitive crate list):
- `axum` (MIT)
- `tokio` (MIT)
- `tower-http` (MIT)
- `rusqlite` with bundled SQLite (MIT; SQLite is Public Domain)
- `serde`, `serde_json` (MIT / Apache-2.0)
- `argon2` (MIT / Apache-2.0)
- `uuid` (MIT / Apache-2.0)
- `sha2` (MIT / Apache-2.0)
- `hex` (MIT / Apache-2.0)
- `zip` (MIT)
- `walkdir` (Unlicense / MIT)
- `encoding_rs` (Apache-2.0 / MIT)
- `mime_guess` (MIT)
- `natord` (MIT)

## 3. Docker Container Runtime Packages (`Dockerfile`)

The published Docker image (`debian:bookworm-slim`) installs standard Debian runtime packages (`ca-certificates`, `curl`, `smbclient`).
`kame` invokes `smbclient` only as an external child process and does not link against Samba GPL libraries.
Packages included in the Debian base layer and installed apt packages (including `smbclient`, `samba-libs`, `bash`, etc. under GPL/LGPL and other OSI-approved licenses) remain subject to their respective Debian licenses, with corresponding source packages available from the Debian archive (`deb-src`) matching the base image release (`bookworm`).
