# @tzwzx/expo-purge-caches

Expo アプリ群で共有する、**ビルドキャッシュ一括削除スクリプト**。

「依存を更新したのに反映されない」「キャッシュを消しても `Unable to resolve module` が消えない」
「古い中間生成物のせいで Xcode のビルドが通らない」といった、
キャッシュ起因で詰まったときにクリーンな状態から作り直すために使う。

実体は [`bin/purge-build-caches.sh`](bin/purge-build-caches.sh) 1本のシェルスクリプトで、
`expo-purge-caches` コマンドとして公開している。

## 消費側での使われ方

各アプリの devDependencies に Git URL で入れ、**`-y --deep` 固定の npm script 1本**から呼ぶ。
この呼び出し方以外は現状どのアプリでも使っていない。

```jsonc
// 各アプリの package.json
"devDependencies": {
  "@tzwzx/expo-purge-caches": "github:tzwzx/expo-purge-caches"
},
"scripts": {
  "purge-caches": "expo-purge-caches -y --deep"
}
```

> ⚠️ **npm には公開していない**（`@tzwzx/expo-purge-caches` はレジストリに存在しない）。
> `npx expo-purge-caches` や `npm install -g` は動かないので、案内に書かないこと。
>
> ⚠️ Git URL 依存では `package.json` の `files` が効かず、**リポジトリ全体が node_modules に入る**。
> 配布物を絞る目的で `files` を頼らないこと。

## 仕様

### 既定（引数なし）— プロジェクトローカル + TMPDIR の再生成可能なキャッシュ

| 対象 | 中身 |
| --- | --- |
| `ios` / `android` | ネイティブプロジェクト。**git 管理下にない場合のみ**丸ごと削除（下記の安全機構を参照） |
| `ios/Pods`, `ios/build`, `android/build`, `android/app/build`, `android/.gradle`, `android/.cxx`, `android/app/.cxx` | `ios` / `android` を残すとき（git 管理下・確認で断ったとき）でも、中のビルド生成物は消す。git 管理下のものは消さない |
| `.expo` | Expo のローカルキャッシュ / 一時設定 |
| `.gradle` | プロジェクト単位の Gradle キャッシュ |
| `node_modules/.cache` | Babel / Metro 等が残すキャッシュ（`node_modules` 全体は消さない） |
| `node_modules/*/android/{build,.cxx}`, `node_modules/@*/*/android/{build,.cxx}` | ライブラリの Android ビルド生成物。Gradle はライブラリのビルドを node_modules 内に書くため、`prebuild --clean` では消えない。古い CMake の状態（`.cxx`）が残ると、reanimated などの更新後にビルドが壊れる |
| `$TMPDIR/metro-*`, `$TMPDIR/haste-map-*` | Metro のキャッシュ。**`/tmp` ではなく `os.tmpdir()`**（macOS では `/var/folders/...`）に置かれる |
| `$TMPDIR/bunx-[0-9]*` | bunx の一時展開（`bunx-<uid>-<pkg>@<ver>`）。中身が空でも `bun.lock` が残っていると再インストールしないため、Metro と同じ TMPDIR 掃除でまとめて消す。`~/.bun/install/cache` は触らない |
| `watchman watch-del-all` | Watchman の監視状態をリセット（未インストールならスキップ） |

### `--deep` — マシン全体の共有キャッシュも削除

確認プロンプトの後に追加で消す。`-y` を付けると確認せずに消し、`--dry-run` を付けると確認を出さずに消す対象を表示するだけにする。壊れはしないが、**他のプロジェクトの次回ビルドが遅くなる**ため opt-in。

`~/Library/Developer/Xcode/DerivedData` / `~/Library/Caches/com.apple.dt.Xcode` /
`~/Library/Developer/CoreSimulator/Caches` / `pod cache clean --all` + `~/Library/Caches/CocoaPods` /
`~/Library/Caches/org.swift.swiftpm` / `$GRADLE_USER_HOME/caches`（未設定なら `~/.gradle/caches`）

### オプション

| オプション | 説明 |
| --- | --- |
| `--deep` | マシン全体の共有キャッシュも削除する（`-y` か `--dry-run` を付けないときは確認プロンプトを出す） |
| `--dry-run` | 削除せず、消す対象を表示するだけ |
| `-y`, `--yes` | 確認プロンプトを飛ばす（npm script から呼ぶため必須） |
| `--version` | バージョン表示 |
| `-h`, `--help` | ヘルプ表示 |

## 変更するときに壊してはいけない安全機構

このスクリプトは**破壊的な操作をする**ため、以下は仕様として維持すること。

- **プロジェクト検証** — カレントディレクトリの `package.json` に `"expo":` または `"react-native":` という
  キーが書かれていなければ実行を拒否する。依存関係を解析するのではなく行ごとの文字列の一致で判定するので、
  `devDependencies` のキーでもアプリ設定の `"expo": {…}` でも通る。
  別ディレクトリで誤爆しても無害であることを保証している
- **`ios` / `android` の保護** — **git 管理下にない場合のみ**削除する
  （= Continuous Native Generation の生成物で `expo prebuild` で復元できる）。
  git 管理下＝手書きのネイティブコードがある可能性が高いので、削除せず警告してスキップする。
  git リポジトリでない場合は確認を取る。
  残すときも中のビルド生成物（`ios/Pods` など）は消すが、git 管理下のものは消さない
- **マシン全体のキャッシュは `--deep` の時だけ**触る
- **ツール未インストールで落とさない** — Watchman / CocoaPods は無ければスキップ
- **1か所の削除失敗で止めない** — 消せないパスがあっても残りの掃除は続け、最後に失敗を報告して終了コード 1 で終わる

`package.json` の `"os": ["darwin", "linux"]` により Windows は対象外。
OS の判定はしていない。macOS 以外では Xcode / Simulator / CocoaPods 関連のパスが存在しないので、
それらの手順では結果として何も消さない。`pod` が無ければ `pod cache clean` もスキップする。

## 変更したときの確認

```bash
bash tests/purge.test.sh

# 消す対象だけを確認する（実際には消さない）
bash bin/purge-build-caches.sh --deep --dry-run

# 安全機構が効いているか: Expo でないディレクトリでは実行を拒否するはず
cd /tmp && bash <このリポ>/bin/purge-build-caches.sh
```

各アプリへの反映は `bun update @tzwzx/expo-purge-caches`。

## 削除後のクリーンビルド手順（参考・スクリプトはここまでやらない）

```bash
bun install
bunx expo prebuild --clean
bunx expo start --clear
bunx expo run:ios
```

## License

[MIT](LICENSE)
