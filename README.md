# XiahLiner

**Markdown ファイルを、Vim のキーと FS のパス感覚で操作する、ローカルファーストの macOS ネイティブ・アウトライナー。**

- データは手元の Markdown ファイル群。アカウントもクラウドも不要。
- Dynalist をベースにした箇条書きアウトライナーに、Vim 風のモーダル操作と、Linux のファイルシステムのようなパス・ズームを組み合わせました。
- 画像は URL を貼るだけで表示され、ローカルにキャッシュされるのでオフラインでも見られます（`img.supurazako.com` の WebP など）。
- コードはファイルを参照して常に最新の内容を表示できます。
- **Vim を覚えながら使える**: プレフィックスキー（`z` `g` `d` `y` `Ctrl+w`）を押すと、続けて押せるキーが画面下に表示されます。`?` でキー一覧を開いたまま試せます。

![XiahLiner のスクリーンショット](docs/images/screenshot.png)

## 必要な環境

- macOS 14 (Sonoma) 以上
- Xcode 26 / Swift 6.2（Swift Package Manager でビルドします）

## ビルドと起動

```bash
# アプリバンドルを作って起動する（おすすめ）
./scripts/bundle.sh release
open build/XiahLiner.app

# 開発中はそのまま実行でも可
swift run XiahLiner

# テスト
swift test
```

初回起動時は `~/Documents/XiahLiner/` がワークスペースとして作られ、`welcome.md` が生成されます。
別のフォルダを使いたいときは、メニューの **ファイル → ワークスペースを開く…**（`Cmd+Shift+O`）から選んでください。

## 主な機能

### アウトライナー

- `Tab` / `Shift+Tab` で字下げ・字上げ（`INSERT` モードでも有効）
- `Enter` で新しいノードを作成、`Shift+Enter` でノード内改行、先頭で `Backspace` すると前の兄弟と結合
- 折りたたみ（`za` `zo` `zc` `zM` `zR`）と、**深さレベル単位の一括折りたたみ**（`zm` / `zr`）
- **ノードズーム**: `zz` で現在のノードにズームイン。**ズームしたノード自体が一番上の行として残り**、その子孫だけが表示されます（Dynalist / Workflowy と同じ感覚。子がないノードでも、そのノードだけの表示になります）。`:cd /work/article/主張` のようにパス指定でもズームできます。パンくずが `pwd` の代わりになり、`-`（またはズーム中のルートで `H`）で 1 段上へ戻ります。ズーム中のルートでは `o` / `O` / `Enter` が子ノードの追加、`Tab` / `Shift+Tab` / `J` / `K` / `dd` は無効です
- **分割ペイン**: `:vsplit`（または `:split`）で左右に分割し、ペインごとに独立してズームできます。`Ctrl+w h/j/k/l` で移動
- **ファイルとフォルダの作成**: `:touch work/idea` で新しい Markdown ドキュメント（`work/idea.md`）を作成して開きます。`:mkdir work/notes` でフォルダを作成（途中のフォルダも自動作成）。どちらもサイドバーに即反映され、`Tab` で既存のフォルダ・ドキュメントを補完できます
- **サイドバーの折りたたみ**: 左のファイル一覧は **`Cmd+Shift+B`**（または `:sidebar`、仕切り線のダブルクリック）で隠したり戻したりできます。仕切り線をドラッグすると幅を変更でき、折りたたむ前の幅は記憶されます
- **タブ**: 画面上部のタブバーで複数のビューを切り替えられます。**`Cmd+T`** で新しいタブ（現在のドキュメントとズーム位置を引き継ぐ）、**`Cmd+W`** でタブを閉じる（最後の1つならウインドウを閉じる）、**`Cmd+1`〜`Cmd+9`** で左から N 番目のタブへ移動。`Cmd+Shift+[` / `]` や `gt` / `gT` でも前後のタブへ移動できます。タブごとに分割ペイン・ズーム位置・ヘルプペインを独立して保持します
- **NORMAL モードのブロックカーソル**: 文字単位のカーソル位置を表示し、`h` `l` で 1 文字ずつ左右に、`w` `b` `e` `0` `^` `$` で単語・行端へノード内を移動できます。`H` で親ノードへ、`L` で最初の子へ（折りたたんでいれば展開）。`j`/`k` でノードをまたぐときは列を記憶し、`i` `a` `I` `A` はカーソル位置を基準に編集を始めます。ステータスバーに `3/12 (25%)` のような現在位置と、INSERT 中の列も表示します
- **INSERT モードを `jj` で抜ける**: `Esc` と同じく NORMAL に戻ります（2 文字の `j` は入力されません）
- 標準セットの装飾: 太字・斜体・取り消し線・インラインコード・リンク・チェックボックス（`Cmd+Enter`）・コードブロック
- 文書内検索（`/` `n` `N`）
- サブツリーを Markdown としてコピー（`yy` / Visual モードの `y`）、クリップボードから貼り付け（`p` / `P`）
- デバウンス付き自動保存、アトミック書き込み、外部編集の再読み込み、Undo/Redo（`u` / `Ctrl+r` / `Cmd+Z`）
- ライト / ダークはシステムに追従

![ノードズーム（zz）](docs/images/zoom.png)

![タブバー](docs/images/tabs.png)

![サイドバーを隠した状態](docs/images/nosidebar.png)

### 画像

- 画像 URL を `INSERT` モードで貼り付ける（`Cmd+V`）と、その場に画像が表示されます
  例: `https://img.supurazako.com/Ar7ZL7J1.webp`（直接画像 URL なら拡張子・Content-Type で判定）
- 一度表示した画像は `~/Library/Caches/com.supurazako.xiahliner/images/` にキャッシュされ、オフラインでも表示できます
- 画像右下のハンドルをドラッグして幅を変更（Markdown には `<img src="..." width="320" alt="...">` として保存）
- 画像をクリックすると**全画面モーダル**で拡大表示します。❌ボタンやタイトルバーはなく、**どこでもクリック（または `Esc` / `Enter` / `Space`）で閉じる**だけ。ホイールやピンチでポインタ位置を中心にズーム、ドラッグで移動、`+` `-` でズーム、`0` で全体表示に戻ります
- スクリーンショットなどの生画像を `Cmd+V` すると、アップロードせずワークスペースの `assets/` に保存して相対パスで埋め込みます

![モーダル画像ビューア](docs/images/lightbox.png)

![画像とコードブロック](docs/images/code.png)

### コードブロックとファイルのライブ参照

- フェンスコードブロックはシンタックスハイライト付きで表示されます（Swift / Rust / Go / JS / TS / Python / JSON / SQL など）
- info string に `file:相対パス` を書くと、そのファイルの**最新の内容**を表示します。ファイルが更新されると自動で追従し、保存時にはスナップショットが Markdown 側にも書き戻されます

````markdown
- コード例
  ```swift file:../src/main.swift
  // ここには最新のスナップショットが入ります（表示時は常にファイルを読みます）
  ```
````

### Vim を覚えながら使える仕組み

- **which-key ヒント**: `z` や `g`、`d`、`y`、`Ctrl+w` を押した直後、続けて押せるキーと説明が下部に表示されます
- **モード表示**: ステータスラインに `NORMAL` / `INSERT` / `VISUAL` を色分け表示し、モードごとの操作ヒントを常時表示
- **`?` / `:help`**: カテゴリ別のキー一覧を右のペインに開きます。開いたままキーを試せます（`Esc` で閉じる）
- **`:cd` / `:e` の Tab 補完**: コマンド名と、ワークスペース内のドキュメント・ノードのパスを補完します
- **未定義キーのフィードバック**: 割り当てのないキーを押すと「未定義: `zz`（? でキー一覧）」と表示。壊れることはありません

![which-key ヒント](docs/images/whichkey.png)

![キー一覧](docs/images/help.png)

## キー操作の早見表

| 操作 | キー |
|---|---|
| 編集を開始（カーソルの前 / 後ろ） | `i` / `a` |
| 編集を開始（先頭 / 行末） | `I` / `A` |
| NORMAL に戻る | `Esc`（INSERT 中は `jj` でも可） |
| 上下のノードへ / 先頭・末尾へ | `j` `k` / `gg` `G` |
| 前後の兄弟へ | `{` `}` |
| カーソルを 1 文字左 / 右へ | `h` / `l` |
| 親ノードへ / 最初の子へ | `H` / `L` |
| ノード内のカーソル移動（単語・行端） | `w` `b` `e` `0` `^` `$` |
| 新規ノード（下 / 上） | `Enter` or `o` / `O` |
| 字下げ / 字上げ | `Tab` / `Shift+Tab`（INSERT でも可） |
| ノードを上下に移動 | `J` / `K`（`Alt+Shift+↓↑` も可） |
| 折りたたみ | `za` `zo` `zc` `zM` `zR` `zm` `zr` |
| 削除（切り取り） | `dd` `dj` `dk`（Visual では `d`） |
| コピー（Markdown） | `yy` `yj` `yk`（Visual では `y`） |
| 貼り付け（下 / 上） | `p` / `P` |
| チェックボックス切替 | `Cmd+Enter` |
| Undo / Redo | `u` / `Ctrl+r`（`Cmd+Z` / `Cmd+Shift+Z`） |
| Visual モード | `v`（`j`/`k` で範囲、`d` / `y`、`Esc` で解除） |
| 検索 | `/` `n` `N`（`Esc` でハイライト解除） |
| 現在のノードにズーム | `zz` |
| ズームイン / アウト | `:cd <path>` / `-` |
| 現在地 | `:pwd`（パンくず表示） |
| ドキュメントを開く | `:e <path>`（サイドバーをクリックでも可） |
| 新しいファイルを作る | `:touch <path>`（例: `:touch work/idea` → `work/idea.md` を作成して開く） |
| フォルダを作る | `:mkdir <path>`（例: `:mkdir work/notes`） |
| 分割 / ペイン移動 / 閉じる | `:vsplit` `:split` / `Ctrl+w h j k l w` / `:q` |
| 新しいタブ | `Cmd+T`（またはタブバーの `+`、`:tabnew [path]`） |
| タブを閉じる / ウインドウを閉じる | `Cmd+W`（最後の1つならウインドウを閉じる）/ `Cmd+Shift+W` |
| タブの切り替え | `Cmd+1`〜`Cmd+9` / `Cmd+Shift+[` `]` / `gt` `gT`（またはタブをクリック） |
| サイドバーの折りたたみ / 復元 | `Cmd+Shift+B` / `:sidebar`（仕切り線のダブルクリックでも可） |
| 保存 / ヘルプ | `:w` / `?` or `:help` |

コマンドラインでは `Tab` で補完できます（例: `:cd /wel` → `:cd /welcome` → `:cd /welcome/XiahLiner へようこそ`）。

## データ形式

ワークスペースは普通のフォルダです。1 つの `.md` ファイルが 1 つのドキュメントで、中身は 2 スペースインデントの箇条書きです。

```markdown
- タイトル
  - 主張
    - **重要** な点と [参考](https://example.com)
    - [ ] 未完了のタスク
    - [x] 完了したタスク
  - コード例
    ```swift file:../src/main.swift
    let value = 42
    ```
  - 図
    <img src="https://img.supurazako.com/Ar7ZL7J1.webp" width="360" alt="図">
```

- 箇条書き以外の Markdown（見出しや段落など）は「生ブロック」としてそのまま保持され、保存しても失われません
- 折りたたみ状態やペイン配置などの表示状態は Markdown には書き込まず、アプリ側で管理します
- 画像キャッシュは `~/Library/Caches/com.supurazako.xiahliner/images/`、ペーストした画像はワークスペースの `assets/` に保存されます

## プロジェクト構成

```
Sources/
  XiahLinerCore/    モデル・Markdown パーサ/シリアライザ・ワークスペース・画像キャッシュ・パス解決・検索
  XiahLinerEditor/  アウトライナーエディタ（AppKit）・モーダルキーエンジン・インライン描画・ハイライト・ヘルプ
  XiahLinerUI/      ウィンドウ・サイドバー・ペイン・ステータスバー（which-key / コマンドライン）
  XiahLinerApp/     main.swift（実行ファイル）
Tests/
  XiahLinerCoreTests/    Markdown ラウンドトリップ、ツリー操作、パス解決、画像 URL、検索、保存
  XiahLinerEditorTests/  キー操作、INSERT 編集、Undo/Redo、ズーム、検索、画像貼り付け、ライブ参照
  XiahLinerUITests/      ウィンドウ構築、which-key、プロンプト、補完、ヘルプペイン、分割ペイン、サイドバー
docs/
  requirements.md   ヒアリングでまとめた要件定義
  design.md         設計メモ
  images/           README 用のスクリーンショット
scripts/bundle.sh    build/XiahLiner.app を作るスクリプト
```

テストは `XIAH_SNAPSHOT_PATH=/some/dir swift test --filter testSnapshotWhenRequested` のように環境変数を付けると、オフスクリーンのスクリーンショットを書き出せます。

## 現在の制限とこれから

v0.1.0 は「普段使いを始められる MVP」です。以下は意図的に後回しにしています（詳細は [docs/requirements.md](docs/requirements.md) の P1 / P2）。

- フル Vim のテキストオブジェクト（`ciw` など）、カウント、マクロ、名前付きレジスタは未実装。NORMAL カーソルの単語移動（`w` `b` `e`）は英数字・`_`・空白を単位にした簡易版です
- 画像ビューアはアプリのウィンドウに重なる全画面モーダルです（別モニタには出せません）
- `:split` は現在は左右分割として開きます（上下分割は未実装）
- パス参照（`[[/work/article/主張]]`）・バックリンク・シンボリックリンク的な別名は未実装
- ファイル・フォルダの作成は `:touch` / `:mkdir` のみ。削除・リネーム・移動のコマンドは未実装です（Finder で操作してください）
- `:tutorial` 練習帳、ヒントモード、キーマップのカスタマイズは P1
- `img.supurazako.com` への自動アップロードは未実装（URL 参照とローカル `assets/` 保存のみ）
- タグ・色・表・数式、ワークスペース全体検索、HTML/PDF 書き出し、同期は未実装

## ライセンス

MIT OR Apache-2.0 のデュアルライセンスです（[LICENSE-MIT](LICENSE-MIT) / [LICENSE-APACHE](LICENSE-APACHE)）。
