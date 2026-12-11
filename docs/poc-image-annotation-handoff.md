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

バンドル ID が違うため、設定（フォルダタブ、ショートカットなど）は main 版と共有されない。PoC 版を初めて起動したら設定画面でフォルダを登録する。
main 版と同時に起動すると両方が `⌘⇧1` を登録しようとするため、PoC 版で「ショートカットを登録できない」警告が出る。その場合は PoC 版の設定で別のショートカット（例: `⌘⇧2`）に変更する。

## 確認済みのこと

- `xcodebuild test` で既存テストと追加テスト（25 件）がすべて成功
- Debug ビルドが成功し、バンドル ID と表示名が PoC 用になっていることを確認

## 未確認のこと（別の Mac で確認してほしい）

開発元の Mac では画面操作による確認ができなかったため、以下は実機で未確認。

1. 起動時にオレンジ系アイコン、「FloatPeek PoC」の表示、ウィンドウの着色と上部の「PoC」帯が見えるか（SwiftUI の背景でウィンドウ着色が隠れていないか）
2. 画像を選んで `E` または右クリックでエディタが開き、画像が画面に収まる大きさで中央に表示されるか
3. エディタを開いた直後から `V/R/A/T/B`、`1`〜`5` のキーが効くか（キャンバスがキー入力を受け取れているか）
4. 四角・矢印のドラッグ描画、既存注釈のドラッグ移動、`Delete` 削除、`⌘Z` / `⇧⌘Z`
5. テキストと吹き出しの入力欄の位置と大きさ、確定後の表示とのずれ、日本語入力（変換中の文字）の扱い
6. 吹き出しのしっぽの向きと形
7. `⌘C` 後に Slack・ブラウザ・AI ツールへ貼り付けられるか、`⌘S` で `-edited.png` が一覧に現れるか
8. メニューバーの「編集」メニューの `⌘C` / `⌘Z` とキャンバスの処理が二重に動かないか
9. main 版と同時起動したときの挙動（ショートカット警告、ウィンドウの重なり）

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
