# 画像注釈エディタ PoC 引き継ぎメモ

ブランチ: `poc/image-annotation`（`main` から分岐）

## 目的

スクリーンショットを Slack や AI ツールへ渡す前に、赤い四角・矢印・テキスト・吹き出しで一部を強調できるようにする。
Mac 標準の「プレビュー」より少ない手数で済むことを目標にする。

想定する操作: 一覧で画像を選択 → `E` → ドラッグで描く → `⌘C` → 貼り付け先へ `⌘V`

## 実装済みの内容

### 画像注釈エディタ（外部ライブラリなし、CoreGraphics で描画）

- 起動方法: 一覧で画像を1枚選んで `E`、または右クリックメニューの「画像を編集」
  - 対象: png / jpg / jpeg / heic / gif / tif / tiff / bmp / webp（PDF と SVG は対象外）
- ツール: 選択 `V`、四角 `R`、矢印 `A`、テキスト `T`、吹き出し `B`
  - 吹き出しは「指したい場所から本体を置く場所へ」ドラッグする。クリックだけならしっぽなし
  - テキストと吹き出しはクリック後にその場で入力し、Return で確定。ダブルクリックまたは選択して Return で再編集
- 色 `1`〜`5`（赤・黄・青・緑・黒、既定は赤）、線の太さは細・中・太
- 既存の注釈はどのツールでもドラッグで移動。`Delete` で削除、`⌘Z` / `⇧⌘Z` で取り消し・やり直し、`Esc` で選択解除（未選択なら閉じる）
- 選択中の注釈には丸いハンドルが出て、ドラッグでその点だけを動かせる（描いた直後も選択状態なので、そのまま調整できる）
  - 四角: 4 つの角（反対側の角は固定）
  - 矢印: 根元と先端
  - 吹き出し: しっぽの先（本体は動かない）。しっぽがない吹き出しは本体の下辺中央のハンドルからしっぽを引き出せる
  - テキスト: ハンドルなし
  - ハンドルの位置と当たり判定は `AnnotationGeometry.handles` / `handle(at:of:metrics:radius:)`、点の更新は `Annotation.movingHandle`
- 出力
  - `⌘C`: 注釈入り画像を PNG と TIFF でクリップボードへコピー
  - `⌘S`: 元画像と同じフォルダへ `元名-edited.png`（重複時は `-edited-2` …）として保存。元ファイルは上書きしない
- 未保存の注釈は、ウィンドウを閉じたり別の画像を開いたりすると確認なしで破棄する（PoC の手早さ優先）

### 主なファイル

| ファイル | 役割 |
| --- | --- |
| `FloatPeek/Models/Annotation.swift` | 注釈・ツール・色・線幅の定義、当たり判定、座標計算 |
| `FloatPeek/Models/AnnotationDocument.swift` | 開いている画像と注釈の状態、取り消し履歴 |
| `FloatPeek/Services/AnnotationRenderer.swift` | 画面表示と書き出しで共通の描画処理、テキスト・吹き出しの配置計算 |
| `FloatPeek/Services/AnnotatedImageExporter.swift` | 注釈を焼き込んだ画像の生成、コピー、別名保存 |
| `FloatPeek/Services/ImageEditorWindowController.swift` | エディタウィンドウ（1枚を使い回し、floating レベル） |
| `FloatPeek/Views/AnnotationCanvasView.swift` | マウス・キー操作と文字入力を扱う NSView |
| `FloatPeek/Views/ImageEditorView.swift` | ツールバーと下部ボタンの SwiftUI 画面 |
| `FloatPeekTests/AnnotationTests.swift`, `AnnotatedImageExporterTests.swift` | 追加したテスト |

既存ファイルの変更: `FileAction.edit`、`FileBrowserViewModel.editImage` / `editSelectedImage`、`HandledKey.editImage`（修飾なし `E`）、右クリックメニュー、`FileItem.isEditableImage`、日英の文言。

### main 版と見分けるための PoC 専用変更（main へ取り込むときは外す）

- バンドル ID: `com.floatpeek.FloatPeek.EditorPoC`（`project.pbxproj` のアプリターゲット Debug/Release）
- 表示名: `FloatPeek PoC`（`Info.plist` の `CFBundleDisplayName`）
- アイコン: オレンジ系に色相を変え、右下に「PoC」帯を入れた PNG に差し替え
- `FloatPeek/Models/PoCBranding.swift`: ウィンドウ背景のオレンジ着色、上部の「PoC」帯、ウィンドウ名
  - 参照箇所: `WindowManager.configure(window:)`、`ContentView`、`FloatPeekApp`、`ImageEditorView`、`ImageEditorWindowController`
- `UpdateManager`: PoC 版では Sparkle の更新確認を開始しない（main 版の更新で置き換わらないため）。`Info.plist` の Sparkle 設定はそのまま
- 既定のショートカット: PoC 版は `⌘⇧2`（`PoCBranding.defaultShortcutKeyCode` を `AppSettings.defaultShortcut` で参照）。`SettingsViewModelTests` の期待値も PoC 版に合わせている

バンドル ID が違うため、設定（フォルダタブ、ショートカットなど）は main 版と共有されない。PoC 版を初めて起動したら設定画面でフォルダを登録する。
同じショートカットは `RegisterEventHotKey` が排他なしで登録するため警告が出ず、押すと両方のウィンドウが同時に切り替わる。そのため PoC 版の既定は `⌘⇧2` にしている。設定画面で一度保存した PoC 版では保存済みの値が使われるので、`⌘⇧1` のままなら設定で変更する。

## 確認済みのこと

- `xcodebuild test` で全テストが成功（2026-12-11 時点で 175 件。吹き出し・テキストを画像内に収めるテスト 4 件を追加）
- Debug ビルドが成功し、バンドル ID と表示名が PoC 用になっていることを確認

### 実機確認（2026-12-11、等倍ディスプレイの Mac）

1. OK: オレンジ系アイコン、ウィンドウ名「FloatPeek PoC」、ウィンドウの着色、上部の「PoC」帯が見える（アプリメニュー名は `CFBundleName` のため「FloatPeek」のまま）
2. OK: `E` と右クリック「画像を編集」の両方で開き、画面中央に収まる。小さい画像は拡大せず中央に表示
3. OK: 開いた直後から `V/R/A/T/B`、`1`〜`5` が効く
4. OK: 四角・矢印の描画、ドラッグ移動、`Delete`、`⌘Z` / `⇧⌘Z`
5. OK: 入力欄の位置は確定後の表示とほぼ一致。日本語入力は変換確定の Return で注釈が確定されず、変換中の文字も入力欄に表示される
   - 修正済み: 画像の右端・下端の近くでは、テキストと吹き出しの本体が画像の外にはみ出して切れていた。はみ出す分だけ内側へずらすようにした（`AnnotationLayout.keepingInsideImage`）
6. OK: しっぽは指した点から本体へ 4 方向とも正しく伸びる。クリックだけならしっぽなし
7. OK: `⌘C` でクリップボードに PNG と TIFF が入り、テキストエディットへ貼り付けられる。`⌘S` で `-edited.png`、`-edited-2.png` の順に保存され一覧に現れる
   - 未確認: Slack・ブラウザ・AI ツールへの貼り付け（外部サービスへの送信になるため未実施）
8. OK: `⌘C` / `⌘Z` は1回押すと1回だけ動き、二重には動かない。メニューバーの「編集 > 取り消す」「コピー」は、キャンバスが `undo:` / `copy:` を実装していないため無効（クリックでは動かない）
9. 一部確認: 同じ `⌘⇧1` では警告が出ず、両方のウィンドウが切り替わった。PoC 版の既定を `⌘⇧2` にして解消し、`⌘⇧2` で PoC 版だけが切り替わることを確認。ウィンドウの重なりは未確認

### 文字サイズの調整（対応済み）

縦長の画像や Retina の切り抜きで文字が元画像の UI 文字と同程度に小さかったため、`AnnotationMetrics` を次のように変更した。

- 画像の DPI から 1pt あたりのピクセル数を求め（`AnnotationDocument.loadDPI`）、文字は 16pt 相当以上、線は 2pt 相当以上にする
- 縦長の画像は長辺にも合わせる（長辺の 1/50。極端に横長の画像では短辺の 1/10 まで）
- 小さな画像では短辺の 1/3 を上限にする
- 例: 616×1416px（72dpi）は 18px → 28px、800×500px（144dpi）は 15px → 32px。3024×1964px はほぼ従来どおり

### コードレビューでの修正（2026-12-11）

- 文字入力中（文字を選択していないとき）の `⌘C` は、入力を確定して画像をコピーする。Return を挟まずに貼り付けられる
- 文字入力中にツールバーで色や太さを変えても、取り消し履歴が途中で区切られない（以前は redo で空の注釈が復活していた）
- 文字を入れないまま取り消すと、空の注釈は破棄する
- 描画や移動の直後から、ツールバーの取り消し・やり直しボタンの状態が更新される
- ドラッグ中の `⌘Z` / `⇧⌘Z` は無視する（以前はその後の移動が履歴に乗らなかった）
- 編集中の画像を一覧で再び `E` で開いても、注釈を残したまま前面に出す
- 同じ編集中の 2 回目以降の `⌘S` は、その編集で作った `-edited.png` を上書きする（他のファイルは上書きしない。前回のファイルが消えていれば新しく作る）
- 注釈の移動はつかんだ点を画像内に留め、注釈が画像の外へ出て見えなくなったりつかめなくなったりしない
- 見送り: Display P3 の画像を sRGB で書き出す点（色がわずかに変わる可能性。未検証）

### 確認中に気づいた点（未対応）

- 書き出した PNG は DPI を保持しない（常に 72dpi）。Retina のスクリーンショット（144dpi）を編集すると、DPI を見るアプリ（テキストエディット、Keynote など）では貼り付け後に 2 倍の大きさで表示される可能性がある（等倍ディスプレイのため未確認）
- テキスト・吹き出しツールで画像の外側の余白をクリックすると、画像の端に注釈ができる

## ビルドとテスト

```bash
xcodebuild test -project FloatPeek.xcodeproj -scheme FloatPeek -destination "platform=macOS" -derivedDataPath .build/DerivedData
```

```bash
xcodebuild build -project FloatPeek.xcodeproj -scheme FloatPeek -configuration Debug -destination "platform=macOS" -derivedDataPath .build/DerivedData
```

```bash
open .build/DerivedData/Build/Products/Debug/FloatPeek.app
```

## 別の Mac で Claude Code に渡すプロンプト

以下をそのまま貼り付ける。

```text
FloatPeek の画像注釈エディタ PoC の開発を引き継いでください。

- リポジトリを最新にして `poc/image-annotation` ブランチへ切り替えてください（main とは別ブランチです）。
- まず `docs/poc-image-annotation-handoff.md` を読み、実装済みの内容、PoC 専用の変更、未確認の項目を把握してください。
- 次の順で進めてください。
  1. `xcodebuild test`（コマンドはメモに記載）で全テストが通ることを確認する。
  2. Debug ビルドした `FloatPeek.app` を起動し、メモの「未確認のこと」1〜9 を実際に操作して確認する。PoC 版は設定が main 版と別なので、最初に設定画面でスクリーンショットのあるフォルダを登録する。main 版が起動中ならショートカットを `⌘⇧2` などへ変更する。
  3. 確認結果を項目ごとに報告し、不具合があれば原因と修正方針を説明してから修正する。修正後はテストを再実行する。
- 目標は「Mac 標準のプレビューより手軽に、四角・矢印・テキスト・吹き出しで強調して Slack や AI ツールへ渡せること」です。操作の手数を増やす変更は避けてください。
- PoC 専用の変更（バンドル ID、表示名、アイコン、`PoCBranding.swift`、UpdateManager の更新停止）は維持してください。
- コミット、push、ブランチ作成、依存関係の追加は、私の確認を取ってから行ってください。タグ作成やリリースは行わないでください。
```
