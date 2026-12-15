# FloatPeek 開発仕様書

本書は FloatPeek の実装、保守、テスト、配布に関する開発者向け仕様をまとめた基準文書である。利用者向けの導入方法と操作方法は [README.md](README.md) を参照する。

# 1. プロダクト定義

## 1.1 概要

FloatPeek は、登録したフォルダ内の対応ファイルを小さなフローティングウィンドウで表示する macOS アプリである。グローバルショートカットで素早く表示・非表示を切り替え、画像、PDF、一般文書の確認、プレビュー、コピー、外部アプリへの受け渡しを行う。

あわせて、範囲指定スクリーンショットと画像注釈エディタを備える。撮影した画像の一部を四角・矢印・テキスト・吹き出しなどで強調し、コピーしてチャットや AI ツールへ貼り付けるまでを、Mac 標準の「プレビュー」より少ない手数で行えるようにする。

Finder の代替ではなく、スクリーンショットなど頻繁に参照するファイルへ素早くアクセスし、手早く共有するための専用ツールとして実装する。

## 1.2 設計目標

- グローバルショートカットから即座に表示できる
- 複数のフォルダを少ない操作で切り替えられる
- 数百件程度のファイルを UI をブロックせず表示できる
- キーボードだけでも選択、プレビュー、コピー、整理を行える
- 撮影から注釈、コピーまでを少ない操作で終えられる
- ウィンドウの位置とサイズを維持できる
- macOS 標準 API を優先し、外部依存を増やさない

## 1.3 現行スコープ

実装済みの主要機能:

- 複数フォルダの登録、並び替え、選択、永続化
- 画像・PDF のサムネイルと一般文書のファイルアイコン一覧
- 表示対象拡張子の選択と永続化
- ファイル名、追加日、変更日によるソート
- 単一選択、トグル選択、範囲選択
- 既定アプリで開く（画像のダブルクリックはプレビューか注釈エディタを選択）、名前変更、Quick Look、コピー、パスコピー、Finder 表示
- ゴミ箱への移動
- 外部アプリへの単一・複数ファイルのドラッグ
- 表示中フォルダの変更監視と自動再読み込み
- グローバルショートカット
- フローティングウィンドウとフレーム復元
- 英語・日本語表示
- 範囲指定スクリーンショット
- 画像注釈エディタ（四角・塗りつぶし・矢印・テキスト・吹き出し・番号。PNG / JPEG で別名保存）
- クリップボード履歴（PoC。dev ブランチ。3.18 参照）

現行スコープ外:

- サブフォルダの再帰表示
- ファイル検索、通常の移動、タグ管理
- 注釈以外の画像編集（切り抜き、リサイズ、レイヤー、ぼかしなど）
- メニューバー常駐、ログイン時自動起動
- iCloud 同期
- App Sandbox、Security-Scoped Bookmark
- App Store 配布

# 2. 対象環境と技術

| 項目 | 内容 |
| --- | --- |
| OS | macOS 14.0 以降 |
| 言語 | Swift |
| UI | SwiftUI + AppKit |
| サムネイル | Quick Look Thumbnailing |
| プレビュー | Quick Look |
| ショートカット | Carbon Hot Key API |
| フォルダ監視 | FSEvents + DispatchSource |
| 永続化 | UserDefaults |
| ビルド | Xcode / xcodebuild |
| Bundle ID | `com.floatpeek.FloatPeek`（Debug 構成は `com.floatpeek.FloatPeek.debug`） |
| Swift Concurrency | `SWIFT_STRICT_CONCURRENCY = complete` |
| 外部依存 | なし |

Debug 構成のバンドルID を分けるのは、テストや開発で作られるビルドを macOS が配布版と取り違え、システム設定からの再起動で開発用ビルドが起動したり、画面収録の許可や設定が混ざったりしないようにするため。

アプリは Dock に表示する通常アプリとして動作する。App Sandbox は無効前提で、ユーザーが選択したフォルダパスを直接保存する。

# 3. 機能仕様

## 3.1 起動と終了

起動時に次の処理を行う。

1. 言語、フォルダ一覧、選択中フォルダ、表示設定、ショートカット、ウィンドウフレームを読み込む。
2. 保存済みフォルダがあれば対象ファイルを非同期で読み込む。
3. 保存済みグローバルショートカットを Carbon API へ登録する。
4. ウィンドウ表示中は選択中フォルダの監視を開始する。

最後のウィンドウを閉じてもアプリは終了しない。クローズ操作と `Escape` はウィンドウを非表示にし、グローバルショートカットから再表示できる状態を維持する。

システム設定の「終了して再度開く」など外部から終了を求められたときは、設定画面などのシートを閉じてから終了する（AppKit はシートを開いたウィンドウがあると終了を断るため）。保存していない設定の変更は破棄する。送り元が Dock（Dock の「終了」、`Command+Tab` 中の `Q`）のときだけは、先に注釈エディタの未コピーの注釈を確かめ（3.17 参照）、キャンセルされたら終了しない。ダイアログの表示中に Dock から終了を求められたときも終了しない。

アプリを非表示にした場合は Quick Look を閉じ、フォルダ監視を停止する。

ウィンドウを隠した状態で Dock アイコンをクリックした場合は、グローバルショートカットと同じ手順でウィンドウを再表示する。

## 3.2 フォルダ管理

利用者向け UI では内部の `Tab` という名称を表示せず、`Folder` / `フォルダ` と表記する。型名と保存キーは互換性のため `FolderTab` / `folderTabs` を維持する。

各 `FolderTab` は次の情報を持つ。

- 永続的な UUID
- 表示名
- 対象フォルダの絶対パス

設定画面で次の操作を行える。

- フォルダの追加・削除
- 表示名の編集
- `NSOpenPanel` による対象ディレクトリの選択
- ドラッグハンドルによる表示順変更
- 起動中に表示するフォルダの選択

フォルダ選択パネルの条件:

```swift
panel.canChooseDirectories = true
panel.canChooseFiles = false
panel.allowsMultipleSelection = false
```

保存済みフォルダがない初回起動時は、対象パスを持たないフォルダ項目を1件作る。利用者がすべて削除した状態は許容する。

設定画面の編集内容は下書きとして保持する。`Save` 成功時だけ実設定へ反映し、`Cancel` では破棄する。

旧キー `selectedFolderPath` が存在し、現行のフォルダ配列がない場合は、そのパスを持つ先頭フォルダへ移行する。

## 3.3 対象ファイルと拡張子

対象フォルダ直下の通常ファイルだけを表示する。次の項目は除外する。

- 隠しファイル
- ディレクトリ
- サブフォルダ内のファイル
- 選択されていない拡張子のファイル

対応拡張子:

```text
サムネイル: jpg jpeg png gif heic webp tif tiff bmp svg pdf
ファイルアイコン: txt md csv rtf doc docx xls xlsx ppt pptx
```

拡張子の大文字小文字は区別しない。

設定画面では各拡張子をチェックボックスで選択する。初期値はサムネイル対象を選択、ファイルアイコン対象を非選択とする。空の選択も有効な設定として保存し、対象ファイルなしの状態を表示する。

拡張子設定の移行バージョンが未保存の場合、既存の選択状態へ `webp`、`tif`、`tiff`、`bmp`、`svg` を一度だけ追加する。移行完了後は利用者が解除した拡張子を再追加しない。

保存成功時に新しい拡張子集合を次の両方へ反映する。

- `FileItemLoader` の列挙条件
- `FolderMonitor` の監視条件

反映後は現在のフォルダを再読み込みし、表示中であれば監視を再開する。

## 3.4 ソート

ヘッダーの `Sort` メニューで次の表示順を選択できる。

| 選択値 | 動作 |
| --- | --- |
| Date Added | 追加日時の降順。同値または取得不可の場合はファイル名昇順 |
| Date Modified | 変更日時の降順。同値または取得不可の場合はファイル名昇順 |
| File Name | `localizedStandardCompare` による昇順 |

既定値は `Date Added`。追加日時が取得できない場合は作成日時を代替値にする。ソート条件は起動中だけ保持し、UserDefaults には保存しない。

ソート変更時は再列挙せず、現在の一覧を並び替える。読み込み中にソートが変わった場合は、読込結果へ最新のソート条件を再適用する。

## 3.5 サムネイル一覧

一覧は `ScrollView` と `LazyVGrid` で構成する。各タイルには次を表示する。

- サムネイルまたはファイル種別アイコン
- ファイル名
- 選択状態のハイライト
- 読み込み中または生成失敗を示す状態

`Scale images and PDFs with window width` が有効な場合:

- 1列表示
- ウィンドウ幅に追従
- サムネイル領域は 4:3
- 元画像の縦横比は維持
- 生成要求サイズは 32pt 単位で切り上げ
- 一般文書は1列のまま、アイコンを64pt、表示領域を96ptに固定

無効な場合:

- 140pt 幅の固定列
- ウィンドウ幅に応じた複数列
- サムネイル要求サイズは 120 × 96pt

`ThumbnailProvider` は `QLThumbnailGenerator` を使用する。生成に失敗した場合は `NSImage(contentsOf:)` によるフォールバックを試み、それでも読み込めない場合は失敗表示とする。

一般文書はサムネイルを生成しない。拡張子から `UTType` を解決して `NSWorkspace` のシステムアイコンを表示し、解決できない場合は汎用書類アイコンを使用する。

キャッシュ仕様:

- `NSCache` によるメモリキャッシュ
- キーは標準化パス、変更日時、要求サイズ、画面スケール
- 件数上限 512
- コスト上限 64 MiB
- フォルダ変更時に全消去
- 永続キャッシュなし
- ファイル種別アイコンは拡張子をキーに別のメモリキャッシュへ保存

## 3.6 選択

クリック操作:

| 操作 | 選択モード |
| --- | --- |
| 通常クリック | 対象1件へ置換 |
| Command クリック | 対象の選択状態をトグル |
| Shift クリック | アンカーから対象まで範囲選択 |

クリック中のポインタ移動が4ポイント未満の場合はドラッグとして扱わず、クリックとして処理する。3回目以降の連続クリックでは何もしない。

キーボード操作:

- 矢印キーで主選択を移動する
- 上下移動量には現在のグリッド列数を使う
- `Shift` + 矢印キーでアンカーから移動先までを範囲選択する
- 範囲をアンカー方向へ戻すと選択を縮小する
- 一覧端を越える入力は無視する
- 未選択状態で矢印キーを押すと先頭を選択する

選択状態は URL を ID として保持する。再読み込みやソート後は存在しない ID を除外し、主選択とアンカーを整合させる。主選択の変更時は該当タイルを中央付近へスクロールする。

画面下部の表示:

| 状態 | 表示 |
| --- | --- |
| 未選択 | `None` / `なし` |
| 1件 | ファイル名 |
| 複数 | `N files` / `N個のファイル` |

## 3.7 ファイルを開く

コンテキストメニューの `Open` で macOS の既定アプリを開く。

```swift
NSWorkspace.shared.open(fileURL)
```

特定アプリを指定せず、利用者の既定アプリ設定を尊重する。

タイルのダブルクリックは、編集できる画像（`FileItem.isEditableImage`）かどうかで動作を変える。

| 対象 | 動作 |
|---|---|
| 編集できる画像 | General の `Double-Click on Images` に従い、プレビュー（`com.apple.Preview`）で開くか、FloatPeek の注釈エディタで開く。既定はプレビュー。プレビューが見つからなければ既定アプリで開く |
| それ以外（PDF、SVG、文書など） | 既定アプリで開く |

### 3.7.1 ファイル名を変更する

単一選択時に `Return` またはテンキー `Enter` を押すと、選択タイルのファイル名を編集する。拡張子を除く部分だけを全選択し、拡張子は変更対象にしない。複数選択時は編集を開始しない。

編集状態では `Return` で確定、`Escape` で取消、フォーカス移動で確定する。他のタイルをクリックした場合も入力欄からフォーカスを外して確定する。編集中のキー入力は一覧操作として処理しない。変更後は選択状態を新しい URL へ引き継ぎ、現在の並び順を再適用する。変更の完了までに利用者が選び直した選択は上書きしない。

## 3.8 Quick Look

`Space` またはコンテキストメニューの `Quick Look` で主選択ファイルを表示する。

使用 API:

- `QLPreviewPanel`
- `QLPreviewPanelDataSource`
- `QLPreviewPanelDelegate`

Quick Look 表示中に主選択が変わった場合はプレビュー対象を更新する。ウィンドウまたはアプリを非表示にした場合、対象がなくなった場合は閉じる。
スクリーンショット内のウィンドウと混同しないよう、タイトルバーを常に表示し、項目タイトルを `FloatPeek Quick Look — ファイル名` とする。
さらに、Quick Look ウィンドウ自身へ背景色を設定し、透明なタイトルバーを通して表示する。背景色はmacOS標準のウィンドウ形状でクリップされ、外周へはみ出さない。

設定画面では背景色だけを変更できる。色は不透明なsRGBとし、初期値はオレンジ（`#FF9500`）とする。変更は `Save` 成功時に保存し、表示中のQuick Lookにも反映する。

## 3.9 コピーと Finder 表示

`FileActionManager` は次の操作を提供する。

| 操作 | 実装 |
| --- | --- |
| ファイルをコピー | `NSPasteboard` へ `NSURL` を書き込む |
| パスをコピー | 改行区切りの絶対パスを文字列として書き込む |
| Finder に表示 | `NSWorkspace.shared.activateFileViewerSelecting` |

`Command+C` は選択中の全ファイルをコピーする。

コンテキストメニューの対象規則:

- 選択済みタイルから実行: 選択中の全ファイル
- 未選択タイルから実行: 右クリックした1件だけ

## 3.10 ゴミ箱への移動

`Delete`（macOS の Backspace キー）、`Forward Delete`、`Command+Delete`、`Command+Forward Delete`、またはコンテキストメニューの `Move to Trash` で対象を macOS のゴミ箱へ移動する。

```swift
NSWorkspace.shared.recycle(fileURLs)
```

確認ダイアログは表示しない。完全削除は行わない。

処理中の重複要求は無視する。成功後は元の主選択位置を基準に次の未削除ファイルを選ぶ。末尾を削除した場合は直前のファイルを選び、残存ファイルがない場合は選択を解除する。

削除要求後に利用者が別の選択へ移動した場合は、その新しい選択を上書きしない。Quick Look 表示中は新しい主選択へ更新し、対象がなくなれば閉じる。

失敗時は一覧と選択を維持し、対象ファイル名または件数とシステムエラーを警告表示して再読み込みする。

## 3.11 ドラッグ＆ドロップ

`FileDragInteractionView` が SwiftUI と AppKit を橋渡しし、`NSDraggingSession` を開始する。

- 未選択タイルのドラッグ: その1件を選択し、1ファイルを渡す
- 選択済みタイルのドラッグ: 選択中の全ファイルを渡す
- Pasteboard writer: `NSURL`
- 許可する操作: `.copy`
- ドラッグ中の修飾キーは無視
- ポインタが押下位置から4ポイント以上動いた時点でドラッグを開始する

Finder、Slack などファイル URL のドロップを受け付ける外部アプリを対象とする。

## 3.12 フォルダ監視

ウィンドウ表示中だけ、選択中フォルダを `FolderMonitor` で監視する。

監視対象:

- 選択済み拡張子の通常ファイル
- 対象フォルダ直下
- 追加、削除、名前変更、上書き
- 監視ルート自体の削除、名前変更、失効

監視対象外:

- 隠しファイル
- サブフォルダとその配下
- 選択されていない拡張子

実装:

- FSEvents の file events
- `kFSEventStreamCreateFlagWatchRoot`
- `DispatchSourceFileSystemObject` によるルート変更の補完
- 専用シリアルキュー
- 既定 latency 0.1秒
- 変更通知の debounce 0.5秒

ウィンドウ非表示・最小化時に監視を停止する。再表示・最小化解除時は一覧を再読み込みして監視を再開する。フォルダ切替または拡張子変更時は旧監視を停止してから新条件で開始する。

監視の開始・停止は要求した順に1つずつ適用し、古い停止が新しい開始を追い越さないようにする。監視開始後は、読込から開始までの間の変更を取りこぼさないよう一覧を読み直す。FSEvents がイベントを取りこぼして監視フォルダの再走査を要求した場合も、変更として扱う。

監視開始に失敗してもアプリは継続する。その場合も、ウィンドウの再表示やフォルダの切り替えで一覧を読み直す。

## 3.13 グローバルショートカット

初期値:

```text
Command + Shift + 1
```

実装 API:

- `RegisterEventHotKey`
- `UnregisterEventHotKey`
- `InstallEventHandler`

初期値は `Command + Shift + 1`。

種類（`HotKeyAction`）:

| 種類 | 用途 | 初期値 |
| --- | --- | --- |
| `toggleWindow` | ウィンドウの表示・非表示 | 上記 |
| `captureScreenshot` | 範囲指定スクリーンショット | 未設定 |
| `cancelScreenshot` | 範囲選択中だけ登録する修飾キーなしの `Escape` | なし（内部用） |

記録可能なキーは英字、数字、Space、Return、Tab、Escape、F1〜F12。`Command`・`Control`・`Option` のいずれかを必要とする。`Shift` だけの組み合わせは、ほかのアプリで大文字が打てなくなるため記録しない。以前の版で保存した `Shift` だけの組み合わせは、読み込み時に無効とし、既定値（スクリーンショットは未設定）に戻す。

記録欄の操作:

- クリック、またはフォーカス中に `Space` で記録を始める。もう一度クリックすると記録をやめる
- 記録中は登録済みのグローバルショートカットを一時的に外し（`HotKeyManager.setSuspended`）、既存の組み合わせも記録できるようにする。記録の終了、設定画面を閉じる、保存のいずれでも元に戻す。記録中にほかのアプリが同じキーを取って戻せなかったときは、記録の終了時にその欄へ「有効に戻せなかった」と表示する
- 記録中の `Escape` は記録をやめる。`Delete` は未設定にできる欄（スクリーンショット）だけ消去する。`Tab` は記録をやめて次の欄へ移る。記録欄の外をクリックしたとき、ウィンドウが非アクティブになったときも記録をやめる
- 記録できない組み合わせはビープを鳴らし、記録を続ける。キーリピートは無視する
- VoiceOver ではボタンとして読み上げ、値（現在のショートカット、未設定、入力待ち）と操作の説明を伝える

設定保存時は、変更したショートカットだけを登録し直す。両方を変えた場合は入れ替えに対応するため、撮影側をいったん外してから表示切り替え、撮影の順に登録する。変更したショートカットの登録に失敗した場合は既存登録を復元し、下書き中の他設定も保存しない。変更していないショートカットの登録が失敗しても（起動時に登録できなかった場合など）保存は続ける。起動時の登録失敗は警告ダイアログを表示する。

設定画面の General タブにある `Reset to Default` は、表示／非表示のショートカットだけを初期値へ戻す。

## 3.14 ウィンドウ

初期値:

| 項目 | 値 |
| --- | --- |
| 幅 | 160pt |
| 高さ | 600pt |
| 最小幅 | 160pt |
| 最小高さ | 480pt |
| レベル | `.floating` |

設定:

```swift
window.tabbingMode = .disallowed
window.level = .floating
window.collectionBehavior.insert(.canJoinAllSpaces)
window.collectionBehavior.insert(.fullScreenAuxiliary)
window.isReleasedWhenClosed = false
```

初回表示位置は、マウスポインタのあるディスプレイの `visibleFrame` 左上とする。該当画面を取得できない場合はメイン画面、さらに取得できない場合は先頭の画面を使う。画面を1つも取得できない場合は位置を補正しない。

ウィンドウ移動、リサイズ、非表示、クローズ時に `NSStringFromRect` でフレームを保存する。復元時は現在のディスプレイ構成を確認し、表示領域外の位置と過大なサイズを `visibleFrame` 内へ補正する。

表示時は次の処理を行う。

1. ウィンドウ設定を再適用
2. 保存フレームまたは初期位置を適用
3. `makeKeyAndOrderFront`
4. `NSApp.activate(ignoringOtherApps: true)`
5. 一覧再読み込み
6. フォルダ監視開始

フルスクリーンアプリ、Mission Control、複数 Spaces をまたぐ完全な最前面動作は保証しない。

### 3.14.1 自動非表示

設定の `Automatically hide when inactive` が有効な場合、FloatPeek が非アクティブになってから（`NSApplication.didResignActiveNotification`）設定秒数後にウィンドウを非表示にする。秒数は 1〜600 秒、既定は 10 秒、オプション自体の既定は無効とする。

- 判定はキーウィンドウ単位ではなくアプリ単位で行う。Quick Look、設定シート、名前変更を操作している間はアプリがアクティブなのでタイマーは動かない
- アプリが再びアクティブになったとき、ウィンドウを表示・非表示・最小化・クローズしたとき、設定を無効にしたときはタイマーを取り消す
- 経過時点で Quick Look が表示されている、マウスポインタがウィンドウ上にある、またはマウスボタンが押されている場合は隠さず、1秒後に再判定する。Quick Look パネルは他アプリへ切り替えても残るため、プレビューを見ながら他アプリを操作している間は隠さない。一覧は `acceptsFirstMouse` により非アクティブのままドラッグできる
- 非表示処理は `WindowManager.hideWindow()` を使い、フレーム保存、Quick Look クローズ、監視停止を通常の非表示と共通にする
- タイマー制御は `AutoHideController` が担い、`WindowManager` がアプリのアクティブ状態の通知を転送する

### 3.14.2 設定画面を開いている間

設定画面（シート）を開いている間は、表示／非表示のショートカットを押してもウィンドウを隠さず、前面に出すだけにする。自動非表示も行わない（設定画面からシステム設定を開くとアプリが非アクティブになるため）。

## 3.15 表示言語

対応言語:

- System Default
- English
- Japanese

System Default では macOS の優先言語から英語または日本語を選び、対応外の言語では英語へフォールバックする。

`LocalizationManager` が言語別 bundle を明示的に読み込み、SwiftUI の locale とアプリ内文字列を更新する。選択値は即時に UserDefaults へ保存されるが、設定画面では `Save` 成功時に下書き値を `LocalizationManager` へ適用する。

## 3.16 範囲指定スクリーンショット

設定画面の General タブで撮影ショートカットを登録すると使える（既定は未設定）。

1. ショートカットを押した瞬間に、全ディスプレイを ScreenCaptureKit（`SCScreenshotManager`）で撮影する。FloatPeek 自身のウィンドウ（メインウィンドウ、エディタ、設定画面）は写さない
2. 撮影した静止画を各ディスプレイに全面表示し、ドラッグで範囲を選ばせる（`.screenSaver` レベルの非アクティブ化しない `NSPanel`）。カーソル位置に縦横の補助線、選択中は右下に画素数を表示する
3. 選択した範囲を切り抜いて保存する。選択はドラッグを始めたディスプレイの中に限る

キャンセル条件: `Escape`（選択中だけグローバルにも登録するため、選択画面がキー入力を受け取れないときも効く）、右クリック、3pt 未満のクリック、ディスプレイ構成の変更、Space の切り替え、ほかのアプリのアクティブ化、ディスプレイのスリープ。アクティブ化は、選択を始めたときに前面だったアプリと FloatPeek 自身のものでは取り消さない（`Command+Tab` の直後に始めると、切り替えの通知が遅れて届くことがあるため）。

保存:

- 保存先は、設定の保存先 → 一覧で表示中のフォルダ → 先頭のフォルダ → デスクトップの順に決める
- 形式は PNG（既定）または JPEG（画質 0.9、拡張子 `.jpg`）。どちらにも DPI（Retina なら 144）を書き込む
- ファイル名は書式で決める。既定は `Screenshot {date} {time}`。置き換え文字は `{date}`（yyyy-MM-dd）、`{time}`（HH.mm.ss）、`{seq}`（空いている最小の番号、3 桁ゼロ埋め）。同名があれば `{seq}` は次の番号、ない書式は「 2」「 3」を付ける。既存ファイルは上書きしない
- ファイル名に向かない文字は置き換え・削除し、200 バイトで切り詰める。空なら既定の書式に戻す

撮影後の動作（Screenshot タブの After Capture）:

| 設定 | 既定 | 動作 |
| --- | --- | --- |
| `Copy to clipboard when saving` | ON | 保存前に PNG と TIFF でクリップボードへコピーする。DPI も書くため、貼り付け先で Retina の画像が 2 倍の大きさにならない |
| `Open in editor after capture` | ON | 保存したファイルを画像注釈エディタで開く。エディタの保存は、このファイルを上書きする |

保存に成功すると撮影音を鳴らし、保存先が一覧のフォルダタブにあればそのタブへ切り替えて保存したファイルを選択し、スクロールして見せる。保存に失敗したときは、設定にかかわらずクリップボードへコピーしてアラートで知らせる。

画面収録の許可が必要。初回はシステムのダイアログだけを出し、2回目以降はシステム設定の画面収録を開くアラートを出す。設定画面の Screenshot タブにも許可の状態と `Allow…` を表示する。許可したあとシステム設定の「終了して再度開く」で再起動する（設定画面を開いたままでも終了できる。3.1 参照）。配布版は同じ自己署名証明書で署名し続けるため、アップデート後も許可は引き継がれる。ad-hoc 署名の旧版から更新したときだけ、許可をやり直す必要がある（10.3 参照）。

範囲選択中は表示切り替えのショートカットを無視する。

## 3.17 画像注釈エディタ

スクリーンショットを Slack や AI ツールへ渡す前に、一部を強調するための簡易エディタ。外部ライブラリを使わず CoreGraphics で描画する。

起動:

- 一覧で画像を1枚選んで `E`、または右クリックメニューの `Edit Image`
- 画像のダブルクリック（General の `Double-Click on Images` が `Edit in FloatPeek` のとき。3.7 参照）
- 範囲指定スクリーンショットの保存後（`Open in editor after capture` が ON のとき）
- 対象は png / jpg / jpeg / heic / gif / tif / tiff / bmp / webp。PDF と SVG は対象外

ウィンドウ:

- 画像ごとに別のウィンドウで開き、同時に複数を編集できる。最小サイズは 680 × 420pt。標準のタブにはまとめない
- 新しいウィンドウは画像の等倍に近い大きさにし、ほかのエディタがあれば最後に開いたウィンドウから右下へ 24pt ずらして置く（画面からはみ出すときと、ほかにないときは画面の中央）
- FloatPeek がアクティブな間は `.floating`、ほかのアプリへ移ると `.normal` にして、ほかのアプリの邪魔をしない
- 開いている画像をもう一度開くと、注釈を残したままそのウィンドウを前面に出す（最小化中は元に戻す）
- 撮影直後に開く画像が、開いているウィンドウと同じファイル（ファイル名の連番の再利用など）のときは、古いウィンドウを閉じて同じ位置に開き直す。古いウィンドウにコピーも保存もしていない注釈があれば「破棄して開く／キャンセル」を確かめる。キャンセルしたら古いウィンドウを残し、その保存を別名保存（`editedCopy`）に切り替えて、新しい撮影ファイルを上書きしないようにする。古いウィンドウは以後、同じ画像を開いたかの判定から外し、新しい撮影はもう一度開けば新しいウィンドウで開く。確認のあとで新しい撮影を読み込めなかったときも、古いウィンドウを同じく別名保存に切り替える 元のファイルが置き換わったり変わったりしたと分かったウィンドウは、タイトルに「（元のファイルは変更済み）」を付ける。

ツール:

| ツール | キー | 内容 |
| --- | --- | --- |
| 選択 | `V` | 注釈の選択・移動 |
| 四角 | `R` | 枠線の四角 |
| 塗りつぶし | `F` | 不透明の塗りつぶし四角（隠したい部分に使う）。色は線の色と別に持ち、既定は黒 |
| 矢印 | `A` | 根元から先端へ |
| テキスト | `T` | クリックした位置で入力 |
| 吹き出し | `B` | 指したい場所から本体の位置へドラッグ。クリックだけならしっぽなし |
| 番号 | `N` | クリックで 1, 2, 3… を置く。途中を消すと残りを振り直す |

- 色 `1`〜`5`（赤・黄・青・緑・黒）、線の太さは細・中・太。線の色と太さは保存し、次に開いたときの初期値にする。ツールは毎回四角から始める
- 選択中の注釈は `Delete` で削除する。`Command+Z` / `Command+Shift+Z` で取り消し・やり直し
- ツール・色・`Command` 付きのキーは、キー配列の刻印どおりの文字で判定する（ドイツ語配列や Dvorak でも刻印のキーで動く）。かな入力などで英数字が得られないときは、US 配列の位置で判定する
- 選択中の注釈には丸いハンドルが出て、四角・塗りつぶしは4隅、矢印は根元と先端、吹き出しはしっぽの先を動かせる
- テキストと吹き出しは Return で確定、入力中の `Esc` は入力の取り消し（新規なら消し、再編集なら元の文字に戻す）
- テキスト・吹き出し・番号は画像の外の余白をクリックしても作らない。画像の端からはみ出す分は内側へ寄せ、その位置を座標にも書き戻す
- 文字と線の太さは画像の DPI（144dpi ±1.5 なら 2 倍、それ以外は等倍）と大きさから決める

回転:

- 上部ツールバーの `Rotate Left` / `Rotate Right`、または `Command+L` / `Command+R` で画像を 90 度ずつ回す。コピー・保存する画像も回した向きになる
- 回転は開いたときの画像から作り直し、何度回しても画質を落とさない
- 注釈も画像と一緒に回す。四角・矢印は端点を回し、テキスト・吹き出し・番号は文字を横書きのまま、位置だけを回した先へ移す。画像の端からはみ出す分は内側へ寄せる
- 回転は注釈の変更と同じ取り消し履歴に入り、未コピーの変更として扱う。取り消し・やり直しで画像を回し直せなかったとき（巨大な画像など）は、状態も履歴も変えない。文字の入力中に回すと入力を確定する（空なら消す）。ドラッグ中は回さない
- 回したあとは QR コードを読み直す（並び順が変わるため）。読み取り中に回したときは、回す前の画像の結果を使わない

出力:

| 操作 | 動作 |
| --- | --- |
| `Command+C` / `Copy Image` | 注釈入り画像を PNG と TIFF でクリップボードへコピー |
| `Command+Return` / テンキー `Enter` / `Copy & Close` | コピーしてウィンドウを閉じる（日本語の変換中は変換の確定を優先） |
| `Command+S` / `Save Copy`（撮影直後は `Save`） | 保存モードに従って保存 |
| 下部バーの `PNG` / `JPEG` | 別名保存の形式（`editedCopy` のときだけ表示） |

保存モード（`ImageEditorSaveMode`）:

- `editedCopy`（一覧から開いたとき）: 元画像と同じフォルダへ `元名-edited.png`（重複時は `-edited-2` …）として保存する。下部バーの `PNG` / `JPEG` で形式を選べ、JPEG は `元名-edited.jpg`（画質 0.9。透明な部分は白で塗る）になる。選んだ形式は保存し、次に開いたときの初期値にする（既定は PNG）。同じ編集中の2回目以降は、その編集で作った同じ形式のファイルを上書きする。形式を変えて保存したときは、前のファイルを残して新しいファイルを作る。`-edited` の画像をもう一度編集しても `-edited-edited` にはしない
- `overwriteSource`（撮影直後に開いたとき）: png と jpg/jpeg は元ファイルを同じ形式で上書きする。形式の選択は出さない。それ以外の形式は `editedCopy` と同じ扱い。撮影時にクリップボードへコピーした元画像がまだ残っていれば、保存時にクリップボードも注釈入りへ差し替える（塗りつぶしで隠す前の画像を貼らないため）。同じ理由で、コピー（⌘C）か保存でその元画像を差し替えたときは、クリップボード履歴（3.18）から同じ画像（PNG の SHA-256 が一致するもの）を外す。同じ名前のファイルが編集中でも、撮影直後は必ず読み直す
- 上書きの前に、元ファイルが開いたときと同じファイルか（ファイルシステムの識別子と更新日時）を確かめる。名前の変更・ゴミ箱への移動・同じ名前の新しい撮影での置き換えなどで変わっていれば上書きせず、`editedCopy` に切り替えて別名で保存し、「元のファイルが変わっていたため、… として保存しました」と知らせる。上書きのたびに識別子を取り直す。同じ画像を開いたかの判定は、シンボリックリンクを解決したパスで比べる

コピー・保存のどちらも元画像の DPI を書き込む。元画像の色空間（RGB のとき。Display P3 など）と階調（16bit 以上なら 16bit）を保って描き、sRGB・8bit に丸めない（JPEG は形式の都合で 8bit）。保存に失敗したときは保存先とエラー内容をシートで表示する。

QR コード読み取り:

- 上部ツールバーの QR コードボタン（`Read QR Code`）を押したときだけ、注釈を重ねる前の元画像全体を Vision（`VNDetectBarcodesRequest`）で読み取る。読み取りはメインスレッド外で行い、ダイアログ（シート）内にスピナーを出す
- 見つからなければ、色を反転した画像で読み直す。それでもなく、短い辺が 600px 未満なら、2倍に拡大した画像とその反転画像で読み直す
- 結果はダイアログの読み取り専用テキスト欄に表示する。複数あれば、上から行ごとにまとめ（行の先頭の QR から高さの半分以内を同じ行とする）、行の中は左から右の順に、空行を挟んで並べる。文字列にできない QR は除き、同じ文字列は1つにまとめる。URL もリンクにせず、自動で開かない
- ダイアログ表示中の `Command+C`（編集メニューの `Copy` も同じ）は、選択範囲がなければ全文、あれば選択部分をプレーンテキストでコピーする。`⌘C` が効かなくならないよう、テキスト欄は Tab でフォーカスを手放さない。`Copy` ボタンは全文をコピーする。コピーしたら `Copied` を表示する
- 自動ではクリップボードへコピーしない
- `Esc` と `Close` はダイアログだけを閉じ、エディタと注釈は残す。ボタンを押すと「もう一度 Esc で破棄」の待ち状態を解除する
- 見つからないときは `No QR code found.`、読み取りに失敗したときは `Could not read the QR code.` を表示する
- 結果はエディタを開いている間だけ覚え、2回目は読み直さない（失敗したときは読み直す）

閉じる:

- コピーも保存もしていない注釈があるとき、`Esc`・`Command+W`・閉じるボタンの1回目は閉じず、「もう一度 Esc で破棄」を3秒表示する。2回目で閉じる。ほかの操作をすると待ち状態を解除する
- 注釈を選んでいるときの `Esc` は選択解除
- `Command+Q` などで終了するとき、コピーも保存もしていない注釈のあるエディタがあれば、そのウィンドウを前面に出して「破棄して終了／キャンセル」を確かめる。Dock からの終了も同じく確かめる。更新後の再起動と、システムからの終了要求（3.1 参照）では確かめずに終了する。確かめずに終了する目印は終了処理の最初に立て、終了が取りやめになったら下ろす

編集メニュー: `Undo`・`Redo`・`Copy`・`Delete` をエディタの操作として有効・無効を切り替える。

VoiceOver: ツールと色のボタンに名前と選択状態、回転・取り消し・やり直しに名前を付け、一時表示する案内を読み上げる。キャンバスは「注釈付きの画像」として読み上げる。

下部の案内文は、未選択・描画中・文字入力中・注釈選択中などの状態に合わせて切り替える。ウィンドウ幅が足りないときは案内文だけを省略し、形式の選択とボタンは縮めない。

## 3.18 クリップボード履歴（PoC）

Clipy のように、コピーしたテキストと画像を履歴に残し、文字の入力中にショートカットで呼び出して前面のアプリへ貼り付ける。dev ブランチで使い勝手と制約を確かめるための試作。

記録:

- `NSPasteboard.general.changeCount` を 0.5 秒ごとに確かめる（macOS に変更通知はない）。記録をオンにしている間はウィンドウの表示に関係なく動く
- 文字列があればテキスト、なければ PNG / TIFF を画像として記録する。両方が載るもの（表計算のセルなど）はテキストだけ
- 記録しないもの: `org.nspasteboard.ConcealedType` / `TransientType` / `AutoGeneratedType` を含む項目（パスワード管理アプリなど）、ファイル URL を含む項目（Finder でのファイルのコピー）、空白だけの文字列、1,000,000 文字を超える文字列、履歴から書き戻した内容
- 同じ内容（テキストは文字列、画像は PNG の SHA-256）をもう一度コピーしたときは、設定の「重複した履歴をコピーする」「古い履歴を削除して置き換える」に従う。両方オン（既定）なら古い方を消して先頭へ、前者だけオンなら別の項目として先頭に足す（画像のファイルも別にする）、前者がオフなら記録せず並びも変えない
- 上限を超えたら古いものから消す（既定はテキスト 100 件・画像 50 件）
- 自動削除: 「終了時に履歴を削除」はアプリの終了時（`applicationWillTerminate`）に履歴を消す。強制終了やクラッシュでは終了処理が動かないため、この設定がオンなら起動時にも前回の履歴を消す（次に起動するまではディスクに残る）。「履歴の定期削除」は起動中に選んだ間隔（15 分〜1 日）でテキストと画像の履歴をすべて消す。間隔はオン・オフか間隔を変えたときだけ数え直す。どちらも記録をオフにしている間も、残っている履歴に効く
- 画像は別スレッドで変換してから記録する。変換中に履歴を消したり記録を止めたりしたときは、その画像を記録しない。続けてコピーした画像は、変換の終わる順ではなくコピーした順に並べる
- 保存先は `~/Library/Application Support/FloatPeek/ClipboardHistory/`（Debug 構成は `FloatPeek Debug`）。`text.json`、`images.json`、`images/<UUID>.png`。読み込み時、ファイルのない画像と一覧にない画像ファイルは捨てる

ポップアップ:

- 既定のショートカットは `Command+Shift+2`（`Command+Shift+V` は多くのアプリの「スタイルなしで貼り付け」とぶつかるため避ける）。記録をオフにすると登録も外す
- FloatPeek をアクティブにしないパネル（`.nonactivatingPanel`）で、前面のアプリと入力欄のフォーカスを保ったままキー入力を受け取る。ほかをクリックしてキーウィンドウでなくなったら閉じる
- 位置はアクセシビリティ API で求めた文字カーソルの下。取れなければ入力欄の上端の1行ぶん、それも取れなければマウス位置。下に収まらなければ上へ出し、横は画面内に収める
- 「テキスト / 画像」のタブ。前回のタブを覚える。テキストは最大文字数で切ったプレビュー（2 行まで）、画像はサムネイルと画素数。各行に経過時間を出す
- 最上位には設定した件数（既定 10、0〜100）だけ並べ、残りは設定した件数（既定 10）ずつ「11 – 20」のようなフォルダにまとめる。フォルダは開くたびに閉じた状態に戻す
- 設定に応じて、番号（1 始まりか 0 始まり）、アイコン、カラーコード（`#RGB` / `#RRGGBB` / `#RRGGBBAA`、`#` 付きのみ）の色見本、テキストのツールチップ（最大文字数で切った全文）を出す。FloatPeek はアクティブにならないので、パネルは `allowsToolTipsWhenApplicationIsInactive` を有効にする
- 「先頭の項目を選択状態にする」がオンなら開いたときに先頭を選ぶ。オフなら何も選ばず、`↓` で先頭、`↑` で一番下の項目へ移る（「履歴を消去…」の行は飛ばし、`↑` と `Return` だけで全消去にならないようにする）
- マウスのホバーで選択を移すのは、マウスが実際に動いたときだけ。キー操作でスクロールして行がカーソルの下に来たときや、パネルがカーソルの下に開いたときは選択を変えない
- 表示中の `Command` 付きのキーは FloatPeek のメニューへ渡さない。`Command+W` と `Command+Delete` はパネルの操作として扱い、それ以外（`Command+Q`、`Command+,` など）はパネルを閉じるだけにする
- 一覧の見出しとツールチップは、長いテキストでも必要な長さまでしか読まない。カラーコードの判定も短いテキストだけで行う
- 「履歴を消去…」の行を一覧の最後に出せる（項目があるときだけ）。選ぶと、確認する設定ならパネルの中で確認を出し、テキストと画像の履歴をすべて消してパネルを閉じる
- 開くときと貼り付ける前に、0.5 秒ごとの確認を待たずにクリップボードの変化を取り込む（直前のコピーが一覧にない・書き戻しで取りこぼす、を防ぐ）
- 選択は行の ID で追う。表示中に記録が増えたり減ったりしても同じ項目を選び続け、その項目がなくなったときだけ位置を範囲内に収める（項目が残っていれば「履歴を消去…」の行には移さない）
- `Return`・数字・削除・閉じるのキーは、押し続けたときの 2 回目以降を無視する（長押しで「履歴を消去」の確認を素通りしないため）

| 入力 | 動作 |
| --- | --- |
| `↑` / `↓` | 選択を移動 |
| `→` | 閉じたフォルダを選んでいれば開く。それ以外は次のタブへ |
| `←` | 開いたフォルダかその中の項目を選んでいればフォルダを閉じる。それ以外は前のタブへ |
| `Tab` / `Shift+Tab` | タブを切り替え |
| `Return` / クリック | 項目なら貼り付け、フォルダなら開閉、「履歴を消去…」なら消去（確認中は `Return` で消去、`Esc` で取り消し） |
| `1`〜`9`（0 始まりなら `0`〜`9`） | その番号の項目を貼り付け。「数字キーで項目を選ぶ」がオフなら何もしない |
| `Command+Delete` / `Forward Delete` | 選んだ項目を履歴から削除 |
| `Esc` / `Command+W` | 閉じる |

貼り付け:

- 項目をクリップボードへ戻し（画像は PNG と TIFF）、並び順が「最終使用日」（既定）なら履歴の先頭へ移す。「コピーした日」なら並びを変えない
- 「選択後に自動でペースト」がオン（既定）なら、パネルを閉じてから 0.05 秒後に `CGEvent` で `Command+V` を送る（V は US 配列の位置のキーコード）。オフならクリップボードへ戻すだけで、アクセシビリティの許可も求めない。画像ファイルが消えているなどで戻せなかったときはビープ音で知らせ、ファイルのない項目は履歴から外す
- アクセシビリティが未許可なら、クリップボードへ戻すだけにしてシステムの許可ダイアログを出す

設定（Clipy の「一般」「メニュー」に当たる項目。保存ボタンで反映）:

- Clipboard タブ: 記録のオン・オフ、ショートカット、アクセシビリティの許可状態、動作（選択後に自動でペースト、履歴の並び順、重複した履歴の扱い）、件数（テキスト 1〜500、画像 1〜200）、自動削除（終了時、定期削除と間隔）、履歴の消去（確認あり、すぐ実行）
- History List タブ: 最上位に表示する件数（0〜100）、フォルダごとの件数（1〜100）、表示テキストの最大文字数（1〜200、既定 40）、アイコン、番号と 0 始まり、数字キー、先頭の項目の選択、「履歴を消去…」の行とその確認、ツールチップと最大文字数（1〜10,000、既定 200）、画像プレビューの有無と大きさ（幅 16〜280、高さ 16〜200、既定 100 × 64 px）、カラーコードのプレビュー
- 記録をオフにしている間は、動作と History List タブの項目を変更できない。自動削除は残っている履歴に効くため、オフの間も変更できる

PoC の範囲外: スニペット、検索、ピン留め、RTF / HTML の保持、アプリごとの除外、メインウィンドウでの履歴表示、US 以外の配列での `Command+V` のキー位置。Clipy の設定のうち、メニューバーアイコン、ログイン時起動（1 章で対象外）、診断の送信、スニペットに関する項目は扱わない。

# 4. UI 仕様

## 4.1 メイン画面

上から次の領域で構成する。

1. フォルダ一覧
2. ソートメニュー
3. サムネイルグリッドまたは状態表示
4. 選択中ファイル表示

フォルダ一覧:

- 縦スクロール
- 各行にフォルダアイコンと表示名
- 選択中の行をアクセントカラーで強調
- 最大高さ 160pt
- フォルダ操作ボタンは配置しない

フォルダ追加、削除、名称変更、対象選択、並び替えは設定画面に集約する。

## 4.2 状態表示

`FileBrowserViewModel.DisplayState`:

| 状態 | 表示 |
| --- | --- |
| `loading` | `Loading…` |
| `noFolderSelected` かつ項目なし | `No folders configured` / `Add a folder in Settings.` |
| `noFolderSelected` | `No folder selected` / `Choose the folder in Settings.` |
| `cannotAccessFolder` | `Cannot access folder` / `Choose another folder.` |
| `noFiles` | `No supported files found` / 設定またはフォルダ変更の案内 |
| `loaded` | サムネイルグリッド |

## 4.3 設定画面

メニューバーの `Settings…` または `Command+,` で表示する。サイズは 640 × 670pt（Display タブでフォルダを2つ登録してもスクロールせずに収まる高さ）。

画面は上から順に、タブバー、選択中タブの内容、Actions で構成する。

- タブバーはアイコンとラベルを並べ、選択中のタブを強調する。6 つのタブが 640pt に収まるよう、各タブの幅は 96pt とする。`Command+1`〜`Command+6`、`Control+Tab`（次）、`Control+Shift+Tab`（前。端では反対側へ回る）でも切り替えられる。`Control+Tab` は文字入力欄にフォーカスがあっても効くが、ショートカットの記録中は記録欄へ渡す。VoiceOver ではタブバーとして読み上げる
- 開くたびに General タブを表示する
- 各グループの見出しは headline、説明は caption でそろえる
- タブを切り替えても下書きは保持し、`Save` まで反映しない。切り替える前に入力中の欄を確定する
- 各タブは内容を縦スクロールできる。通常の文字サイズでは各タブはスクロールせずに収まる（Display はフォルダ2つまで）。Display はフォルダが増えるとタブ全体をスクロールし、フォルダ一覧だけを入れ子でスクロールさせない
- 内容の幅は 460pt までに抑えて中央に置く。Display はフォルダの行を並べるため 560pt までとする
- Actions はタブの下部へ固定する

タブ（表示順）:

| タブ | アイコン | 内容 |
|---|---|---|
| General（一般） | `gearshape` | Language、ショートカット、Window、画像のダブルクリック |
| Display（表示） | `photo.on.rectangle` | 画像表示、拡張子、Quick Look 背景色、フォルダ設定 |
| Screenshot（スクリーンショット） | `camera.viewfinder` | 画面収録の許可、保存先、ファイル形式、撮影後の動作 |
| Clipboard（クリップボード） | `list.clipboard` | クリップボード履歴の記録、ショートカット、アクセシビリティ、動作、件数、自動削除（3.18 参照） |
| History List（履歴の一覧） | `list.bullet.rectangle` | 履歴ポップアップの表示（フォルダ、番号、ツールチップ、プレビューなど。3.18 参照） |
| Updates（アップデート） | `arrow.triangle.2.circlepath` | アップデート、バージョン |

ViewModel はシートを開いたときに1回だけ作り、再描画で作り直さない。

ショートカット（表示／非表示、スクリーンショット）はまとめて General に置く。保存に失敗したショートカットがあれば General タブを開く。

General:

- `Language`
- `Show/Hide Shortcut`（記録欄と `Reset to Default`）
- `Screenshot Shortcut`（記録欄と `Clear`。未設定なら設定を促す説明）
- `Automatically hide when inactive`
- 非表示までの秒数（数値入力とステッパー、1〜600秒。無効時は操作不可）
- `Double-Click on Images`（`Open in Preview` / `Edit in FloatPeek` のラジオボタン。画像以外は既定アプリで開く旨の説明）

Display:

表示（先頭に置く）:

- `Scale images and PDFs with window width`
- 「画像・PDF」と「その他のファイル」に分けた4列の拡張子チェックボックス
- 各グループの全拡張子を一括で選択・解除する操作
- Quick Look の背景色

フォルダ（表示の下に置く）:

- 説明（選択したフォルダが一覧に表示される）と追加ボタン
- ドラッグハンドル
- 表示対象を示す選択ボタン
- 名前入力
- フォルダ選択
- 削除（VoiceOver ではフォルダ名を含めて読み上げる）
- パス表示

一覧はフォルダの変更を監視して自動で読み込み直すため、再読み込みの操作は置かない。

Screenshot:

- 撮影ショートカットは General で設定する旨の説明
- `Screen Recording`（許可の状態。未許可なら `Allow…` と再起動の注記。アプリがアクティブになるたびに状態を更新する）
- 保存先フォルダ（`Choose Folder…` と `Reset to Default`。未設定時は「表示中のフォルダ（なければデスクトップ）」と表示し、実際のパスはポインタを乗せると出る。設定したフォルダが見つからなければ警告を出す）
- ファイル形式
- `File Name Format`（`Reset to Default`、使える置換文字の説明、例）
- `After Capture`（`Copy to clipboard when saving`、`Open in editor after capture`）

Updates:

- `Automatically check for updates` と確認頻度
- `Check Now`
- 最終確認日時
- バージョン
- リポジトリへのリンク

Actions:

- `Cancel`（`Esc`。下書きを確認なしで破棄して閉じる）
- `Save`（default action）

ショートカットの記録欄にフォーカスがあっても、記録していなければ `Esc` と `Return` はそれぞれ `Cancel` と `Save` として働く。記録中の `Esc` は記録をやめるだけで、画面は閉じない。

ショートカットの検証または登録に失敗した場合は画面を閉じない。エラーのあるタブへ自動で切り替えてエラーメッセージを表示し、タブバーのそのタブにエラー印を付ける。表示／非表示のエラーは General、スクリーンショットのエラーは Screenshot に表示する。ショートカットを記録し直すか、`Reset to Default` または `Clear` を押すと、エラーメッセージと印を消す。表示／非表示のショートカットを変えたときは、スクリーンショット側の「同じショートカット」エラーも消す。

## 4.4 コンテキストメニュー

表示順:

1. Open
2. Quick Look
3. Edit Image（編集できる画像を1枚だけ選んでいるとき）
4. 区切り
5. Copy
6. Copy File Path
7. 区切り
8. Reveal in Finder
9. 区切り
10. Move to Trash

## 4.5 キーボード

| 入力 | 動作 |
| --- | --- |
| 設定済みグローバルショートカット | ウィンドウ表示・非表示 |
| 設定済み撮影ショートカット | 範囲指定スクリーンショット |
| `E` | 単一選択の画像を注釈エディタで開く |
| `Command+,` | 設定画面 |
| `Control+Tab` | 次のフォルダ（設定画面では次のタブ。4.3 参照） |
| `Control+Shift+Tab` | 前のフォルダ |
| `Space` | Quick Look 表示・非表示 |
| `Escape` | ウィンドウを非表示 |
| `Return` / テンキー `Enter` | 単一選択ファイルの名前を変更 |
| `Control+A` / `Command+A` | 表示中の全ファイルを選択 |
| `Command+C` | 選択中ファイルをコピー |
| `Delete`（Backspace） / `Forward Delete`（どちらも `Command` 併用可） | 選択中ファイルをゴミ箱へ移動 |
| 矢印キー | 主選択を移動 |
| `Shift` + 矢印キー | 範囲選択を拡張・縮小 |

ローカルキーイベントは `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` で処理する。設定などのモーダル画面表示中はメイン画面側のキー処理を行わない。

一覧操作として処理するのは、メインウィンドウまたは Quick Look パネルがキーウィンドウのときだけとする。ウィンドウを隠した直後のようにキーウィンドウがない状態、警告シート、更新ダイアログ、About パネルなど別ウィンドウへの入力は処理せず、そのまま渡す。

削除キーは修飾キーなし、または `Command` のみで、かつキーリピートではない場合だけ処理する。`Shift`、`Option`、`Control` を含む組み合わせは処理しない。フォルダ切替は表に記載した修飾キーの完全一致だけを処理する。

# 5. データモデルと永続化

## 5.1 FileItem

```swift
struct FileItem: Identifiable, Hashable {
    let url: URL
    let addedAt: Date?
    let modifiedAt: Date?
}
```

`id` は URL、`fileName` は `url.lastPathComponent` から算出する。再読み込みで ID を安定させるため UUID は生成しない。

## 5.2 FolderTab

```swift
struct FolderTab: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var folderPath: String
}
```

表示名の優先順位:

1. 空白を除いた設定名
2. フォルダの最終パス要素
3. `Untitled Folder` / `名称未設定のフォルダ`

## 5.3 FileSelection

保持状態:

- `focusedID`: 主選択
- `selectedIDs`: 選択集合
- `anchorID`: 範囲選択の基準

選択操作は `replace`、`toggle`、`range` の3モードとする。

## 5.4 KeyboardShortcut

```swift
struct KeyboardShortcut: Equatable {
    let keyCode: UInt32
    let carbonModifiers: UInt32
}
```

Carbon 用キーコードと修飾キーを保持し、表示名生成、`NSEvent` からの変換、妥当性検証、保存・読込を担当する。`NSEvent` からの変換は `Command`・`Control`・`Option` のいずれも含まない場合に `nil` を返す。

## 5.5 UserDefaults

| キー | 型 | 既定値・用途 |
| --- | --- | --- |
| `folderTabs` | JSON Data | 未保存時は空パスの項目1件 |
| `selectedFolderTabID` | UUID String | 有効な保存値、なければ先頭 |
| `selectedFolderPath` | String | 旧バージョンからの移行読込専用 |
| `displayedFileExtensions` | String Array | 未保存時は画像・PDF拡張子 |
| `displayedFileExtensionsMigrationVersion` | Int | 拡張子設定の移行状態 |
| `scaleImagesWithWindow` | Bool | `true` |
| `shortcutKeyCode` | Int | `1` キー |
| `shortcutModifiers` | Int | Command + Shift |
| `language` | String | `system` |
| `windowFrame` | Rect String | 未保存時は初期フレーム |
| `autoHideEnabled` | Bool | `false` |
| `autoHideDelaySeconds` | Int | `10`。読込・保存時に 1〜600 へ補正 |
| `screenshotShortcutKeyCode` | Int | 未保存時は撮影ショートカットなし |
| `screenshotShortcutModifiers` | Int | 同上 |
| `screenshotFolderPath` | String | 未保存時は表示中のフォルダ（なければデスクトップ） |
| `copyScreenshotToClipboard` | Bool | `true` |
| `openEditorAfterScreenshot` | Bool | `true` |
| `screenshotFileFormat` | String | `png` |
| `screenshotFileNameTemplate` | String | 未保存時は `Screenshot {date} {time}` |
| `screenCapturePermissionRequested` | Bool | 画面収録の許可をシステムに一度求めたか |
| `annotationColor` | Int | 注釈の線の色。未保存・不明な値は赤 |
| `annotationStrokeWidth` | Int | 注釈の線の太さ。未保存・不明な値は中 |
| `annotationSaveFormat` | String | 注釈エディタの別名保存の形式（`png` / `jpeg`）。未保存・不明な値は `png` |
| `imageDoubleClickAction` | String | 画像のダブルクリック時の動作（`openInPreview` / `editInFloatPeek`）。未保存・不明な値は `openInPreview` |
| `clipboardHistoryEnabled` | Bool | `true`。クリップボード履歴の記録とショートカット |
| `clipboardTextHistoryLimit` | Int | `100`。読込・保存時に 1〜500 へ補正 |
| `clipboardImageHistoryLimit` | Int | `50`。読込・保存時に 1〜200 へ補正 |
| `clipboardHistoryShortcutKeyCode` | Int | 未保存時は `2` キー |
| `clipboardHistoryShortcutModifiers` | Int | 未保存時は Command + Shift |
| `clipboardHistoryLastKind` | String | 履歴ポップアップで前回開いていたタブ（`text` / `image`）。未保存・不明な値は `text` |

`displayedFileExtensions` の空配列は未保存と区別し、「すべて非選択」として復元する。未知の拡張子は読込時に対応集合との積集合から除外する。

テスト実行中は `AppEnvironment` が `InMemoryPreferences` を選択し、標準 UserDefaults を汚染しない。判定には `XCTestConfigurationFilePath` を使う。

# 6. アーキテクチャ

## 6.1 状態所有

| 状態 | 所有者 |
| --- | --- |
| フォルダ一覧・選択中フォルダ | `FolderTabManager` |
| ファイル一覧・ソート・選択・操作状態 | `FileBrowserViewModel` |
| 設定画面の下書き | `SettingsViewModel` |
| 表示言語 | `LocalizationManager` |
| 設定画面とウィンドウ可視性イベント | `AppCoordinator` |
| ウィンドウ参照・フレーム | `WindowManager` |
| Quick Look 対象 | `QuickLookManager` |

## 6.2 コンポーネント責務

### アプリ・画面

| コンポーネント | 責務 |
| --- | --- |
| `FloatPeekApp` | Scene、環境オブジェクト、設定コマンド、起動時ショートカット登録、外部からの終了要求（シートを閉じてから終了）、終了前の注釈の確認 |
| `ContentView` | メイン画面構成、キー操作、Quick Look 連携、設定画面生成 |
| `HeaderView` | フォルダ切替、ソート選択 |
| `FileGridView` | 列構成、タイル配置、主選択へのスクロール |
| `FileItemTile` | サムネイルまたはアイコン、ファイル名、選択表示 |
| `SettingsView` | 設定下書きの編集と保存・破棄 |
| `StateMessageView` | 空・エラー状態表示 |

### ViewModel・モデル

| コンポーネント | 責務 |
| --- | --- |
| `FileBrowserViewModel` | 非同期読込、表示状態、ソート、選択、ファイル操作、監視制御 |
| `SettingsViewModel` | 設定下書き、フォルダ編集、検証、保存時反映 |
| `FolderTabManager` | フォルダ配列と選択の永続化、旧設定移行 |
| `FileSelection` | 主選択、集合、アンカー、移動と整合 |
| `AppSettings` | 保存キー、既定値、表示設定の保存・読込 |
| `LocalizationManager` | 言語解決、文字列取得、locale 提供 |

### サービス・AppKit ブリッジ

| コンポーネント | 責務 |
| --- | --- |
| `FileItemLoader` | 直下ファイル列挙、拡張子フィルタ、日付取得、ソート |
| `FolderMonitor` | FSEvents、ルート監視、debounce |
| `ThumbnailProvider` | 非同期サムネイル生成、システムアイコン取得、メモリキャッシュ |
| `FileOpener` | 既定アプリで開く、アプリを指定して開く（画像のダブルクリックでプレビュー） |
| `FileActionManager` | コピー、パスコピー、Finder 表示、ゴミ箱 |
| `HotKeyManager` | 種類ごとの Carbon ショートカット登録・復元、記録中の一時停止 |
| `ScreenCapturer` | 画面収録の許可確認、自分のウィンドウを除いた全画面の撮影 |
| `ScreenshotCoordinator` | 撮影、範囲選択、保存、コピー、エディタで開く、保存ファイルの選択依頼、失敗時のアラート |
| `ScreenshotGeometry` | 切り抜き範囲、保存先、ファイル名の計算 |
| `ScreenshotOverlayController` | 範囲選択画面の表示とキャンセル条件の監視 |
| `QuickLookManager` | `QLPreviewPanel` の表示・更新・終了 |
| `WindowManager` | 表示・非表示、floating 設定、フレーム保存・補正 |
| `AutoHideController` | 非アクティブ化後の自動非表示タイマー |
| `FolderManager` | `NSOpenPanel` によるフォルダ選択 |
| `AppCoordinator` | ウィンドウ可視性、設定表示、保存したファイルの選択依頼のイベント連携 |
| `KeyboardEventBridge` | ローカルキーイベントの分類と通知 |
| `SettingsPaneKeyBridge` | 設定画面の `Control+Tab` / `Control+Shift+Tab` によるタブ切り替え（記録中は記録欄へ渡す） |
| `FileDragInteractionView` | クリック、ダブルクリック、右クリック、ドラッグ |
| `ShortcutRecorderView` | ショートカット入力の AppKit ブリッジ、記録中の一時停止、VoiceOver 対応 |
| `ImageEditorWindowController` | 開いている注釈エディタの一覧、開くときの判断（新規・前面へ・置き換え）、ウィンドウの前後関係、終了前の確認。1ウィンドウ分は `ImageEditorSession`（ウィンドウの位置、コピー・保存、閉じる前の確認） |
| `AnnotationCanvasView` | 注釈のマウス・キー操作と文字入力 |
| `AnnotationRenderer` | 画面表示と書き出しで共通の注釈描画 |
| `AnnotatedImageExporter` | 注釈入り画像の生成、コピー、PNG / JPEG での保存（DPI の維持、JPEG の透明部分は白） |
| `WindowAccessor` | SwiftUI から `NSWindow` を取得 |
| `ClipboardHistoryStore` | クリップボード履歴の保存・読込、重複の先頭移動、上限での削除 |
| `ClipboardMonitor` | クリップボードの変化の確認、記録する内容の判定 |
| `ClipboardHistoryController` | 設定に合わせた記録の開始・停止と上限の反映 |
| `ClipboardHistoryPanelController` | 履歴ポップアップ（非アクティブ化パネル）の表示・位置・キー入力 |
| `ClipboardHistoryViewModel` / `ClipboardHistoryView` | 履歴のタブ、選択、キー操作、一覧表示 |
| `CaretLocator` | アクセシビリティ API による文字カーソル位置の取得と、パネル位置の計算 |
| `ClipboardPaster` | 項目のクリップボードへの書き戻しと `Command+V` の送信、アクセシビリティの許可確認 |

# 7. 状態遷移と非同期処理

## 7.1 フォルダ切替

```text
FolderTabManager.selectTab
  → ContentView が selectedTabID の変更を監視
  → FileBrowserViewModel.setFolderURL
  → 現在の読込をキャンセル
  → 新フォルダを非同期読込
  → 旧監視を停止
  → 新フォルダの監視を開始
  → サムネイルキャッシュを消去
```

## 7.2 ファイル読込

`FileBrowserViewModel` は `@MainActor` で UI 状態を管理する。ファイル列挙は `FileItemLoader.loadFilesAsync` が detached task で実行する。

読込ごとに generation を増やし、完了時に次を検証する。

- Task がキャンセルされていない
- generation が最新
- 対象フォルダが現在値と一致

古い読込結果は UI へ反映しない。キャンセル、フォルダ切替、連続再読み込みによる競合を防ぐ。

## 7.3 設定保存

```text
SettingsView の下書き
  → 記録中の一時停止を解除
  → 変更したショートカットの妥当性検証
  → 変更したショートカットの登録
  → 成功時だけ各設定を永続化
  → FolderTabManager / LocalizationManager へ反映
  → 画像拡大設定を ContentView へ反映
  → 拡張子集合を FileBrowserViewModel へ反映
  → 必要に応じて再読込・監視再開
```

ショートカット登録失敗時は、それ以降の保存処理を行わない。

## 7.4 ウィンドウ可視性

`WindowManager` は `AppCoordinator` の `isWindowVisible` を更新する。`ContentView` がその変化を監視し、表示時に再読込・監視開始、非表示時に監視停止を行う。

Dock、ウインドウメニュー、アプリの非表示・再表示など `WindowManager` を経由しない変化にも追従するため、`windowDidBecomeKey` と `windowDidChangeOcclusionState` で実際のウィンドウ状態と同期する。

## 7.5 Concurrency 方針

- UI 状態と AppKit 操作は `@MainActor`
- ファイル列挙はキャンセル可能な detached task
- フォルダ監視の内部状態は専用シリアル DispatchQueue
- FSEvents callback から UI へは `Task { @MainActor in ... }`
- サムネイル生成は continuation で async 化
- Task cancellation 時は Quick Look Thumbnail request もキャンセル
- `FolderMonitor` と `FileItemLoader` は Sendable 境界を明示

# 8. エラー処理

| 条件 | 動作 |
| --- | --- |
| フォルダ未設定 | 設定画面での選択を促す |
| フォルダアクセス不可 | 一覧と選択を空にし、再選択を促す |
| 対象ファイルなし | 対応ファイルなしを表示 |
| サムネイル生成失敗 | タイル内で失敗表示し、アプリは継続 |
| ショートカットが無効 | 設定画面にエラーを表示 |
| 変更したショートカットの登録失敗 | 旧登録を復元し、下書きを保存しない |
| 画面収録が未許可 | 初回はシステムのダイアログ、2回目以降はシステム設定へ案内するアラート |
| 画面の撮影失敗 | アラートで知らせる |
| スクリーンショットの保存失敗 | クリップボードへコピーし、保存先とともにアラートで知らせる |
| 設定した保存先が見つからない | 設定画面に警告を表示する（保存は試み、失敗すれば上記） |
| 起動時ショートカット登録失敗 | `NSAlert` で設定変更を促す |
| ゴミ箱移動失敗 | 一覧・選択を維持し、システムエラーを表示 |
| フォルダ監視開始失敗 | 自動監視なしで継続し、再表示やフォルダ切替で読み直す |

エラーを理由にアプリ全体を終了させない。

# 9. パフォーマンス要件

- 数百件程度のファイルでメインスレッドを長時間ブロックしない
- 一覧は `LazyVGrid` で必要範囲だけ描画する
- サムネイルは非同期生成し、メモリキャッシュを利用する
- 連続 FSEvents は約0.5秒にまとめる
- 不要になったファイル読込とサムネイル要求をキャンセルする
- 監視はウィンドウ表示中だけ有効にする

数千件規模のフォルダに対する仮想化や永続インデックスは現時点で必須としない。

# 10. 権限・セキュリティ・制約

## 10.1 ファイルアクセス

App Sandbox は無効。ユーザーが選択した絶対パスを UserDefaults に保存し、次回起動時に直接参照する。

Sandbox を有効化する場合は Security-Scoped Bookmark の設計と移行が必要になる。

## 10.2 ファイル変更

ファイルを変更する操作は次に限る。完全削除と通常移動は行わない。

- macOS のゴミ箱への移動
- 名前変更（3.7.1）
- スクリーンショットの新規保存（既存ファイルは上書きしない）
- 注釈エディタの保存。一覧から開いた画像は `-edited` の別名で保存し、元ファイルは上書きしない。撮影直後に開いた画像（png / jpg / jpeg）だけは、その撮影ファイルを上書きする

ゴミ箱移動には確認ダイアログがないため、UI と README に明記する。

## 10.3 配布署名

Apple Developer Programには加入せず、Apple公証も行わない。配布版は自己署名の証明書 `FloatPeek Code Signing` で署名する（それ以前の版はad-hoc署名）。配布者の身元を証明する署名ではないため、初回起動時にmacOSの許可操作が必要になる。

プライバシー許可（画面収録など）は署名の証明書に結び付く。同じ証明書で署名し続けることで、アップデート後も許可を引き継ぐ。証明書（鍵）を作り直すと、名前が同じでも利用者全員の許可が無効になるため、証明書と鍵は変更せず安全にバックアップする。ad-hoc署名の旧版から更新したときだけ、許可をやり直す必要がある。

ローカルビルドで `FLOATPEEK_SIGNING_IDENTITY` を指定しない場合はad-hoc署名（`-`）になる。リリースワークフローは、Repository Secretの証明書を一時キーチェーンへ読み込み、`FLOATPEEK_SIGNING_IDENTITY=FloatPeek Code Signing` で署名する。

証明書は名前だけでなく、`Scripts/lib/release-config.sh` に固定した SHA-256 フィンガープリント（`FLOATPEEK_SIGNING_CERTIFICATE_SHA256`、DER 形式の証明書全体。公開情報）で照合する。出来上がったアプリ（本体と Sparkle の Autoupdate・Updater.app・XPC サービス・フレームワーク）の検証で照合し、違えばリリースを止める。`Scripts/import-signing-certificate.sh` は p12 を一時キーチェーンへ読み込み、名前とフィンガープリントを照合する共通処理で、リリースワークフローからはまだ使っていない。証明書を作り直すときは、利用者の許可がやり直しになることを確かめたうえでこの値を更新する。

Hardened Runtimeは有効に保つ。自己署名・ad-hoc署名ではアプリ本体とSparkle frameworkに共通のTeam IDを付与できないため、Release構成には`com.apple.security.cs.disable-library-validation` entitlementを付与し、Sparkleの動的読み込みを許可する。

Sparkleの更新ZIP、appcast、リリースノートにはEdDSA署名を付け、展開・表示前に検証する。更新の真正性はSparkle EdDSAで担保し、秘密鍵はリポジトリへ保存せず安全にバックアップする。Developer IDによる鍵変更の代替経路がないため、EdDSA秘密鍵は原則として変更しない。

# 11. 開発・ビルド・テスト

## 11.1 必要環境

- macOS
- Apple Silicon
- Xcode 本体
- Xcode Command Line Tools

確認:

```sh
xcodebuild -version
```

Xcode 本体を明示してビルドするため、コマンドでは `DEVELOPER_DIR` を指定する。

## 11.2 Debug ビルド

リポジトリルートで実行する。Debug ビルド（バンドル ID が `.debug` で終わる）では Sparkle の自動更新を動かさない。本番の更新を受け取って、開発用のビルドが配布版に置き換わらないようにするため。

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild build \
  -project FloatPeek.xcodeproj \
  -scheme FloatPeek \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData
```

成果物:

```text
.build/DerivedData/Build/Products/Debug/FloatPeek.app
```

## 11.3 全テスト

```sh
env DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild test \
  -project FloatPeek.xcodeproj \
  -scheme FloatPeek \
  -destination 'platform=macOS' \
  -derivedDataPath .build/DerivedData
```

変更箇所に近いテストから実行し、最後に全テストを実行する。

## 11.4 テスト構成

| テスト | 主な対象 |
| --- | --- |
| `AppLifecycleTests` | 環境、言語、フォルダ永続化・移行、ウィンドウ |
| `AppCoordinatorTests` | 設定表示、可視性の同期、自動非表示の判定 |
| `FileItemLoaderTests` | 拡張子フィルタ、ソート、アクセスエラー |
| `FolderMonitorTests` | 変更通知、debounce、除外条件、停止・切替、開始・停止の順序 |
| `FileSelectionTests` | 単一・複数・範囲選択、移動、整合 |
| `FileBrowserActionTests` | コピー、ゴミ箱、名前変更、コンテキスト、キー操作、クリック・ダブルクリックとドラッグの判定 |
| `QuickLookManagerTests` | 表示終了条件 |
| `ThumbnailProviderTests` | aspect fit |
| `SettingsViewModelTests` | 下書き、保存、失敗時非反映、変更分だけの登録、記録中の一時停止、拡張子・自動非表示・撮影設定・画像のダブルクリック設定・クリップボード履歴の設定とショートカット、画面収録の許可、保存先の警告、タブの並びと `Control+Tab` の判定 |
| `ScreenshotGeometryTests` | 切り抜き範囲、保存先の決定、ファイル名 |
| `ScreenshotCoordinatorTests` | 許可、撮影、保存、コピーと DPI、エディタで開く、失敗時の動作 |
| `AnnotationTests` / `AnnotationEditorBehaviorTests` | 注釈の当たり判定・ハンドル・配置、未コピー判定と閉じる確認、文字入力の取り消し、番号の振り直し、色と太さの保存、一覧からエディタ・プレビューを開く |
| `QRCodeReaderTests` | QR コードの読み取り（日本語、複数の並び順、なし、反転、小さい QR、小さい反転 QR）、行ごとの並び順、プレーンテキストのコピー、結果欄の `Command+C`・`Esc`・Tab |
| `AnnotatedImageExporterTests` | 書き出し、別名・上書き保存、PNG / JPEG の形式と拡張子、JPEG の透明部分、DPI の維持、ファイル名、保存形式の記憶 |
| `AutoHideControllerTests` | 自動非表示タイマーの開始、取消、再判定 |
| `ClipboardHistoryTests` | 履歴の重複・上限・保存と読込・消去、記録する内容の判定、書き戻しを記録しないこと、貼り付けと許可、パネル位置の計算、ポップアップのキー操作 |
| `UpdateManagerTests` | 更新確認の可否、手動確認の呼び出し、シートを閉じてからの終了 |

テスト環境では `InMemoryPreferences` を使用し、ユーザーの設定を変更しない。

# 12. リリースと配布

FloatPeekはApple Developer Programへ加入せずに開発・配布する。リリース工程はDeveloper ID証明書、Apple ID、Team ID、App用パスワードを要求せず、Apple公証も行わない。

## 12.1 リリース成果物

バージョン `X.Y.Z` に対して次を生成する。

```text
dist/FloatPeek-X.Y.Z.zip
dist/FloatPeek-X.Y.Z.zip.sha256
dist/FloatPeek-X.Y.Z.dmg
dist/FloatPeek-X.Y.Z.dmg.sha256
dist/FloatPeek-X.Y.Z.md
dist/appcast.xml
```

v2.0.0以降の配布アプリに含まれるすべてのMach-Oバイナリはarm64専用とする。Intel Mac向け最終版はv1.3.0とし、以後は更新対象外とする。

## 12.2 ローカルリリースビルド

```sh
./Scripts/build-release.sh 2.0.0
```

スクリプトの処理:

1. `X.Y.Z` 形式の検証
2. `xcodebuild archive`によるarm64のReleaseアーカイブ生成
3. Sparkle内部を含むすべてのMach-Oバイナリをarm64へthin
4. Sparkle内部コンポーネントとアプリを内側から `FLOATPEEK_SIGNING_IDENTITY` で再署名（未指定ならad-hoc）
5. Bundle version、全Mach-Oのarm64、Sparkle内包、署名（指定した証明書とそのフィンガープリント、未指定ならad-hoc）の確認
6. アプリへ埋め込んだSparkle EdDSA公開鍵の確認
7. ZIPと、アーカイブのファイル名だけを含むポータブルなSHA-256ファイルの生成

既存の同名 ZIP または checksum は上書きしない。

`Scripts/build-installer.sh`は配布ZIPから、`FloatPeek.app`と`Applications`へのショートカットを収録した手動インストール用DMGを生成する。DMGと、そのファイル名だけを含むポータブルなSHA-256ファイルは既存の同名ファイルを上書きしない。

Sparkle EdDSA公開鍵は秘密情報ではないため、Xcodeプロジェクトのbuild settingとしてリポジトリ管理する。テスト用の使い捨て鍵などへ一時的に差し替える場合だけ、環境変数で指定する。

```sh
SPARKLE_PUBLIC_ED_KEY="<公開鍵>" ./Scripts/build-release.sh 2.0.0
```

続いて`SPARKLE_ED_PRIVATE_KEY`を標準入力経由でSparkleの`generate_appcast`へ渡し、`Scripts/generate-appcast.sh`で署名済みappcastを生成する。`Scripts/validate-appcast.sh`はXML構造をXPathで検証し、Sparkleの`sign_update --verify`でappcast、ZIP、リリースノートのEdDSA署名を検証する。

## 12.3 GitHub Actions

`.github/workflows/ci.yml`はPull Requestと`main`へのpushで起動し、シェルスクリプト、全テスト、使い捨てEdDSA鍵によるリリースパイプライン、Homebrew Cask styleを検証する。

`.github/workflows/release.yml`は`v*`タグpushで起動する。正式なタグ形式は`vX.Y.Z`。`validate`、`publish`、`update-homebrew`の3ジョブを順番に実行し、検証が完了するまで外部公開処理を行わない。

ワークフロー:

1. `validate`: タグ形式とSecret、シェルスクリプト、全テスト、使い捨て鍵によるリリースパイプラインを検証
2. `publish`: 署名証明書を一時キーチェーンへ読み込み、arm64・自己署名のアプリ、ZIP、手動インストール用DMG、EdDSA署名済みappcast、リリースノートを生成
3. `publish`: GitHub Releaseをドラフトで作り、全アセット確認後に公開
4. `update-homebrew`: 公開済みchecksumからHomebrew Caskを生成・検証
5. `update-homebrew`: `2zk/homebrew-tap`の`Casks/floatpeek.rb`を更新

`update-homebrew`が失敗した場合は、公開済みReleaseを変更せず、そのジョブだけを再実行できる。

必要な Repository Secret:

| Secret | 用途 |
| --- | --- |
| `HOMEBREW_TAP_GITHUB_TOKEN` | `2zk/homebrew-tap` の Contents 読み書き |
| `SPARKLE_ED_PRIVATE_KEY` | 更新署名用EdDSA秘密鍵 |
| `SIGNING_CERT_P12_BASE64` | 配布署名用の自己署名証明書と鍵（`FloatPeek Code Signing`）の p12 を Base64 にしたもの |
| `SIGNING_CERT_PASSWORD` | 上記 p12 のパスワード |

token は fine-grained personal access token とし、対象リポジトリを `homebrew-tap` のみに限定する。

ワークフロー自身は FloatPeek の GitHub Release 作成に `contents: write` を使用する。

## 12.4 Homebrew Tap

配布先:

```text
2zk/homebrew-tap
```

初期準備:

1. 空でない public repository `2zk/homebrew-tap` を作成
2. `Contents: Read and write` を持つ fine-grained token を作成
3. FloatPeek リポジトリへ `HOMEBREW_TAP_GITHUB_TOKEN` を登録
4. GitHub Actions と必要な workflow permission を有効化

`Homebrew/floatpeek.rb.template` にはバージョンと SHA-256 のプレースホルダを持たせる。`Scripts/render-homebrew-cask.sh` が値を検証して Cask を生成する。

Cask は次を定義する。

- GitHub Release の ZIP
- Apple Silicon必須
- macOS Sonoma 以降
- アプリ内自動更新
- `FloatPeek.app`
- アンインストール時（`zap`）に削除する Application Support（クリップボード履歴）、caches、HTTP storages、preferences、saved state
- 自己署名・未公証に関するcaveat

## 12.5 リリース手順

1. 対象変更を `main` に反映する。
2. 全テストを成功させる。
3. 未公開のバージョンタグを作成する。
4. タグを push する。

```sh
git tag v2.0.0
git push origin v2.0.0
```

確認項目:

- `Release` workflow が成功
- GitHub Release に ZIP、DMG、それぞれのchecksum、appcast、リリースノートが存在
- Homebrew Tap の Cask が更新
- `brew install --cask 2zk/tap/floatpeek` が成功

公開済みタグや ZIP は上書きせず、新しいバージョンを発行する。

# 13. 受け入れ条件

## 13.1 フォルダと表示

- フォルダを追加、削除、名称変更、並び替えできる
- 選択中フォルダと表示順を再起動後に復元できる
- 旧 `selectedFolderPath` を現行形式へ移行できる
- 直下の対応ファイルだけを表示できる
- 表示対象拡張子を選択・保存でき、未保存時は画像・PDFだけが選択される
- 拡張子変更が一覧と監視へ反映される
- 3種類のソートが仕様どおり動作する

## 13.2 選択とファイル操作

- マウスとキーボードで単一・複数・範囲選択できる
- ソート、再読込、ファイル削除後も選択状態が整合する
- 既定アプリ、Quick Look、コピー、パスコピー、Finder 表示が動作する
- 画像のダブルクリックで、設定に応じてプレビューか注釈エディタが開き、画像以外は既定アプリで開く
- 注釈エディタで PNG / JPEG を選んで別名保存でき、元の画像を上書きしない
- 単一・複数ファイルを外部アプリへドラッグできる
- 対象ファイルをゴミ箱へ移動できる
- ゴミ箱移動失敗時に一覧と選択を維持できる

## 13.3 ウィンドウと設定

- グローバルショートカットで表示・非表示を切り替えられる
- ショートカットを変更・保存できる
- 登録失敗時に旧ショートカットと他設定を維持できる
- ウィンドウ位置・サイズを保存し、画面内へ補正して復元できる
- 自動非表示を有効にすると、フォーカスが外れてから設定秒数後にウィンドウが隠れ、その前に戻れば隠れない
- Quick Look でプレビューを表示している間は、他アプリへ移っても自動非表示されない
- 英語・日本語を切り替え、再起動後に復元できる
- 設定の `Cancel` で下書きを破棄できる
- 設定画面のタブを `Command+1`〜`Command+6` と `Control+Tab` / `Control+Shift+Tab` で切り替えられる
- Display タブでフォルダを2つ登録しても、スクロールせずに全項目が見える
- 設定画面を開いたまま、システム設定の「終了して再度開く」で再起動できる

## 13.4 品質

- フォルダ変更を監視して自動再読み込みできる
- 非対応・隠し・サブフォルダ内の変更を無視できる
- サムネイル失敗やアクセスエラーでアプリが終了しない
- 古い非同期読込結果が新しいフォルダへ混入しない
- `SWIFT_STRICT_CONCURRENCY=complete` でビルド・テストが成功する
- Debug 成果物が共通 DerivedData パスへ生成される

## 13.5 自動アップデート

- 初期設定で毎週更新を自動確認でき、設定画面から毎日・毎週・毎月を選択できる
- アプリメニューから手動確認できる
- 利用者が承認した場合だけ更新をインストールして再起動する
- 設定画面を開いたまま更新をインストールしても、シートを閉じてから再起動する
- 改ざんされたZIP、appcast、リリースノートを拒否できる
- オフラインや更新確認失敗時も通常機能を継続利用できる
- v2.0.0から、より大きいbuild numberを持つarm64版へ更新できる

# 14. 将来候補

- サブフォルダ対応
- ファイル名検索
- サムネイルサイズ調整 UI
- ファイル名変更、通常移動
- メニューバー常駐
- ログイン時自動起動
- Security-Scoped Bookmark
- App Sandbox
- Developer ID署名とApple公証
- Sparkle差分更新
- App Store 配布
