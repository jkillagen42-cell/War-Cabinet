#!/usr/bin/env bash
# Local verification, the same checks the GitHub workflows run.
#
# GitHub Actions can be unavailable (an account billing block stops every job
# before its steps run), so this script reproduces the steps on any machine with
# Node, Python 3 and the .NET 9 SDK. It never contacts GitHub and changes
# nothing in the repository.
#
#   tools/local_verify.sh                 web, catalogue and .NET checks
#   tools/local_verify.sh --swift-parity  also regenerate the corpus on macOS
#   tools/local_verify.sh --windows       also build the WPF companion and the
#                                         Windows 11 desktop host for win-x64
#
# Every step runs even when an earlier one fails, so one run shows all the
# evidence; the script exits non-zero when any step failed.
#
# NuGet: when the SDK cannot reach api.nuget.org (for example a sandbox that
# cannot resolve the local domain name), tools/nuget_feed.py downloads the
# packages and their dependencies into a temporary folder and the restore uses
# that folder as its only source.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SWIFT_PARITY=0
WINDOWS=0
for argument in "$@"; do
  case "$argument" in
    --swift-parity) SWIFT_PARITY=1 ;;
    --windows) WINDOWS=1 ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/war-cabinet-verify.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

FAILED=()
step() { printf '\n== %s\n' "$1"; }
failed() { echo "FAILED: $1" >&2; FAILED+=("$1"); }

step "Shared catalogue is byte-identical"
cmp shared/unit-catalogue.txt web/unit-catalogue.txt && echo "OK" || failed "shared catalogue copies differ"

step "Web engine and app tests"
node web/tests/run.mjs || failed "web tests"

step "Web scripts parse"
for script in web/*.js; do
  node --check "$script" || failed "parse $script"
done
echo "OK"

DOTNET="$(command -v dotnet || true)"
if [ -z "$DOTNET" ] && [ -x "${DOTNET_ROOT:-$HOME/.dotnet}/dotnet" ]; then
  DOTNET="${DOTNET_ROOT:-$HOME/.dotnet}/dotnet"
fi

if [ -n "$DOTNET" ]; then
  export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
  export DOTNET_CLI_HOME="${DOTNET_CLI_HOME:-$WORK/dotnet-home}"
  export NUGET_PACKAGES="${NUGET_PACKAGES:-$WORK/nuget-packages}"

  step "C# core regression runner (tools/CoreVerify)"
  "$DOTNET" run --project tools/CoreVerify -c Release || failed "CoreVerify"

  step "C# xUnit suite (windows/WarCabinet.Core.Tests)"
  FEED="$WORK/nuget-feed"
  CONFIG="$WORK/NuGet.config"
  if python3 tools/nuget_feed.py "$FEED" \
      Microsoft.NET.Test.Sdk@17.11.1 xunit@2.9.2 xunit.runner.visualstudio@2.8.2 \
    && printf '%s\n' \
      '<?xml version="1.0" encoding="utf-8"?>' \
      '<configuration>' \
      '  <packageSources>' \
      '    <clear />' \
      "    <add key=\"local\" value=\"$FEED\" />" \
      '  </packageSources>' \
      '</configuration>' > "$CONFIG" \
    && "$DOTNET" restore windows/WarCabinet.Core.Tests --configfile "$CONFIG" \
    && "$DOTNET" test windows/WarCabinet.Core.Tests -c Release --no-restore; then
    echo "OK"
  else
    failed "C# xUnit suite"
  fi

  if [ "$WINDOWS" = 1 ]; then
    step "Windows targets (WPF companion and WebView2 desktop host) for win-x64"
    if python3 tools/nuget_feed.py "$FEED" \
        Microsoft.Web.WebView2@1.0.2903.40 System.Drawing.Common@9.0.23 \
        Microsoft.WindowsDesktop.App.Ref@9.0.23 Microsoft.Windows.SDK.NET.Ref@10.0.19041.57 \
      && "$DOTNET" build windows/WarCabinet.App/WarCabinet.App.csproj \
        -c Release -p:EnableWindowsTargeting=true --configfile "$CONFIG" \
      && "$DOTNET" build windows/WarCabinet.Desktop/WarCabinet.Desktop.csproj \
        -c Release -p:EnableWindowsTargeting=true --configfile "$CONFIG"; then
      echo "OK"
    else
      failed "Windows target build"
    fi
  fi
else
  echo "dotnet not found: skipped the C# checks" >&2
  failed "dotnet not found"
fi

if [ "$SWIFT_PARITY" = 1 ]; then
  step "Swift parity corpus regenerates from the Swift engine"
  if bash tools/verify/emit-parity.sh "$WORK/parity-corpus.json" \
    && python3 - "$WORK/parity-corpus.json" shared/parity-corpus.json <<'EOF'
import json
import sys

regenerated = json.load(open(sys.argv[1]))
stored = json.load(open(sys.argv[2]))
# generatedAt is the emission time; everything else must match.
regenerated.pop("generatedAt", None)
stored.pop("generatedAt", None)
if regenerated != stored:
    raise SystemExit("the stored parity corpus does not match the Swift engine")
cases = stored["cases"]
values = sum(len(case["values"]) for case in cases)
print(f"OK: {len(cases)} cases, {values} values, 0 mismatches")
EOF
  then
    :
  else
    failed "Swift parity corpus"
  fi
fi

printf '\n'
if [ "${#FAILED[@]}" -gt 0 ]; then
  printf 'Local verification finished with %d failed step(s):\n' "${#FAILED[@]}"
  printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
printf 'Local verification finished: every step passed.\n'
