#!/bin/sh
# shellcheck disable=SC2016  # PowerShell-code staat bewust tussen enkele quotes
# Installeert de AlignmentReadiness PowerShell-module vanuit GitHub (macOS en Linux).
#
#   curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh
#
# Opties (na 'sh -s --'):
#   --version 0.2.0   specifieke release installeren
#   --branch main     direct vanaf een branch installeren (ontwikkeling, geen release nodig)
#   --no-deps         afhankelijke modules niet installeren

set -eu

REPO="WilfredGen3e/alignmentprereq"
MODULE="AlignmentReadiness"
VERSION=""
BRANCH=""
INSTALL_DEPS=1

say()  { printf '%s\n' "$*"; }
fail() { printf 'Fout: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --version) [ $# -ge 2 ] || fail "--version heeft een waarde nodig"; VERSION="${2#v}"; shift 2 ;;
        --branch)  [ $# -ge 2 ] || fail "--branch heeft een waarde nodig"; BRANCH="$2"; shift 2 ;;
        --no-deps) INSTALL_DEPS=0; shift ;;
        -h|--help) sed -n '2,10p' "$0" 2>/dev/null || true; exit 0 ;;
        *) fail "onbekende optie: $1" ;;
    esac
done

[ -n "$VERSION" ] && [ -n "$BRANCH" ] && fail "gebruik --version of --branch, niet allebei"

# --- Vereisten -------------------------------------------------------------
command -v curl >/dev/null 2>&1 || fail "curl ontbreekt"
command -v tar  >/dev/null 2>&1 || fail "tar ontbreekt"
command -v pwsh >/dev/null 2>&1 || fail "PowerShell 7.4+ ontbreekt. Installeer via https://aka.ms/powershell (macOS: brew install powershell)"

PS_VER=$(pwsh -NoProfile -NonInteractive -Command '$v=$PSVersionTable.PSVersion; $v.Major*100+$v.Minor')
[ "$PS_VER" -ge 704 ] || fail "PowerShell 7.4 of nieuwer is nodig (gevonden: $(pwsh -NoProfile -NonInteractive -Command '$PSVersionTable.PSVersion.ToString()'))"

TMP=$(mktemp -d 2>/dev/null || mktemp -d -t alignmentreadiness)
trap 'rm -rf "$TMP"' EXIT INT TERM

# --- Pakket ophalen --------------------------------------------------------
if [ -n "$BRANCH" ]; then
    say "Ophalen van branch '$BRANCH'..."
    curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH" -o "$TMP/src.tar.gz" \
        || fail "branch '$BRANCH' niet gevonden"
    mkdir "$TMP/x"
    tar -xzf "$TMP/src.tar.gz" -C "$TMP/x"
    SRC=$(find "$TMP/x" -mindepth 2 -maxdepth 2 -type d -name "$MODULE" | head -n 1)
else
    if [ -z "$VERSION" ]; then
        TAG=$(curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null \
            | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1) || true
        [ -n "${TAG:-}" ] || fail "geen release gevonden. Installeer vanaf een branch met: sh -s -- --branch main"
        VERSION="${TAG#v}"
    fi
    say "Ophalen van $MODULE $VERSION..."
    curl -fsSL "https://github.com/$REPO/releases/download/v$VERSION/$MODULE-$VERSION.tar.gz" -o "$TMP/pkg.tar.gz" \
        || fail "release v$VERSION of pakket $MODULE-$VERSION.tar.gz niet gevonden"
    mkdir "$TMP/x"
    tar -xzf "$TMP/pkg.tar.gz" -C "$TMP/x"
    SRC="$TMP/x/$MODULE"
fi

[ -n "${SRC:-}" ] && [ -f "$SRC/$MODULE.psd1" ] || fail "pakket bevat geen $MODULE.psd1"

MOD_VERSION=$(sed -n "s/^[[:space:]]*ModuleVersion[[:space:]]*=[[:space:]]*'\([^']*\)'.*/\1/p" "$SRC/$MODULE.psd1" | head -n 1)
[ -n "$MOD_VERSION" ] || fail "kon ModuleVersion niet lezen uit het manifest"

# --- Installeren -----------------------------------------------------------
USER_MODULES=$(pwsh -NoProfile -NonInteractive -Command '($env:PSModulePath -split [IO.Path]::PathSeparator)[0]')
[ -n "$USER_MODULES" ] || fail "kon de module-map van de gebruiker niet bepalen"

DEST="$USER_MODULES/$MODULE/$MOD_VERSION"
rm -rf "$DEST"
mkdir -p "$DEST"
cp -R "$SRC/." "$DEST/"
say "Geinstalleerd in $DEST"

# Oudere versies opruimen
for dir in "$USER_MODULES/$MODULE"/*; do
    [ -d "$dir" ] || continue
    [ "$dir" = "$DEST" ] && continue
    rm -rf "$dir" && say "Oude versie verwijderd: $(basename "$dir")"
done

# --- Afhankelijkheden en controle ------------------------------------------
if [ "$INSTALL_DEPS" -eq 1 ]; then
    DEPS_CMD='$m = Import-Module AlignmentReadiness -RequiredVersion '"'$MOD_VERSION'"' -Force -PassThru -ErrorAction Stop; & $m { Install-AlignmentDependency }'
else
    DEPS_CMD='Import-Module AlignmentReadiness -RequiredVersion '"'$MOD_VERSION'"' -Force -ErrorAction Stop'
fi
ALIGNMENTREADINESS_NOUPDATECHECK=1 pwsh -NoProfile -NonInteractive -Command "$DEPS_CMD" \
    || fail "module geinstalleerd, maar importeren of afhankelijkheden installeren mislukte"

say ""
say "Klaar. Start met:  pwsh  en daarna  alignment"
