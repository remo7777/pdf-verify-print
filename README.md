<p align="center">
  <img src="assets/banner.jpg" alt="pdf-verify-print banner" width="100%" />
</p>

<h1 align="center">pdf-verify-print</h1>

<p align="center">
  Verify digitally signed PDFs & generate green-tick print copies right inside <strong>Android Termux</strong> — with zero <code>pip</code> dependencies.
</p>

## Features

- **Online / Offline Verification Mode:** Defaults to **Online** (`pdfsig -aia` with live OCSP revocation checking & timeout), with an easy toggle or `--offline` flag (`pdfsig -no-ocsp`) for fast local NSS DB verification when offline or when a CA OCSP server is down.
- **Verify-Before-Stamp Guard:** Only stamps a green tick when the signature is `VERIFIED_TRUSTED`. Unverified, tampered, revoked, or untrusted PDFs are blocked.
- **Smart Green-Tick Stamp:** Uses `mutool run` to locate `/Sig` widget annotations, update Adobe appearance icons/labels (`Signature Not Verified` → `Signature Valid` + green checkmark), or draw a clean vector fallback badge.
- **Print-Ready Output:** Flattens `AcroForm`, decrypts password-protected PDFs for printing, and saves copies to `verified_prints/` (original signed PDF stays untouched).
- **Termux TUI & Printing:** Built with `gum`, `fzf`, and `fd`. Supports single & batch verification, CA management, Android printing (`termux-open`), and Wi-Fi IPP printers via `cups` (`lp`).

## Install (Termux)

```bash
pkg update -y && pkg install -y python openssl-tool poppler nss-utils mupdf-tools figlet fzf fd ca-certificates gum
# Optional: Wi-Fi printing
pkg install -y cups
```

## Usage

```bash
chmod +x pdf-verify-print.sh

# Interactive menu (toggle Online/Offline mode anytime)
./pdf-verify-print.sh

# Direct CLI mode (Online OCSP + AIA by default)
./pdf-verify-print.sh document.pdf
./pdf-verify-print.sh --online document.pdf
./pdf-verify-print.sh --offline document.pdf

# Optional custom timeout for online OCSP/AIA (default: 20s)
PDF_OCSP_TIMEOUT=15 ./pdf-verify-print.sh document.pdf
```

## Note

- **Paper prints only:** `*_verified_print.pdf` is flattened and decrypted for printing, so it does **not** retain the cryptographic signature. Always keep and submit the **original signed PDF** for electronic/online verification.
- **Offline mode tradeoff:** Using `--offline` skips OCSP revocation & AIA checks; the output clearly indicates `OFFLINE (No OCSP - Revocation Skipped)`.

## Author

- **@remo7777** — [github.com/remo7777](https://github.com/remo7777)

## License

[MIT](LICENSE)

