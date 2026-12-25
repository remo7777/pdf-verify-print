<p align="center">
  <img src="assets/banner.jpg" alt="pdf-verify-print banner" width="100%" />
</p>

<h1 align="center">pdf-verify-print</h1>

<p align="center">
  Verify digitally signed PDFs & generate green-tick print copies right inside <strong>Android Termux</strong> — with zero <code>pip</code> dependencies.
</p>

## Features

- **Real Verification First:** Checks PDF digital signatures using `pdfsig` (Poppler) + a local NSS trust store (`cert9.db`, builtin roots, and CCA India 2022 root cert).
- **Verify-Before-Stamp Guard:** Only stamps a green tick when the signature is `VERIFIED_TRUSTED`. Unverified, tampered, or untrusted PDFs are blocked.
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

# Interactive menu
./pdf-verify-print.sh

# Direct CLI mode
./pdf-verify-print.sh document.pdf
```

## Note

- **Paper prints only:** `*_verified_print.pdf` is flattened and decrypted for printing, so it does **not** retain the cryptographic signature. Always keep and submit the **original signed PDF** for electronic/online verification.
- **Revocation check:** Uses `pdfsig -no-ocsp -aia` for fast local verification (online OCSP revocation check is disabled).

## Author

- **@remo7777** — [github.com/remo7777](https://github.com/remo7777)

## License

[MIT](LICENSE)

