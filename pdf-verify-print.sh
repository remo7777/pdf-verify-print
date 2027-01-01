#!/data/data/com.termux/files/usr/bin/env bash
# ==============================================================================
# pdf-verify-print.sh - PDF Signature Verifier & Green-Tick Print PDF Generator
# Built with Gum UI for Termux (verifies digital signature before stamping)
# Author  : @remo7777 (https://github.com/remo7777)
# Repo    : https://github.com/remo7777/pdf-verify-print
# License : MIT
# ==============================================================================

set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. Configuration & Theme (Dracula Palette)
# ------------------------------------------------------------------------------
declare -A THEME=(
    [primary]="#bd93f9"
    [secondary]="#6272a4"
    [accent]="#ff79c6"
    [text]="#f8f8f2"
    [info]="#8be9fd"
    [success]="#50fa7b"
    [warning]="#f1fa8c"
    [error]="#ff5555"
)

declare -A ICONS=(
    [cursor]=" "
    [pdf]="󰈦 "
    [shield]="󰒃 "
    [check]="✔"
    [cross]="✖"
    [warn]=""
    [info]="ℹ"
    [folder]="󰉋 "
    [print]="󰐪 "
    [cert]="󰄤 "
    [pkg]=" "
    [down]=" "
    [sync]="󰑓 "
    [list]="󰕸 "
    [back]="󰊕 "
    [exit]="󰅚 "
)

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/pdf-verify"
CERT_DIR="$CONFIG_DIR/certs"
INTER_DIR="$CONFIG_DIR/intermediates"
NSS_DIR="$CONFIG_DIR/nssdb"
OCSP_MODE_FILE="$CONFIG_DIR/ocsp_mode"
SYS_CA_BUNDLE="${PREFIX:-/usr}/etc/tls/cert.pem"
OUT_DIR_DEFAULT="$PWD/verified_prints"
OCSP_TIMEOUT="${PDF_OCSP_TIMEOUT:-20}"
mkdir -p "$CERT_DIR" "$INTER_DIR" "$NSS_DIR"

OCSP_MODE="online"
if [[ -f "$OCSP_MODE_FILE" ]]; then
    saved_mode=$(tr -d '[:space:]' < "$OCSP_MODE_FILE" 2>/dev/null || true)
    [[ "$saved_mode" == "offline" || "$saved_mode" == "online" ]] && OCSP_MODE="$saved_mode"
fi

# ------------------------------------------------------------------------------
# 2. Cleanup & Pre-flight Checks
# ------------------------------------------------------------------------------
cleanup_on_exit() {
    tput cnorm 2>/dev/null || printf "\033[?25h" || true
}
trap cleanup_on_exit EXIT SIGINT SIGTERM

ensure_gum() {
    if command -v gum >/dev/null 2>&1; then
        return 0
    fi
    echo -e "\e[33m[!] 'gum' is required for the UI but is not installed.\e[0m"
    read -r -p "Install 'gum' via pkg now? [y/N]: " ans
    if [[ "${ans,,}" == "y" ]]; then
        pkg update -y && pkg install -y gum
    else
        echo "Cannot continue without 'gum'. Run: pkg install gum"
        exit 1
    fi
}

# ------------------------------------------------------------------------------
# 3. UI Helpers
# ------------------------------------------------------------------------------
draw_header() {
    clear 2>/dev/null || true
    local cols
    cols=$(tput cols 2>/dev/null || echo 60)
    local sep
    sep=$(printf '━%.0s' $(seq 1 "$cols"))

    if command -v figlet >/dev/null 2>&1; then
        local fig_out
        fig_out=$(figlet -w "$cols" "PDF Verify" 2>/dev/null || figlet "PDF Verify" 2>/dev/null || true)
        if [[ -n "$fig_out" ]]; then
            if command -v lolcat >/dev/null 2>&1; then
                printf '%s\n' "$fig_out" | lolcat -f 2>/dev/null || printf '\e[38;2;189;147;249m%s\e[0m\n' "$fig_out"
            else
                printf '\e[38;2;189;147;249m%s\e[0m\n' "$fig_out"
            fi
        fi
    else
        echo -e "\e[1;38;2;189;147;249m  ${ICONS[shield]} PDF VERIFY & PRINT\e[0m"
    fi

    echo -e "\e[38;2;139;233;253m${ICONS[shield]}PDF Signature Verifier & Green-Tick Print Tool\e[0m"
    echo -e "\e[38;2;98;114;164m  by @remo7777  •  github.com/remo7777/pdf-verify-print\e[0m"
    echo -e "\e[38;2;98;114;164m${sep}\e[0m"
}

notify_box() {
    local color="$1"
    local title="$2"
    local body="${3:-}"
    local icon="${ICONS[info]}"
    [[ "$color" == "${THEME[success]}" ]] && icon="${ICONS[check]}"
    [[ "$color" == "${THEME[warning]}" ]] && icon="${ICONS[warn]}"
    [[ "$color" == "${THEME[error]}" ]]   && icon="${ICONS[cross]}"

    echo ""
    gum style --foreground="$color" --bold "$icon  $title"
    if [[ -n "$body" ]]; then
        printf '%s\n' "$body"
    fi
    echo ""
}

clean_selection() {
    echo "$1" | sed 's/^[^[:alnum:]]*//'
}

is_cancelled() {
    local val="${1:-}"
    [[ -z "$val" ]] || [[ "$val" == *"nothing selected"* ]] || [[ "$val" == *"cancelled"* ]]
}

pause_prompt() {
    echo ""
    read -r -p "Press [Enter] to continue..."
}

# ------------------------------------------------------------------------------
# 4. Dependency Installer & Checker
# ------------------------------------------------------------------------------
setup_nerd_font() {
    local termux_dir="$HOME/.termux"
    local font_dest="$termux_dir/font.ttf"
    local font_name="UbuntuNerdFont-Regular.ttf"
    local font_url="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/Ubuntu.tar.xz"
    local prompt_msg="Download & install Ubuntu Nerd Font Regular (~/.termux/font.ttf) for icons?"

    if [[ -f "$font_dest" ]]; then
        echo -e "\e[32m[✔]\e[0m Custom Termux font already set ($font_dest)"
        prompt_msg="Replace existing ~/.termux/font.ttf with Ubuntu Nerd Font Regular? (backup saved)"
    else
        echo -e "\e[33m[!]\e[0m No custom Nerd Font found at $font_dest (icons may show as boxes)"
    fi

    if ! gum confirm "$prompt_msg"; then
        return 0
    fi

    if ! command -v curl >/dev/null 2>&1 || ! command -v tar >/dev/null 2>&1 || ! command -v xz >/dev/null 2>&1; then
        notify_box "${THEME[warning]}" "Missing download/extract tool" "Install required tools first: pkg install curl tar xz-utils"
        return 1
    fi

    local tmp_base="${TMPDIR:-${PREFIX:-/usr}/tmp}"
    mkdir -p "$tmp_base"
    local tmp_dir=""
    if ! tmp_dir=$(mktemp -d "$tmp_base/pdf-verify-font.XXXXXX"); then
        notify_box "${THEME[error]}" "Failed to create temp directory in $tmp_base"
        return 1
    fi

    local archive="$tmp_dir/Ubuntu.tar.xz"
    if ! gum spin --spinner="points" --title=" Downloading Ubuntu Nerd Font..." -- \
        curl -fsSL --max-time 60 "$font_url" -o "$archive"; then
        rm -rf "$tmp_dir"
        notify_box "${THEME[error]}" "Failed to download Ubuntu Nerd Font" "Check internet connection and retry."
        return 1
    fi

    if ! gum spin --spinner="points" --title=" Extracting $font_name..." -- \
        tar -xJf "$archive" -C "$tmp_dir" "$font_name"; then
        rm -rf "$tmp_dir"
        notify_box "${THEME[error]}" "Failed to extract $font_name from archive"
        return 1
    fi

    if [[ ! -s "$tmp_dir/$font_name" ]]; then
        rm -rf "$tmp_dir"
        notify_box "${THEME[error]}" "Extracted font file is missing or empty"
        return 1
    fi

    mkdir -p "$termux_dir"
    if [[ -f "$font_dest" ]]; then
        cp -f "$font_dest" "$termux_dir/font.ttf.bak" || true
    fi

    if ! cp -f "$tmp_dir/$font_name" "$font_dest"; then
        rm -rf "$tmp_dir"
        notify_box "${THEME[error]}" "Failed to install font to $font_dest"
        return 1
    fi

    rm -rf "$tmp_dir"
    if command -v termux-reload-settings >/dev/null 2>&1; then
        termux-reload-settings >/dev/null 2>&1 || true
    fi

    local msg="Installed: $font_dest ($font_name)"
    [[ -f "$termux_dir/font.ttf.bak" ]] && msg+=$'\n'"Backup   : $termux_dir/font.ttf.bak"
    msg+=$'\n'"Restart Termux if icons do not refresh immediately."
    notify_box "${THEME[success]}" "Ubuntu Nerd Font installed!" "$msg"
}

install_dependencies() {
    draw_header
    echo "Checking native Termux dependencies (no pip required)..."
    echo ""

    local pkg_list=(python openssl-tool poppler nss-utils mupdf-tools figlet fzf fd ca-certificates gum)
    for p in "${pkg_list[@]}"; do
        local cmd="$p"
        [[ "$p" == "openssl-tool" ]] && cmd="openssl"
        [[ "$p" == "poppler" ]] && cmd="pdfsig"
        [[ "$p" == "nss-utils" ]] && cmd="certutil"
        [[ "$p" == "mupdf-tools" ]] && cmd="mutool"
        [[ "$p" == "python" ]] && cmd="python3"

        if [[ "$p" == "ca-certificates" ]]; then
            if [[ -f "${PREFIX:-/usr}/etc/tls/cert.pem" ]]; then
                echo -e "\e[32m[✔]\e[0m $p already installed"
                continue
            fi
        elif command -v "$cmd" >/dev/null 2>&1; then
            echo -e "\e[32m[✔]\e[0m $p already installed"
            continue
        fi

        if gum confirm "Install missing Termux package '$p'?"; then
            gum spin --spinner="points" --title=" Installing $p..." -- pkg install -y "$p" || {
                notify_box "${THEME[error]}" "Failed to install $p"
            }
        fi
    done

    echo ""
    if command -v lp >/dev/null 2>&1 && command -v cupsd >/dev/null 2>&1; then
        echo -e "\e[32m[✔]\e[0m CUPS ('cups') already installed for Wi-Fi printing"
    elif gum confirm "Install 'cups' for direct Wi-Fi printer (Epson L6270 / IPP) printing?"; then
        gum spin --spinner="points" --title=" Installing cups..." -- pkg install -y cups || {
            notify_box "${THEME[error]}" "Failed to install cups"
        }
    fi

    echo ""
    setup_nerd_font || true

    notify_box "${THEME[success]}" "Dependency check finished!"
    pause_prompt
}

# ------------------------------------------------------------------------------
# 5. Embedded Python Engine: Real Verification + Vector Green-Tick Stamping
# ------------------------------------------------------------------------------
run_python_engine() {
    local mode="$1"       # verify | stamp
    local pdf_path="$2"
    local out_path="${3:-}"
    local password="${4:-}"
    local corner="${5:-bottom-right}"
    local ocsp_mode="${6:-$OCSP_MODE}"

    PDF_MODE="$mode" \
    PDF_IN="$pdf_path" \
    PDF_OUT="$out_path" \
    PDF_PASS="$password" \
    PDF_NSS_DIR="$NSS_DIR" \
    PDF_CERT_DIR="$CERT_DIR" \
    PDF_INTER_DIR="$INTER_DIR" \
    PDF_SYS_CA="$SYS_CA_BUNDLE" \
    PDF_CORNER="$corner" \
    PDF_OCSP_MODE="$ocsp_mode" \
    PDF_OCSP_TIMEOUT="$OCSP_TIMEOUT" \
    python3 - <<'PYEOF'
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

MODE = os.environ["PDF_MODE"]
PDF_IN = os.environ["PDF_IN"]
PDF_OUT = os.environ.get("PDF_OUT", "")
PDF_PASS = os.environ.get("PDF_PASS", "")
NSS_DIR = Path(os.environ["PDF_NSS_DIR"])
CERT_DIR = Path(os.environ.get("PDF_CERT_DIR", ""))
INTER_DIR = Path(os.environ.get("PDF_INTER_DIR", ""))
SYS_CA = Path(os.environ.get("PDF_SYS_CA", ""))
CORNER = os.environ.get("PDF_CORNER", "bottom-right")
OCSP_MODE = os.environ.get("PDF_OCSP_MODE", "online").strip().lower()
if OCSP_MODE not in ("online", "offline"):
    OCSP_MODE = "online"
try:
    OCSP_TIMEOUT = max(5, int(os.environ.get("PDF_OCSP_TIMEOUT", "20")))
except ValueError:
    OCSP_TIMEOUT = 20


def out_json(data, exit_code=0):
    print(json.dumps(data, ensure_ascii=False))
    sys.exit(exit_code)


def check_pdf_access(path, password):
    pdfinfo_bin = shutil.which("pdfinfo")
    if pdfinfo_bin:
        try:
            cmd = [pdfinfo_bin]
            if password:
                cmd.extend(["-upw", password])
            cmd.append(path)
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
            err = (proc.stderr or "") + "\n" + (proc.stdout or "")
            if "Incorrect password" in err:
                if not password:
                    out_json({"status": "PASSWORD_REQUIRED", "message": "PDF is password-protected."})
                out_json({"status": "WRONG_PASSWORD", "message": "Incorrect PDF password."})
            if proc.returncode == 0:
                return
        except Exception:
            pass

    # Fallback password check via mutool (if pdfinfo is missing or errored)
    mutool_bin = shutil.which("mutool")
    if mutool_bin:
        js = (
            "var doc = new PDFDocument(scriptArgs[0]);\n"
            "if (doc.needsPassword()) {\n"
            "    if (!scriptArgs[1]) print('PW:REQUIRED');\n"
            "    else if (!doc.authenticatePassword(scriptArgs[1])) print('PW:WRONG');\n"
            "    else print('PW:OK');\n"
            "} else { print('PW:OK'); }\n"
        )
        js_path = None
        try:
            with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as tf:
                tf.write(js)
                js_path = tf.name
            proc = subprocess.run(
                [mutool_bin, "run", js_path, path, password or ""],
                capture_output=True,
                text=True,
                timeout=15,
            )
            out = (proc.stdout or "") + "\n" + (proc.stderr or "")
            if "PW:REQUIRED" in out:
                out_json({"status": "PASSWORD_REQUIRED", "message": "PDF is password-protected."})
            if "PW:WRONG" in out:
                out_json({"status": "WRONG_PASSWORD", "message": "Incorrect PDF password."})
        except Exception:
            pass
        finally:
            if js_path:
                try:
                    os.unlink(js_path)
                except OSError:
                    pass


def stamp_with_mutool(in_path, out_path, password, sig_results, corner):
    mutool_bin = shutil.which("mutool")
    if not mutool_bin:
        return None

    js_code = r"""
function pdfEscape(text) {
    var s = String(text || "");
    var out = "";
    for (var i = 0; i < s.length; i++) {
        var ch = s.charCodeAt(i);
        var c = s.charAt(i);
        if (ch < 32 || ch > 255) c = "?";
        if (c === "\\" || c === "(" || c === ")") out += "\\";
        out += c;
    }
    return out;
}

function fitText(text, maxWidth, fontSize) {
    var avgCharW = fontSize * 0.48;
    var maxChars = Math.max(6, Math.floor(maxWidth / Math.max(avgCharW, 1.0)));
    var s = String(text || "");
    if (s.length <= maxChars) return s;
    return s.substring(0, maxChars - 3) + "...";
}

function buildStampStream(x, y, w, h, signer, sigTime) {
    if (w < 90) w = 175;
    if (h < 34) h = 46;

    var pad = Math.max(3.0, Math.min(w, h) * 0.08);
    var badgeD = Math.min(h - 2 * pad, w * 0.18, 28.0);
    var cx = x + pad + badgeD / 2.0;
    var cy = y + h / 2.0;
    var r = badgeD / 2.0;
    var k = 0.5522847498 * r;

    var textX = x + pad * 2 + badgeD;
    var textW = Math.max(40.0, (x + w - pad) - textX);
    var titleFs = Math.max(5.5, Math.min(10.5, h * 0.18, textW / 8.5));
    var bodyFs = Math.max(4.2, Math.min(w <= 130 ? 6.2 : 7.2, h * 0.115));

    var line1 = fitText("Signature Valid", textW, titleFs);
    var line2 = fitText(w <= 130 ? (signer || "Verified") : ("Signed by: " + (signer || "Verified")), textW, bodyFs);
    var line3 = fitText(sigTime ? (w <= 130 ? sigTime : ("Date: " + sigTime)) : "Digitally Verified", textW, bodyFs);
    var line4 = fitText(w <= 130 ? "Verified Print Copy" : "Status: Verified Print Copy", textW, bodyFs);

    var topY = y + h - pad - titleFs;
    var step = (h - 2 * pad - titleFs) / 3.2;

    var cmds = [
        "q",
        "1 1 1 rg",
        x.toFixed(2) + " " + y.toFixed(2) + " " + w.toFixed(2) + " " + h.toFixed(2) + " re f",
        "0.086 0.639 0.290 RG 0.9 w",
        x.toFixed(2) + " " + y.toFixed(2) + " " + w.toFixed(2) + " " + h.toFixed(2) + " re S",
        "0.086 0.639 0.290 rg",
        cx.toFixed(2) + " " + (cy + r).toFixed(2) + " m",
        (cx + k).toFixed(2) + " " + (cy + r).toFixed(2) + " " + (cx + r).toFixed(2) + " " + (cy + k).toFixed(2) + " " + (cx + r).toFixed(2) + " " + cy.toFixed(2) + " c",
        (cx + r).toFixed(2) + " " + (cy - k).toFixed(2) + " " + (cx + k).toFixed(2) + " " + (cy - r).toFixed(2) + " " + cx.toFixed(2) + " " + (cy - r).toFixed(2) + " c",
        (cx - k).toFixed(2) + " " + (cy - r).toFixed(2) + " " + (cx - r).toFixed(2) + " " + (cy - k).toFixed(2) + " " + (cx - r).toFixed(2) + " " + cy.toFixed(2) + " c",
        (cx - r).toFixed(2) + " " + (cy + k).toFixed(2) + " " + (cx - k).toFixed(2) + " " + (cy + r).toFixed(2) + " " + cx.toFixed(2) + " " + (cy + r).toFixed(2) + " c",
        "f",
        "1 1 1 RG 1 J 1 j",
        Math.max(1.4, r * 0.22).toFixed(2) + " w",
        (cx - r * 0.45).toFixed(2) + " " + (cy - r * 0.02).toFixed(2) + " m",
        (cx - r * 0.12).toFixed(2) + " " + (cy - r * 0.36).toFixed(2) + " l",
        (cx + r * 0.48).toFixed(2) + " " + (cy + r * 0.35).toFixed(2) + " l",
        "S",
        "BT",
        "0.086 0.639 0.290 rg",
        "/TVF2 " + titleFs.toFixed(2) + " Tf",
        textX.toFixed(2) + " " + topY.toFixed(2) + " Td",
        "(" + pdfEscape(line1) + ") Tj",
        "ET",
        "BT",
        "0.15 0.16 0.20 rg",
        "/TVF1 " + bodyFs.toFixed(2) + " Tf",
        textX.toFixed(2) + " " + (topY - step).toFixed(2) + " Td",
        "(" + pdfEscape(line2) + ") Tj",
        "0 -" + step.toFixed(2) + " Td",
        "(" + pdfEscape(line3) + ") Tj",
        "0 -" + step.toFixed(2) + " Td",
        "(" + pdfEscape(line4) + ") Tj",
        "ET",
        "Q"
    ];
    return cmds.join("\n") + "\n";
}

function isSigAnnot(a) {
    if (!a) return false;
    if (String(a.Subtype) !== "/Widget") return false;
    if (String(a.FT) === "/Sig") return true;
    if (a.Parent && String(a.Parent.FT) === "/Sig") return true;
    return false;
}

function buildCheckmarkIconStream(bbox) {
    var bx0 = 0, by0 = 0, bx1 = 100, by1 = 100;
    if (bbox && bbox.length === 4) {
        bx0 = Number(bbox[0]); by0 = Number(bbox[1]);
        bx1 = Number(bbox[2]); by1 = Number(bbox[3]);
    }
    var bw = Math.max(1, bx1 - bx0);
    var bh = Math.max(1, by1 - by0);
    function px(u) { return (bx0 + u * bw).toFixed(2); }
    function py(v) { return (by0 + v * bh).toFixed(2); }

    return [
        "q",
        "0.22 0.80 0.38 rg",
        "0.08 0.52 0.20 RG",
        Math.max(1.2, Math.min(bw, bh) * 0.018).toFixed(2) + " w",
        "1 J 1 j",
        px(0.10) + " " + py(0.48) + " m",
        px(0.36) + " " + py(0.14) + " l",
        px(0.90) + " " + py(0.86) + " l",
        px(0.80) + " " + py(0.92) + " l",
        px(0.36) + " " + py(0.34) + " l",
        px(0.20) + " " + py(0.56) + " l",
        "h",
        "B",
        "Q"
    ].join("\n") + "\n";
}

function tryUpdateAdobeAppearance(doc, page, annot, lx, by, w, h, stampIdx) {
    if (!annot.AP || !annot.AP.N) return null;
    var apN = annot.AP.N;
    var frm = (apN.Resources && apN.Resources.XObject && apN.Resources.XObject.FRM)
        ? apN.Resources.XObject.FRM
        : apN;

    if (!frm || !frm.Resources || !frm.Resources.XObject || !frm.Resources.XObject.n2) {
        return null;
    }

    var xobjs = frm.Resources.XObject;
    if (xobjs.n1) {
        var n1 = xobjs.n1;
        n1.writeStream(buildCheckmarkIconStream(n1.BBox));
    } else if (xobjs.n3) {
        var n3 = xobjs.n3;
        n3.writeStream(buildCheckmarkIconStream(n3.BBox));
    }

    function replaceUnverifiedLabel(xobj, addGreenColor) {
        if (!xobj) return;
        var s = "";
        try { s = xobj.readStream().asString(); } catch (e) { s = ""; }
        if (!s) return;
        var updated = s
            .replace(/\(Signature Not Verified\)/gi, "(Signature Valid)")
            .replace(/\(Signature Validity Unknown\)/gi, "(Signature Valid)")
            .replace(/\(Not Verified\)/gi, "(Signature Valid)")
            .replace(/\(Validity Unknown\)/gi, "(Signature Valid)");
        if (updated !== s) {
            if (addGreenColor) {
                updated = updated.replace(/\bBT\b/, "BT\n0.06 0.52 0.18 rg");
            }
            xobj.writeStream(updated);
        }
    }

    replaceUnverifiedLabel(xobjs.n4, true);
    replaceUnverifiedLabel(xobjs.n2, false);

    if (!page.Resources) page.Resources = doc.newDictionary();
    if (!page.Resources.XObject) page.Resources.XObject = doc.newDictionary();
    var xname = "TVAP" + stampIdx;
    page.Resources.XObject[xname] = apN;

    var apBBox = apN.BBox;
    var bx0 = 0, by0 = 0, bx1 = w, by1 = h;
    if (apBBox && apBBox.length === 4) {
        bx0 = Number(apBBox[0]); by0 = Number(apBBox[1]);
        bx1 = Number(apBBox[2]); by1 = Number(apBBox[3]);
    }
    var bw = bx1 - bx0, bh = by1 - by0;
    var sx = bw ? (w / bw) : 1.0;
    var sy = bh ? (h / bh) : 1.0;
    var tx = lx - bx0 * sx;
    var ty = by - by0 * sy;

    return "q " + sx.toFixed(4) + " 0 0 " + sy.toFixed(4) + " " + tx.toFixed(2) + " " + ty.toFixed(2) + " cm /" + xname + " Do Q\n";
}

function appendStampToPage(doc, page, font1, font2, streamText) {
    if (!page.Resources) page.Resources = doc.newDictionary();
    if (!page.Resources.Font) page.Resources.Font = doc.newDictionary();
    page.Resources.Font.TVF1 = font1;
    page.Resources.Font.TVF2 = font2;

    var qStart = doc.addStream("q\n", {});
    var qEnd = doc.addStream("\nQ\n" + streamText, {});
    var arr = doc.newArray();
    if (page.Contents) {
        arr.push(qStart);
        if (page.Contents.isArray()) {
            for (var c = 0; c < page.Contents.length; c++) arr.push(page.Contents[c]);
        } else {
            arr.push(page.Contents);
        }
        arr.push(qEnd);
    } else {
        arr.push(doc.addStream(streamText, {}));
    }
    page.Contents = arr;
}

var inPath = scriptArgs[0];
var outPath = scriptArgs[1];
var pass = scriptArgs[2] || "";
var sigResults = JSON.parse(scriptArgs[3] || "[]");
var corner = scriptArgs[4] || "bottom-right";

var doc = new PDFDocument(inPath);
if (doc.needsPassword()) {
    if (!doc.authenticatePassword(pass)) {
        throw new Error("Password authentication failed in mutool.");
    }
}

var font1 = doc.addSimpleFont(new Font("Helvetica"));
var font2 = doc.addSimpleFont(new Font("Helvetica-Bold"));

var root = doc.getTrailer().Root;
if (root && root.AcroForm) {
    delete root.AcroForm;
}

var defaultSigner = sigResults.length > 0 ? sigResults[0].signer : "Verified Signer";
var defaultTime = sigResults.length > 0 ? sigResults[0].time : "";
var stampedVisible = 0;
var pageCount = doc.countPages();

for (var pIdx = 0; pIdx < pageCount; pIdx++) {
    var page = doc.findPage(pIdx);
    var streamChunk = "";
    if (page.Annots) {
        var kept = doc.newArray();
        for (var j = 0; j < page.Annots.length; j++) {
            var annot = page.Annots[j];
            if (isSigAnnot(annot)) {
                var rect = annot.Rect;
                if (rect && rect.length === 4) {
                    var x1 = Number(rect[0]), y1 = Number(rect[1]);
                    var x2 = Number(rect[2]), y2 = Number(rect[3]);
                    var lx = Math.min(x1, x2), rx = Math.max(x1, x2);
                    var by = Math.min(y1, y2), ty = Math.max(y1, y2);
                    var w = rx - lx, h = ty - by;
                    if (w > 10 && h > 10) {
                        var signer = defaultSigner;
                        var stime = defaultTime;
                        if (stampedVisible < sigResults.length) {
                            signer = sigResults[stampedVisible].signer || defaultSigner;
                            stime = sigResults[stampedVisible].time || defaultTime;
                        }
                        var preserved = tryUpdateAdobeAppearance(doc, page, annot, lx, by, w, h, stampedVisible);
                        if (preserved !== null) {
                            streamChunk += preserved;
                        } else {
                            streamChunk += buildStampStream(lx, by, w, h, signer, stime);
                        }
                        stampedVisible++;
                    }
                }
                continue;
            }
            kept.push(annot);
        }
        if (kept.length > 0) page.Annots = kept;
        else delete page.Annots;
    }
    if (streamChunk.length > 0) {
        appendStampToPage(doc, page, font1, font2, streamChunk);
    }
}

if (stampedVisible === 0 && pageCount > 0) {
    var lastPage = doc.findPage(pageCount - 1);
    var mb = lastPage.MediaBox;
    var mx0 = Number(mb[0]), my0 = Number(mb[1]);
    var mx1 = Number(mb[2]), my1 = Number(mb[3]);
    var bw = 185.0, bh = 50.0, margin = 24.0;
    var bx = mx1 - bw - margin, by = my0 + margin;
    if (corner === "bottom-left") { bx = mx0 + margin; by = my0 + margin; }
    else if (corner === "top-right") { bx = mx1 - bw - margin; by = my1 - bh - margin; }
    else if (corner === "top-left") { bx = mx0 + margin; by = my1 - bh - margin; }
    appendStampToPage(doc, lastPage, font1, font2, buildStampStream(bx, by, bw, bh, defaultSigner, defaultTime));
    stampedVisible = 1;
}

doc.save(outPath, "decrypt,garbage");
print("STAMP_COUNT:" + stampedVisible);
"""

    Path(out_path).parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False) as tf:
        tf.write(js_code)
        js_path = tf.name

    try:
        proc = subprocess.run(
            [mutool_bin, "run", js_path, in_path, out_path, password or "", json.dumps(sig_results), corner],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError((proc.stderr or proc.stdout or "mutool run failed").strip())
        for line in (proc.stdout or "").splitlines():
            if line.startswith("STAMP_COUNT:"):
                return int(line.split(":", 1)[1].strip())
        return 1
    finally:
        try:
            os.unlink(js_path)
        except OSError:
            pass


def parse_pdfsig_output(output, ocsp_mode):
    if "does not contain any signatures" in output or "No signatures found" in output:
        return {
            "status": "NO_SIGNATURE",
            "engine": "pdfsig",
            "ocsp_mode": ocsp_mode,
            "message": "No digital signature embedded in this PDF.",
            "signatures": [],
        }

    blocks = re.split(r"Signature #\d+:\s*", output)
    sig_blocks = [b for b in blocks[1:] if b.strip()]
    if not sig_blocks:
        return {
            "status": "ERROR",
            "engine": "pdfsig",
            "ocsp_mode": ocsp_mode,
            "message": output.strip() or "pdfsig failed to inspect PDF.",
            "signatures": [],
        }

    sig_results = []
    all_ok = True
    any_tampered = False
    any_revoked = False
    any_untrusted = False
    any_ocsp_unavailable = False

    for idx, blk in enumerate(sig_blocks, 1):
        signer = "Unknown"
        sig_time = ""
        sig_val = ""
        cert_val = ""

        for line in blk.splitlines():
            line_s = line.strip()
            if line_s.startswith("- Signer Certificate Common Name:"):
                signer = line_s.split(":", 1)[1].strip() or "Unknown"
            elif line_s.startswith("- Signing Time:"):
                sig_time = line_s.split(":", 1)[1].strip()
            elif line_s.startswith("- Signature Validation:"):
                sig_val = line_s.split(":", 1)[1].strip()
            elif line_s.startswith("- Certificate Validation:"):
                cert_val = line_s.split(":", 1)[1].strip()

        cert_val_l = cert_val.lower()
        intact_valid = "Signature is Valid" in sig_val
        revoked = (
            "revoked" in cert_val_l
            and "not revoked" not in cert_val_l
            and "no revocation" not in cert_val_l
        )
        trusted = ("Certificate is Trusted" in cert_val) and not revoked

        if ocsp_mode == "offline":
            ocsp_status = "SKIPPED_OFFLINE"
        elif revoked:
            ocsp_status = "REVOKED"
        elif any(
            tok in cert_val_l
            for tok in (
                "ocsp",
                "revocation",
                "unable to verify",
                "could not connect",
                "network",
                "timeout",
                "timed out",
            )
        ):
            ocsp_status = "UNAVAILABLE"
            any_ocsp_unavailable = True
        elif trusted:
            ocsp_status = "CHECKED"
        else:
            ocsp_status = "UNKNOWN"

        if not intact_valid:
            any_tampered = True
            all_ok = False
        elif revoked:
            any_revoked = True
            all_ok = False
        elif not trusted:
            any_untrusted = True
            all_ok = False

        sig_results.append({
            "field": f"Signature #{idx}",
            "signer": signer,
            "issuer": cert_val or "NSS Trust Store",
            "time": sig_time,
            "intact": intact_valid,
            "valid": intact_valid,
            "trusted": trusted,
            "revoked": revoked,
            "ocsp_status": ocsp_status,
            "summary": f"{sig_val} | {cert_val}",
        })

    if all_ok:
        overall = "VERIFIED_TRUSTED"
        if ocsp_mode == "offline":
            msg = "Valid & trusted locally (OCSP revocation check SKIPPED - offline mode)."
        elif any_ocsp_unavailable:
            msg = "Valid & trusted via NSS, but OCSP response was unavailable/inconclusive."
        else:
            msg = "All digital signatures are valid, trusted, and OCSP-checked (via pdfsig/NSS)."
    elif any_revoked:
        overall = "REVOKED_CERT"
        msg = "Signer certificate has been REVOKED!"
    elif any_tampered:
        overall = "INVALID_SIGNATURE"
        msg = "Signature invalid or document modified after signing!"
    elif any_untrusted:
        overall = "UNTRUSTED_CA"
        msg = "Signature valid, but Root CA is not trusted in NSS DB."
    else:
        overall = "INVALID_SIGNATURE"
        msg = "Verification failed."

    return {
        "status": overall,
        "engine": "pdfsig",
        "ocsp_mode": ocsp_mode,
        "message": msg,
        "signatures": sig_results,
    }


def verify_with_pdfsig(path, password, ocsp_mode):
    pdfsig_bin = shutil.which("pdfsig")
    if not pdfsig_bin:
        return None

    cmd = [pdfsig_bin]
    if ocsp_mode == "offline":
        cmd.append("-no-ocsp")
    else:
        cmd.append("-aia")
    if (NSS_DIR / "cert9.db").is_file() or (NSS_DIR / "cert8.db").is_file():
        cmd.extend(["-nssdir", f"sql:{NSS_DIR}"])
    if password:
        cmd.extend(["-upw", password])
    cmd.append(path)

    try:
        proc = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=OCSP_TIMEOUT if ocsp_mode == "online" else 30,
        )
    except subprocess.TimeoutExpired:
        return {
            "status": "OCSP_TIMEOUT",
            "engine": "pdfsig",
            "ocsp_mode": ocsp_mode,
            "message": f"Online OCSP/AIA verification timed out after {OCSP_TIMEOUT}s. Check internet or retry in Offline mode (--offline).",
            "signatures": [],
        }
    except Exception as exc:
        return {
            "status": "ERROR",
            "engine": "pdfsig",
            "ocsp_mode": ocsp_mode,
            "message": f"pdfsig execution error: {exc}",
            "signatures": [],
        }

    output = (proc.stdout or "") + "\n" + (proc.stderr or "")
    return parse_pdfsig_output(output, ocsp_mode)


# --- Strict emBridge / Missing-NULL DigestInfo Cryptographic Fallback ---
DIGEST_OIDS = {
    "2.16.840.1.101.3.4.2.1": (
        "sha256",
        hashlib.sha256,
        (
            bytes.fromhex("3031300d060960864801650304020105000420"),  # RFC 8017 standard
            bytes.fromhex("302f300b06096086480165030402010420"),      # Missing NULL (emBridge)
        ),
    ),
    "2.16.840.1.101.3.4.2.2": (
        "sha384",
        hashlib.sha384,
        (
            bytes.fromhex("3041300d060960864801650304020205000430"),
            bytes.fromhex("303f300b06096086480165030402020430"),
        ),
    ),
    "2.16.840.1.101.3.4.2.3": (
        "sha512",
        hashlib.sha512,
        (
            bytes.fromhex("3051300d060960864801650304020305000440"),
            bytes.fromhex("304f300b06096086480165030402030440"),
        ),
    ),
}


def der_read_tlv(buf, pos=0):
    if pos >= len(buf):
        raise ValueError("Truncated DER")
    tag = buf[pos]
    pos += 1
    if pos >= len(buf):
        raise ValueError("Truncated DER length")
    first = buf[pos]
    pos += 1
    if first < 0x80:
        length = first
    elif first == 0x80:
        # Indefinite length BER (rare in CMS): scan to matching EOC
        raise ValueError("Indefinite length BER not supported here")
    else:
        nbytes = first & 0x7F
        if pos + nbytes > len(buf):
            raise ValueError("Truncated DER long length")
        length = int.from_bytes(buf[pos:pos + nbytes], "big")
        pos += nbytes
    end = pos + length
    if end > len(buf):
        raise ValueError("DER value out of bounds")
    return tag, pos, end, buf[pos:end]


def der_children(buf, start, end):
    out = []
    pos = start
    while pos < end:
        tag, vstart, vend, val = der_read_tlv(buf, pos)
        out.append((tag, pos, vend, val))
        pos = vend
    return out


def der_decode_oid(raw):
    if not raw:
        return ""
    first = raw[0]
    parts = [first // 40, first % 40]
    val = 0
    for b in raw[1:]:
        val = (val << 7) | (b & 0x7F)
        if not (b & 0x80):
            parts.append(val)
            val = 0
    return ".".join(str(p) for p in parts)


def der_parse_time(tag, raw):
    s = raw.decode("ascii", errors="strict")
    if tag == 0x17:  # UTCTime YYMMDDHHMMSSZ
        yy = int(s[:2])
        year = 2000 + yy if yy < 50 else 1900 + yy
        return datetime.datetime(
            year, int(s[2:4]), int(s[4:6]), int(s[6:8]), int(s[8:10]), int(s[10:12]),
            tzinfo=datetime.timezone.utc,
        )
    if tag == 0x18:  # GeneralizedTime YYYYMMDDHHMMSSZ
        return datetime.datetime(
            int(s[:4]), int(s[4:6]), int(s[6:8]), int(s[8:10]), int(s[10:12]), int(s[12:14]),
            tzinfo=datetime.timezone.utc,
        )
    return None


def parse_cms_signer(sig_der):
    """Parse DER CMS ContentInfo -> SignedData -> first SignerInfo."""
    tag, s, e, _ = der_read_tlv(sig_der, 0)
    if tag != 0x30:
        raise ValueError("CMS ContentInfo must be SEQUENCE")
    top = der_children(sig_der, s, e)
    if len(top) < 2 or top[0][0] != 0x06 or der_decode_oid(top[0][3]) != "1.2.840.113549.1.7.2":
        raise ValueError("Not CMS SignedData")
    if top[1][0] != 0xA0:
        raise ValueError("Missing SignedData [0] wrapper")
    sd_tag, sd_s, sd_e, _ = der_read_tlv(sig_der, top[1][1] + (top[1][2] - top[1][1] - len(top[1][3])))
    if sd_tag != 0x30:
        raise ValueError("SignedData must be SEQUENCE")
    sd_items = der_children(sig_der, sd_s, sd_e)
    # version, digestAlgorithms, encapContentInfo, [0 certs], [1 crls], signerInfos
    if len(sd_items) < 4:
        raise ValueError("Incomplete SignedData")
    encap = sd_items[2]
    _, ec_s, ec_e, _ = der_read_tlv(sig_der, encap[1])
    ec_items = der_children(sig_der, ec_s, ec_e)
    if not ec_items or der_decode_oid(ec_items[0][3]) != "1.2.840.113549.1.7.1":
        raise ValueError("Unsupported encapsulated contentType")
    if any(it[0] == 0xA0 for it in ec_items[1:]):
        raise ValueError("Expected detached signature (no encapsulated content)")

    si_set = sd_items[-1]
    if si_set[0] != 0x31:
        raise ValueError("Missing SignerInfos SET")
    sis = der_children(sig_der, si_set[1] + (si_set[2] - si_set[1] - len(si_set[3])), si_set[2])
    if len(sis) != 1:
        raise ValueError("Unsupported multiple SignerInfos in single signature blob")

    _, si_s, si_e, _ = der_read_tlv(sig_der, sis[0][1])
    fields = der_children(sig_der, si_s, si_e)
    # version, sid, digestAlgorithm, [0] signedAttrs, signatureAlgorithm, signature
    idx = 0
    if fields[idx][0] != 0x02:
        raise ValueError("Invalid SignerInfo version")
    idx += 1
    sid = fields[idx]  # IssuerAndSerialNumber SEQUENCE or [0] SKI
    idx += 1
    digest_alg = fields[idx]
    _, da_s, da_e, _ = der_read_tlv(sig_der, digest_alg[1])
    digest_oid = der_decode_oid(der_children(sig_der, da_s, da_e)[0][3])
    idx += 1

    if idx >= len(fields) or fields[idx][0] != 0xA0:
        raise ValueError("Missing signedAttrs")
    sa_item = fields[idx]
    raw_sa = sig_der[sa_item[1]:sa_item[2]]
    set_sa = b"\x31" + raw_sa[1:]
    idx += 1

    sig_alg = fields[idx]
    _, sla_s, sla_e, _ = der_read_tlv(sig_der, sig_alg[1])
    sig_alg_oid = der_decode_oid(der_children(sig_der, sla_s, sla_e)[0][3])
    idx += 1

    if idx >= len(fields) or fields[idx][0] != 0x04:
        raise ValueError("Missing signature OCTET STRING")
    sig_bytes = fields[idx][3]

    # Parse signedAttrs for messageDigest, contentType, signingTime
    msg_digest = None
    signing_dt = None
    content_type_ok = False
    sa_hdr_len = (sa_item[2] - sa_item[1]) - len(sa_item[3])
    for attr in der_children(sig_der, sa_item[1] + sa_hdr_len, sa_item[2]):
        _, a_s, a_e, _ = der_read_tlv(sig_der, attr[1])
        a_items = der_children(sig_der, a_s, a_e)
        if len(a_items) != 2 or a_items[0][0] != 0x06 or a_items[1][0] != 0x31:
            continue
        oid = der_decode_oid(a_items[0][3])
        vs = a_items[1]
        vs_hdr_len = (vs[2] - vs[1]) - len(vs[3])
        vals = der_children(sig_der, vs[1] + vs_hdr_len, vs[2])
        if not vals:
            continue
        if oid == "1.2.840.113549.1.9.4" and vals[0][0] == 0x04:
            msg_digest = vals[0][3]
        elif oid == "1.2.840.113549.1.9.3" and vals[0][0] == 0x06:
            content_type_ok = der_decode_oid(vals[0][3]) == "1.2.840.113549.1.7.1"
        elif oid == "1.2.840.113549.1.9.5" and vals[0][0] in (0x17, 0x18):
            signing_dt = der_parse_time(vals[0][0], vals[0][3])

    serial_hex = None
    if sid[0] == 0x30:
        _, sid_s, sid_e, _ = der_read_tlv(sig_der, sid[1])
        sid_items = der_children(sig_der, sid_s, sid_e)
        if len(sid_items) == 2 and sid_items[1][0] == 0x02:
            serial_hex = sid_items[1][3].hex().lstrip("0").upper() or "0"

    return {
        "digest_oid": digest_oid,
        "sig_alg_oid": sig_alg_oid,
        "set_signed_attrs": set_sa,
        "msg_digest": msg_digest,
        "content_type_ok": content_type_ok,
        "signing_dt": signing_dt,
        "sig_bytes": sig_bytes,
        "serial_hex": serial_hex,
    }


def parse_openssl_cert_info(pem_text):
    proc = subprocess.run(
        [
            "openssl", "x509", "-noout", "-serial", "-subject", "-issuer",
            "-startdate", "-enddate", "-ext", "authorityInfoAccess",
        ],
        input=pem_text,
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0:
        return None
    out = proc.stdout or ""
    info = {"pem": pem_text, "serial": "", "subject": "", "issuer": "", "cn": "Unknown",
            "not_before": None, "not_after": None, "ca_issuers": [], "ocsp_urls": []}
    for ln in out.splitlines():
        ls = ln.strip()
        if ls.startswith("serial="):
            info["serial"] = ls.split("=", 1)[1].strip().lstrip("0").upper() or "0"
        elif ls.startswith("subject="):
            info["subject"] = ls.split("=", 1)[1].strip()
            m_cn = re.search(r'CN\s*=\s*([^,]+)', info["subject"])
            if m_cn:
                info["cn"] = m_cn.group(1).strip()
        elif ls.startswith("issuer="):
            info["issuer"] = ls.split("=", 1)[1].strip()
        elif ls.startswith("notBefore="):
            raw = ls.split("=", 1)[1].strip()
            try:
                info["not_before"] = datetime.datetime.strptime(raw, "%b %d %H:%M:%S %Y %Z").replace(
                    tzinfo=datetime.timezone.utc
                )
            except ValueError:
                pass
        elif ls.startswith("notAfter="):
            raw = ls.split("=", 1)[1].strip()
            try:
                info["not_after"] = datetime.datetime.strptime(raw, "%b %d %H:%M:%S %Y %Z").replace(
                    tzinfo=datetime.timezone.utc
                )
            except ValueError:
                pass
        elif "CA Issuers - URI:" in ls:
            info["ca_issuers"].append(ls.split("CA Issuers - URI:", 1)[1].strip())
        elif "OCSP - URI:" in ls:
            info["ocsp_urls"].append(ls.split("OCSP - URI:", 1)[1].strip())
    return info


def convert_to_pem(raw_bytes):
    if b"BEGIN CERTIFICATE" in raw_bytes:
        p = subprocess.run(["openssl", "x509", "-inform", "PEM"], input=raw_bytes, capture_output=True)
        if p.returncode == 0:
            return p.stdout.decode("ascii", errors="ignore")
    p = subprocess.run(["openssl", "x509", "-inform", "DER"], input=raw_bytes, capture_output=True)
    if p.returncode == 0:
        return p.stdout.decode("ascii", errors="ignore")
    return None


def fetch_aia_cert(url):
    if not (url.startswith("http://") or url.startswith("https://")):
        return None
    curl_bin = shutil.which("curl")
    if not curl_bin:
        return None
    try:
        proc = subprocess.run(
            [curl_bin, "-fsSL", "--max-time", str(min(10, OCSP_TIMEOUT)), "--max-filesize", "65536", url],
            capture_output=True,
            timeout=min(12, OCSP_TIMEOUT + 2),
        )
    except Exception:
        return None
    if proc.returncode != 0 or not proc.stdout or len(proc.stdout) > 65536:
        return None
    return convert_to_pem(proc.stdout)


def load_pem_certs_from_file(path):
    try:
        txt = Path(path).read_text(errors="ignore")
    except OSError:
        return []
    return re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", txt, re.S)


def extract_byteranges(pdf_bytes):
    ranges = []
    for m in re.finditer(rb"/ByteRange\s*\[\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s*\]", pdf_bytes):
        ranges.append(tuple(int(x) for x in m.groups()))
    return ranges


def verify_rsa_pkcs1_digestinfo(leaf_pem, sig_bytes, attr_hash, allowed_prefixes):
    p1 = subprocess.run(["openssl", "x509", "-pubkey", "-noout"], input=leaf_pem, capture_output=True, text=True)
    if p1.returncode != 0:
        return False, None
    p2 = subprocess.run(["openssl", "pkey", "-pubin", "-text", "-noout"], input=p1.stdout, capture_output=True, text=True)
    if p2.returncode != 0:
        return False, None
    mod_m = re.search(r"Modulus:\s*\n((?:\s+[0-9a-f:]+\n)+)", p2.stdout)
    exp_m = re.search(r"Exponent:\s*(\d+)", p2.stdout)
    if not mod_m or not exp_m:
        return False, None
    n = int(re.sub(r"[^0-9a-f]", "", mod_m.group(1)), 16)
    e = int(exp_m.group(1))
    k = (n.bit_length() + 7) // 8
    if k < 128 or len(sig_bytes) != k:
        return False, None
    s = int.from_bytes(sig_bytes, "big")
    if s <= 0 or s >= n:
        return False, None
    em = pow(s, e, n).to_bytes(k, "big")
    if not em.startswith(b"\x00\x01"):
        return False, None
    sep_idx = em.find(b"\x00", 2)
    if sep_idx < 10 or any(b != 0xFF for b in em[2:sep_idx]):
        return False, None
    digest_info = em[sep_idx + 1:]
    for idx, prefix in enumerate(allowed_prefixes):
        if digest_info == prefix + attr_hash:
            return True, (idx == 1)  # True when missing-NULL emBridge quirk matched
    return False, None


def extract_cms_blobs_from_byteranges(pdf_bytes, byteranges):
    """Extract raw DER CMS blobs directly from /ByteRange gaps (no pdfsig required)."""
    blobs = []
    for a, b, c, d in byteranges:
        if a != 0 or b <= 0 or c <= a + b or d <= 0 or c + d > len(pdf_bytes):
            return None
        gap = pdf_bytes[a + b:c].strip()
        if not (gap.startswith(b"<") and gap.endswith(b">")):
            return None
        hex_clean = re.sub(rb"\s+", b"", gap[1:-1])
        if not hex_clean or len(hex_clean) % 2 != 0:
            return None
        try:
            raw = bytes.fromhex(hex_clean.decode("ascii"))
        except Exception:
            return None
        # Trim zero-padding cleanly using the outer DER SEQUENCE length
        try:
            _, _, vend, _ = der_read_tlv(raw, 0)
            blobs.append(raw[:vend])
        except Exception:
            trimmed = raw.rstrip(b"\x00")
            if not trimmed:
                return None
            blobs.append(trimmed)
    return blobs


def verify_embridge_fallback(pdf_path, password, ocsp_mode, report_tampered=False):
    if not shutil.which("openssl"):
        return None

    try:
        pdf_bytes = Path(pdf_path).read_bytes()
    except OSError:
        return None

    byteranges = extract_byteranges(pdf_bytes)
    if not byteranges:
        return None

    with tempfile.TemporaryDirectory(prefix="pdfv_fb_") as tmpdir:
        tmp = Path(tmpdir)

        # Prefer pure-Python /ByteRange extraction (works even if poppler/pdfsig is missing or broken)
        sig_blobs = extract_cms_blobs_from_byteranges(pdf_bytes, byteranges)
        if not sig_blobs or len(sig_blobs) != len(byteranges):
            # Secondary extraction via pdfsig -dump if available
            sig_blobs = None
            pdfsig_bin = shutil.which("pdfsig")
            if pdfsig_bin:
                try:
                    dump_cmd = [pdfsig_bin, "-dump"]
                    if password:
                        dump_cmd.extend(["-upw", password])
                    dump_cmd.append(pdf_path)
                    subprocess.run(dump_cmd, cwd=tmpdir, capture_output=True, text=True, timeout=20)
                    sig_files = sorted(
                        tmp.glob("*.sig*"),
                        key=lambda p: int(re.search(r"\.sig(\d+)$", p.name).group(1)) if re.search(r"\.sig(\d+)$", p.name) else 0,
                    )
                    if sig_files and len(sig_files) == len(byteranges):
                        sig_blobs = [sf.read_bytes() for sf in sig_files]
                except Exception:
                    sig_blobs = None
        if not sig_blobs:
            return None

        # Build trusted root CA bundle (ONLY user-trusted CERT_DIR + system CA bundle)
        root_pems = []
        if CERT_DIR and CERT_DIR.is_dir():
            for pat in ("*.pem", "*.crt"):
                for cf in sorted(CERT_DIR.glob(pat)):
                    root_pems.extend(load_pem_certs_from_file(cf))
        if SYS_CA and SYS_CA.is_file():
            root_pems.extend(load_pem_certs_from_file(SYS_CA))
        if not root_pems:
            return None

        cafile = tmp / "roots.pem"
        cafile.write_text("\n".join(root_pems) + "\n")

        # Load cached untrusted intermediates (NEVER added to roots.pem!)
        inter_pems = {}
        if INTER_DIR and INTER_DIR.is_dir():
            for cf in sorted(INTER_DIR.glob("*.pem")):
                for pem in load_pem_certs_from_file(cf):
                    ci = parse_openssl_cert_info(pem)
                    if ci and ci["subject"] != ci["issuer"]:
                        inter_pems[ci["subject"]] = ci

        sig_results = []
        all_ok = True
        any_missing_null = False
        any_expired_after = False
        any_revoked = False
        any_untrusted = False
        any_tampered = False
        any_ocsp_unavail = False
        missing_aia_offline = False

        for idx, (sig_der, br) in enumerate(zip(sig_blobs, byteranges), 1):
            a, b, c, d = br
            if a != 0 or b <= 0 or c <= a + b or d <= 0 or c + d != len(pdf_bytes):
                any_tampered = True
                all_ok = False
                break

            try:
                cms = parse_cms_signer(sig_der)
            except Exception:
                return None

            if not cms["content_type_ok"] or cms["msg_digest"] is None:
                return None
            if cms["digest_oid"] not in DIGEST_OIDS:
                return None
            if cms["sig_alg_oid"] not in ("1.2.840.113549.1.1.1", "1.2.840.113549.1.1.11", "1.2.840.113549.1.1.12", "1.2.840.113549.1.1.13"):
                return None

            sig_file = tmp / f"sig_{idx}.der"
            sig_file.write_bytes(sig_der)

            _, hash_fn, allowed_prefixes = DIGEST_OIDS[cms["digest_oid"]]
            signed_data = pdf_bytes[a:a + b] + pdf_bytes[c:c + d]
            actual_digest = hash_fn(signed_data).digest()
            if actual_digest != cms["msg_digest"]:
                any_tampered = True
                all_ok = False
                break

            # Extract embedded certs from PKCS#7 blob
            p_certs = subprocess.run(
                ["openssl", "pkcs7", "-inform", "DER", "-in", str(sig_file), "-print_certs"],
                capture_output=True,
                text=True,
            )
            if p_certs.returncode != 0:
                return None
            emb_pems = re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", p_certs.stdout or "", re.S)
            if not emb_pems:
                return None

            leaf = None
            emb_infos = []
            for pem in emb_pems:
                ci = parse_openssl_cert_info(pem)
                if not ci:
                    continue
                emb_infos.append(ci)
                if cms["serial_hex"] and ci["serial"] == cms["serial_hex"]:
                    leaf = ci
            if leaf is None:
                leaf = emb_infos[0]

            # Strict RSA PKCS#1 v1.5 verification against SHA(SET signedAttrs)
            attr_hash = hash_fn(cms["set_signed_attrs"]).digest()
            rsa_ok, used_missing_null = verify_rsa_pkcs1_digestinfo(
                leaf["pem"], cms["sig_bytes"], attr_hash, allowed_prefixes
            )
            if not rsa_ok:
                any_tampered = True
                all_ok = False
                break
            if used_missing_null:
                any_missing_null = True

            # Build untrusted intermediate pool (embedded non-leaf non-self-signed + cached)
            local_inters = dict(inter_pems)
            for ci in emb_infos:
                if ci["serial"] != leaf["serial"] and ci["subject"] != ci["issuer"]:
                    local_inters[ci["subject"]] = ci

            # In online mode, auto-fetch missing intermediates via AIA (max 6 fetches, cache ONLY non-self-signed)
            if ocsp_mode == "online":
                queue = list(leaf["ca_issuers"])
                seen_urls = set()
                fetched = 0
                while queue and fetched < 6:
                    url = queue.pop(0)
                    if url in seen_urls:
                        continue
                    seen_urls.add(url)
                    pem_fetched = fetch_aia_cert(url)
                    fetched += 1
                    if not pem_fetched:
                        continue
                    fi = parse_openssl_cert_info(pem_fetched)
                    if not fi or fi["subject"] == fi["issuer"]:
                        continue  # Never cache self-signed Root CA from AIA
                    if fi["subject"] not in local_inters:
                        local_inters[fi["subject"]] = fi
                        if INTER_DIR and INTER_DIR.is_dir():
                            safe_name = re.sub(r"[^A-Za-z0-9_.-]+", "_", fi["cn"] or fi["serial"])[:64]
                            cache_path = INTER_DIR / f"{safe_name}.pem"
                            try:
                                if not cache_path.exists():
                                    cache_path.write_text(fi["pem"] + "\n")
                            except OSError:
                                pass
                        queue.extend(fi["ca_issuers"])

            # Verify chain strictly against trusted roots ONLY
            leaf_path = tmp / f"leaf_{idx}.pem"
            leaf_path.write_text(leaf["pem"] + "\n")
            inter_file = tmp / f"inters_{idx}.pem"
            inter_file.write_text("\n".join(ci["pem"] for ci in local_inters.values()) + "\n")

            verify_cmd = ["openssl", "verify", "-CAfile", str(cafile)]
            if local_inters:
                verify_cmd.extend(["-untrusted", str(inter_file)])
            if cms["signing_dt"] is not None:
                verify_cmd.extend(["-attime", str(int(cms["signing_dt"].timestamp()))])
            verify_cmd.append(str(leaf_path))

            pv = subprocess.run(verify_cmd, capture_output=True, text=True)
            trusted = pv.returncode == 0 and f"{leaf_path}: OK" in (pv.stdout or "")

            now_utc = datetime.datetime.now(datetime.timezone.utc)
            expired_after = bool(leaf["not_after"] and now_utc > leaf["not_after"])
            if trusted and expired_after:
                any_expired_after = True

            # Optional online OCSP check when issuer cert is available
            revoked = False
            if ocsp_mode == "offline":
                ocsp_status = "SKIPPED_OFFLINE"
            elif not trusted:
                ocsp_status = "UNKNOWN"
                if leaf["ca_issuers"] and leaf["issuer"] not in local_inters:
                    missing_aia_offline = False
            else:
                ocsp_status = "UNAVAILABLE"
                issuer_ci = local_inters.get(leaf["issuer"])
                if issuer_ci and leaf["ocsp_urls"]:
                    issuer_path = tmp / f"issuer_{idx}.pem"
                    issuer_path.write_text(issuer_ci["pem"] + "\n")
                    ocsp_cmd = [
                        "openssl", "ocsp",
                        "-issuer", str(issuer_path),
                        "-cert", str(leaf_path),
                        "-url", leaf["ocsp_urls"][0],
                        "-no_nonce",
                        "-CAfile", str(cafile),
                    ]
                    if local_inters:
                        ocsp_cmd.extend(["-untrusted", str(inter_file)])
                    try:
                        po = subprocess.run(ocsp_cmd, capture_output=True, text=True, timeout=min(10, OCSP_TIMEOUT))
                        o_out = ((po.stdout or "") + "\n" + (po.stderr or "")).lower()
                        if f"{str(leaf_path).lower()}: revoked" in o_out:
                            revoked = True
                            trusted = False
                            ocsp_status = "REVOKED"
                        elif f"{str(leaf_path).lower()}: good" in o_out:
                            ocsp_status = "CHECKED"
                    except Exception:
                        ocsp_status = "UNAVAILABLE"
                if ocsp_status == "UNAVAILABLE":
                    any_ocsp_unavail = True

            if revoked:
                any_revoked = True
                all_ok = False
            elif not trusted:
                any_untrusted = True
                all_ok = False
                if ocsp_mode == "offline" and leaf["ca_issuers"]:
                    missing_aia_offline = True

            sig_time_str = ""
            if cms["signing_dt"]:
                sig_time_str = cms["signing_dt"].astimezone().strftime("%b %d %Y %H:%M:%S %Z")
            note_bits = []
            if used_missing_null:
                note_bits.append("missing DigestInfo NULL (emBridge)")
            if expired_after:
                note_bits.append(f"cert expired {leaf['not_after'].strftime('%b %d %Y')} (valid at signing time)")

            sig_results.append({
                "field": f"Signature #{idx}",
                "signer": leaf["cn"],
                "issuer": leaf["issuer"] or "NSS/OpenSSL Trust Store",
                "time": sig_time_str,
                "intact": True,
                "valid": True,
                "trusted": trusted,
                "revoked": revoked,
                "ocsp_status": ocsp_status,
                "note": "; ".join(note_bits),
                "summary": "Strict RSA/CMS fallback: " + ("; ".join(note_bits) if note_bits else "OK"),
            })

        engine_name = "embridge-compat" if any_missing_null else "openssl-fallback"

        if any_tampered:
            if report_tampered:
                return {
                    "status": "INVALID_SIGNATURE",
                    "engine": engine_name,
                    "ocsp_mode": ocsp_mode,
                    "message": "Signature invalid or document modified after signing!",
                    "signatures": sig_results,
                }
            return None
        if all_ok:
            parts = []
            if any_missing_null:
                parts.append("Verified via strict emBridge fallback (missing DigestInfo NULL; SHA-256 + RSA + Root chain OK).")
            else:
                parts.append("Verified via strict OpenSSL/RSA fallback (hash + RSA + Root chain OK).")
            if any_expired_after:
                parts.append("Note: signer cert expired after signing time.")
            if ocsp_mode == "offline":
                parts.append("OCSP revocation check SKIPPED (offline mode).")
            elif any_ocsp_unavail:
                parts.append("OCSP response unavailable/inconclusive.")
            return {
                "status": "VERIFIED_TRUSTED",
                "engine": engine_name,
                "ocsp_mode": ocsp_mode,
                "message": " ".join(parts),
                "signatures": sig_results,
            }
        if any_revoked:
            return {
                "status": "REVOKED_CERT",
                "engine": engine_name,
                "ocsp_mode": ocsp_mode,
                "message": "Signer certificate has been REVOKED!",
                "signatures": sig_results,
            }
        if any_untrusted:
            msg = "Crypto signature valid, but Root/intermediate CA chain could not be trusted."
            if missing_aia_offline:
                msg += " Run once in Online mode (--online) to auto-fetch & cache missing intermediate CA."
            return {
                "status": "UNTRUSTED_CA",
                "engine": engine_name,
                "ocsp_mode": ocsp_mode,
                "message": msg,
                "signatures": sig_results,
            }
        return None


def main():
    check_pdf_access(PDF_IN, PDF_PASS)

    verify_res = verify_with_pdfsig(PDF_IN, PDF_PASS, OCSP_MODE)
    if verify_res is None:
        # poppler (pdfsig) missing: try pure-Python/OpenSSL engine
        fb_res = verify_embridge_fallback(PDF_IN, PDF_PASS, OCSP_MODE, report_tampered=True)
        if fb_res is not None:
            verify_res = fb_res
        else:
            out_json({
                "status": "MISSING_VERIFIER",
                "message": "pdfsig (poppler) is not installed and OpenSSL fallback could not parse signature. Run: pkg install poppler openssl-tool",
            }, 3)
    elif verify_res.get("status") == "ERROR":
        # poppler (pdfsig) failed/errored: try pure-Python/OpenSSL engine
        fb_res = verify_embridge_fallback(PDF_IN, PDF_PASS, OCSP_MODE, report_tampered=True)
        if fb_res is not None:
            verify_res = fb_res
    elif verify_res.get("status") == "INVALID_SIGNATURE":
        # Strict emBridge / missing-NULL DigestInfo compatibility check
        fb_res = verify_embridge_fallback(PDF_IN, PDF_PASS, OCSP_MODE, report_tampered=False)
        if fb_res is not None:
            verify_res = fb_res

    if MODE == "verify":
        out_json(verify_res)

    if MODE == "stamp":
        if verify_res["status"] != "VERIFIED_TRUSTED":
            # Never stamp a green tick on unverified/untrusted PDFs
            out_json(verify_res, 0)

        if not shutil.which("mutool"):
            out_json({
                "status": "ERROR",
                "message": "Signature verified, but 'mutool' (pkg install mupdf-tools) is required to create the green-tick print PDF.",
                "signatures": verify_res.get("signatures", []),
            }, 2)

        try:
            count = stamp_with_mutool(
                PDF_IN, PDF_OUT, PDF_PASS, verify_res["signatures"], CORNER
            )
        except Exception as exc:
            out_json({"status": "ERROR", "message": f"Stamping error: {exc}"}, 1)

        verify_res["output_pdf"] = PDF_OUT
        verify_res["stamps_applied"] = count
        out_json(verify_res, 0)


main()
PYEOF
}

# ------------------------------------------------------------------------------
# 6. Helper Workflows: Verify, Stamp, Print, CA Manager
# ------------------------------------------------------------------------------
json_field() {
    local json="$1"
    local expr="$2"
    python3 -c "import json,sys; d=json.loads(sys.stdin.read()); print($expr)" <<<"$json"
}

display_verification_details() {
    local json="$1"
    local term_cols="${TERM_COLS:-}"
    if [[ -z "$term_cols" ]]; then
        local stty_out=""
        stty_out=$(stty size </dev/tty 2>/dev/null || stty size 2>/dev/null || true)
        if [[ "$stty_out" =~ ^[0-9]+[[:space:]]+([0-9]+)$ ]]; then
            term_cols="${BASH_REMATCH[1]}"
        fi
    fi
    JSON_DATA="$json" TERM_COLS="$term_cols" python3 - <<'PYEOF'
import json
import os
import shutil
import textwrap

d = json.loads(os.environ["JSON_DATA"])
status = d.get("status", "UNKNOWN")

# Resolve terminal width (prefer stty size passed via TERM_COLS)
raw_cols = os.environ.get("TERM_COLS", "").strip()
try:
    cols = int(raw_cols) if raw_cols else shutil.get_terminal_size((80, 24)).columns
except ValueError:
    cols = shutil.get_terminal_size((80, 24)).columns
cols = max(36, cols)

# Dracula-friendly ANSI palette (borderless tabular styling)
BOLD    = "\033[1m"
GREEN   = "\033[1;32m"
YELLOW  = "\033[1;33m"
RED     = "\033[1;31m"
CYAN    = "\033[36m"
PURPLE  = "\033[1;35m"
TEXT    = "\033[37m"
DIM     = "\033[90m"
RESET   = "\033[0m"

col = GREEN if status == "VERIFIED_TRUSTED" else (YELLOW if status in ("UNTRUSTED_CA", "OCSP_TIMEOUT") else RED)
icon = "✔" if status == "VERIFIED_TRUSTED" else ("⚠" if status in ("UNTRUSTED_CA", "OCSP_TIMEOUT") else "✖")
ocsp_mode = d.get("ocsp_mode", "online").upper()
mode_col = CYAN if ocsp_mode == "ONLINE" else YELLOW
mode_lbl = "ONLINE (OCSP + AIA)" if ocsp_mode == "ONLINE" else "OFFLINE (No OCSP - Revocation Skipped)"

# Column geometry based on stty width
indent = "  "
label_w = 8 if cols < 50 else 9
gap = "  "
val_w = max(18, cols - len(indent) - label_w - len(gap))
cont_pad = " " * (len(indent) + label_w + len(gap))

def row(label, value, color="", wrap=True, label_color=DIM):
    val = str(value)
    if wrap:
        lines = textwrap.wrap(val, width=val_w, break_long_words=True, break_on_hyphens=False) or [""]
    else:
        lines = [val]
    lbl = f"{label:<{label_w}}"
    first_val = f"{color}{lines[0]}{RESET}" if color else f"{TEXT}{lines[0]}{RESET}"
    print(f"{indent}{label_color}{lbl}{RESET}{gap}{first_val}")
    for extra in lines[1:]:
        ev = f"{color}{extra}{RESET}" if color else f"{TEXT}{extra}{RESET}"
        print(f"{cont_pad}{ev}")

# Header (no borders)
print(f"{col}{icon}  {status}{RESET}")
row("Mode", mode_lbl, mode_col)
if d.get("engine"):
    row("Engine", d.get("engine"), DIM)
row("Details", d.get("message") or "", TEXT)

# Signatures section
for idx, s in enumerate(d.get("signatures", []), 1):
    print("")
    field = s.get("field") or f"Signature #{idx}"
    title = field if field.lower().startswith("signature") else f"Signature #{idx}  {field}"
    print(f"{indent}{PURPLE}{title}{RESET}")

    row("Signer", s.get("signer") or "Unknown", BOLD)
    row("Issuer", s.get("issuer") or "N/A", TEXT)
    row("Time", s.get("time") or "N/A", TEXT)
    if s.get("note"):
        row("Note", s.get("note"), YELLOW)

    # Borderless responsive Checks grid
    intact_b = bool(s.get("intact"))
    valid_b = bool(s.get("valid"))
    trusted_b = bool(s.get("trusted"))
    revoked_b = bool(s.get("revoked", False))
    ocsp_val = str(s.get("ocsp_status", "UNKNOWN"))

    checks = [
        ("Intact",  "True" if intact_b else "False",   GREEN if intact_b else RED),
        ("Valid",   "True" if valid_b else "False",    GREEN if valid_b else RED),
        ("Trusted", "True" if trusted_b else "False",  GREEN if trusted_b else RED),
        ("Revoked", "True" if revoked_b else "False",  RED if revoked_b else GREEN),
        ("OCSP",    ocsp_val, GREEN if ocsp_val == "CHECKED" else (RED if ocsp_val == "REVOKED" else YELLOW)),
    ]

    # Measure formatted width without ANSI codes
    plain_items = [f"{k} {v}" for k, v, _ in checks]
    one_line_w = sum(len(x) for x in plain_items) + 3 * (len(plain_items) - 1)

    lbl = f"{'Checks':<{label_w}}"
    if one_line_w <= val_w:
        rendered = "   ".join(f"{DIM}{k}{RESET} {c}{v}{RESET}" for k, v, c in checks)
        print(f"{indent}{DIM}{lbl}{RESET}{gap}{rendered}")
    elif val_w >= 34:
        # 2-column borderless grid aligned cleanly
        c1_k = max(len(k) for k, _, _ in checks[::2])
        c1_v = max(len(v) for _, v, _ in checks[::2])
        c2_k = max(len(k) for k, _, _ in checks[1::2])
        pairs = list(zip(checks[::2], checks[1::2] + [None]))
        for r_i, (left, right) in enumerate(pairs):
            prefix = f"{indent}{DIM}{lbl}{RESET}{gap}" if r_i == 0 else cont_pad
            lk, lv, lc = left
            left_s = f"{DIM}{lk:<{c1_k}}{RESET} {lc}{lv:<{c1_v}}{RESET}"
            if right is not None:
                rk, rv, rc = right
                right_s = f"    {DIM}{rk:<{c2_k}}{RESET} {rc}{rv}{RESET}"
            else:
                right_s = ""
            print(f"{prefix}{left_s}{right_s}")
    else:
        # Narrow mobile screen: crisp stacked key-value pairs
        kw = max(len(k) for k, _, _ in checks)
        for r_i, (ck, cv, cc) in enumerate(checks):
            prefix = f"{indent}{DIM}{lbl}{RESET}{gap}" if r_i == 0 else cont_pad
            print(f"{prefix}{DIM}{ck:<{kw}}{RESET}  {cc}{cv}{RESET}")
PYEOF
}

run_pdf_with_password_retry() {
    local mode="$1"
    local pdf_path="$2"
    local out_path="${3:-}"
    local corner="${4:-bottom-right}"
    local ocsp_mode="${5:-$OCSP_MODE}"
    local pass=""

    while true; do
        local res
        res=$(run_python_engine "$mode" "$pdf_path" "$out_path" "$pass" "$corner" "$ocsp_mode") || true
        local status
        status=$(json_field "$res" "d.get('status', 'ERROR')" 2>/dev/null || echo "ERROR")

        if [[ "$status" == "PASSWORD_REQUIRED" || "$status" == "WRONG_PASSWORD" ]]; then
            [[ "$status" == "WRONG_PASSWORD" ]] && notify_box "${THEME[error]}" "Incorrect password! Try again." >&2
            pass=$(gum input --password --placeholder "Enter password for $(basename "$pdf_path") (ESC to cancel)" || true)
            if [[ -z "$pass" ]]; then
                echo '{"status":"CANCELLED","message":"Password entry cancelled."}'
                return 1
            fi
        else
            echo "$res"
            return 0
        fi
    done
}

toggle_ocsp_mode() {
    if [[ "$OCSP_MODE" == "online" ]]; then
        OCSP_MODE="offline"
    else
        OCSP_MODE="online"
    fi
    printf '%s\n' "$OCSP_MODE" > "$OCSP_MODE_FILE"
}

ocsp_mode_label() {
    if [[ "$OCSP_MODE" == "online" ]]; then
        echo "ONLINE (OCSP + AIA)"
    else
        echo "OFFLINE (No OCSP)"
    fi
}

ensure_cupsd_running() {
    command -v cupsd >/dev/null 2>&1 || return 1
    if ! lpstat -r >/dev/null 2>&1; then
        cupsd 2>/dev/null || true
        sleep 1
    fi
    lpstat -r >/dev/null 2>&1
}

setup_wifi_printer() {
    draw_header
    if ! command -v lpadmin >/dev/null 2>&1 || ! command -v cupsd >/dev/null 2>&1; then
        notify_box "${THEME[warning]}" "'cups' is not installed." "Run 'Install / Check Required Packages' or: pkg install cups"
        pause_prompt
        return 1
    fi

    if ! ensure_cupsd_running; then
        notify_box "${THEME[error]}" "Could not start CUPS daemon (cupsd)."
        pause_prompt
        return 1
    fi

    echo "Current CUPS Printers:"
    lpstat -p -d 2>/dev/null || echo "  (none configured yet)"
    echo ""

    local ip_or_uri=""
    if command -v ippfind >/dev/null 2>&1; then
        echo "Scanning Wi-Fi for IPP printers (3s)..."
        local found
        found=$(timeout 4 ippfind -T 3 2>/dev/null || true)
        if [[ -n "$found" ]]; then
            echo "Discovered:"
            printf '%s\n' "$found"
            echo ""
        fi
    fi

    ip_or_uri=$(gum input \
        --header "Enter Wi-Fi Printer IP (e.g. 192.168.1.50 from Epson L6270 LCD) or full ipp:// URI:" \
        --placeholder "192.168.1.50" || true)

    if is_cancelled "$ip_or_uri"; then
        return 1
    fi

    local printer_uri="$ip_or_uri"
    if [[ "$ip_or_uri" != ipp://* && "$ip_or_uri" != ipps://* && "$ip_or_uri" != socket://* ]]; then
        printer_uri="ipp://${ip_or_uri}/ipp/print"
    fi

    local pname
    pname=$(gum input --header "Printer Queue Name:" --value "Epson_L6270" || true)
    [[ -z "$pname" ]] && pname="Epson_L6270"
    pname="${pname// /_}"

    echo "Adding printer '$pname' -> $printer_uri ..."
    if lpadmin -p "$pname" -E -v "$printer_uri" -m everywhere 2>/dev/null; then
        lpoptions -d "$pname" 2>/dev/null || true
        notify_box "${THEME[success]}" "Wi-Fi Printer Added & Set as Default!" "Name: $pname"$'\n'"URI : $printer_uri"
        lpstat -p -d 2>/dev/null || true
        pause_prompt
        return 0
    else
        notify_box "${THEME[error]}" "Failed to add printer via IPP Everywhere." "Check that phone & Epson L6270 are on the same Wi-Fi, IP is correct, and IPP is enabled in printer web settings."
        pause_prompt
        return 1
    fi
}

offer_print_or_open() {
    local out_pdf="$1"
    local selection action
    selection=$(gum choose \
        --header "Print / Open Verified PDF:" \
        --cursor="${ICONS[cursor]}" \
        --cursor.foreground="${THEME[accent]}" \
        --selected.foreground="${THEME[primary]}" \
        "${ICONS[print]}Open in Android Print / Viewer (termux-open)" \
        "${ICONS[print]}Print via CUPS (lp)" \
        "${ICONS[back]}Back" || true)

    is_cancelled "$selection" && return
    action=$(clean_selection "$selection")
    case "$action" in
        "Open in Android Print / Viewer (termux-open)")
            if command -v termux-open >/dev/null 2>&1; then
                termux-open "$out_pdf"
            elif command -v xdg-open >/dev/null 2>&1; then
                xdg-open "$out_pdf"
            else
                notify_box "${THEME[warning]}" "termux-open not found. File saved at: $out_pdf"
            fi
            ;;
        "Print via CUPS (lp)")
            if ! command -v lp >/dev/null 2>&1; then
                notify_box "${THEME[warning]}" "'cups' is not installed. Run 'Install / Check Required Packages' -> cups, or use termux-open."
                return
            fi
            ensure_cupsd_running || true
            if ! lpstat -p >/dev/null 2>&1; then
                if gum confirm "No CUPS printer configured yet. Setup Wi-Fi Printer (Epson L6270) now?"; then
                    setup_wifi_printer || return
                else
                    return
                fi
            fi

            local pmode_sel pmode
            pmode_sel=$(gum choose \
                --header "CUPS Print Options ($(lpstat -d 2>/dev/null | sed 's/system default destination: //')):" \
                --cursor="${ICONS[cursor]}" \
                --cursor.foreground="${THEME[accent]}" \
                --selected.foreground="${THEME[primary]}" \
                "${ICONS[print]}A4 Single-Sided (Default)" \
                "${ICONS[print]}A4 Duplex / Both Sides" \
                "${ICONS[back]}Cancel" || true)
            is_cancelled "$pmode_sel" && return
            pmode=$(clean_selection "$pmode_sel")

            case "$pmode" in
                "A4 Single-Sided (Default)")
                    lp -o media=A4 -o sides=one-sided "$out_pdf"
                    notify_box "${THEME[success]}" "Sent A4 single-sided job to Wi-Fi printer!"
                    ;;
                "A4 Duplex / Both Sides")
                    lp -o media=A4 -o sides=two-sided-long-edge "$out_pdf"
                    notify_box "${THEME[success]}" "Sent A4 duplex job to Wi-Fi printer!"
                    ;;
            esac
            ;;
    esac
}

pick_pdf_file() {
    if ! command -v fzf >/dev/null 2>&1; then
        gum file "$PWD" --file --height=15 || true
        return
    fi

    local candidate_dirs=(
        "$PWD"
        "$HOME/downloads"
        "$HOME/"
        "$HOME/Downloads"
        "$HOME/storage/downloads"
        "$HOME/storage/shared/Download"
    )
    local search_dirs=()
    local -A seen_dirs=()
    for d in "${candidate_dirs[@]}"; do
        if [[ -d "$d" ]]; then
            local real_d
            real_d=$(cd "$d" 2>/dev/null && pwd -P || echo "$d")
            if [[ -z "${seen_dirs[$real_d]:-}" ]]; then
                seen_dirs[$real_d]=1
                search_dirs+=("$real_d")
            fi
        fi
    done

    local file_list=""
    if command -v fd >/dev/null 2>&1; then
        file_list=$(fd -t f -e pdf --no-ignore --max-depth 4 --exclude .git --exclude .cache . "${search_dirs[@]}" 2>/dev/null | awk '!seen[$0]++' || true)
    else
        file_list=$(find "${search_dirs[@]}" -maxdepth 4 -type f -iname "*.pdf" 2>/dev/null | awk '!seen[$0]++' || true)
    fi

    if [[ -z "$file_list" ]]; then
        notify_box "${THEME[warning]}" "No PDF files found in ${search_dirs[*]}" >&2
        gum input --header "Enter full path to PDF file (ESC to cancel):" --placeholder "$HOME/downloads/file.pdf" || true
        return
    fi

    local formatted_list
    formatted_list=$(HOME_PREFIX="$HOME" FILE_LIST="$file_list" python3 - <<'PYEOF'
import os
home = os.environ.get("HOME_PREFIX", "").rstrip("/")
for raw in os.environ.get("FILE_LIST", "").splitlines():
    path = raw.strip("\r\n")
    if not path:
        continue
    disp = path
    if home and (path == home or path.startswith(home + "/")):
        disp = "~" + path[len(home):]
    parts = disp.split("/")
    if len(parts) > 2:
        trimmed = []
        for idx, part in enumerate(parts):
            if idx == 0 or idx == len(parts) - 1 or not part:
                trimmed.append(part)
            elif part.startswith(".") and len(part) > 1:
                trimmed.append(part[:2])
            else:
                trimmed.append(part[0])
        disp = "/".join(trimmed)
    print(f"{disp}\t{path}")
PYEOF
    )

    local selected
    selected=$(printf '%s\n' "$formatted_list" | fzf \
        --delimiter=$'\t' \
        --with-nth=1 \
        --prompt="Select PDF ❯ " \
        --height=75% \
        --reverse \
        --border=rounded \
        --no-info \
        --pointer=" " \
        --color="fg:#f8f8f2,bg:#282a36,hl:#8be9fd,fg+:#f8f8f2,bg+:#44475a,hl+:#50fa7b,prompt:#ff79c6,pointer:#bd93f9,marker:#50fa7b" \
        --preview='pdfinfo {2} 2>/dev/null | grep -E "^(Title|Pages|Encrypted|File size):" || ls -lh {2}' \
        --preview-window="down:5:wrap" || true)

    if [[ -n "$selected" ]]; then
        echo "${selected#*$'\t'}"
    fi
}

verify_and_stamp_single() {
    draw_header
    local pdf_path
    pdf_path=$(pick_pdf_file)
    if is_cancelled "$pdf_path"; then
        return
    fi
    if [[ ! -f "$pdf_path" || "${pdf_path##*.}" != "pdf" && "${pdf_path##*.}" != "PDF" ]]; then
        notify_box "${THEME[warning]}" "Please select a valid .pdf file."
        pause_prompt
        return
    fi

    local base_name
    base_name="$(basename "$pdf_path" .pdf)"
    base_name="${base_name%.PDF}"
    local out_pdf="$OUT_DIR_DEFAULT/${base_name}_verified_print.pdf"

    local res
    if ! res=$(run_pdf_with_password_retry "stamp" "$pdf_path" "$out_pdf" "bottom-right"); then
        pause_prompt
        return
    fi

    local status details
    status=$(json_field "$res" "d.get('status', 'ERROR')")
    if [[ "$status" == "OCSP_TIMEOUT" && "$OCSP_MODE" == "online" ]]; then
        details=$(display_verification_details "$res")
        notify_box "${THEME[warning]}" "ONLINE OCSP TIMED OUT" "$details"
        if gum confirm "Retry in Offline mode (skips OCSP revocation check)?"; then
            if ! res=$(run_pdf_with_password_retry "stamp" "$pdf_path" "$out_pdf" "bottom-right" "offline"); then
                pause_prompt
                return
            fi
            status=$(json_field "$res" "d.get('status', 'ERROR')")
        else
            pause_prompt
            return
        fi
    fi
    details=$(display_verification_details "$res")

    if [[ "$status" == "VERIFIED_TRUSTED" ]]; then
        notify_box "${THEME[success]}" "VERIFIED & GREEN-TICK PRINT PDF READY" "$details"$'\n'"Saved: $out_pdf"
        offer_print_or_open "$out_pdf"
    elif [[ "$status" == "UNTRUSTED_CA" ]]; then
        notify_box "${THEME[warning]}" "UNTRUSTED ROOT CA (Green Tick Blocked)" "$details"$'\n\n'"Import the Govt/CCA Root CA certificate into '$CERT_DIR' via 'Manage Trusted Root CAs'."
    elif [[ "$status" == "REVOKED_CERT" ]]; then
        notify_box "${THEME[error]}" "REVOKED CERTIFICATE (Green Tick Blocked)" "$details"
    else
        notify_box "${THEME[error]}" "VERIFICATION FAILED ($status)" "$details"
    fi
    pause_prompt
}

quick_verify_only() {
    draw_header
    local pdf_path
    pdf_path=$(pick_pdf_file)
    if is_cancelled "$pdf_path"; then
        return
    fi

    local res
    if ! res=$(run_pdf_with_password_retry "verify" "$pdf_path"); then
        pause_prompt
        return
    fi

    local status details
    status=$(json_field "$res" "d.get('status', 'ERROR')")
    if [[ "$status" == "OCSP_TIMEOUT" && "$OCSP_MODE" == "online" ]]; then
        details=$(display_verification_details "$res")
        notify_box "${THEME[warning]}" "ONLINE OCSP TIMED OUT" "$details"
        if gum confirm "Retry in Offline mode (skips OCSP revocation check)?"; then
            if ! res=$(run_pdf_with_password_retry "verify" "$pdf_path" "" "bottom-right" "offline"); then
                pause_prompt
                return
            fi
            status=$(json_field "$res" "d.get('status', 'ERROR')")
        else
            pause_prompt
            return
        fi
    fi
    details=$(display_verification_details "$res")

    if [[ "$status" == "VERIFIED_TRUSTED" ]]; then
        notify_box "${THEME[success]}" "SIGNATURE VALID & TRUSTED" "$details"
    elif [[ "$status" == "UNTRUSTED_CA" ]]; then
        notify_box "${THEME[warning]}" "UNTRUSTED ROOT CA" "$details"
    elif [[ "$status" == "REVOKED_CERT" ]]; then
        notify_box "${THEME[error]}" "REVOKED CERTIFICATE" "$details"
    else
        notify_box "${THEME[error]}" "NOT VERIFIED ($status)" "$details"
    fi
    pause_prompt
}

batch_verify_folder() {
    draw_header
    local target_dir
    target_dir=$(gum input --value "$PWD" --header "Enter folder path containing Govt PDFs:" || true)
    if is_cancelled "$target_dir" || [[ ! -d "$target_dir" ]]; then
        notify_box "${THEME[warning]}" "Invalid folder path."
        pause_prompt
        return
    fi

    shopt -s nullglob nocaseglob
    local files=("$target_dir"/*.pdf)
    shopt -u nullglob nocaseglob

    if [[ ${#files[@]} -eq 0 ]]; then
        notify_box "${THEME[warning]}" "No PDF files found in $target_dir"
        pause_prompt
        return
    fi

    local ok=0 fail=0
    mkdir -p "$OUT_DIR_DEFAULT"
    echo "Processing ${#files[@]} PDF file(s)..."
    echo ""

    for f in "${files[@]}"; do
        local bn
        bn="$(basename "$f")"
        local out_pdf="$OUT_DIR_DEFAULT/${bn%.*}_verified_print.pdf"
        local res status
        res=$(run_pdf_with_password_retry "stamp" "$f" "$out_pdf" "bottom-right" || true)
        status=$(json_field "$res" "d.get('status', 'ERROR')" 2>/dev/null || echo "ERROR")

        if [[ "$status" == "VERIFIED_TRUSTED" ]]; then
            echo -e "\e[32m[✔ VERIFIED]\e[0m $bn -> $(basename "$out_pdf")"
            ((ok++)) || true
        else
            echo -e "\e[31m[✖ SKIPPED ($status)]\e[0m $bn"
            ((fail++)) || true
        fi
    done

    notify_box "${THEME[info]}" "Batch Complete: $ok Verified | $fail Skipped" "Output folder: $OUT_DIR_DEFAULT"
    pause_prompt
}

init_nss_db() {
    command -v certutil >/dev/null 2>&1 || return 0
    if [[ ! -f "$NSS_DIR/cert9.db" ]]; then
        certutil -N --empty-password -d "sql:$NSS_DIR" >/dev/null 2>&1 || true
    fi
}

ensure_nss_builtin_roots() {
    command -v modutil >/dev/null 2>&1 || return 0
    init_nss_db
    local lib_ckbi="${PREFIX:-/usr}/lib/libnssckbi.so"
    [[ -f "$lib_ckbi" ]] || return 0
    if ! modutil -list -dbdir "sql:$NSS_DIR" 2>/dev/null | grep -q "libnssckbi.so"; then
        modutil -force -add "Builtin Roots" -libfile "$lib_ckbi" -dbdir "sql:$NSS_DIR" >/dev/null 2>&1 || true
    fi
}

sync_cert_to_nssdb() {
    local pem_file="$1"
    command -v certutil >/dev/null 2>&1 || return 0
    init_nss_db
    local nick
    nick="$(basename "${pem_file%.*}")"
    certutil -D -d "sql:$NSS_DIR" -n "$nick" >/dev/null 2>&1 || true
    certutil -A -d "sql:$NSS_DIR" -n "$nick" -t "TC,C,P" -i "$pem_file" >/dev/null 2>&1 || true
}

download_cca_root_2022() {
    local dest_pem="$CERT_DIR/CCAIndia2022.pem"
    local tmp_cer="$CERT_DIR/CCAIndia2022.cer"
    command -v curl >/dev/null 2>&1 || return 1
    if curl -fsSL --max-time 8 "https://www.cca.gov.in/cca/sites/default/files/files/CCAIndia2022.cer" -o "$tmp_cer" 2>/dev/null || \
       curl -fsSL --max-time 8 "http://www.cca.gov.in/cca/sites/default/files/files/CCAIndia2022.cer" -o "$tmp_cer" 2>/dev/null; then
        if openssl x509 -inform DER -in "$tmp_cer" -out "$dest_pem" 2>/dev/null || \
           openssl x509 -in "$tmp_cer" -out "$dest_pem" 2>/dev/null; then
            rm -f "$tmp_cer"
            sync_cert_to_nssdb "$dest_pem"
            return 0
        fi
    fi
    rm -f "$tmp_cer" 2>/dev/null || true
    return 1
}

auto_bootstrap_trust_store() {
    init_nss_db
    ensure_nss_builtin_roots
    if [[ ! -f "$CERT_DIR/CCAIndia2022.pem" ]]; then
        download_cca_root_2022 >/dev/null 2>&1 || true
    elif command -v certutil >/dev/null 2>&1; then
        if ! certutil -L -d "sql:$NSS_DIR" 2>/dev/null | grep -q "CCAIndia2022"; then
            sync_cert_to_nssdb "$CERT_DIR/CCAIndia2022.pem"
        fi
    fi
}

manage_trusted_certs() {
    while true; do
        draw_header
        local cert_count
        cert_count=$(find "$CERT_DIR" -maxdepth 1 -type f \( -iname "*.pem" -o -iname "*.crt" -o -iname "*.cer" -o -iname "*.der" \) | wc -l)

        local selection choice
        selection=$(gum choose \
            --header "Trusted Root CAs in $CERT_DIR ($cert_count files):" \
            --cursor="${ICONS[cursor]}" \
            --cursor.foreground="${THEME[accent]}" \
            --selected.foreground="${THEME[primary]}" \
            "${ICONS[cert]}Import Local .cer/.crt/.pem Certificate" \
            "${ICONS[down]}Download Official CCA India Root CAs (cca.gov.in)" \
            "${ICONS[sync]}Sync All Certs to NSS DB (certutil)" \
            "${ICONS[list]}List Installed Certificates" \
            "${ICONS[back]}Back" || true)

        is_cancelled "$selection" && return
        choice=$(clean_selection "$selection")
        case "$choice" in
            "Import Local .cer/.crt/.pem Certificate")
                local cert_file
                cert_file=$(gum file "$HOME" --file --height=15 || true)
                if ! is_cancelled "$cert_file" && [[ -f "$cert_file" ]]; then
                    local dest="$CERT_DIR/$(basename "${cert_file%.*}").pem"
                    if openssl x509 -in "$cert_file" -out "$dest" 2>/dev/null; then
                        sync_cert_to_nssdb "$dest"
                        notify_box "${THEME[success]}" "Imported PEM certificate to $dest (synced with NSS DB)"
                    elif openssl x509 -inform DER -in "$cert_file" -out "$dest" 2>/dev/null; then
                        sync_cert_to_nssdb "$dest"
                        notify_box "${THEME[success]}" "Converted DER -> PEM and imported to $dest (synced with NSS DB)"
                    else
                        cp "$cert_file" "$CERT_DIR/"
                        notify_box "${THEME[warning]}" "Copied raw file (could not parse X.509 with openssl)."
                    fi
                    pause_prompt
                fi
                ;;
            "Download Official CCA India Root CAs (cca.gov.in)")
                if command -v curl >/dev/null 2>&1; then
                    echo "Fetching active CCA India 2022 Root CA & syncing NSS Builtin Roots..."
                    ensure_nss_builtin_roots
                    if download_cca_root_2022; then
                        echo -e "\e[32m[✔]\e[0m Saved & registered CCAIndia2022.pem"
                        notify_box "${THEME[success]}" "CCA India 2022 + NSS Builtin Roots synced!"
                    else
                        notify_box "${THEME[warning]}" "Could not fetch CCAIndia2022.cer from cca.gov.in (check internet)."
                    fi
                else
                    notify_box "${THEME[error]}" "'curl' is required to download certificates."
                fi
                pause_prompt
                ;;
            "Sync All Certs to NSS DB (certutil)")
                init_nss_db
                ensure_nss_builtin_roots
                shopt -s nullglob
                local cfiles=("$CERT_DIR"/*.pem "$CERT_DIR"/*.crt)
                shopt -u nullglob
                local synced=0
                for cf in "${cfiles[@]}"; do
                    sync_cert_to_nssdb "$cf"
                    ((synced++)) || true
                done
                notify_box "${THEME[success]}" "Synced $synced certificate(s) + Builtin Roots into $NSS_DIR"
                pause_prompt
                ;;
            "List Installed Certificates")
                echo ""
                shopt -s nullglob
                local certs=("$CERT_DIR"/*)
                shopt -u nullglob
                if [[ ${#certs[@]} -eq 0 ]]; then
                    echo "No custom certificates in $CERT_DIR"
                else
                    for c in "${certs[@]}"; do
                        echo "• $(basename "$c")"
                        openssl x509 -in "$c" -noout -subject -dates 2>/dev/null | sed 's/^/  /' || true
                    done
                fi
                pause_prompt
                ;;
            "Back")
                return
                ;;
        esac
    done
}

# ------------------------------------------------------------------------------
# 7. Main Entry Point
# ------------------------------------------------------------------------------
print_usage() {
    cat <<'EOF'
Usage: pdf-verify-print.sh [options] [file.pdf]

Options:
  --online    Use online verification (OCSP revocation check + AIA) [default]
  --offline   Use offline verification (skip OCSP & AIA; local NSS DB only)
  -h, --help  Show this help message

Environment:
  PDF_OCSP_TIMEOUT   Timeout in seconds for online OCSP/AIA check (default: 20)
EOF
}

main() {
    local cli_pdf=""
    local cli_ocsp_override=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --online)
                cli_ocsp_override="online"
                shift
                ;;
            --offline)
                cli_ocsp_override="offline"
                shift
                ;;
            -h|--help)
                print_usage
                exit 0
                ;;
            *)
                if [[ -z "$cli_pdf" && -f "$1" ]]; then
                    cli_pdf="$1"
                else
                    echo "Unknown option or missing file: $1" >&2
                    print_usage >&2
                    exit 1
                fi
                shift
                ;;
        esac
    done

    [[ -n "$cli_ocsp_override" ]] && OCSP_MODE="$cli_ocsp_override"

    ensure_gum
    auto_bootstrap_trust_store

    # Allow direct CLI usage: ./pdf-verify-print.sh [--online|--offline] myfile.pdf
    if [[ -n "$cli_pdf" ]]; then
        local in_pdf="$cli_pdf"
        local bn
        bn="$(basename "$in_pdf" .pdf)"
        bn="${bn%.PDF}"
        local out_pdf="$OUT_DIR_DEFAULT/${bn}_verified_print.pdf"
        local res
        res=$(run_pdf_with_password_retry "stamp" "$in_pdf" "$out_pdf" "bottom-right" "$OCSP_MODE") || exit 1
        display_verification_details "$res"
        if [[ "$(json_field "$res" "d.get('status')")" == "VERIFIED_TRUSTED" ]]; then
            echo "Saved: $out_pdf"
        else
            exit 1
        fi
        exit 0
    fi

    while true; do
        draw_header
        local mode_btn
        if [[ "$OCSP_MODE" == "online" ]]; then
            mode_btn="${ICONS[sync]}Switch Mode: OFFLINE (Fast / No OCSP)"
        else
            mode_btn="${ICONS[sync]}Switch Mode: ONLINE (Live OCSP Check)"
        fi

        local selection choice
        selection=$(gum choose \
            --header="Select Action  [Mode: $(ocsp_mode_label)]:" \
            --cursor="${ICONS[cursor]}" \
            --cursor.foreground="${THEME[accent]}" \
            --item.foreground="${THEME[text]}" \
            --selected.foreground="${THEME[primary]}" \
            "${ICONS[pdf]}Verify & Create Green-Tick Print PDF" \
            "${ICONS[folder]}Batch Verify Folder (Multiple PDFs)" \
            "${ICONS[shield]}Quick Verify Only (Check Status)" \
            "$mode_btn" \
            "${ICONS[cert]}Manage Trusted Root CAs (CCA / Govt)" \
            "${ICONS[print]}Wi-Fi Printer Setup (CUPS / Epson)" \
            "${ICONS[pkg]}Install / Check Required Packages" \
            "${ICONS[exit]}Exit" || true)

        is_cancelled "$selection" && exit 0
        choice=$(clean_selection "$selection")

        case "$choice" in
            "Verify & Create Green-Tick Print PDF") verify_and_stamp_single ;;
            "Batch Verify Folder (Multiple PDFs)")  batch_verify_folder ;;
            "Quick Verify Only (Check Status)")     quick_verify_only ;;
            "Switch Mode:"*)                        toggle_ocsp_mode ;;
            "Manage Trusted Root CAs (CCA / Govt)") manage_trusted_certs ;;
            "Wi-Fi Printer Setup (CUPS / Epson)")   setup_wifi_printer ;;
            "Install / Check Required Packages")    install_dependencies ;;
            "Exit") exit 0 ;;
        esac
    done
}

main "$@"
