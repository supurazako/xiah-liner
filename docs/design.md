# XiahLiner 設計メモ（v0.1.0）

要件は [requirements.md](requirements.md) を参照。ここでは実装の構造と、判断したこと・後回しにしたことを記録する。

## 1. 全体像

```
XiahLinerApp (実行ファイル: main.swift)
   └─ XiahLinerUI      AppDelegate / MainWindowController / PaneController / SidebarViewController / StatusBarView
        ├─ XiahLinerEditor   OutlineEditorView / NodeRowView / ImageAttachmentView / InlineRenderer / SyntaxHighlighter / Keymap / HelpPaneView
        └─ XiahLinerCore     Node・OutlineDocument / MarkdownDocument / Workspace・DocumentSession / ImageReference / ImageCache / PathResolver / DocumentSearch
```

- Swift 5 言語モード（Swift 6.2 コンパイラ）、macOS 14 以上、外部依存なし。
- UI は AppKit をプログラムから構築（Storyboard / XIB なし）。エディタは `NSTextView` + TextKit 1 の行ビュー方式。
- `Package.swift` の 4 ターゲット + 3 テストターゲット。`scripts/bundle.sh` で `build/XiahLiner.app` を生成する。

## 2. Core

### 2.1 モデル（`Node.swift`）

- `Node` は値型のツリー。`id: UUID`、`kind`（`.bullet(checkbox:)` / `.codeBlock(CodeBlock)` / `.raw(String)`）、`text`（インライン Markdown）、`children`、`isFolded`（表示状態）。
- `OutlineDocument` はトップレベル `nodes: [Node]` と、パス（`[Int]`）・ID による検索、挿入、削除、`visibleNodes(under:)`（折りたたみとズームを反映した可視ノード列）、`lineage(of:)` などを提供。
- 値型なので Undo はドキュメントのスナップショット、テストは `Equatable` 比較で書ける。

### 2.2 Markdown 方言（`MarkdownDocument.swift`）

- 正本は「2 スペースインデントの箇条書き」。チェックボックスは `- [ ]` / `- [x]`、ノード内改行は 2 スペース字下げの継続行。
- コードブロックは親箇条書きの内容列（親のインデント + 2）にフェンスを置く。

  ````markdown
  - コード
    ```swift file:../src/main.swift
    let x = 1
    ```
  ````

  info string の `file:<相対パス>` がライブ参照。スナップショットは本文に書き戻され、表示時は常にファイルを読む。
- 画像は `![alt](URL)`、幅指定時は `<img src="URL" width="320" alt="alt">`。
- 箇条書きでもフェンスでもない行は `.raw` ノードとしてそのまま保持（前後の空行は正規化）。知らない書式を壊さないための割り切りで、ラウンドトリップは「一度正規化したら安定する」ことをテストで保証している。
- パーサは行ベースの自前実装。CommonMark 準拠は目指さない（編集対象のサブセットに絞り、往復可能性を優先）。

### 2.3 ワークスペースとセッション（`Workspace.swift`）

- `Workspace` はルートフォルダ。`documentRefs()`（`.md` 一覧、`assets/`・隠しフォルダは除外）、`folderTree()`（サイドバー用）、`createDocument`、`saveAsset`（`assets/` へ保存）。
- URL は `realpath` で正規化（`/var` と `/private/var` の揺れ対策）。`Workspace.canonicalURL` を共通で使う。
- `DocumentSession` は 1 ファイルの読み込み・デバウンス自動保存（0.4 秒）・アトミック書き込み・ライブ参照スナップショットの更新・外部変更の再読み込みを担当。
- 外部変更は親ディレクトリを `DispatchSource` で監視し、0.15 秒後にファイル内容を比較。未保存の変更がなければ再読み込みして `onExternalReload` を呼ぶ。自分の書き込みは `lastSavedText` 比較で無視。
- 初回起動時は `~/Documents/XiahLiner/welcome.md` を生成。`UserDefaults` の `workspacePath` でワークスペースを記憶する。

### 2.4 パス解決（`PathResolver.swift`）

- パスは `/work/article/主張/根拠1` の形。先頭から最長一致するドキュメント（相対パス、または一意なドキュメント名）を選び、残りをノードの表示タイトルで辿る。
- ノードタイトルは完全一致（大文字小文字無視）を優先し、なければ一意な前方一致。`/` は `∕` に置換して表示。
- 相対パスは現在のズーム範囲 → ドキュメントルート → ドキュメント名の順に解決。
- `:cd` / `:e` / `:vsplit` の Tab 補完は `MainWindowController.completions(for:)` が全ドキュメント・全ノードのパスを列挙して前方一致で返す。

### 2.5 画像（`ImageReference.swift`, `ImageCache.swift`）

- `ImageReference.isLikelyImageURL` は http(s) かつ拡張子が画像（`webp` を含む）またはホストが `img.supurazako.com`。`imageURL(fromClipboardString:)` はクリップボードが単一の画像 URL のときだけ URL を返す。
- `extract(from:)` が Markdown 画像と `<img>` タグを位置付きで抽出。`replacingWidth(of:with:in:)` で幅を書き換える。
- `ImageCache` はメモリ + ディスク（`~/Library/Caches/com.supurazako.xiahliner/images/<sha256>.<ext>`）。同一 URL の同時リクエストは 1 回にまとめ、完了はメインスレッド。Content-Type が `image/*` または空のときだけデコードする。起動時に 30 日より古いキャッシュを削除。
- ローカル画像は Markdown ファイルからの相対パスとして `NSImage(contentsOf:)` で読む（`assets/` のペースト画像など）。
- デフォルト表示幅は自然幅と 520pt の小さい方。ドラッグで 60〜2400pt に変更でき、自然幅に近づけると `![alt](url)` に戻す。

## 3. Editor（`XiahLinerEditor`）

### 3.1 画面構成と描画

- `OutlineEditorView` が `NSScrollView` + 反転キャンバスを持ち、可視ノードごとに `RowView` を 1 つ置く。レイアウトは手動（`layoutRow(x:y:width:) -> height`）で、幅変更・折りたたみ・テキスト変更・画像ロード時に `layoutRows()` を呼ぶ。
- 行の種類:
  - `BulletRowView`: 行頭マーカーを `draw(_:)` で描き、本文は `RowTextView`（`NSTextView` サブクラス）。画像は本文の下に `ImageAttachmentView` を縦に並べる。**マーカーは 1 ノードにつき 1 つ**で、同じ列（`indentX + 17.5`）に揃える: 子を持つノードは三角（開 = ▾ / 折りたたみ = ▸、クリックで開閉）、葉ノードはドット、タスクはチェックボックス。以前は三角とドットを横に並べていたが、冗長なので統一した。
  - `CodeRowView`: 角丸背景・ヘッダ（言語 + `↗ file:...`）を描き、本文は読み取り専用 `NSTextView`。`file:` 付きなら `LiveFileWatcher` で親ディレクトリを監視して更新を反映。
  - `RawRowView`: `.raw` ノードを等幅・二次色で表示。
- 表示モード（NORMAL / VISUAL）では `InlineRenderer` がインライン Markdown を装飾済み `NSAttributedString` に変換（画像構文は取り除く）。INSERT 中は生の Markdown を等幅でない素の本文フォントで表示し、`textDidChange` ごとにドキュメントへ反映する。
- 行の高さは `NSTextView.layoutManager.usedRect` から算出。**空ノードも 1 行分の高さ（`lineHeight` = 22pt）を常に確保**し、他の 1 行ノードと同じ行高になるようにしている（以前は NORMAL で高さ 0 になり潰れて見えた）。画像だけのノードは画像がテキスト行の代わりになるため、空のテキスト行は確保しない。`enterInsert` は行を編集状態に構成した直後に `layoutRows()` を呼び、空ノードのテキストビューを表示状態にしてから first responder にする（以前は最初の 1 文字を入力するまでテキストビューが隠れたままで、空ノードの INSERT では行ハイライトだけが見えてキャレットが表示されなかった）。
- 現在行は薄いアクセント背景、`V`（ノード選択）の選択範囲はより濃い背景で示す。`v`（文字選択）の範囲は `RowView.setCharacterSelection(_:)` で行に渡し、`BulletRowView` / `CodeRowView` が `drawCharacterSelection(_:in:)` で `NSLayoutManager.enumerateEnclosingRects` の矩形にアクセント色の背景を描く（テキストビューの下に描くので文字はその上に表示される）。
- NORMAL モードでは現在行に **ブロックカーソル**（アクセント色の半透明矩形）を描く。位置は `NSTextView.layoutManager` の glyph 矩形から求め、行の `draw(_:)` でテキストの下に描く。空ノードでは本文の先頭に幅 8pt のカーソルを出す。VISUAL / INSERT 中は非表示。

### 3.2 フォーカスとキーイベント

- NORMAL / VISUAL では `OutlineEditorView` が first responder。`keyDown(with:)` でモーダルキーを処理する。
- INSERT では現在行の `RowTextView` が first responder。`RowTextView.keyDown` が Return / Shift+Return / Tab / Esc / Cmd+Enter / Cmd+Z / Backspace（先頭）を横取りし、それ以外は `super.keyDown` に渡す（日本語 IME はそのまま動く）。
- **日本語 IME 変換中（`hasMarkedText()`）の扱い**: `RowTextView` / `CodeTextView` の `keyDown` は、変換中は `Enter`（Return）・`Tab`・`Esc` をすべて `super.keyDown` に渡して IME に処理させる。これにより変換確定の `Enter` でノードが追加されたりコードに改行が入ったりせず、`Tab` で字下げされず、`Esc` はまず変換をキャンセルする。変換が終わった状態で押した `Enter` / `Tab` / `Esc` だけがアウトライナー／コード編集の操作になる。`jj` も変換中は発動しない。
- プレフィックス（`z` `g` `d` `c` `y` `r` `Ctrl+w`）は `pendingKeys` に保持し、`Keymap.hints(forPrefix:)` の結果をデリゲート経由でステータスバーに表示する（which-key）。未定義キーは `未定義: \`zq\`（? でキー一覧）` と表示するだけ。`z` に続くキーは `za` `zo` `zc` `zM` `zR` `zm` `zr`（折りたたみ）、`zz` `zt` `zb`（現在の行を画面の中央・上端・下端へスクロール）、`zi`（現在のノードにズーム。リーフでもそのノードだけの表示になる）。
- `OutlineEditorView.handlePrompt(kind:text:)` はコマンド / 検索プロンプトの確定を受け取る。`:vsplit` などで別ペインにフォーカスが移った場合は、そのフォーカスを奪い返さない。

### 3.2.1 NORMAL モードのカーソル位置

- 状態は `cursorColumn`（描画後テキストの UTF-16 オフセット）と `preferredColumn`（縦移動で記憶する希望列）。`j`/`k` などでノードを移ると `preferredColumn` を新しいノードの長さに丸めて使う。
- NORMAL モードの `x` はカーソル位置の文字を 1 文字削除する（INSERT には入らず、Undo 可）。箇条書きでは `RenderMapping` で描画位置から raw Markdown の文字範囲を求め、インライン装飾の中身やサロゲートペア（絵文字）も 1 文字として削除する。通常のコードブロックでは `codeCursorColumn` の位置を削除する（`file:` 参照は読み取り専用メッセージ）。削除後はカーソルを同じ桁に留め、末尾なら 1 文字前にクランプする。表・生テキストでは編集不可メッセージを出す。
- テキストオブジェクト: `d` / `c` / `y` の後に `i`（内側）または `a`（周囲含む）＋オブジェクトキーを押す。オブジェクトは `w`（単語。`isWordUnit` ベースで、`aw` は後続空白、末尾なら先行空白を含む）、`"` `'` `` ` ``（現在行の引用符ペア。エスケープされた引用符は無視）、`(` `)` `b`、`[` `]`、`{` `}` `B`（入れ子を数えて対応する括弧を探す）。箇条書きは `RenderMapping` でカーソル位置を raw Markdown に変換して範囲を求め、コードブロックは `codeCursorColumn` をそのまま使う。`d` は削除、`c` は削除して同じ位置から INSERT、`y` は範囲をクリップボードへコピー（ドキュメントは変更しない）。すべて Undo 可能で、`file:` 参照のコードブロックは読み取り専用。`Keymap.hints(forPrefix:)` は `"di"` のような複数トークンのプレフィックスにも対応し、`d` では `dd/dj/dk/di/da`、`di` では `w` のように段階表示する。
- `r{char}` はカーソル位置の 1 文字を次に押した 1 文字で置換する（NORMAL のまま、Undo 可）。箇条書きは `RenderMapping` の raw 範囲、コードブロックはサロゲートペアを考慮して 1 文字分を置換する。`file:` 参照・表・生テキストでは編集不可メッセージ。
- ノード内の文字移動は `h` `l`（1 文字ずつ左右、端では止まる）と `w` `b` `e` `0` `^` `$`。木の移動は `H`（親ノードへ。親がズーム範囲外なら何もしない）と `L`（折りたたんでいればまず展開し、開いていれば最初の子へ）。折りたたみは `za` / `zo` / `zc` / `zM` / `zR` / `zm` / `zr`。単語境界は英数字と `_`、サロゲートペア（絵文字など）を単語文字、空白を区切りとして扱う簡易版（Vim の記号まとまり単位の厳密な仕様までは未対応）。
- `InlineRenderer.renderMapping(_:)` が「描画後の文字 → 元の Markdown の UTF-16 オフセット」の対応表（`RenderMapping`）を返す。画像埋め込みは取り除かれ、`**` `*` `~~` `` ` `` やリンクの URL 部分は飛ばして、描画に残った文字だけが raw の連続区間に対応する。画像をまたぐプレーン文字列は連続区間に分割して記録する。
  - `i` はカーソル上の文字の raw 先頭、`a` はその文字の raw 末尾（閉じ `**` の手前など）へキャレットを置く。
  - `I` は描画後テキストの最初の空白以外、`A` は raw 末尾。
  - INSERT を抜けるときはキャレットの raw オフセットを `renderedOffset(forRawOffset:)` で描画位置に戻し、Vim と同じく「最後に入力した文字（キャレットの 1 文字前）」にカーソルを置く。
  - 行をダブルクリックしたときの挿入位置（描画後テキストの UTF-16 オフセット）も同じ対応表で raw に変換する。
- INSERT 中はステータスバーの位置表示にキャレットの列（`· 5列`）を追加する。NORMAL では `3/12 (25%)` のノード位置のみ。

### 3.2.2 INSERT モードを `jj` で抜ける

- `RowTextView.keyDown` が直前のキーが素の `j` だったかを覚えておき、続けてもう一度 `j` が押されたら、キャレット直前の `j` を 1 文字削除し、2 文字目は入力せずに `rowTextViewDidRequestEscape` を呼ぶ。Shift+J や IME 変換中、矢印キーなどを挟んだ場合は発動しない。

### 3.2.3 VISUAL モード（`v` 文字選択 / `V` ノード選択）

- `visualKind` で `.character`（`v`）と `.node`（`V`）を分ける。モード自体はどちらも `.visual`（ステータスバッジは `VISUAL`）。
- **文字選択（`v`）**: 現在のノード内だけを対象にする。箇条書きは `cursorColumn` / `visualAnchorColumn`（描画後テキストの UTF-16）、コードブロックは `codeCursorColumn` / `visualAnchorCodeColumn`。`h` `l` `w` `b` `e` `0` `^` `$` `G` `gg` でカーソルを動かして範囲を広げる（両端を含む）。`y` は選択範囲の raw Markdown（コードはコード文字列）をクリップボードへコピーし、カーソルを選択開始位置へ移して NORMAL に戻る。`d` / `x` は選択範囲を削除、`c` は削除して同じ位置から INSERT（コードブロックではコード編集）。`Esc` / `v` で解除、`V` でノード選択へ切り替え。箇条書きのコピー・削除は `RenderMapping` で描画位置から raw Markdown の範囲へ変換し、コードブロックの `file:` 参照は読み取り専用。表示は `characterSelectionRange(for:)` が現在行にだけ返し、`updateRowCursors()` 経由で行に反映する。
- **ノード選択（`V`）**: 従来の `v` の動作。`j` / `k` / `gg` / `G` で可視ノードの範囲を広げ、`d` / `x` で削除、`y` で Markdown コピー、`Esc` / `V` で解除、`v` で文字選択へ切り替え。`Tab` / `Shift+Tab` で選択ノードをまとめて字下げ・字上げする。
- **まとめて字下げ・字上げ**: `topLevelSelectedNodes(_:)` が選択ノードのうち祖先も選択されているものを除いたトップレベルのノードを選ぶ（親と子を両方選んでも、子は親の部分木として一緒に動く）。字下げでは、各トップレベル選択ノードについて同じ親の中で手前にある未選択の兄弟を探し（連続して選択された兄弟は、その先頭の直前の兄弟）、その兄弟の子の末尾へ移動する。これにより兄弟 B, C, D を選んで Tab すると A の子 `[B, C, D]` になる。字上げは下から上へ処理し、各ノードを親の兄弟として親の直後に挿入して順序を保つ。ズームルートを含む場合は拒否し、変更が 1 件もなければメッセージを出す。Undo スナップショットを 1 回積み、VISUAL（ノード選択）のまま選択を維持して再レイアウトする。

### 3.3 構造操作と Undo

- 構造操作（新規作成・分割・字下げ・移動・削除・貼り付け・チェックボックス・画像リサイズ）は、操作前に `undoStack` へドキュメントのスナップショットを積む（上限 200）。`redoStack` は新しい操作でクリア。
- 削除（`dd` / `dj` / `dk` / VISUAL の `d`）後のカレントは、**削除した範囲の直後にある可視ノード**（末尾を削除した場合は直前の可視ノード）にする。`reloadRows(resetCurrent: true)` は常に先頭ノードをカレントに戻してしまうため、削除後は `reloadRows()`（resetCurrent: false）を呼んで計算済みの `nextID` を維持する。ズーム中もズーム範囲内の可視ノードから選ぶ。
- INSERT 開始時にもスナップショットを積み、変更なしで終了したら取り除く。Enter でノードを分割したときは「分割前」のスナップショットが追加で積まれるため、Undo は「分割の取り消し」→「入力の取り消し」の順になる。
- 折りたたみは表示状態なので Undo の対象外（`session.mutate` で保存だけスケジュールする）。
- `Tab` / `Shift+Tab` は INSERT 中でも構造操作として実行し、キャレット位置を保ったまま同じ行の編集を続ける。

### 3.4 検索

- `/` でプロンプトを開き、`DocumentSearch.matchingNodeIDs` がドキュメント順にヒットしたノード ID を返す。ヒットが折りたたまれた祖先の下やズーム範囲外にあれば、祖先を展開し、必要ならズームをドキュメントルートへ戻してから移動する。
- ハイライトは `InlineRenderer` が描画時に検索語で背景色を付ける。コードブロック内はハイライトせず、ノード単位の移動のみ。

### 3.5 キー一覧の単一情報源（`Keymap.swift`）

- `KeyHint`（キー・トークン列・タイトル・説明・カテゴリ）の配列が、which-key ヒント、`?` ヘルプ、`:` コマンド候補の元データ。キーを足すときは `Keymap.all` に追加し、`OutlineEditorView` のハンドラにも対応する分岐を足す。

### 3.6 画像の表示と操作（`ImageAttachmentView`, `Lightbox`）

- 非同期ロード完了時に `onLoaded` → エディタの再レイアウト。ロード中・失敗時はプレースホルダを描く（失敗時はクリックで再試行）。
- 右端 18pt がリサイズハンドル。それ以外をクリックすると `ImageLightbox.show(image:title:parentWindow:)` を呼ぶ。
- **モーダルビューア**: タイトルバーも ❌ ボタンもない borderless の `NSPanel`（`canBecomeKey = true`、level `.modalPanel`）を、親ウィンドウの child window としてそのスクリーン全体に重ねる。タイトル・ズーム率・操作ヒントはキャンバスに直接描く。
  - 閉じる: どこでもシンプルクリック（ドラッグなしの mouseDown → mouseUp）、`Esc`、`Return`、`Space`。`acceptsFirstMouse` を true にして非アクティブ時でも 1 クリックで閉じられる。閉じると親ウィンドウへキーフォーカスを戻す（開く前の first responder を復元）。
  - ズーム: ホイール / ピンチでポインタ位置を中心に拡大縮小（アンカー直下の画像点が動かないよう offset を補正）。`+` / `-` キー、`0` で全体表示に戻す。倍率は fit の 0.5 倍〜16 倍（fit が小さい巨大画像では fit×8 まで）。
  - パン: 3pt 以上動かしたドラッグで画像を移動。画像が画面より小さいときは端から 48pt まで、大きいときは端 + 48pt までに制限。
  - パネルは `LightboxController` が 1 枚だけ作って再利用する。開くたびに NSWindow を作って壊すと、AppKit のウィンドウアニメーションの解放周りで落ちることがあったため（`animationBehavior = .none` も設定）。追加で child window にすると level が親と同じ 0 に戻るので、`addChildWindow` の後で `.modalPanel` を再設定する。
- 画像だけのノード（`![...](...)` のみ）は NORMAL で本文を空にして画像だけ表示する。

### 3.7 ファイル・フォルダ作成（`:touch` / `:mkdir`）

- FS メタファーに合わせて Unix 風のコマンド名にした。
  - `:touch <path>`: ワークスペース内に新しい Markdown ドキュメントを作成する（中身は `- ` の空ノード 1 つ）。作成後はそのドキュメントを現在のペインで開く。既に存在する `.md` なら作成せず開くだけ。
  - `:mkdir <path>`: ワークスペース内にフォルダを作成する（`createDirectory(withIntermediateDirectories: true)` で途中のフォルダも自動作成）。既に同名のフォルダがあれば「既に存在します」、同名のファイルがあれば「同じ名前のファイルがあります」と表示する。
- パスはワークスペースルートからの相対パス（先頭の `/` は無視）。`.md` 拡張子は付けても付けなくてもよい（`.md` 以外の拡張子は拒否）。`.` / `..`、隠しフォルダ（`.` 始まり）、先頭が `assets` のパスは拒否する。
- 成功したら `editorDidChangeWorkspace` デリゲートでサイドバーを再読み込みする。空フォルダも表示できるよう `Workspace.folderTree()` は空のフォルダも含めるよう変更した。
- `:touch` は `delegate.editor(self, didRequestOpenDocument:created.url, nodeID: nil, in: self)` で新しいドキュメントを開く。既存のドキュメントを開くのと同じ経路（`DocumentSession` の作成 → `OutlineEditorView.load`）を通る。
- `:` プロンプトの Tab 補完は `:touch` / `:mkdir` では既存のフォルダ（末尾に `/` を付ける）と、`:touch` では既存ドキュメントも候補にする。`Workspace.directoryPaths()` が `assets` と隠しフォルダを除いたフォルダ一覧を返す。

### 3.8 ズームのモデル（Dynalist / Workflowy 型）

> 当初は「ズームしたノードは表示せず、その子孫だけを表示する」実装にしていたが、それではズームの概念と合わないというフィードバックを受け、現在のモデルに変更した。

- `OutlineDocument.visibleNodes(under: rootID)` は、`rootID` が指定されたとき **そのノード自身を depth 0 の先頭行として返し**、折りたたまれていなければ子孫を depth 1 以下に続ける。`rootID == nil` のときは従来どおり全トップレベルノードを返す。
- ズームしたノード（ズームルート）は画面上に残り、選択・テキスト編集・チェックボックス・折りたたみ（`za` や行の三角クリック）ができる。ズーム直後はズームルート自身がカレントになる。
- **画面位置のスクロール**: `zz` / `zt` / `zb` は `scrollCurrentTo(_:)` で `NSScrollView.contentView` の `bounds.origin.y` を、現在行がビューポートの中央 / 上端 / 下端に来るよう設定する（`row.frame.midY - visibleHeight / 2` などを `0...max(0, canvas.height - visibleHeight)` にクランプし、`reflectScrolledClipView` で反映）。カレントノード・カーソル・ズームは変更しない。`layoutRows()` はキャンバスの高さを `max(本文の高さ, ビューポート高さ) + ビューポート高さ` にして本文の下に 1 画面分の余白を確保するため、短い文書でも最後の行を最上部にスクロールでき、余白もスクロールバー／ホイールで表示できる。ウィンドウの高さが変わったときも `layout()` が `lastLayoutHeight` の変化を検知して `layoutRows()` を呼び直す。
- **リーフでもズームできる**。子がないノードをズームすると、そのノード 1 行だけのビューになる。`zi` は子の有無を問わずズームし、すでにそのノードにズーム中なら「すでにこのノードにズームしています」と表示する。
- `zi` / `:cd <path>` / `:e <path>` はどれも `zoom(to:)` を通る。ズーム対象が折りたたまれていれば、子孫が見えるように展開してからズームする。
- `-`（`zoomOut`）は 1 段上のビューへ戻り、直前のズームルートをカレントとして選択する。親が折りたたまれていれば展開してから表示する。
- `H` は親ノードへ移動するが、**ズームルート上では親がビュー外にいるため `zoomOut` として働く**。`L` は折りたたんでいれば展開、開いていれば最初の子へ移動（ズームルートでも同じ）。
- ズームルートに対する構造操作（ビュー内に兄弟がいないため、そのままでは扱いが壊れるもの）:
  - `o` / `Enter`: 末尾に子ノードを追加。`O`: 先頭に子ノードを追加。INSERT 中にズームルートを編集中に `Enter` を押すと、左側のテキストはルートに残り、右側は新しい先頭の子ノードになる。
  - `p` / `P`: 末尾 / 先頭の子として貼り付け。
  - `Tab` / `Shift+Tab` / `J` / `K` / `dd` / `dj` / `dk`（VISUAL の `d` とまとめて字下げ・字上げを含む）: ビュー外の兄弟に影響してしまうため拒否し、「ズーム中のルートノードは〜できません（- でズームアウト）」と表示する。
  - INSERT 中の先頭 `Backspace`: ビュー外の前の兄弟と結合してしまうため何もしない。
- 折りたたみ系（`zM` / `zR` / `zm` / `zr`）はズームルート自身も対象に含める（`zM` でルート 1 行だけになり、`zr` で開いていく）。
- `revealAndSelectMatch`（検索）は、ズーム範囲外のヒットへ移動するときだけズームをドキュメントルートに戻す。ズームルート自身やその子孫は範囲内として扱う。

### 3.9 コードブロックの編集・テーマ・コピー

- **テーマ反転**: `Theme.codeBackground` はライトテーマで濃いスレート（`#1e2129`）、ダークテーマで明るい用紙色（`#eeede6`）になる動的カラー。コード用の文字色・キーワード・文字列・コメント・数値・型・関数・リンク色もすべて `Theme` の動的カラー（`codeTextColor` / `codeKeywordColor` / `codeFunctionColor` など）にし、ハイライタはそれらを使う。ブロック枠線は `codeBorderColor` の半透明。
- **ハイライタ**: `SyntaxHighlighter.highlight` の入口は 1 つのまま。`rust` / `rs` と `cpp` / `c++` / `cc` / `cxx` / `hpp` / `hxx` / `hh` / `ino` は `TreeSitterHighlighter`（`SwiftTreeSitter` + `tree-sitter-rust` + `tree-sitter-cpp`）でパースし、`highlights.scm` 相当のクエリのキャプチャ名を `Theme.code*` にマップする（キーワード、文字列・エスケープ、コメント、数値・定数、型・コンストラクタ・名前空間・ライフタイム、関数・マクロ・属性、`self`/`this` などのビルトイン変数）。クエリはアプリのリソースバンドルに依存しないよう Swift の文字列に埋め込んでいる。それ以外の言語やパース失敗時は従来の正規表現ハイライタにフォールバックする。
- **新規作成**: 箇条書きノードを編集中に `Shift+Enter` で改行しながら開きフェンス（```` ```swift ```` / `~~~` など）〜閉じフェンスを入力して INSERT を抜けると、`exitInsertToNormal()` の `convertTypedCodeBlockIfNeeded()` が `MarkdownDocument.parseFencedCodeBlock(_:)` で検証して `.codeBlock` ノードに変換する。コードだけのノードはそのノードを置き換え（既存の子がある場合はデータを失わないよう変換しない）、フェンスの前に見出し行があれば見出しを残した箇条書きの先頭の子コードブロックになる。閉じフェンスがない・後ろに非フェンス行がある場合は変換せず通常のテキストのまま（再読み込み時にパーサが処理する）。変換は INSERT 開始時の Undo スナップショットで 1 回の Undo により元のノードに戻せる。
- **編集（編集中だけ変換を一時的に戻す）**: 通常のコードブロック（`filePath == nil`）は NORMAL モードで `i` / `a` / `I` / `A`、またはダブルクリックで INSERT 編集に入る。INSERT 中はコードブロックとしての表示（背景・ヘッダ・ハイライト）をやめ、**元のリスト行と同じ見た目**（行頭のドット + 本文フォント）でフェンス付き Markdown（```` ```swift ```` / コード本体 / ```` ``` ````）をそのまま表示・編集する。`CodeRowView.beginEditing(caret:)` が `fencedSource()` を組み立て、`caret` はコード本体のオフセットとして開きフェンス行の長さを足して配置する。編集中はドキュメントを書き換えず、`Esc` / `jj` で `OutlineEditorView.commitCodeEditingIfNeeded(allowStay: true)` が `MarkdownDocument.parseFencedCodeBlock(_:)` で再解析し、成功すれば `.codeBlock` を更新して NORMAL に戻る（言語・本文を反映、`filePath` は nil のまま）。解釈できない場合はメッセージを出して INSERT のまま編集を続け、別ノードへの移動・タブ切り替えなどフォーカスが離れる場合は `allowStay: false` で元のコードに戻す。編集開始時に Undo スナップショットを積み、変更があれば確定後の `u` 1 回で元に戻る。コード本体でのキャレット位置は `pendingCodeCaretInContent` と `CodeRowView.contentOffset(forDraftCaret:)` でフェンスを除いたオフセットに変換して NORMAL のブロックカーソルへ引き継ぐ。ステータスバーの行・列は編集中はフェンスを含む下書き全体を基準に表示する（`editingTextForPosition`）。
  - `CodeRowView` の本文は `CodeTextView`（`NSTextView` サブクラス）。NORMAL では従来どおり等幅フォント・シンタックスハイライトで表示し、INSERT 中は生のフェンス付き Markdown を本文フォント・`textColor` で表示する。`allowsUndo = true` で編集中の `Cmd+Z` はネイティブ Undo、`Cmd+C` / `Cmd+V` もそのまま使える。
  - `CodeTextView.keyDown` が `Enter`（現在行の先頭空白を引き継いで改行）、`Tab`（4 スペース挿入）、`Shift+Tab`（現在行の先頭空白を最大 4 つ削除）、`Esc` / `jj`（NORMAL へ。`jj` は `RowTextView` と同じく直前の `j` を消して 2 文字目を飲み込む）、`Cmd+Z` / `Cmd+Shift+Z`（Undo / Redo）を処理する。日本語 IME 変換中の `Esc` は IME に渡す。
  - **NORMAL モードでのカーソルと単語移動**: コードブロックにも NORMAL 用のブロックカーソル（`codeCursorColumn`、UTF-16 オフセット）があり、`CodeRowView` が `layoutManager` の glyph 矩形から位置を求めてコード背景の上・テキストの下に半透明のアクセント色で描く。`h` `l`（1 文字）、`w` `b` `e`（単語。改行も空白として扱うので行をまたぐ）、`0` `^` `$`（現在行の行頭・最初の空白以外・行末）が効き、`codePreferredColumn` でノードをまたいだ列を記憶する。`i` / `a` はカーソル上の文字の前 / 後ろ、`I` は現在行の最初の空白以外、`A` は現在行の行末から編集を開始する（`codeCaretOffset(for:in:)`）。INSERT を抜けると、キャレットの直前の文字（最後に入力した文字）にカーソルが乗る。ステータスバーは NORMAL でもコードブロック上では `· 2行 5列` を表示する。
  - **NORMAL モードでの選択**: `CodeTextView` は NORMAL では `isEditable = false` / `isSelectable = true` / `isEditingMode = false`。クリックすると `rowDidRequestSelectPreservingFocus` でノードだけをカレントにし、フォーカスはテキストビューに残すのでドラッグ選択と `Cmd+C` がそのまま使える。NORMAL 中の非 Command キーは `onNormalKeyDown` → `rowDidRequestForwardNormalKey` で `OutlineEditorView.keyDown` に転送するので、選択中でも `j`/`k`/`v`/`i` などが普通に効く（Command キーは `super.keyDown` に渡して `Cmd+C` / `Cmd+A` をネイティブに処理）。ダブルクリックは `codeTextViewDidDoubleClick` でクリック位置の文字オフセットを求めて編集に入る（`file:` 参照は読み取り専用メッセージ）。`V`（ノード選択）では `CodeRowView` も `visualSelected` で背景を強調し、`v`（文字選択）ではコード内の文字範囲を `drawCharacterSelection` で強調する。
  - 入力のたびに `rowDidRequestCodeTextChange` → `session.mutate` で `codeBlock.content`（と `node.text`）を更新し、行の高さを再計算・自動保存。Undo は他の編集と同じスナップショット方式（INSERT 開始時に 1 つ積み、変更がなければ終了時に捨てる）。
  - ステータスバーの位置表示はコード編集中だけ `· 2行 10列` のように行・列で示す。
  - `file:` 参照のブロックは読み取り専用。`i` / `a` やダブルクリックをすると「ファイル参照のコードブロックは読み取り専用です（↗ から外部エディタで編集）」と表示する。
- **コピー**: ヘッダ右端に「コピー」ボタン（`copyButtonRect`）を描く。クリックで `NSPasteboard.general` に現在の内容（`file:` 参照ならライブなファイル内容）をコピーし、1.5 秒間「✓ コピー」表示に変える。ボタンはヘッダのレイアウト時に矩形を計算し、`mouseDown` でヒットテストする。ヘッダの言語名・ファイルリンクも `codeSecondaryTextColor` / `codeLinkColor` を使う。

### 3.10 表（Markdown パイプテーブル）

- モデル: `Node.Kind.table(Node.Table)`。`Table` は `header: [String]`、`alignments: [Node.ColumnAlignment]`（left / center / right）、`rows: [[String]]` を持つ。ノードの表示タイトルは `表: 項目 / Basic / Tab5` のようにヘッダーを並べたもの（パンくず・`:cd`・検索用）。
- パーサ: 行頭（インデント後）が `|` の連続行をテーブルとして読む。1 行目をヘッダー、2 行目を区切り行（`---` / `:---:` / `---:` / `:---`、列数一致が必須）として検証し、3 行目以降を本体行にする（列数が足りない行は空セルで埋め、多い分は切り捨て）。`\|` はセル内のリテラル `|` として扱う。区切り行が無いなど不正な場合はテーブルにせず、従来どおり継続行／生テキストとして保持する。リスト内では、その行より浅い直近の箇条書きの子としてぶら下げる（コードフェンスと同じ所有ルール）。トップレベルでも置ける。
- シリアライザ: ヘッダー行・区切り行（寄せ指定を反映）・本体行を `| a | b |` 形式で書き戻す。セル内の `|` は `\|` にエスケープし、改行は空白にする。子テーブルのインデントは親箇条書きの内容列（親のインデント + 2）。
- エディタからの作成: 箇条書きノードの編集中に `Shift+Enter` で改行してパイプテーブルを入力し、INSERT を抜ける（`Esc` / `jj`）と `OutlineEditorView.exitInsertToNormal()` が `convertTypedTableIfNeeded()` を呼ぶ。ノードのテキストが表ブロックだけなら `Node.Kind` を `.table` に置き換え（既存の子がある場合はデータを失わないよう変換しない）、表の前に見出し行があれば見出しを残した箇条書きの先頭の子として表ノードを挿入する。検証には `MarkdownDocument.parseTableBlock(_:)` を使い、表ブロックの後ろに非表行が残る場合は変換せずテキストのまま（再読み込み時にパーサが処理する）。変換は INSERT 開始時の Undo スナップショットで 1 回の Undo により元のノードに戻せる。
- 表示: `TableRowView`（`NodeRowView.swift`）。`InlineRenderer` でセル内のインライン装飾（太字・インラインコードなど）を描画し、ヘッダー行は `Theme.tableHeaderBackground` + 太字、本体行は `Theme.tableTextColor`、罫線は `Theme.tableBorder`。列幅は1行計測の自然幅を基本に、利用可能幅を超える場合は最小 44pt を保ちつつ比例縮小し、セル内は折り返して行高を計算する。列の寄せ指定は段落スタイルに反映。行の選択・`dd` / `yy` / 検索・ズームの対象になる。
- 表の編集（編集中だけ変換を一時的に戻す）: 表の行で `i` / `a` / `I` / `A` またはダブルクリックすると `OutlineEditorView.enterTableEditing(caret:)` が呼ばれ、`mode = .insert` で `TableRowView` 内の `TableTextView` に表の正規形 Markdown（`MarkdownDocument.serialize`）を表示して編集する。編集中はグリッドや表の枠を描かず、**元のリスト行と同じ見た目**（行頭のドット + 本文フォント `Theme.bodyFont`・`Theme.textColor`）で Markdown を表示し、テキスト量に応じて行高を再計算する。`Esc` / `jj` は `rowDidRequestEndTableEditing` → `commitTableEditingIfNeeded(allowStay: true)` を通り、`MarkdownDocument.parseTableBlock(_:)` で再解析できれば表ノードを更新して NORMAL に戻る。解析できない場合はメッセージを出して INSERT のまま編集を続けられる。他のノードへの移動・タブ切り替え・フォーカス移動で抜けた場合は `exitInsertToNormal()` が `allowStay: false` で呼び、不正な下書きは元の表に戻す。編集開始時に Undo スナップショットを積み、変更があれば確定後の `u` 1 回で元の表に戻る。編集中の `Cmd+Z` は `TableTextView` のネイティブ Undo、`Cmd+C` / `Cmd+V` もそのまま使える。
- テスト用に、環境変数 `XIAH_VALIDATE_MARKDOWN=<path>` を付けて `WorkspaceTests/testValidateExternalMarkdownWhenRequested` を実行すると、実在のワークスペース文書が正規形の Markdown と一致すること・`/moqumoqu/クリスマス` が解決できることを検証できる。

### 3.11 文字サイズの変更

- `Theme.bodyFontSize`（標準 15pt、11〜40pt）が唯一の基準値で、`bodyFont` / `bodyBoldFont` はそのまま、`codeFont` は `bodyFontSize * 13 / 15`（整数丸め）、`tableFont` / `tableHeaderFont` は `bodyFontSize * 12.5 / 15` で連動する。`bodyLineHeight` は本文フォントの ascender - descender + leading を切り上げて 4pt を足した値（標準 15pt で 22pt）で、空ノードの高さ・ブロックカーソル・折りたたみ／チェックボックスの縦位置もこれに追従する。コードブロックの最小高も `codeFont` の行高から計算する。
- `Theme.increaseBodyFontSize()` / `decreaseBodyFontSize()` は `fontSizeSteps`（11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 26, 28, 30, 32, 36, 40）を 1 段ずつ移動し、`resetBodyFontSize()` で 15pt に戻す。メニューの **表示 → 文字を大きく / 文字を小さく / 標準の文字サイズ**（`Cmd+=` / `Cmd+-` / `Cmd+0`）から呼ばれる。
- `MainWindowController.applyFontSizeChange()` は全タブ・全ペインの `OutlineEditorView.fontSizeDidChange()` を呼び、行を作り直して再レイアウトする。`fontSizeDidChange()` は INSERT 中なら一度 NORMAL に戻し、カレントノード・ズーム・カーソル位置は保ったまま、フォーカスがあったエディタだけフォーカスを戻す。ドキュメント（Markdown）は一切変更しない。
- 文字サイズは `WorkspaceState.bodyFontSize`（optional、旧状態ファイルでは nil = 標準 15pt）としてワークスペースごとに保存し、`MainWindowController.init` で行を作る前に復元する。

## 4. UI シェル（`XiahLinerUI`）

- `MainWindowController` がルートビューを持ち、**ステータスバーを下、その上をサイドバー（既定 220pt）+ 1pt の仕切り + 右領域** に手動フレームレイアウトで置く。右領域は `RightAreaView` で、上にタブバー（30pt）、下にペインコンテナを持つ。
- サイドバーの折りたたみは `Cmd+Shift+B`（表示メニュー）、`:sidebar`、仕切り線のダブルクリックで切り替える。折りたたむとサイドバーと仕切りを隠して右領域を全幅にし、戻すと記憶していた幅（ドラッグで変更可能、150pt〜ウィンドウ幅−420pt）に復元する。外側の分割は `NSSplitView` ではなく手動レイアウトにした（`NSSplitView` の `setPosition(0)` / 隠しビューでの折りたたみが安定して効かなかったため）。仕切りは `SidebarDividerView` がドラッグとダブルクリックを処理する。
  - ペイン領域の `NSSplitView` は `addSubview` を使うクラシック API。`addArrangedSubview` を使うと Auto Layout モードになり、固有幅を持たない分割ビューが 0 幅に潰れるため。
  - ステータスバーは内部だけ Auto Layout。which-key やプロンプトの表示で高さが変わると `onContentHeightChange` → `layoutRoot()` で `mainArea` を縮める。
- `PaneController` はパンくずバー（26pt）+ 内容（`OutlineEditorView` または `HelpPaneView`）。
- サイドバーは `NSOutlineView`（`.sourceList`）。ドキュメント選択でアクティブなエディタペインに開く。
- `StatusBarView` は which-key ボックス・プロンプト行・ステータス行（モードバッジ、カーソル位置、ヒント、メッセージ）を縦に持つ。カーソル位置は `OutlineEditorView.positionText`（`3/12 (25%)`、INSERT 中は `· 5列` 付き）を `didChangePosition` で受け取って更新する。プロンプトは `NSTextField` のフィールドエディタで、Enter / Esc / Tab をデリゲートで処理する。先頭の「:」ラベルと入力欄の文字は同じフォントサイズ（13pt）にして、`NSStackView.alignment = .firstBaseline` でベースラインを揃えている。
- ヘルプペインは `?` / `:help` で右に追加され、フォーカスは奪わない。ヘルプ内で Esc を押すと閉じてエディタに戻る。`Ctrl+w` でヘルプペインにフォーカスを移すこともでき、そこから `:q` は使えない（エディタに戻ってから閉じる）。
- メニュー: アプリ / ファイル（ワークスペースを開く、閉じる）/ 編集（元に戻す・やり直す・カット・コピー・ペースト・すべて選択）/ 表示（キー一覧、フルスクリーン）/ ウインドウ。
- ウィンドウ位置はマウスカーソルのあるスクリーンを基準に中央寄せ（複数ディスプレイ対応）。フレームの自動保存はまだしない。

### 4.1 タブ（ウィンドウレベル）

- `TabState`（`TabBarView.swift`）が 1 つのタブを表す: 専用の `NSSplitView`、`panes`、`activePane`、`helpPane`。ウィンドウ全体で `tabs: [TabState]` と `activeTabIndex` を持ち、`panes` / `activePane` / `helpPane` / `paneSplitView` はアクティブタブへの計算プロパティで従来のペイン処理をそのまま使う。
- 非アクティブタブの `splitView` はビュー階層から外して保持するだけなので、分割ペイン・ズーム位置・カレントノード・カーソル・Undo 履歴・ヘルプペインがタブごとに独立して保たれる。タブを切り替えると `installActiveTabView()` でアクティブタブの分割ビューを `paneContainer` に載せ替え、アクティブペインへフォーカスを戻す。開いていたプロンプト（`:` / `/`）はキャンセルする。
- **タブバー（`TabBarView`）**: 上部 30pt。各タブはタイトル（ドキュメント名、ズーム中は `note › ノート` のようにルートノード名を付ける）と `×` ボタン、右端に `+` ボタン。クリックで選択、`×` で閉じる、`+` で新規タブ。タイトルが長い場合は切り詰め、タブが多いときは幅を縮めて収める。`activePane` がヘルプペインのときは「キー一覧」と表示する。
- **キーボード / メニュー**: `AppDelegate` の「タブ」メニューに、新しいタブ `Cmd+T`、タブを閉じる `Cmd+W`（タブが 1 つなら `performClose:` でウインドウを閉じる）、次のタブ `Cmd+Shift+]`、前のタブ `Cmd+Shift+[`、タブ1〜9 `Cmd+1`〜`Cmd+9` を置く。ファイルメニューの「ウインドウを閉じる」は `Cmd+Shift+W` に変更。エディタからは `gt` / `gT`（`g` プレフィックス）、`:tabnew [path]` / `:tabclose` / `:tabnext` / `:tabprevious` がデリゲート経由で同じ処理を呼ぶ。
- `:tabnew` は引数なしならアクティブなドキュメントとズーム位置を複製して開く（`:vsplit` のタブ版）。パス指定ならそのドキュメント / ノードを新しいタブで開く。`:tabclose` と `×` は最後の 1 つのタブを閉じない（メッセージを表示）。
- `Cmd+T` 相当の処理は `MainWindowController.newTabFromMenu()`、`Cmd+W` は `closeTabOrWindowFromMenu()`、`Cmd+1..9` は `selectTabFromMenu(index:)` が担当し、テストからも同じ入口を呼ぶ。
- **INSERT 状態の持ち越し防止**: エディタが INSERT / VISUAL のまま `editor.focus()`（コンテナビューにフォーカス）を呼ぶと、テキストビューが first responder でなくなり、入力も Tab も Esc も効かない「見かけ上 INSERT」の状態になる。これを防ぐため、タブ切り替え・新規タブ・タブを閉じる・ワークスペース切り替えの前に `endEditingModesInActiveTab()`（各ペインの `OutlineEditorView.endEditingModes()`）を呼んで NORMAL に戻す。`PaneController.focus()` と `focusActivePane()` も、モードが NORMAL でなければ `endEditingModes()` してからフォーカスする。現在のタブ番号を押したとき（`index == activeTabIndex`）は何もしない（INSERT 中のフォーカスを奪わない）。メニューからヘルプを開くときも `endEditingModes()` してからフォーカスする。

### 4.2 ワークスペース状態の保存と復元（最後に開いたタブ構成）

- **保存先**: `WorkspaceStateStore`（`XiahLinerCore/WorkspaceState.swift`）が、ワークスペースのルートパスの SHA-256 をファイル名にして `~/Library/Application Support/com.supurazako.xiahliner/workspaces/<hash>.json` へ保存する。Markdown ファイルやワークスペース内には何も書かない。JSON は `WorkspaceState`（`version` / `tabs` / `activeTabIndex` / `sidebarWidth` / `sidebarCollapsed` / `windowFrame` / `bodyFontSize`）で、各タブは `SavedTabState`（`panes` と `activePaneIndex`）、各ペインは `SavedPaneState`（`document` 相対パス、`zoomPath` タイトル列と `zoomIndices`、`currentPath` タイトル列と `currentIndices`）を持つ。ノードは Markdown に ID を書かないため、インデックスパスを優先し、壊れていればタイトル列から `PathResolver.findNode` で解決する。
- **保存タイミング**: `refreshTabBar()`（タブ・ペイン・ズーム・ドキュメント・フォーカス変化）で 0.5 秒デバウンスの `scheduleStateSave()`。`saveAll()`（ウインドウを閉じる・`Cmd+Q`・ワークスペース切り替えの直前）では `saveStateNow()` を即時実行し、未保存の変更も取りこぼさない。
- **復元**: `MainWindowController.init` で状態を読み込み、(1) 保存された `windowFrame` が現在のどのスクリーンの `visibleFrame` とも十分重なる場合だけウインドウ位置・サイズを復元（外れていればマウスのあるスクリーンに中央寄せ）、(2) `sidebarWidth` / `sidebarCollapsed` と `bodyFontSize` を最初のレイアウト前に反映、(3) `restoreState(_:)` が各タブ・各ペインを `makeEditorPane` で作り、`OutlineEditorView.restorePosition(zoomNodeID:currentNodeID:)` でズームとカレントノード（折りたたまれた祖先は展開、カレントがズーム範囲外ならズーム解除）を戻す。存在しないドキュメントはスキップし、1 つも復元できなければ通常どおり `openInitialDocument()`。復元後は `activeTabIndex` とタブごとの `activePaneIndex` を反映してフォーカスを移す。
- ヘルプペインは保存・復元の対象外（次回起動時は閉じた状態）。復元中はまだ `tabs` に入っていないエディタからデリゲート通知が来るため、`pane(for:)` と `isActive(_:)` は `tabs` が空なら何もしない。
- 状態ファイルはテスト用に `WorkspaceStateStore(directory:)` で保存先を差し替えられる。UI テストの `tearDown` では既定ストアのファイルも削除する。

## 5. テスト

- `XiahLinerCoreTests`（34 件）: Markdown のパース・ラウンドトリップ、生ブロック保持、表（パイプテーブル）のパース・寄せ指定・エスケープ・不正時のフォールバック・単独ブロック解析、フェンスコードブロック単独ブロック解析、ツリー操作、可視ノード（ズームルートを含む）、パス解決、画像 URL 抽出・幅変更、検索、ワークスペース、保存、デバウンス自動保存、ライブ参照スナップショット、ワークスペース状態の保存・読み込み・破損耐性、外部文書の正規形検証（環境変数指定時）。
- `XiahLinerEditorTests`（99 件）:
  - `EditorKeyTests`（79 件）: オフスクリーンの `NSWindow` にエディタを載せ、実際の `NSEvent` を first responder に送ってキー操作を検証。日本語 IME 変換中（marked text）の Enter / Tab がノード追加・字下げにならないこと、表ノードの描画高・選択・コピー・削除・Undo、ノード内で入力したパイプテーブルの `Esc` 時の表ノード化（表のみ／見出しの子表）と Undo、ノード内で入力したフェンスコードブロックの `Esc` 時のコードブロック化（コードのみ／見出しの子）と Undo、リスト／コードブロックの途中カーソルからの `Esc` とカーソル位置維持、コードブロック編集のフェンス表示・検証・フォーカス離脱時の復元、表のその場編集（`i` で Markdown 編集・行追加・寄せ指定維持・`Esc` でグリッド更新・Undo・不正な下書きの継続と修正）、文字サイズ変更時の行高再計算とドキュメント不変、`x` による文字削除（インライン装飾内・絵文字・コードブロック・Undo）、テキストオブジェクト（`diw`/`daw`/`ciw`/`caw`/`yiw`・引用符・入れ子括弧・コードブロック）、`r` 置換、`v` の文字選択（コピー・削除・変更・コードブロック・`V` との切替）、`V` のノード選択とまとめて字下げ・字上げ・Undo も検証。移動・折りたたみ・zm/zr・`zi` ズーム（ルート自身の表示、リーフのズーム、ネスト、ズームルート上の操作制限）・`zz`/`zt`/`zb` のスクロール位置（短い文書でも最終行を最上部にできること）・字下げ・移動・INSERT 入力（空ノードのキャレット表示・空ノードの行高を含む）・分割・結合・`jj`・Undo/Redo・yank/paste/delete・VISUAL・チェックボックス・`:cd` ズーム・`:e`/`:vsplit`・`:touch`/`:mkdir`（作成・既存・検証エラー）・`gt`/`gT` と `:tabnew`/`:tabclose` のデリゲート・`:sidebar`・検索・画像 URL / スクショ貼り付け・画像リサイズ・ライブ参照の追従・行高・NORMAL カーソル（`h`/`l`/`w`/`b`/`e`/`0`/`^`/`$`、`H`/`L` の木移動、列記憶、Markdown 構文をまたぐ `i`/`a`/`I`/`A`、位置表示）・コードブロック編集（INSERT 編集、`jj`、Enter の自動インデント、Tab / Shift+Tab、Undo/Redo、ダブルクリック位置、`file:` 参照の読み取り専用、コピーボタン、NORMAL でのテキスト選択とキー転送、VISUAL モードのハイライトとコピー、コードブロック内のカーソルと単語移動 `w`/`b`/`e`/`0`/`^`/`$`・行をまたぐ移動・カーソル基準の `i`/`a`/`I`/`A`）。
  - `ThemeTests`（1 件）: 文字サイズの段階移動・クランプ・リセットと、本文／コード／表フォント・行高の連動。
  - `LightboxTests`（8 件）: モーダルビューアがタイトルバー/❌ボタンなしで開くこと、クリック・Esc・Return・Space で閉じること、フォーカス復元、ポインタ基準ズームとクランプ、ドラッグで閉じずにパンできること、`+`/`-`/`0`、パネル再利用。
  - `InlineRendererTests`（7 件）: 描画テキストと raw Markdown のオフセット対応（太字・斜体・取り消し線・コード・リンク・画像埋め込み）。
  - `SyntaxHighlighterTests`（4 件）: Rust / C++ が Tree-sitter でキーワード・文字列・コメント・数値・型・関数・属性・プリプロセッサ・ライフタイム・メソッド呼び出しまで正しい色になること、Rust の文字リテラルとライフタイムの区別、その他の言語が正規表現ハイライタにフォールバックすること。
- `XiahLinerUITests`（18 件）: `MainWindowController` を組み立て、レイアウト（サイドバー幅・ステータスバー高・エディタ幅・タブバー高）、タブ構成・分割ペイン・ズーム位置・カレントノード・サイドバー幅／折りたたみ・文字サイズの再起動復元、メニューからの文字サイズ変更とフォーカス維持、which-key の内容、プロンプトと Tab 補完（`:touch` / `:mkdir` のフォルダ・ドキュメント補完を含む）、ヘルプペイン、分割ペインの独立ズームとフォーカス移動、サイドバーからのドキュメント切り替え、`:touch` / `:mkdir` のサイドバー反映と新規ドキュメントの自動保存、位置表示、タブ（`Cmd+T` 相当の新規タブ、`Cmd+1..9` 相当の切り替え、`gt`/`gT`、タブごとの分割・ズーム保持、タブバーのクリック・`×`・`+`、最後のタブの保護、プロンプトのキャンセル）、サイドバーの折りたたみ・復元と幅の記憶（`Cmd+Shift+B` 相当と `:sidebar`）、INSERT 中のタブ切り替え・新規タブ・現在タブ選択・ヘルプ開閉でフォーカスとモードが壊れないこと（入力・Esc が効き続けること）を検証。
- `XIAH_SNAPSHOT_PATH` を設定すると `testSnapshotWhenRequested` が `cacheDisplay` でウィンドウの PNG を書き出す（README の画像はこれで生成）。

## 6. 判断の記録

- **SwiftUI ではなく AppKit**: キーイベントと first responder を直接制御したかったため。SwiftUI を挟まず、ウィンドウ・サイドバー・ステータスバーも AppKit で書いている。
- **行ごとの `NSTextView`**: 1 つの巨大なテキストビューでリッチテキストと画像を扱うより、ノード単位の構造操作・高さ計算・モーダルキー処理が単純になる。数百ノードまでは快適。1 万ノード規模を狙う場合は行ビューの再利用や仮想化が必要。
- **TextKit 1**: TextKit 2 は `NSTextView` の一部 API がまだ過渡期で、`layoutManager.usedRect` による高さ計算が確実な TextKit 1 を選んだ。
- **シンタックスハイライト**: Rust と C++ は Tree-sitter（`SwiftTreeSitter` + 公式の `tree-sitter-rust` / `tree-sitter-cpp` パーサ）で高精度にハイライトする。Splash は Swift 専用のため採用せず、Highlightr は JavaScriptCore + highlight.js でバンドルが重くメンテナンスも終了しているため見送った。その他の言語は自前の正規表現ハイライタ（依存なし）を使い、`SyntaxHighlighter` の API の裏に閉じ込めてある。
- **Undo はスナップショット方式**: 実装が単純でバグが入りにくい。ノード数が大きくなったら差分ベースに置き換える余地がある。
- **`:split` は左右分割**: 単一 `NSSplitView` では縦横混在を扱いにくいため、v0.1.0 では両コマンドとも左右分割にしている。上下分割はペインを再帰的な分割ツリーにする必要がある。
- **カーソルは描画後テキスト基準**: NORMAL モードのカーソルは「見えている文字」の上に置き、INSERT へ入るときだけ `RenderMapping` で raw Markdown のオフセットに変換する。生の `**` や URL の上にカーソルが乗る不自然さを避けつつ、`a` で閉じ `**` の手前に正しく挿入できる。
- **画像ビューアはモーダル一択**: タイトルバー付きのユーティリティウィンドウは ❌ を押さないと閉じられず体験が悪い、というフィードバックを受けて、❌ のない全画面モーダル（クリック / Esc で閉じる・ホイールでズーム・ドラッグでパン）に置き換えた。
- **`h`/`l` はカーソル移動、木の移動は `H`/`L`**: 当初は `h`/`l` を折りたたみ・親子移動に割り当てていたが、「カーソル位置は `h`/`l` でも動かしたい」というフィードバックで、Vim 標準どおり 1 文字左右の移動に変更し、木の移動を `H`（親へ）/`L`（最初の子へ）へ移した。折りたたみは `za`/`zc`/`zo` に集約。
- **ズームは「ノードをルートとして残す」方式**: 最初はズームしたノードを表示せず子孫だけを見せていたが、ズームの概念と違うという指摘を受けて、Dynalist / Workflowy と同じくズームしたノード自身を一番上の行に残す方式へ変更した（§3.8）。リーフもズームでき、ズームルート上の構造操作は子の追加を除き拒否する。

## 7. 次にやるなら

1. `:tutorial` 練習帳（`Keymap` の説明文をお題に使う）とヒントモード
2. 上下分割（分割ツリー化）、折りたたみ状態・ペイン配置の永続化
3. フル Vim 文法の拡充（テキストオブジェクト、カウント、`.` リピート、`ciw` など）
4. パス参照・バックリンク（`[[/path]]`、ノード ID の Markdown 埋め込み）
5. 画像のローカル固定（リモート画像を `assets/` にコピー）、ページ URL の `og:image` 対応
6. ワークスペース全体検索（`:grep`）、HTML/PDF 書き出し、Marp 変換
7. `img.supurazako.com` へのアップロード連携（URL スキームまたは API トークンを設定に持つ）
8. 大規模ドキュメント向けの行仮想化・検索インデックス
