# FloatPeek

**スクリーンショットをいつも手元に。 / Keep your screenshots within reach.**

[日本語](#日本語) | [English](#english)

## 日本語

スクリーンショットをチャットへ投稿するたびに、Finder で保存先を開いていませんか？

FloatPeek は、スクリーンショットなどを保存したフォルダを、小さなフローティングウィンドウで素早く確認するための macOS ファイルブラウザです。通常のデスクトップ作業中はほかのアプリより前面に置き、macOS のスクリーンショットに近い `⌘⇧1` で表示・非表示を切り替えられます。必要な画像を見つけたら、そのままチャットアプリへドラッグ＆ドロップできます。

撮影と簡単な注釈も FloatPeek の中で済ませられます。ショートカットで範囲を選んで撮影し、赤い四角や矢印、テキスト、吹き出しで伝えたい部分を強調したら、`⌘↩` でコピーして Slack や AI ツールへそのまま貼り付けられます。「プレビュー」を開いてマークアップするより少ない手数で、伝わるスクリーンショットを渡せます。

画像だけでなく、PDF のサムネイルや一般文書のファイルアイコンも表示できます。

<p align="center">
  <img src="docs/images/floatpeek-ja.png" alt="FloatPeek のウィンドウにスクリーンショットのサムネイルを一覧表示した画面" width="308">
</p>

### こんな人に向いています

- スクリーンショットや画像をチャットへ頻繁に投稿する
- Finder の大きなウィンドウを開かず、特定フォルダのファイルを省スペースで一覧したい
- 画像置き場を通常のデスクトップ作業中はほかのアプリより前面に置きたい
- macOS のスクリーンショットに近いショートカットで素早く呼び出したい
- スクリーンショットの一部を強調してから、チャットや AI ツールへ手早く渡したい

### 主な機能

- 小さなフローティングウィンドウによるファイル一覧
- `⌘⇧1`（変更可能）によるウィンドウの表示・非表示
- 複数フォルダの登録、並び替え、切り替え
- 画像と PDF のサムネイル、一般文書のファイルアイコン表示
- 表示するファイル拡張子の選択
- ファイル名、変更日、追加日による並び替え
- 単一選択、複数選択、範囲選択
- Quick Look プレビュー
- 既定アプリで開く（画像のダブルクリックは、プレビューで開くか FloatPeek のエディタで開くかを選択可能）
- ファイルまたはファイルパスのコピー
- Finder での表示、ゴミ箱への移動
- 外部アプリへのドラッグ＆ドロップ
- フォルダ変更の監視と自動再読み込み
- 範囲指定スクリーンショット（ショートカットで撮影し、表示中のフォルダへ保存。クリップボードへのコピーとエディタで開くのが既定）
- 画像注釈エディタ（四角、塗りつぶし、矢印、テキスト、吹き出し、番号。`⌘↩` でコピーして閉じる。`⌘S` で PNG か JPEG を選んで別名保存。画像に写った QR コードの読み取り）
- 日本語・英語表示
- ウィンドウ位置とサイズの保存
- 毎週（設定で毎日・毎月へ変更可能）の自動アップデート確認と承認後のインストール

### 動作環境

- Apple Silicon（M1以降）
- macOS 14 Sonoma 以降
- サムネイル表示: `jpg`、`jpeg`、`png`、`gif`、`heic`、`webp`、`tif`、`tiff`、`bmp`、`svg`、`pdf`
- アイコン表示: `txt`、`md`、`csv`、`rtf`、`doc`、`docx`、`xls`、`xlsx`、`ppt`、`pptx`

選択したフォルダ直下のファイルだけを表示します。隠しファイルとサブフォルダ内のファイルは表示しません。

v2.0.0以降はIntel Macに対応しません。Intel Mac向けの最終版はv1.3.0です。

### インストール

HomebrewまたはGitHub Releasesからインストールできます。

#### Homebrew

```sh
brew install --cask 2zk/tap/floatpeek
```

更新またはアンインストールする場合:

```sh
brew upgrade --cask floatpeek
brew uninstall --cask floatpeek
```

#### GitHubから手動インストール

1. [最新のGitHub Release](https://github.com/2zk/FloatPeek/releases/latest)から`FloatPeek-X.Y.Z.dmg`をダウンロードします。
2. DMGを開き、`FloatPeek.app`を`Applications`へドラッグします。
3. DMGを取り出し、アプリケーションフォルダからFloatPeekを起動します。

手動インストール後も、FloatPeekの設定画面から更新を確認できます。DMGと同じReleaseにはSHA-256 checksumも公開されます。

v1.xからv2.0.0へ移行するときは、上記の`brew upgrade`またはGitHub Releaseからの再インストールが一度だけ必要です。v2.0.0以降は初期設定で毎週更新を自動確認し、設定画面から毎日・毎週・毎月を選択できます。利用者が承認した場合だけインストールして再起動します。手動確認も設定画面から実行できます。

### 初回起動

配布版はad-hoc署名されており、Appleの公証を受けていません。macOSに起動をブロックされた場合は、ソースと配布元を確認し、FloatPeekを信頼できる場合に限り次の操作を行ってください。

1. `FloatPeek.app`を一度開き、警告を閉じます。
2. `システム設定`の`プライバシーとセキュリティ`を開きます。
3. `セキュリティ`までスクロールします。
4. FloatPeekの`このまま開く`をクリックします。
5. 確認画面でもう一度`開く`をクリックします。

一度許可すると、次回からは通常どおり起動できます。v2.0.0以降の更新ZIPと更新情報はSparkle EdDSAで署名され、アプリがインストール前に検証します。

### はじめに

1. FloatPeek を起動します。
2. メニューバーから `設定…` を開きます。`⌘,` でも開けます。
3. `表示` タブの `フォルダを追加` をクリックします。
4. フォルダ名を入力し、`フォルダを選択…` から対象フォルダを選びます。
5. 必要に応じて表示設定、言語、グローバルショートカットを変更します。
6. `保存` をクリックします。
7. グローバルショートカットで FloatPeek を表示または非表示にします。

既定のグローバルショートカットは `⌘⇧1` です。

### 設定

設定画面では次の項目を変更できます。

設定画面は上部のタブ（一般・表示・スクリーンショット・アップデート）で切り替えます（`⌘1`〜`⌘4`、または `Control + Tab`。`Shift` を加えると逆順）。

- 一般: 表示言語（システム設定、英語、日本語）、表示・非表示のショートカット、撮影ショートカット、フォーカスが外れてから指定秒数（1〜600秒）後にウィンドウを自動で隠すオプション、画像をダブルクリックしたときの動作（プレビューで開く／FloatPeek で編集）
- 表示: ウィンドウ幅に合わせた画像・PDF拡大の有効・無効、表示対象の拡張子、Quick Look の背景色、フォルダの追加、削除、名前変更、表示順、一覧に表示するフォルダ
- スクリーンショット: 画面収録の許可、保存先、ファイル形式（PNG／JPEG）、ファイル名の書式、撮影後の動作（クリップボードへコピー、エディタで開く）
- アップデート: 自動確認と確認頻度、今すぐ確認

ショートカットは欄をクリック（またはフォーカスして `Space`）してから押します。`⌘`・`⌃`・`⌥` のいずれかを含む組み合わせが必要です。記録中の `Esc` で取り消せます。

画像・PDFの拡張子は初期状態で選択され、一般文書の拡張子は選択されていません。設定変更は `保存` をクリックしたときだけ反映され、`キャンセル` すると破棄されます。

### スクリーンショット

1. `一般` タブで撮影ショートカットを登録します（既定は未設定）。
2. ショートカットを押し、ドラッグで範囲を選びます。`Esc` または右クリックで取り消せます。
3. 撮影した画像は表示中のフォルダ（`スクリーンショット` タブで変更可能）へ保存され、既定ではクリップボードへのコピーと注釈エディタで開くまでを続けて行います。

撮影には macOS の画面収録の許可が必要です。`スクリーンショット` タブの `許可…` からシステム設定を開いて許可し、表示される `終了して再度開く` で FloatPeek を再起動してください。設定画面を開いたままでも再起動できます。配布版は ad-hoc 署名のため、アップデート後に許可をやり直す必要がある場合があります。

### 画像注釈エディタ

スクリーンショットを Slack や AI ツールへ渡す前に、一部を強調するための簡易エディタです。

<p align="center">
  <img src="docs/images/editor-ja.png" alt="注釈エディタでグラフの棒を赤い四角と吹き出しで強調し、別の棒を青い矢印とテキストで指した画面" width="560">
</p>

開き方:

- 一覧で画像を選んで `E`、または右クリックメニューの `画像を編集`
- 画像のダブルクリック（`一般` タブで `FloatPeek で編集` を選んだ場合）
- 範囲指定スクリーンショットの直後（既定）

| ツール | キー |
| --- | --- |
| 選択・移動 | `V` |
| 四角 | `R` |
| 塗りつぶし（隠したい部分に） | `F` |
| 矢印 | `A` |
| テキスト | `T` |
| 吹き出し（指したい場所から本体の位置へドラッグ） | `B` |
| 番号 | `N` |

色は `1`〜`5`（赤・黄・青・緑・黒）で切り替えます。選択中の注釈は `Delete` で削除、`⌘Z` / `⇧⌘Z` で取り消し・やり直しができます。

| 操作 | 結果 |
| --- | --- |
| `⌘C` | 注釈入り画像をクリップボードへコピー |
| `⌘↩` | コピーしてエディタを閉じる |
| `⌘S` | 元画像と同じフォルダへ `元名-edited.png` として保存。下部の `PNG` / `JPEG` で形式を選べ、JPEG は `元名-edited.jpg` になります。元の画像は上書きしません |

撮影直後に開いた画像だけは、`⌘S` で撮影したファイルそのものを上書き保存します。コピーも保存もしていない注釈があるときは、`Esc` を2回押すと破棄して閉じます。

上部の QR コードボタンを押すと、画像に写った QR コードを読み取り、ダイアログに文字列を表示します。`⌘C` で全文（範囲を選んでいればその部分）をコピーし、`Esc` で閉じます。自動ではクリップボードへコピーしません。

### ファイルの選択と操作

| 操作 | 結果 |
| --- | --- |
| クリック | クリックしたファイルだけを選択 |
| `⌘` + クリック | ファイルの選択状態を追加・解除 |
| `Shift` + クリック | 基準位置からクリック位置まで範囲選択 |
| ダブルクリック | 画像は設定に応じてプレビューで開くか FloatPeek で編集、それ以外は既定アプリで開く |
| 右クリック | 操作メニューを表示 |
| ドラッグ | Finder や対応アプリへファイルをコピー |

右クリックメニューから、開く、Quick Look、画像を編集、コピー、ファイルパスのコピー、Finder に表示、ゴミ箱へ移動を実行できます。選択済みファイルを操作すると複数ファイルが対象になり、未選択ファイルを右クリックするとそのファイルだけが対象になります。

`ゴミ箱へ移動` は確認画面を表示せず実行されます。ファイルは完全削除されず、macOS のゴミ箱へ移動します。

### キーボード操作

| 操作 | キー |
| --- | --- |
| FloatPeek の表示・非表示 | `⌘⇧1`（変更可能） |
| 範囲指定スクリーンショット | 設定したショートカット（既定は未設定） |
| 設定を開く | `⌘,` |
| 次のフォルダへ切り替え | `Control` + `Tab` |
| 前のフォルダへ切り替え | `Control` + `Shift` + `Tab` |
| 選択を移動 | 矢印キー |
| 選択範囲を拡張・縮小 | `Shift` + 矢印キー |
| Quick Look の表示・非表示 | `Space` |
| 選択中ファイルの名前を変更 | `Return` / テンキー `Enter` |
| 選択中の画像を注釈エディタで開く | `E` |
| 表示中の全ファイルを選択 | `Control` + `A` / `⌘A` |
| 選択中ファイルをコピー | `⌘C` |
| 選択中ファイルをゴミ箱へ移動 | `Delete`（Backspace） / `Forward Delete`（どちらも `⌘` 併用可） |
| ウィンドウを非表示 | `Escape` |

### 現在の制限

- サブフォルダ内のファイルは表示しません。
- ファイル検索、通常のフォルダへの移動、注釈以外の画像編集（切り抜き、リサイズなど）には対応していません。
- App Sandbox と App Store 配布には対応していません。
- Intel Macには対応していません。Intel Mac向けの最終版はv1.3.0です。
- macOS のフルスクリーン、Mission Control、複数 Spaces で常に最前面になることは保証しません。

## English

Do you open Finder every time you want to post a screenshot in a chat?

FloatPeek is a macOS file browser that keeps folders containing screenshots and other files within easy reach in a small floating window. During normal desktop work, keep it above other apps and press `⌘⇧1`—a shortcut familiar to macOS screenshot users—to show or hide it. When you find the image you need, drag it straight into your chat app.

You can also capture and annotate without leaving FloatPeek. Select an area with a shortcut, highlight what matters with red rectangles, arrows, text, or callouts, then press `⌘↩` to copy it and paste it straight into Slack or an AI tool—in fewer steps than opening Preview and its markup tools.

FloatPeek also displays PDF thumbnails and file icons for common documents.

<p align="center">
  <img src="docs/images/floatpeek-en.png" alt="FloatPeek window showing a list of screenshot thumbnails" width="308">
</p>

### Who FloatPeek is for

- People who frequently share screenshots or images in chat apps
- People who want a compact view of a specific folder without opening a full Finder window
- People who want to keep an image folder above other apps during normal desktop work
- People who want quick access with a shortcut similar to macOS screenshot shortcuts
- People who want to highlight part of a screenshot before quickly sharing it in a chat or with an AI tool

### Features

- Browse files in a small floating window
- Show or hide the window with `⌘⇧1` (customizable)
- Register, reorder, and switch between multiple folders
- Display thumbnails for images and PDFs and file icons for common documents
- Choose which file extensions to display
- Sort by file name, date modified, or date added
- Single, multiple, and range selection
- Quick Look previews
- Open files with their default apps (double-clicking an image can open it in Preview or the FloatPeek editor)
- Copy files or file paths
- Reveal files in Finder or move them to Trash
- Drag files into other apps
- Monitor the visible folder and reload automatically
- Area screenshots with a shortcut, saved to the visible folder (copied to the clipboard and opened in the editor by default)
- Image annotation editor: rectangles, filled rectangles, arrows, text, callouts, and numbers; `⌘↩` copies and closes, `⌘S` saves a copy as PNG or JPEG, and QR codes in the image can be read
- English and Japanese interfaces
- Restore the saved window position and size
- Check for updates weekly by default (daily or monthly in Settings) and install only after approval

### Requirements

- Apple Silicon (M1 or later)
- macOS 14 Sonoma or later
- Thumbnail formats: `jpg`, `jpeg`, `png`, `gif`, `heic`, `webp`, `tif`, `tiff`, `bmp`, `svg`, `pdf`
- File-icon formats: `txt`, `md`, `csv`, `rtf`, `doc`, `docx`, `xls`, `xlsx`, `ppt`, `pptx`

FloatPeek displays files directly inside the selected folder. Hidden files and files in subfolders are not included.

Version 2.0.0 and later do not support Intel Macs. Version 1.3.0 is the final Intel-compatible release.

### Installation

Install FloatPeek with Homebrew or download it from GitHub Releases.

#### Homebrew

```sh
brew install --cask 2zk/tap/floatpeek
```

To upgrade or uninstall:

```sh
brew upgrade --cask floatpeek
brew uninstall --cask floatpeek
```

#### Manual installation from GitHub

1. Download `FloatPeek-X.Y.Z.dmg` from the [latest GitHub Release](https://github.com/2zk/FloatPeek/releases/latest).
2. Open the DMG and drag `FloatPeek.app` to `Applications`.
3. Eject the DMG and launch FloatPeek from the Applications folder.

After a manual installation, you can still check for updates from FloatPeek's Settings window. A SHA-256 checksum is published alongside the DMG in the same release.

Moving from v1.x to v2.0.0 requires one manual `brew upgrade` or reinstall from GitHub Releases. Starting with v2.0.0, FloatPeek checks for updates weekly by default (daily, weekly, or monthly in Settings) and installs only after approval. You can also check manually from the Settings window.

### First launch

The distributed app is ad-hoc signed and is not notarized by Apple. If macOS blocks the first launch, only override the warning after checking the source and distribution origin and deciding that you trust FloatPeek.

1. Try to open `FloatPeek.app` once and close the warning.
2. Open `System Settings` and select `Privacy & Security`.
3. Scroll to `Security`.
4. Click `Open Anyway` for FloatPeek.
5. Click `Open` in the confirmation dialog.

Once allowed, the app opens normally on subsequent launches. Starting with v2.0.0, update archives and update metadata are signed with Sparkle EdDSA and verified before installation.

### Getting started

1. Launch FloatPeek.
2. Open `Settings…` from the menu bar, or press `⌘,`.
3. In the `Display` tab, click `Add Folder`.
4. Enter a folder name and choose its directory with `Choose Folder…`.
5. Optionally change the display, language, and global shortcut settings.
6. Click `Save`.
7. Use the global shortcut to show or hide FloatPeek.

The default global shortcut is `⌘⇧1`.

### Settings

The Settings window provides:

Settings are grouped into tabs at the top (General, Display, Screenshot, Updates); switch with `⌘1`–`⌘4`, or `Control + Tab` (add `Shift` to go back).

- General: language (System Default, English, or Japanese), the show/hide shortcut, the capture shortcut, optional auto-hide a set number of seconds (1–600) after FloatPeek loses focus, and what double-clicking an image does (open in Preview or edit in FloatPeek)
- Display: image and PDF scaling with the window width; displayed file extensions; the Quick Look background color; and folder creation, removal, naming, reordering, and the folder shown in the list
- Screenshot: Screen Recording permission, save folder, file format (PNG or JPEG), file name format, and what happens after capture (copy to clipboard, open in editor)
- Updates: automatic checks, check frequency, and Check Now

To record a shortcut, click the field (or focus it and press `Space`), then press the keys. Shortcuts need `⌘`, `⌃`, or `⌥`. Press `Esc` while recording to cancel.

Image and PDF extensions are selected initially; common document extensions are off. Changes take effect only after clicking `Save`; clicking `Cancel` discards them.

### Screenshots

1. Set a capture shortcut in the `General` tab (none is set by default).
2. Press the shortcut and drag to select an area. Press `Esc` or right-click to cancel.
3. The image is saved to the visible folder (you can change this in the `Screenshot` tab). By default, it is also copied to the clipboard and opened in the annotation editor.

Capturing requires macOS Screen Recording permission. Click `Allow…` in the `Screenshot` tab to open System Settings, allow FloatPeek, and then click `Quit & Reopen` to restart it. This works even while the Settings window is open. Because the distributed app is ad-hoc signed, you may need to allow it again after an update.

### Image annotation editor

A quick editor for highlighting parts of a screenshot before sharing it in Slack or with AI tools.

<p align="center">
  <img src="docs/images/editor-en.png" alt="Annotation editor highlighting one chart bar with a red rectangle and callout, and pointing at another with a blue arrow and text" width="560">
</p>

Ways to open it:

- Select an image and press `E`, or choose `Edit Image` from the context menu
- Double-click an image (when `Edit in FloatPeek` is selected in the `General` tab)
- Right after an area screenshot (default)

| Tool | Key |
| --- | --- |
| Select and move | `V` |
| Rectangle | `R` |
| Filled rectangle (to hide something) | `F` |
| Arrow | `A` |
| Text | `T` |
| Callout (drag from the point to the bubble position) | `B` |
| Number | `N` |

Switch colors with `1`–`5` (red, yellow, blue, green, black). Press `Delete` to remove the selected annotation, and `⌘Z` / `⇧⌘Z` to undo or redo.

| Action | Result |
| --- | --- |
| `⌘C` | Copy the annotated image to the clipboard |
| `⌘↩` | Copy and close the editor |
| `⌘S` | Save `name-edited.png` next to the original. Choose `PNG` or `JPEG` at the bottom; JPEG saves `name-edited.jpg`. The original image is never overwritten |

Only an image opened right after a capture is overwritten in place by `⌘S`. If there are annotations you have not copied or saved, press `Esc` twice to discard them and close.

Click the QR code button in the toolbar to read QR codes in the image and show their text in a dialog. Press `⌘C` to copy all of it (or just the selected part), and `Esc` to close. Nothing is copied to the clipboard automatically.

### File selection and actions

| Action | Result |
| --- | --- |
| Click | Select only the clicked file |
| Command-click | Add or remove one file from the selection |
| Shift-click | Select a range from the anchor to the clicked file |
| Double-click | Images open in Preview or the FloatPeek editor, depending on the setting; other files open with the default app |
| Right-click | Show the action menu |
| Drag | Copy files to Finder or another compatible app |

The context menu can open or preview files, edit an image, copy files or paths, reveal files in Finder, and move files to Trash. Actions on a selected file apply to the current selection; right-clicking an unselected file targets only that file.

`Move to Trash` runs without a confirmation dialog. Files are moved to the macOS Trash and are not permanently deleted.

### Keyboard controls

| Action | Key |
| --- | --- |
| Show or hide FloatPeek | `⌘⇧1` (customizable) |
| Capture an area screenshot | Your capture shortcut (not set by default) |
| Open Settings | `⌘,` |
| Select the next folder | `Control` + `Tab` |
| Select the previous folder | `Control` + `Shift` + `Tab` |
| Move the selection | Arrow keys |
| Extend or contract the selection range | `Shift` + Arrow keys |
| Show or hide Quick Look | `Space` |
| Rename the selected file | `Return` / numeric keypad `Enter` |
| Open the selected image in the annotation editor | `E` |
| Select all displayed files | `Control` + `A` / `⌘A` |
| Copy selected files | `⌘C` |
| Move selected files to Trash | `Delete` (Backspace) / `Forward Delete`, with or without `⌘` |
| Hide the window | `Escape` |

### Current limitations

- Files in subfolders are not displayed.
- Search, regular file moves, and image editing beyond annotations (cropping, resizing, and so on) are not supported.
- App Sandbox and App Store distribution are not supported.
- Intel Macs are not supported. Version 1.3.0 is the final Intel-compatible release.
- Always-on-top behavior is not guaranteed across macOS full-screen apps, Mission Control, or multiple Spaces.
