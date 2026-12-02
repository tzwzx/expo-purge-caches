# Local purge

The default command (no `--deep`) removes project-local caches, native build outputs, the Android build outputs of libraries in `node_modules`, and Metro/bunx entries under `TMPDIR`. `--dry-run` only prints. A git-tracked `ios/` / `android/` is kept, but its generated build outputs are removed unless git tracks them too. One path that cannot be removed does not stop the rest; the run exits 1 at the end.

## Sub-features

- `local-dry` lists `.expo` and fake Metro/bunx paths and leaves them on disk.
- `local-yes` deletes those fixtures under the scratch project and scratch TMPDIR, and leaves `unrelated-keep-me`.
- `local-native-dry` lists the build outputs inside git-tracked `ios/` / `android/` and the library outputs in `node_modules`, and leaves them on disk.
- `local-native-yes` keeps the tracked `ios/` / `android/` files, removes their untracked build outputs and the library outputs, keeps a git-tracked build output, and reports a path it could not remove (exit 1) after finishing the rest.
- `local-nongit-declined` outside git, with no `-y` and stdin not a TTY, keeps `ios/` / `android/` and removes only their build outputs.
- `local-nongit-yes` outside git, with `-y`, removes `ios/` / `android/` whole.

## How to get to it (user POV)

- From an Expo app root: `expo-purge-caches --dry-run`.
- From an app npm script: `expo-purge-caches -y` (or `-y --deep`, which is out of scope here).
- Run it in an app whose `ios/` / `android/` is committed (bare workflow or committed prebuild output).
- Run it in an app with native libraries installed (`node_modules/<lib>/android`).
- Run it while something holds a cache path so it cannot be removed.
- Run it in a project that is not a git repo, with and without `-y`.

## Driving it with verify-cli

Preconditions:

- `bin/doctor` has passed.
- First two bullets share one `bin/project` (`$PROJ`, `$FAKE_TMP`).
- Each later group uses a **new** `bin/project`. The scratch tree lives under `TMPDIR`, which is not a git repo, so a fresh project is the non-git case until you `git init` it.

- **Dry-run.** Run `"$PATH_VERIFY/cli" --cwd "$PROJ" --tmp "$FAKE_TMP" --name local-dry -- --dry-run -y`. `exit.txt` is `0`. `stdout.txt` contains `[dry-run] would remove: .expo` (project-local paths are relative) and `metro-cache`. After the command, `$PROJ/.expo`, `$FAKE_TMP/metro-cache`, `$FAKE_TMP/bunx-501-eas-cli@latest`, and `$FAKE_TMP/unrelated-keep-me` still exist. `stdout.txt` contains `dry-run: nothing was deleted`.
- **Live local.** Run `"$PATH_VERIFY/cli" --cwd "$PROJ" --tmp "$FAKE_TMP" --name local-yes -- -y`. `exit.txt` is `0`. `$PROJ/.expo` is gone. `$FAKE_TMP/metro-cache`, `$FAKE_TMP/haste-map-old`, and `$FAKE_TMP/bunx-501-eas-cli@latest` are gone. `$FAKE_TMP/unrelated-keep-me` still exists. `stdout.txt` contains `✔ Done.` and does not contain `dry-run: nothing was deleted`.
- **Tracked native dirs: setup.** In a new project (`$P`, `$F`):
  ```bash
  mkdir -p "$P/ios" "$P/android/app/.cxx"
  printf '#\n' >"$P/ios/Podfile"; printf '#\n' >"$P/android/app/build.gradle"; printf '#\n' >"$P/android/app/.cxx/tracked.txt"
  git -C "$P" init -q && git -C "$P" add package.json ios android
  git -C "$P" -c user.name=v -c user.email=v@example.invalid -c commit.gpgsign=false commit -qm native
  mkdir -p "$P/ios/Pods/Foo" "$P/ios/build" "$P/android/build" "$P/android/.gradle" "$P/android/.cxx" "$P/android/app/build" \
    "$P/node_modules/rn-lib/android/build" "$P/node_modules/rn-lib/android/.cxx" "$P/node_modules/rn-lib/android/src" \
    "$P/node_modules/@s/lib/android/build" "$P/node_modules/@s/lib/android/.cxx" "$P/node_modules/@s/lib/build" \
    "$P/node_modules/.cache/locked/inner"
  chmod a-w "$P/node_modules/.cache/locked"
  ```
- **Tracked native dirs: dry-run.** Run `"$PATH_VERIFY/cli" --cwd "$P" --tmp "$F" --name local-native-dry -- --dry-run -y`. `exit.txt` is `0`. `stdout.txt` has `would remove:` for `ios/Pods`, `ios/build`, `android/build`, `android/app/build`, `android/.gradle`, `android/.cxx`, and both libraries' `android/build` and `android/.cxx`, plus `skipped android/app/.cxx/ (tracked by git).`. Every one of those paths still exists.
- **Tracked native dirs: live.** Run `"$PATH_VERIFY/cli" --cwd "$P" --tmp "$F" --name local-native-yes -- -y`, then `chmod -R u+w "$P"` so cleanup can remove it. `exit.txt` is `1`. `stdout.txt` contains `skipped ios/ (tracked by git` and `Removing only its build outputs`, and no `✔ Done`. `stderr.txt` contains `✗ failed to remove: node_modules/.cache` and `1 path(s) could not be removed`. All the build outputs listed in the dry-run are gone, and so are `$F/metro-cache`, `$F/haste-map-old`, and `$F/bunx-501-eas-cli@latest` (proof the run kept going after the failure). `ios/Podfile`, `android/app/build.gradle`, `android/app/.cxx/tracked.txt`, `node_modules/rn-lib/android/src`, `node_modules/@s/lib/build`, and `$F/unrelated-keep-me` remain.
- **Non-git, declined.** In a new project (`$P2`, `$F2`), `mkdir -p "$P2/ios/App" "$P2/ios/Pods" "$P2/ios/build" "$P2/android/app/src" "$P2/android/app/build"`. Run `"$PATH_VERIFY/cli" --cwd "$P2" --tmp "$F2" --name local-nongit-declined -- </dev/null` (no `-y`). `exit.txt` is `0`. `stdout.txt` contains `(non-interactive shell: pass --yes to allow)`, `skipped ios/ (removing only its build outputs).`, and the same for `android/`. `ios/Pods`, `ios/build`, `android/app/build` are gone; `ios/App` and `android/app/src` remain.
- **Non-git, `-y`.** In a new project (`$P3`, `$F3`), `mkdir -p "$P3/ios/App" "$P3/android/app/src"`. Run `"$PATH_VERIFY/cli" --cwd "$P3" --tmp "$F3" --name local-nongit-yes -- -y`. `exit.txt` is `0`. `$P3/ios` and `$P3/android` are gone.
- **Proof.** Re-stat the paths after each drive. Cleanup must not delete evidence.

## Gotchas

- `-y` without `--dry-run` **does** delete. Only do that against `bin/project` fixtures.
- `bunx-backup` (no uid digit after `bunx-`) is not removed. `bin/project` seeds `bunx-501-*` which is removed, and `unrelated-keep-me` which is not.
- Watchman is not on PATH in this harness. A `skipped (watchman not installed)` line is expected and is not a product bug.
- Do not export the real user `TMPDIR`. `metro-*` there is live Metro state.
- Without `-c user.name=… -c user.email=…` the commit fails on a machine with no git identity, and the "tracked" setup silently becomes "untracked in a git repo" (the whole `ios/` is then removed).
- The failed-removal fixture is read-only. Run `chmod -R u+w` on that project before `bin/cleanup`, or cleanup leaves it behind.
- `bin/cli` passes its stdin through. Without `</dev/null` an interactive terminal would answer the `Delete ios/?` prompt.
