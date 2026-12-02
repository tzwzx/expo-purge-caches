#!/usr/bin/env bash
# CLI that safely purges Expo / React Native build caches
#
# Default: project-local caches and native build outputs + Metro/bunx temp caches + Watchman
# --deep : also purges machine-wide shared caches (Xcode / Simulator / CocoaPods / Gradle / SwiftPM)
#
# Note: must stay compatible with the bash 3.2 that ships with macOS
# (avoid bash 4+ features such as empty-array expansion under `set -u`)

set -euo pipefail
shopt -s nullglob

VERSION="1.2.0"

DEEP=false
DRY_RUN=false
ASSUME_YES=false

# Colorize only when stdout is a terminal; respect NO_COLOR (https://no-color.org)
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
  BOLD=$'\033[1m'
  DIM=$'\033[2m'
  RED=$'\033[31m'
  GREEN=$'\033[32m'
  YELLOW=$'\033[33m'
  CYAN=$'\033[36m'
  RESET=$'\033[0m'
else
  BOLD="" DIM="" RED="" GREEN="" YELLOW="" CYAN="" RESET=""
fi

section() {
  echo "${BOLD}${CYAN}▸ $1${RESET}"
}

warn() {
  echo "  ${YELLOW}⚠ $1${RESET}"
}

die() {
  echo "${RED}Error: $1${RESET}" >&2
  [ $# -lt 2 ] || echo "${RED}$2${RESET}" >&2
  exit 1
}

usage() {
  cat <<EOF
${BOLD}expo-purge-caches${RESET} - purge Expo / React Native build caches for a clean rebuild

${BOLD}Usage:${RESET} expo-purge-caches [options]

Run from the root of your Expo / React Native project.

By default only project-local caches, native build outputs (ios/Pods,
android/app/build, .cxx, and the Android builds of libraries in node_modules),
Metro/bunx temp caches, and Watchman watches are purged. A git-tracked ios/ or
android/ is kept; only its build outputs are removed. Machine-wide caches are
only touched with --deep.

${BOLD}Options:${RESET}
  --deep       Also purge machine-wide caches shared across all projects
               (Xcode DerivedData, iOS Simulator caches, CocoaPods, Gradle, SwiftPM).
               Asks for confirmation unless -y or --dry-run is given
  --dry-run    Show what would be deleted without deleting anything
  -y, --yes    Skip confirmation prompts
  --version    Show version
  -h, --help   Show this help
EOF
}

for arg in "$@"; do
  case "$arg" in
    --deep) DEEP=true ;;
    --dry-run) DRY_RUN=true ;;
    -y|--yes) ASSUME_YES=true ;;
    --version) echo "$VERSION"; exit 0 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "${RED}Unknown option: $arg${RESET}" >&2; usage >&2; exit 1 ;;
  esac
done

# Interactive confirmation. Always allowed with --yes; in non-interactive
# environments it fails closed (denies) to stay on the safe side
confirm() {
  if $ASSUME_YES; then
    return 0
  fi
  if [ ! -t 0 ]; then
    echo "  ${DIM}(non-interactive shell: pass --yes to allow)${RESET}"
    return 1
  fi
  local reply
  read -r -p "$1 [y/N] " reply
  [[ "$reply" =~ ^[Yy]$ ]]
}

# Remove paths (silently skips ones that don't exist; print-only in dry-run mode).
# A failed removal is reported but does not stop the rest of the purge;
# the script exits non-zero at the end instead.
FAILED_COUNT=0
remove() {
  local path
  for path in "$@"; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    if $DRY_RUN; then
      echo "  ${CYAN}[dry-run]${RESET} would remove: ${DIM}$path${RESET}"
    elif rm -rf "$path"; then
      echo "  ${GREEN}✓${RESET} removed: ${DIM}$path${RESET}"
    else
      echo "  ${RED}✗ failed to remove: $path${RESET}" >&2
      FAILED_COUNT=$((FAILED_COUNT + 1))
    fi
  done
}

# Run an external command (silently skips if not installed; print-only in dry-run mode)
run_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "  ${DIM}skipped ($1 not installed)${RESET}"
    return 0
  fi
  if $DRY_RUN; then
    echo "  ${CYAN}[dry-run]${RESET} would run: ${DIM}$*${RESET}"
  else
    echo "  ${GREEN}▹${RESET} running: ${DIM}$*${RESET}"
    "$@" >/dev/null 2>&1 || true
  fi
}

in_git_repo() {
  git rev-parse --is-inside-work-tree >/dev/null 2>&1
}

# True when git tracks at least one file under the path (false outside a git repo)
is_git_tracked() {
  in_git_repo && [ -n "$(git ls-files -- "$1" | head -n 1)" ]
}

# Remove the build outputs inside a native directory that is kept.
# These are always generated (pod install / xcodebuild / Gradle / CMake), so they
# are safe to remove even when the directory itself holds hand-written code.
# Any of them that git tracks is still left alone.
purge_native_build_outputs() {
  local dir="$1" path
  case "$dir" in
    ios) set -- ios/Pods ios/build ;;
    android) set -- android/build android/app/build android/.gradle android/.cxx android/app/.cxx ;;
    *) return 0 ;;
  esac
  for path in "$@"; do
    [ -e "$path" ] || continue
    if is_git_tracked "$path"; then
      warn "skipped $path/ (tracked by git)."
      continue
    fi
    remove "$path"
  done
}

# Safely delete a native directory (ios / android).
# When git tracks it, hand-written native code could be lost, so only its build
# outputs are removed. When not in a git repo (so it can't be verified
# automatically), asks for confirmation and falls back to the build outputs.
purge_native_dir() {
  local dir="$1"
  [ -d "$dir" ] || return 0

  if in_git_repo; then
    if is_git_tracked "$dir"; then
      warn "skipped $dir/ (tracked by git - it may contain hand-written native code)."
      echo "    ${DIM}Removing only its build outputs. If the whole directory is safe to regenerate"
      echo "    with 'npx expo prebuild --clean', delete it manually.${RESET}"
      purge_native_build_outputs "$dir"
      return 0
    fi
    remove "$dir"
  else
    if confirm "  Delete $dir/? (not a git repo, so it cannot be verified as regenerable)"; then
      remove "$dir"
    else
      warn "skipped $dir/ (removing only its build outputs)."
      purge_native_build_outputs "$dir"
    fi
  fi
}

# Refuse to run outside an Expo / React Native project root so we do not
# delete another directory's ios/.
if [ ! -f package.json ]; then
  die "package.json not found in the current directory." \
      "Run this command from the root of your Expo / React Native project."
fi
if ! grep -Eq '"(expo|react-native)"[[:space:]]*:' package.json; then
  die "this does not look like an Expo / React Native project" \
      "(no \"expo\" or \"react-native\" entry found in package.json)."
fi

if $DEEP && ! $DRY_RUN; then
  echo "${YELLOW}--deep will also purge machine-wide caches shared across ALL projects"
  echo "(Xcode DerivedData, iOS Simulator caches, CocoaPods, Gradle, SwiftPM)."
  echo "Nothing breaks, but other projects' next builds will be slower.${RESET}"
  if ! confirm "Continue?"; then
    echo "Aborted."
    exit 1
  fi
fi

echo "${BOLD}Purging build caches...${RESET}"

section "Removing local build artifacts..."
purge_native_dir ios
purge_native_dir android
remove .expo .gradle node_modules/.cache

# Gradle writes each native library's build into the library's own folder in
# node_modules, so 'prebuild --clean' does not touch it. Stale CMake state in
# .cxx (e.g. after upgrading react-native-reanimated) is a common build breaker.
section "Removing native build outputs of libraries in node_modules..."
remove node_modules/*/android/build node_modules/*/android/.cxx \
       node_modules/@*/*/android/build node_modules/@*/*/android/.cxx

# Metro and bunx use Node's os.tmpdir() ($TMPDIR on macOS), not /tmp.
# metro-* covers metro-cache and metro-file-map-*; haste-map-* is the old file map.
# bunx-<uid>-<pkg>@<ver> is bunx's extract dir. If macOS cleans files under
# /var/folders and leaves an empty dir with bun.lock, the next bunx skips
# reinstall and hits MODULE_NOT_FOUND.
section "Removing Metro and bunx temp caches..."
TMP_DIR="${TMPDIR:-/tmp}"
TMP_DIR="${TMP_DIR%/}"
remove "$TMP_DIR"/metro-* "$TMP_DIR"/haste-map-* "$TMP_DIR"/bunx-[0-9]*

section "Resetting Watchman watches..."
run_cmd watchman watch-del-all

if $DEEP; then
  section "Removing Xcode caches..."
  remove ~/Library/Developer/Xcode/DerivedData
  remove ~/Library/Caches/com.apple.dt.Xcode

  section "Removing iOS Simulator caches..."
  remove ~/Library/Developer/CoreSimulator/Caches

  section "Removing CocoaPods cache..."
  run_cmd pod cache clean --all
  remove ~/Library/Caches/CocoaPods

  section "Removing Swift Package Manager cache..."
  remove ~/Library/Caches/org.swift.swiftpm

  section "Removing Gradle cache..."
  remove "${GRADLE_USER_HOME:-$HOME/.gradle}/caches"
fi

if [ "$FAILED_COUNT" -gt 0 ]; then
  die "$FAILED_COUNT path(s) could not be removed (see above)." \
      "Close Xcode / Android Studio / running builds, then run this command again."
fi

if $DRY_RUN; then
  echo "${GREEN}${BOLD}✔ Done${RESET}${GREEN} (dry-run: nothing was deleted).${RESET}"
else
  echo "${GREEN}${BOLD}✔ Done.${RESET}"
fi
