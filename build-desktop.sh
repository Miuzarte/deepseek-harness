#!/usr/bin/env bash
# Build the Windows x64 desktop app from bash.
#
# This is the bash entry point for build-desktop.ps1: it translates the flags
# and lets PowerShell own the Windows-specific preflight. Run it from Git Bash
# or another MSYS/Cygwin shell on Windows.
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ps1="$script_dir/build-desktop.ps1"

usage() {
  cat <<'EOF'
Usage: ./build-desktop.sh [options]

Build the Windows x64 desktop app from Git Bash.

  --all            also build the NSIS installer; default emits only win-unpacked
  --skip-install   do not run pnpm install before packaging
  --proxy <url>    HTTP proxy for the Electron, Node, Python, and npm downloads
  --no-proxy       send downloads directly
  --dry-run        print the resolved configuration and commands
  -h, --help       show this help

The proxy defaults to $DSH_BUILD_PROXY, then $HTTPS_PROXY, then
http://127.0.0.1:7890 when that port is listening.
EOF
}

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) ;;
  *)
    printf '%s\n' 'build-desktop.sh: the desktop package builds only on Windows; run this from Git Bash there.' >&2
    exit 1
    ;;
esac

if [[ ! -f "$ps1" ]]; then
  printf 'build-desktop.sh: missing %s\n' "$ps1" >&2
  exit 1
fi

if command -v pwsh >/dev/null 2>&1; then
  powershell=pwsh
elif command -v powershell.exe >/dev/null 2>&1; then
  powershell=powershell.exe
else
  printf '%s\n' 'build-desktop.sh: pwsh or powershell.exe is required.' >&2
  exit 1
fi

args=()
while (($# > 0)); do
  case "$1" in
    --all)
      args+=(-All)
      shift
      ;;
    --skip-install)
      args+=(-SkipInstall)
      shift
      ;;
    --no-proxy)
      args+=(-NoProxy)
      shift
      ;;
    --proxy)
      if (($# < 2)); then
        printf '%s\n' 'build-desktop.sh: --proxy needs a URL.' >&2
        exit 2
      fi
      args+=(-Proxy "$2")
      shift 2
      ;;
    --dry-run)
      args+=(-DryRun)
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'build-desktop.sh: unknown option %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

# PowerShell on Windows does not read MSYS paths.
if command -v cygpath >/dev/null 2>&1; then
  ps1="$(cygpath -w "$ps1")"
fi

# Keep the shell from rewriting flags and URLs on their way to PowerShell.
export MSYS2_ARG_CONV_EXCL='*'
exec "$powershell" -NoProfile -File "$ps1" "${args[@]}"
