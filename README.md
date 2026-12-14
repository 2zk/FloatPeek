# FloatPeek

**スクリーンショットをいつも手元に。 / Keep your screenshots within reach.**

[日本語](#日本語) | [English](#english)

## 日本語

フォルダの中身を、小さなウィンドウでいつも見えるところに置いておける Mac アプリです。

- `⌘⇧1` で表示・非表示
- 画像はそのままチャットへドラッグ
- 撮影して、枠や矢印を書き込み、`⌘↩` でコピー

<p align="center">
  <img src="docs/images/floatpeek-ja.png" alt="FloatPeek のウィンドウにスクリーンショットのサムネイルを一覧表示した画面" width="308">
</p>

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

配布版は自己署名の証明書で署名されており、Appleの公証を受けていません。macOSに起動をブロックされた場合は、ソースと配布元を確認し、FloatPeekを信頼できる場合に限り次の操作を行ってください。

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

撮影には macOS の画面収録の許可が必要です。`スクリーンショット` タブの `許可…` からシステム設定を開いて許可し、表示される `終了して再度開く` で FloatPeek を再起動してください。設定画面を開いたままでも再起動できます。以前の ad-hoc 署名版から自己署名版へ更新したときだけ、許可をやり直す必要があります。システム設定でオンになっていても撮影できない場合は、`tccutil reset ScreenCapture com.floatpeek.FloatPeek` を実行してから、もう一度許可してください。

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

色は `1`〜`5`（赤・黄・青・緑・黒）で切り替えます。選択中の注釈は `Delete` で削除、`⌘Z` / `⇧⌘Z` で取り消し・やり直しができます。上部の回転ボタンか `⌘L` / `⌘R` で、画像を注釈ごと左右に 90 度ずつ回せます。

| 操作 | 結果 |
| --- | --- |
| `⌘C` | 注釈入り画像をクリップボードへコピー |
| `⌘↩` | コピーしてエディタを閉じる |
| `⌘S` | 元画像と同じフォルダへ `元名-edited.png` として保存。下部の `PNG` / `JPEG` で形式を選べ、JPEG は `元名-edited.jpg` になります。元の画像は上書きしません |

撮影直後に開いた画像だけは、`⌘S` で撮影したファイルそのものを上書き保存します。コピーも保存もしていない注釈があるときは、`Esc` を2回押すと破棄して閉じます。画像ごとに別のウィンドウで開くので、複数の画像を並べて編集できます。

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

FloatPeek keeps a folder's contents in a small window that stays within reach on your Mac.

- Show or hide it with `⌘⇧1`
- Drag images straight into your chat app
- Capture an area, mark it up, and copy it with `⌘↩`

<p align="center">
  <img src="docs/images/floatpeek-en.png" alt="FloatPeek window showing a list of screenshot thumbnails" width="308">
</p>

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

The distributed app is signed with a self-signed certificate and is not notarized by Apple. If macOS blocks the first launch, only override the warning after checking the source and distribution origin and deciding that you trust FloatPeek.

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

Capturing requires macOS Screen Recording permission. Click `Allow…` in the `Screenshot` tab to open System Settings, allow FloatPeek, and then click `Quit & Reopen` to restart it. This works even while the Settings window is open. You only need to allow it again once, when updating from an older ad-hoc signed version to the self-signed version. If capturing fails even though FloatPeek is enabled in System Settings, run `tccutil reset ScreenCapture com.floatpeek.FloatPeek` and allow it again.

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

Switch colors with `1`–`5` (red, yellow, blue, green, black). Press `Delete` to remove the selected annotation, and `⌘Z` / `⇧⌘Z` to undo or redo. Use the rotate buttons in the toolbar or `⌘L` / `⌘R` to rotate the image, annotations included, 90° left or right.

| Action | Result |
| --- | --- |
| `⌘C` | Copy the annotated image to the clipboard |
| `⌘↩` | Copy and close the editor |
| `⌘S` | Save `name-edited.png` next to the original. Choose `PNG` or `JPEG` at the bottom; JPEG saves `name-edited.jpg`. The original image is never overwritten |

Only an image opened right after a capture is overwritten in place by `⌘S`. If there are annotations you have not copied or saved, press `Esc` twice to discard them and close. Each image opens in its own window, so you can edit several images side by side.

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
