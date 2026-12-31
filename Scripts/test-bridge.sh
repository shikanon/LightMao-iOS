#!/usr/bin/env bash
# Use the sibling desktop checkout, or point LIGHTMAO_DESKTOP at an isolated build.
set -euo pipefail
cd "$(dirname "$0")/.."
export LIGHTMAO_DESKTOP="$(cd "${LIGHTMAO_DESKTOP:-../LightMao}" && pwd)"
desktop="$LIGHTMAO_DESKTOP"
electron=no
album=no
ui=yes
phone=''
targets=(-parallel-testing-enabled NO -collect-test-diagnostics never)
for option in "$@"; do
  case "$option" in
    --electron) electron=yes ;;
    --album) album=yes ;;
    --no-ui) ui=no; targets+=(-only-testing:LightMaoTests) ;;
    *) echo "Usage: Scripts/test-bridge.sh [--electron] [--no-ui] | --album" >&2; exit 2 ;;
  esac
done

test -f "$desktop/apps/desktop/phone.cjs" || { echo "Missing desktop phone bridge." >&2; exit 1; }
test -d "$desktop/node_modules" || { echo "Install the desktop's locked pnpm dependencies first." >&2; exit 1; }
node -e 'if (Number(process.versions.node.split(".")[0]) < 24) throw Error("Use Node 24 or newer")'
if [[ "$electron" == yes && ! -e "$desktop/dist/web/runtime.json" ]]; then
  echo "Run pnpm build:desktop in the desktop checkout before --electron." >&2
  exit 1
fi

scratch="$(mktemp -d "${TMPDIR:-/tmp}/lightmao-ios.XXXXXXXX")"
bridge_pid=""
desktop_pid=""
cleanup() {
  for pid in "$desktop_pid" "$bridge_pid"; do
    if [[ -n "$pid" ]]; then kill -TERM "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
  done
  if [[ -n "$phone" ]]; then
    xcrun simctl shutdown "$phone" >/dev/null 2>&1 || true
    xcrun simctl delete "$phone"
  fi
  rm -rf "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

wait_for_port() {
  local pid="$1" file="$2"
  for ((step = 0; step < 600; step++)); do
    if [[ -s "$file" ]]; then return; fi
    if ! kill -0 "$pid" 2>/dev/null; then echo "Local test bridge exited." >&2; exit 1; fi
    sleep 0.2
  done
  echo "Local test bridge failed to start in time." >&2
  exit 1
}

run_tests() {
  xcodebuild -project LightMao.xcodeproj -scheme LightMao -jobs 4 \
    -destination "${DESTINATION:-platform=iOS Simulator,name=iPhone 17,OS=latest}" \
    -derivedDataPath "${DERIVED_DATA:-$PWD/build/DerivedData}" \
    "${targets[@]}" "$@"
}

node Scripts/bridge.cjs "$scratch/port" &
bridge_pid=$!
wait_for_port "$bridge_pid" "$scratch/port"
export TEST_RUNNER_LIGHTMAO_FIXTURE_PORT="$(cat "$scratch/port")"
if [[ "$electron" == yes ]]; then
  node Scripts/electron-bridge.mjs "$scratch/desktop" &
  desktop_pid=$!
  wait_for_port "$desktop_pid" "$scratch/desktop/port"
  export TEST_RUNNER_LIGHTMAO_ELECTRON_PORT="$(cat "$scratch/desktop/port")"
else
  targets+=(-skip-testing:LightMaoTests/ElectronTests)
fi

album_test="LightMaoUITests/LightMaoUITests/testPhotoPairingAndAttachments"
permission_test="LightMaoUITests/LightMaoUITests/testMicrophoneDenialAndDocumentPickerCancellation"
if [[ "$album" == yes ]]; then
  if [[ "$electron" == yes || "$ui" == no ]]; then
    echo "Run --album separately from --no-ui and --electron." >&2
    exit 2
  fi
  # Never interact with a user's existing photo library. These are both
  # synthetic files and only the disposable simulator is removed on exit.
  phone="$(xcrun simctl create "LightMao Album QA $$" "com.apple.CoreSimulator.SimDeviceType.iPhone-17")"
  export DESTINATION="id=$phone"
  xcrun simctl bootstatus "$phone" -b
  export TEST_RUNNER_LIGHTMAO_TEST_ALBUM=1
  targets+=("-only-testing:$album_test" "-only-testing:$permission_test")
  # The desktop expires invitations after three minutes. Compile before
  # generating the album code so cold builds cannot consume that window.
  run_tests build-for-testing
  cat LightMao/Assets.xcassets/Assistant.imageset/assistant_coral.png > "$scratch/轻喵头像.png"
  xcrun simctl addmedia "$phone" "$scratch/轻喵头像.png"
  curl --noproxy '*' -fsS -X POST "http://127.0.0.1:$TEST_RUNNER_LIGHTMAO_FIXTURE_PORT/lan" |
    xcrun swift Scripts/seed-album.swift "$scratch/配对.png"
  xcrun simctl addmedia "$phone" "$scratch/配对.png"
  run_tests test-without-building
else
  targets+=("-skip-testing:$album_test" "-skip-testing:$permission_test")
  run_tests test
fi
