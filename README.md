<p align="center">
  <img src="assets/banner.jpg" alt="pdf-verify-print banner" width="100%" />
</p>

<h1 align="center">pdf-verify-print</h1>

<p align="center">
  Verify digitally signed PDFs & generate green-tick print copies right inside <strong>Android Termux</strong> — with zero <code>pip</code> dependencies.
</p>

## Features

- **Online / Offline Verification Mode:** Defaults to **Online** (`pdfsig -aia` with live OCSP revocation checking & timeout), with an easy toggle or `--offline` flag (`pdfsig -no-ocsp`) for fast local NSS DB verification when offline or when a CA OCSP server is down.
- **Strict `emBridge` Compatibility Fallback:** Some Indian Govt PDFs signed with `emBridge` omit the optional ASN.1 `NULL` (`05 00`) parameter in RSA PKCS#1 v1.5 `DigestInfo`, causing strict `pdfsig` to fail. When that happens — or if `poppler` (`pdfsig`/`pdfinfo`) is missing or fails to run — the script falls back to a strict pure-Python/OpenSSL check (direct `/ByteRange` CMS extraction, full SHA-256/384/512 + RSA math, trusted Root CA chain via cached intermediates in `~/.config/pdf-verify/intermediates/`, and `mutool` password checking). Any tampered byte or untrusted chain is still blocked.
- **Verify-Before-Stamp Guard:** Only stamps a green tick when the signature is `VERIFIED_TRUSTED`. Unverified, tampered, revoked, or untrusted PDFs are blocked.
- **Smart Green-Tick Stamp:** Uses `mutool run` to locate `/Sig` widget annotations, update Adobe appearance icons/labels (`Signature Not Verified` → `Signature Valid` + green checkmark), or draw a clean vector fallback badge.
- **Print-Ready Output:** Flattens `AcroForm`, decrypts password-protected PDFs for printing, and saves copies to `verified_prints/` (original signed PDF stays untouched).
- **Termux TUI & Printing:** Built with `gum`, `fzf`, and `fd`. Supports single & batch verification, CA management, Android printing (`termux-open`), and Wi-Fi IPP printers via `cups` (`lp`).

## Setup Before Verifying PDFs

<p align="center">
  <img src="assets/setup-steps.jpg" alt="4 quick one-time setup steps in Android Termux" width="100%" />
</p>

1. **Install Required Termux Packages** (no `pip` needed):
   ```bash
   pkg update -y && pkg install -y python openssl-tool poppler nss-utils mupdf-tools figlet fzf fd ca-certificates gum curl tar xz-utils
   # Optional: Wi-Fi IPP printing
   pkg install -y cups
   ```
2. **Grant Storage Access** (so the `fzf` picker can find PDFs in `~/storage/downloads` / `~/storage/shared/Download`):
   ```bash
   termux-setup-storage
   ```
3. **Setup Nerd Font (for TUI icons):**
   Run `./pdf-verify-print.sh` → **Install / Check Required Packages** to automatically download `UbuntuNerdFont-Regular.ttf` into a Termux temp dir, install it to `~/.termux/font.ttf` (with `.bak` backup if a font already exists), and reload Termux settings.
4. **Root CA Trust:**
   On first run, the script automatically loads NSS builtin roots (`libnssckbi.so`) and downloads `CCAIndia2022.cer` from `cca.gov.in` (see [Adding Trusted Root CAs](#adding-trusted-root-cas) below).

### External Apps & Termux Add-ons

- **`Termux:API` / `Termux:Styling`:** Not required. `termux-open` and `termux-reload-settings` come from base **`termux-tools`**.
- **Opening & Printing via `termux-open`:** Install any Android PDF Viewer (e.g., Google Drive PDF Viewer, Adobe Acrobat, MuPDF) plus an Android Print Service plugin (Default Print Service, Mopria, or Epson Print Enabler). You do **not** need `allow-external-apps = true` in `~/.termux/termux.properties` for `termux-open`.

## Usage

<p align="center">
  <img src="assets/workflow-print.jpg" alt="Verify, stamp, and print workflow" width="100%" />
</p>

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

### Interactive Menu Guide

- **Verify & Create Green-Tick Print PDF:** Pick a PDF (`fzf`), verify it, save `verified_prints/<name>_verified_print.pdf`, and print/open via `termux-open` or CUPS.
- **Batch Verify Folder:** Verify and stamp all PDFs inside a folder.
- **Quick Verify Only:** Check signature status without creating a print copy.
- **Switch Mode:** Toggle between `ONLINE (OCSP + AIA)` and `OFFLINE (No OCSP)` — preference is saved in `~/.config/pdf-verify/ocsp_mode`.
- **Manage Trusted Root CAs:** Import, download, sync, or list custom Root CA certificates.
- **Wi-Fi Printer Setup:** Add an IPP Everywhere printer (e.g. Epson) using `cups`.
- **Install / Check Required Packages:** Check/install native Termux packages, optional `cups`, and download/install **Ubuntu Nerd Font Regular** to `~/.termux/font.ttf`.

## Adding Trusted Root CAs

PDFs only contain the signer's public certificate and signature — Root CA trust always comes from your local NSS store (`~/.config/pdf-verify/nssdb/cert9.db`).

1. **Automatic (Default):** On first run, the script automatically loads NSS builtin roots (`libnssckbi.so`) and downloads `CCAIndia2022.cer` from `cca.gov.in` into `~/.config/pdf-verify/certs/CCAIndia2022.pem`.
2. **Import Local File (Recommended for extra CAs):**
   - Download the official `.cer` / `.crt` / `.pem` / `.der` Root CA file.
   - Open the script → **Manage Trusted Root CAs (CCA / Govt)** → **Import Local .cer/.crt/.pem Certificate**.
   - Select the file — it is auto-converted to PEM and synced to the NSS DB.
3. **Manual Copy + Sync (CLI):**
   ```bash
   cp my-root-ca.pem ~/.config/pdf-verify/certs/   # .pem or .crt
   ```
   Then run **Manage Trusted Root CAs** → **Sync All Certs to NSS DB (certutil)**.

Use **List Installed Certificates** anytime to view custom certificates in `~/.config/pdf-verify/certs/`.

## Troubleshooting

- **`UNTRUSTED_CA` in Offline mode:** If a PDF doesn't embed its intermediate CA (e.g. Capricorn, PantaSign), run once with `--online`. Just like Adobe Reader, the script auto-fetches the intermediate via AIA into `~/.config/pdf-verify/intermediates/` (without giving it Root trust) so future offline checks work too.
- **`cert expired ... (valid at signing time)`:** If the signer's certificate was valid when the PDF was signed and expired later, the signature is still checked against signing time (standard PKI / Adobe Reader behavior) with a clear note shown in the details.

## Note

- **Paper prints only:** `*_verified_print.pdf` is flattened and decrypted for printing, so it does **not** retain the cryptographic signature. Always keep and submit the **original signed PDF** for electronic/online verification.
- **Offline mode tradeoff:** Using `--offline` skips OCSP revocation & AIA checks; the output clearly indicates `OFFLINE (No OCSP - Revocation Skipped)`.

## Author

- **@remo7777** — [github.com/remo7777](https://github.com/remo7777)

## License

[MIT](LICENSE)

