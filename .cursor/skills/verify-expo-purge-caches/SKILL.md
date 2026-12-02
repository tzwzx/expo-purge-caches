---
name: verify-expo-purge-caches
description: "Drive expo-purge-caches the way a user does — help, project-root refusal, dry-run, and isolated local deletes. Never touch this machine's Xcode/Gradle caches. Use when proving the purge CLI."
---

# Verify expo-purge-caches

expo-purge-caches is a short-lived bash CLI (`bin/purge-build-caches.sh`). There is no server. The published command is `expo-purge-caches`. It deletes caches. A wrong cwd or a real `TMPDIR` will delete user data.

This harness exists so an agent can prove behavior **without** wiping the machine. `bin/cli` sets `TMPDIR` to a scratch directory, `cd`s to a fake Expo project, puts only `/usr/bin:/bin` on `PATH` (so Watchman is never invoked), and **refuses `--deep` unless `--dry-run` is also present**. It does **not** isolate `HOME` or `GRADLE_USER_HOME`: a `--deep --dry-run` lists this machine's real `~/Library/...` paths, and the Gradle path follows whatever `GRADLE_USER_HOME` the caller exports.

Do not treat `bash tests/purge.test.sh` as the proof. Drive `bin/purge-build-caches.sh` through `bin/cli`.

Read `features/README.md` before driving.

## Launch

```bash
export VERIFY_RUN_ID=verify-$(date +%Y%m%dT%H%M%S)
export PATH_VERIFY=".cursor/skills/verify-expo-purge-caches/bin"
```

No install. Ready when `bin/doctor` exits 0. Each drive is a new process.

```bash
read -r PROJ FAKE_TMP < <("$PATH_VERIFY/project")
```

`bin/project` writes a fake Expo `package.json`, `.expo` and `node_modules/.cache` (each holding a `keep` file), an empty `.gradle`, and a fake TMPDIR containing `metro-cache`, `haste-map-old`, `bunx-501-eas-cli@latest`, and `unrelated-keep-me`.

## Doctor

```bash
.cursor/skills/verify-expo-purge-caches/bin/doctor
```

Read-only. Checks the script is executable, package name `@tzwzx/expo-purge-caches`, `--help` exits 0 and contains `Usage:`, `--deep`, `--dry-run`, `-y, --yes`, `--version`, and `-h, --help`, and `--version` matches `package.json`.

## Drive

```bash
"$PATH_VERIFY/cli" --cwd "$PROJ" --tmp "$FAKE_TMP" --name <stem> -- --dry-run -y
```

| User action | Args | Observable |
| --- | --- | --- |
| Help | `--help` or `-h` | usage; exit `0` |
| Version | `--version` | package version; exit `0` |
| Unknown flag | `--bogus` | `Unknown option:`; exit `1` |
| No package.json | (cwd without it) | `package.json not found`; exit `1` |
| Non-Expo package.json | (no expo/react-native key) | `does not look like an Expo`; exit `1` |
| Dry-run local | `--dry-run -y` | `[dry-run] would remove:` for `.expo` and fake metro/bunx; those paths still exist |
| Live local | `-y` | `.expo` and fake `metro-cache` / `haste-map-old` / `bunx-501-*` gone; `unrelated-keep-me` remains |
| Tracked native dirs | git-tracked `ios/` / `android/` then `-y` | warning `skipped ios/ (tracked by git`; tracked files remain; untracked `ios/Pods`, `ios/build`, `android/{build,.gradle,.cxx}`, `android/app/{build,.cxx}` gone; a git-tracked one of those is kept with `skipped <path>/ (tracked by git).` |
| Library build outputs | `node_modules/<lib>/android/{build,.cxx}` (also `@scope/<lib>`) then `-y` | those gone; `android/src` and a JS `build/` remain |
| Failed removal | an unremovable path (read-only parent) then `-y` | stderr `✗ failed to remove:` and `path(s) could not be removed`; later targets (TMPDIR) still gone; no `✔ Done`; exit `1` |
| Non-git native dirs | `ios/` / `android/` outside git | `-y`: both removed whole. No `-y` and stdin not a TTY: `(non-interactive shell: pass --yes to allow)`, `skipped ios/ (removing only its build outputs).`, outputs gone, sources kept; exit `0` |
| Deep dry-run | `--deep --dry-run -y` | the five deep section headers (`Removing Xcode caches...` through `Removing Gradle cache...`); no `--deep will also purge` / `Continue?`; `would remove:` for `$GRADLE_USER_HOME/caches` when it exists; those real paths still exist |

`bin/cli` refuses (exit 2, no spawn):

- `--cwd` equal to this package repo
- `--tmp` outside `$TMPDIR/expo-purge-caches-verify-$VERIFY_RUN_ID`
- `--deep` without `--dry-run`

If `bin/cli` refuses, that is an isolation save, not a product failure.

## Evidence

Proof root: `test-results/verify-expo-purge-caches/` (survives cleanup). Each drive writes `argv.txt`, `cwd.txt`, `tmpdir.txt`, `stdout.txt`, `stderr.txt`, `exit.txt`.

Proof standards:

- Drive `bin/purge-build-caches.sh` through `bin/cli`.
- For dry-run, assert the path **still exists** after the command. A `[dry-run]` line alone is not enough.
- For a live local delete, assert the target is gone **and** `unrelated-keep-me` remains. Use the scratch TMPDIR only.
- For `--deep --dry-run`, assert the five deep section headers, not a bare `would remove:` (the local fixtures print that without `--deep`). Point `GRADLE_USER_HOME` at a scratch dir so the Gradle line is observable, and assert `~/Library/Developer/Xcode/DerivedData` still exists if it existed before (do not create it). The would-remove line is not permission to run `--deep` for real.
- Never run `--deep` without `--dry-run`. Never export the real `TMPDIR` into a non-dry-run drive.

## Cleanup

```bash
.cursor/skills/verify-expo-purge-caches/bin/cleanup
```

Removes `$TMPDIR/expo-purge-caches-verify-$VERIFY_RUN_ID` only. Leaves evidence. Does not kill by process name. Does not delete Xcode/Gradle/Simulator caches.

## Helpers

```bash
.cursor/skills/verify-expo-purge-caches/bin/doctor
VERIFY_RUN_ID=<id> .cursor/skills/verify-expo-purge-caches/bin/project
VERIFY_RUN_ID=<id> .cursor/skills/verify-expo-purge-caches/bin/cli --cwd DIR --tmp DIR --name STEM -- <args>
VERIFY_RUN_ID=<id> .cursor/skills/verify-expo-purge-caches/bin/cleanup
```

`bin/_lib.sh` is sourced. Do not call it directly.

## Isolate

Different `VERIFY_RUN_ID` values may run in parallel. They must not share a project or fake TMPDIR.

Do not drive:

- the script from this package root
- `-y` / `--deep` against the real user `TMPDIR`
- `watchman` (the harness strips it from PATH)
- a second live delete in a project whose fixtures were already removed unless the feature says to recreate them
- several drives from one loop over `"name arg"` strings: the agent's shell may be zsh, which does not word-split `$var`, so the stem and args collapse into one name and you end up reading an older transcript. Call `bin/cli` once per drive with literal args, and check `exit.txt`'s mtime when in doubt

If you cannot get a scratch TMPDIR, refuse. Wiping this Mac's caches is not an acceptable fallback.
