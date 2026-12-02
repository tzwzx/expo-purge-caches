#!/usr/bin/env bash
# Verify which TMPDIR entries expo-purge-caches removes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/bin/purge-build-caches.sh"
# Keep Watchman off PATH so tests do not drop watches on this machine.
SAFE_PATH="/usr/bin:/bin"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "ok - $*"
}

run_purge() {
  local fake_tmp="$1"
  PATH="$SAFE_PATH" TMPDIR="$fake_tmp" bash "$SCRIPT" -y >/dev/null
}

setup_project() {
  local workdir="$1"
  printf '{"dependencies":{"expo":"1.0.0"}}\n' >"$workdir/package.json"
}

# An empty bunx extract that still has bun.lock will not be reinstalled next time.
test_removes_zombie_bunx_cache() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$fake_tmp/bunx-501-eas-cli@latest/node_modules/debug/src"
  printf '{"dependencies":{"eas-cli":"^22.0.0"}}\n' >"$fake_tmp/bunx-501-eas-cli@latest/package.json"
  : >"$fake_tmp/bunx-501-eas-cli@latest/bun.lock"

  (cd "$workdir" && run_purge "$fake_tmp")

  if [ -e "$fake_tmp/bunx-501-eas-cli@latest" ]; then
    fail "zombie bunx cache should be removed ($fake_tmp/bunx-501-eas-cli@latest still exists)"
  fi
  pass "removes zombie bunx cache from TMPDIR"
}

test_removes_metro_cache() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$fake_tmp/metro-cache" "$fake_tmp/haste-map-old"

  (cd "$workdir" && run_purge "$fake_tmp")

  if [ -e "$fake_tmp/metro-cache" ] || [ -e "$fake_tmp/haste-map-old" ]; then
    fail "metro/haste-map caches should be removed"
  fi
  pass "removes metro and haste-map caches from TMPDIR"
}

test_leaves_unrelated_tmpdir_entries() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$fake_tmp/unrelated-keep-me" "$fake_tmp/bunx-backup"

  (cd "$workdir" && run_purge "$fake_tmp")

  [ -d "$fake_tmp/unrelated-keep-me" ] || fail "unrelated TMPDIR entry should remain"
  [ -d "$fake_tmp/bunx-backup" ] || fail "non-uid bunx-* name should remain"
  pass "leaves unrelated TMPDIR entries"
}

# A git-tracked ios/ / android/ is kept, but its generated build outputs are removed.
test_purges_build_outputs_inside_tracked_native_dirs() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$workdir/ios/App" "$workdir/android/app/src"
  printf '#\n' >"$workdir/ios/Podfile"
  printf '#\n' >"$workdir/android/app/build.gradle"
  git -C "$workdir" init -q
  git -C "$workdir" add -A
  git -C "$workdir" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm init
  mkdir -p "$workdir/ios/Pods/Foo" "$workdir/ios/build" \
           "$workdir/android/app/build/intermediates" "$workdir/android/app/.cxx" \
           "$workdir/android/.gradle" "$workdir/android/build"

  (cd "$workdir" && run_purge "$fake_tmp")

  [ -f "$workdir/ios/Podfile" ] || fail "tracked ios/Podfile should remain"
  [ -f "$workdir/android/app/build.gradle" ] || fail "tracked android/app/build.gradle should remain"
  local path
  for path in ios/Pods ios/build android/app/build android/app/.cxx android/.gradle android/build; do
    [ ! -e "$workdir/$path" ] || fail "$path should be removed inside a tracked native dir"
  done
  pass "purges build outputs inside git-tracked ios/ and android/"
}

# A build output that git tracks (e.g. committed Pods) is left alone.
test_keeps_tracked_build_outputs() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$workdir/ios/Pods/Foo"
  printf '#\n' >"$workdir/ios/Podfile"
  printf '#\n' >"$workdir/ios/Pods/Foo/Foo.h"
  git -C "$workdir" init -q
  git -C "$workdir" add -A
  git -C "$workdir" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm init

  (cd "$workdir" && run_purge "$fake_tmp")

  [ -f "$workdir/ios/Pods/Foo/Foo.h" ] || fail "git-tracked ios/Pods should remain"
  pass "keeps build outputs that git tracks"
}

test_removes_library_android_build_outputs() {
  local workdir fake_tmp
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$workdir/node_modules/react-native-reanimated/android/.cxx" \
           "$workdir/node_modules/react-native-reanimated/android/build" \
           "$workdir/node_modules/react-native-reanimated/android/src" \
           "$workdir/node_modules/@scope/lib/android/build" \
           "$workdir/node_modules/@scope/lib/build"

  (cd "$workdir" && run_purge "$fake_tmp")

  [ ! -e "$workdir/node_modules/react-native-reanimated/android/.cxx" ] || fail "library android/.cxx should be removed"
  [ ! -e "$workdir/node_modules/react-native-reanimated/android/build" ] || fail "library android/build should be removed"
  [ ! -e "$workdir/node_modules/@scope/lib/android/build" ] || fail "scoped library android/build should be removed"
  [ -d "$workdir/node_modules/react-native-reanimated/android/src" ] || fail "library android/src should remain"
  [ -d "$workdir/node_modules/@scope/lib/build" ] || fail "library JS build/ should remain"
  pass "removes android build outputs of libraries in node_modules"
}

# One path that cannot be removed must not stop the rest of the purge.
test_continues_after_failed_removal() {
  local workdir fake_tmp status=0
  workdir="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-proj.XXXXXX")"
  fake_tmp="$(mktemp -d "${TMPDIR:-/tmp}/expo-purge-test-tmp.XXXXXX")"
  trap 'chmod -R u+w "$workdir" 2>/dev/null; rm -rf "$workdir" "$fake_tmp"' RETURN

  setup_project "$workdir"
  mkdir -p "$workdir/node_modules/.cache/locked/inner" "$fake_tmp/metro-cache"
  chmod a-w "$workdir/node_modules/.cache/locked"

  (cd "$workdir" && PATH="$SAFE_PATH" TMPDIR="$fake_tmp" bash "$SCRIPT" -y >/dev/null 2>&1) || status=$?

  [ "$status" -ne 0 ] || fail "should exit non-zero when a path could not be removed"
  [ ! -e "$fake_tmp/metro-cache" ] || fail "later targets should still be removed after a failure"
  pass "continues after a failed removal and exits non-zero"
}

test_removes_zombie_bunx_cache
test_removes_metro_cache
test_continues_after_failed_removal
test_leaves_unrelated_tmpdir_entries
test_purges_build_outputs_inside_tracked_native_dirs
test_keeps_tracked_build_outputs
test_removes_library_android_build_outputs

echo "All tests passed."
