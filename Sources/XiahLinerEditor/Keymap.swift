import Foundation

/// One entry in the keymap. The same table drives the `?` help pane, the `:` completions,
/// and the which-key popup shown while a prefix key (`z`, `g`, `d`, `y`, `Ctrl+w`) is pending.
public struct KeyHint: Equatable, Sendable {
    public let keys: String
    /// Normalized key tokens, e.g. ["z", "a"] or ["ctrl+w", "h"].
    public let sequence: [String]
    public let title: String
    public let detail: String
    public let category: String

    public init(keys: String, sequence: [String], title: String, detail: String, category: String) {
        self.keys = keys
        self.sequence = sequence
        self.title = title
        self.detail = detail
        self.category = category
    }
}

public enum Keymap {

    public static let categories: [String] = [
        "モード", "移動", "編集", "VISUAL", "折りたたみ", "ズーム・パス", "ペイン", "タブ", "検索", "コマンド", "学習"
    ]

    private static func h(
        _ keys: String,
        _ title: String,
        _ detail: String = "",
        category: String,
        sequence: [String]? = nil
    ) -> KeyHint {
        let tokens = sequence ?? [keys.lowercased()]
        return KeyHint(keys: keys, sequence: tokens, title: title, detail: detail, category: category)
    }

    public static let all: [KeyHint] = [
        // モード
        h("i", "編集を開始（カーソルの前から）", "INSERT モードへ。Esc または jj で NORMAL に戻る", category: "モード"),
        h("a", "編集を開始（カーソルの後ろから）", "INSERT モードへ", category: "モード"),
        h("I", "先頭（最初の空白以外）から編集", "カーソルがどこにあっても行頭側から入力", category: "モード"),
        h("A", "行末から編集", "カーソルがどこにあっても末尾から入力", category: "モード"),
        h("Esc", "NORMAL に戻る / プレフィックスを取消", "INSERT のときは NORMAL へ。検索ハイライトも消す", category: "モード"),
        h("jj", "INSERT モードで NORMAL に戻る", "Esc と同じ。j を 2 回押す Vim の定番マッピング", category: "モード"),
        h("v", "VISUAL モード（文字選択）", "ノード内の文字を h/l/w/b/e/0/^/$ で選択。y コピー・d 削除・c 変更・Esc 解除", category: "モード"),
        h("V", "VISUAL モード（ノード選択）", "j/k で範囲を広げ、d 削除・y コピー・Tab/Shift+Tab 字下げ・Esc 解除", category: "モード"),
        h("Cmd+Enter", "チェックボックスを切り替える", "NORMAL / INSERT のどちらでも", category: "モード"),

        // 移動
        h("j", "下のノードへ", "", category: "移動"),
        h("k", "上のノードへ", "", category: "移動"),
        h("gg", "先頭のノードへ", "", category: "移動", sequence: ["g", "g"]),
        h("G", "末尾のノードへ", "", category: "移動"),
        h("{", "前の兄弟へ", "同じ親を持つノード", category: "移動"),
        h("}", "次の兄弟へ", "同じ親を持つノード", category: "移動"),
        h("h", "カーソルを 1 文字左へ", "ノード内のカーソル移動（端では止まる）", category: "移動"),
        h("l", "カーソルを 1 文字右へ", "ノード内のカーソル移動（端では止まる）", category: "移動"),
        h("H", "親ノードへ", "1 つ上の階層へ。ズーム中のルートではズームアウト。折りたたみは za / zc / zo", category: "移動"),
        h("L", "最初の子へ", "閉じていれば展開、開いていれば最初の子へ移動", category: "移動"),
        h("w", "次の単語の先頭へ", "ノード内のカーソル移動", category: "移動"),
        h("b", "前の単語の先頭へ", "ノード内のカーソル移動", category: "移動"),
        h("e", "単語の末尾へ", "ノード内のカーソル移動", category: "移動"),
        h("0", "行頭へ", "ノード内のカーソル移動", category: "移動"),
        h("^", "最初の空白以外へ", "ノード内のカーソル移動", category: "移動"),
        h("$", "行末へ", "ノード内のカーソル移動", category: "移動"),

        // 編集
        h("Enter", "下に新しいノードを作る", "カーソル位置で分割し、INSERT へ", category: "編集"),
        h("o", "下に新しいノードを作る", "NORMAL から。作成後 INSERT へ", category: "編集"),
        h("O", "上に新しいノードを作る", "作成後 INSERT へ", category: "編集"),
        h("Tab", "字下げ（前の兄弟の子にする）", "INSERT でも有効。V のノード選択中は選択ノードをまとめて字下げ", category: "編集"),
        h("Shift+Tab", "字上げ（親の兄弟にする）", "INSERT でも有効。V のノード選択中は選択ノードをまとめて字上げ", category: "編集"),
        h("J", "ノードを下に移動", "部分木ごと。Alt+Shift+↓ も同じ", category: "編集"),
        h("K", "ノードを上に移動", "部分木ごと。Alt+Shift+↑ も同じ", category: "編集"),
        h("x", "カーソル位置の文字を削除", "NORMAL モード。コードブロック内でも可（Undo 可）", category: "編集"),
        h("r{char}", "カーソル位置の文字を置換", "r の次に押した 1 文字に置き換える（Undo 可）", category: "編集", sequence: ["r", "char"]),
        h("dd", "ノードを削除（切り取り）", "部分木ごと。クリップボードにも入る", category: "編集", sequence: ["d", "d"]),
        h("dj", "現在と次の兄弟を削除", "", category: "編集", sequence: ["d", "j"]),
        h("dk", "現在と前の兄弟を削除", "", category: "編集", sequence: ["d", "k"]),
        h("yy", "ノードをコピー（Markdown）", "部分木を Markdown としてクリップボードへ", category: "編集", sequence: ["y", "y"]),
        h("yj", "現在と次の兄弟をコピー", "", category: "編集", sequence: ["y", "j"]),
        h("yk", "現在と前の兄弟をコピー", "", category: "編集", sequence: ["y", "k"]),
        h("di", "内側のテキストを削除", "次に w（単語）/ \" ' `（引用符）/ ( [ {（括弧）など", category: "編集", sequence: ["d", "i"]),
        h("da", "テキストを削除（周囲の空白・記号含む）", "次に w / \" ' ` / ( [ { など", category: "編集", sequence: ["d", "a"]),
        h("diw", "単語を削除（内側）", "ciw / yiw も同様。単語以外に引用符や括弧も可", category: "編集", sequence: ["d", "i", "w"]),
        h("daw", "単語を削除（空白含む）", "", category: "編集", sequence: ["d", "a", "w"]),
        h("ci", "内側のテキストを変更", "削除して INSERT モードへ。次に w / \" ' ` / ( [ { など", category: "編集", sequence: ["c", "i"]),
        h("ca", "テキストを変更（周囲の空白・記号含む）", "次に w / \" ' ` / ( [ { など", category: "編集", sequence: ["c", "a"]),
        h("ciw", "単語を変更", "削除して INSERT モードへ", category: "編集", sequence: ["c", "i", "w"]),
        h("caw", "単語を変更（空白含む）", "", category: "編集", sequence: ["c", "a", "w"]),
        h("yi", "内側のテキストをコピー", "次に w / \" ' ` / ( [ { など", category: "編集", sequence: ["y", "i"]),
        h("ya", "テキストをコピー（周囲の空白・記号含む）", "次に w / \" ' ` / ( [ { など", category: "編集", sequence: ["y", "a"]),
        h("yiw", "単語をコピー（内側）", "クリップボードへ", category: "編集", sequence: ["y", "i", "w"]),
        h("yaw", "単語をコピー（空白含む）", "", category: "編集", sequence: ["y", "a", "w"]),
        h("p", "下に貼り付け", "コピーしたノード、またはクリップボードの内容", category: "編集"),
        h("P", "上に貼り付け", "", category: "編集"),
        h("u", "元に戻す（Undo）", "Cmd+Z でも可", category: "編集"),
        h("Ctrl+r", "やり直す（Redo）", "Cmd+Shift+Z でも可", category: "編集"),
        h("i / a（コード上）", "コードブロックを編集", "通常のコードはその場で編集（Enter 改行・Tab 4スペース・Shift+Tab 字下げ・Esc / jj で戻る）。NORMAL では h/l/w/b/e/0/^/$ でカーソル移動、ドラッグ選択して Cmd+C 可。file: 参照は読み取り専用", category: "編集"),

        // VISUAL
        h("d", "選択を削除", "v（文字選択）では文字を削除、V（ノード選択）ではノードを削除", category: "VISUAL"),
        h("y", "選択をコピー", "v（文字選択）では文字列、V（ノード選択）では Markdown をコピー", category: "VISUAL"),
        h("c", "選択した文字を変更", "文字選択（v）中。削除して INSERT モードへ", category: "VISUAL"),

        // 折りたたみ
        h("za", "折りたたみを切り替える", "", category: "折りたたみ", sequence: ["z", "a"]),
        h("zo", "開く（展開）", "", category: "折りたたみ", sequence: ["z", "o"]),
        h("zc", "折りたたむ", "", category: "折りたたみ", sequence: ["z", "c"]),
        h("zM", "全部折りたたむ", "現在のズーム範囲", category: "折りたたみ", sequence: ["z", "M"]),
        h("zR", "全部開く", "現在のズーム範囲", category: "折りたたみ", sequence: ["z", "R"]),
        h("zm", "折りたたみレベルを 1 段上げる", "より閉じる（粒度ごとの一括折りたたみ）", category: "折りたたみ", sequence: ["z", "m"]),
        h("zr", "折りたたみレベルを 1 段下げる", "より開く（粒度ごとの一括折りたたみ）", category: "折りたたみ", sequence: ["z", "r"]),

        // ズーム・パス
        h(":cd <path>", "ノードにズームイン", "例: :cd /work/article/主張  （Tab で補完）", category: "ズーム・パス"),
        h("zz", "現在の行を画面の中央に表示", "スクロール位置だけを移動（ズームは zi）", category: "ズーム・パス", sequence: ["z", "z"]),
        h("zt", "現在の行を画面上端に表示", "", category: "ズーム・パス", sequence: ["z", "t"]),
        h("zb", "現在の行を画面下端に表示", "", category: "ズーム・パス", sequence: ["z", "b"]),
        h("zi", "現在のノードにズーム", "このノード以下だけを表示。戻るには - または :cd ..", category: "ズーム・パス", sequence: ["z", "i"]),
        h("-", "親へズームアウト", "1 段上の階層へ", category: "ズーム・パス"),
        h(":pwd", "現在のパスを表示", "パンくずと同じ", category: "ズーム・パス"),
        h(":e <path>", "ドキュメント / ノードを開く", "例: :e /work/article/結論", category: "ズーム・パス"),

        // ペイン
        h(":vsplit [path]", "左右に分割", "新しいペインは同じ場所を開く", category: "ペイン"),
        h(":split [path]", "分割して開く", "現在は左右分割として開く", category: "ペイン"),
        h("Ctrl+w h", "左のペインへ", "", category: "ペイン", sequence: ["ctrl+w", "h"]),
        h("Ctrl+w j", "下のペインへ", "", category: "ペイン", sequence: ["ctrl+w", "j"]),
        h("Ctrl+w k", "上のペインへ", "", category: "ペイン", sequence: ["ctrl+w", "k"]),
        h("Ctrl+w l", "右のペインへ", "", category: "ペイン", sequence: ["ctrl+w", "l"]),
        h("Ctrl+w w", "次のペインへ", "", category: "ペイン", sequence: ["ctrl+w", "w"]),
        h(":q", "ペインを閉じる", "最後の 1 枚では閉じない", category: "ペイン"),
        h(":sidebar", "サイドバーの表示を切り替え", "ファイル一覧を隠して広く使う（Cmd+Shift+B、仕切り線のダブルクリックでも可）", category: "ペイン"),

        // タブ
        h("Cmd+1〜9", "タブ 1〜9 へ移動", "左から数えて N 番目のタブへ", category: "タブ"),
        h("Cmd+T", "新しいタブを開く", "現在のドキュメントとズーム位置を引き継ぐ", category: "タブ"),
        h("Cmd+W", "タブを閉じる", "最後の 1 つならウインドウを閉じる", category: "タブ"),
        h("Cmd+Shift+[ / ]", "前 / 次のタブへ", "", category: "タブ"),
        h("gt", "次のタブへ", "g に続けて t", category: "タブ", sequence: ["g", "t"]),
        h("gT", "前のタブへ", "g に続けて Shift+T", category: "タブ", sequence: ["g", "T"]),
        h(":tabnew [path]", "新しいタブで開く", "例: :tabnew work/note（Tab でパス補完）", category: "タブ"),
        h(":tabclose", "現在のタブを閉じる", "最後の 1 つでは閉じない", category: "タブ"),

        // 検索
        h("/", "文書内を検索", "入力して Enter。n / N で移動", category: "検索"),
        h("n", "次のヒットへ", "", category: "検索"),
        h("N", "前のヒットへ", "", category: "検索"),

        // コマンド
        h(":touch <path>", "新しい Markdown ファイルを作る", "例: :touch work/idea → work/idea.md を作成して開く", category: "コマンド"),
        h(":mkdir <path>", "ディレクトリを作る", "例: :mkdir work/notes（途中のフォルダも自動作成）", category: "コマンド"),
        h(":w", "保存する", "自動保存も有効", category: "コマンド"),
        h(":wq", "保存してペインを閉じる", "", category: "コマンド"),
        h(":help", "キー一覧（ヘルプ）を開く", "? でも開ける", category: "コマンド"),
        h(":tutorial", "練習帳（準備中）", "P1 で追加予定", category: "コマンド"),

        // 学習
        h("?", "キー一覧（ヘルプ）を開く", "開いたままキーを試せる", category: "学習"),
        h("z", "プレフィックス: 折りたたみ", "押すと続けられるキーが下部に出る", category: "学習"),
        h("g", "プレフィックス: 先頭・タブ移動", "gg で先頭へ、gt / gT で次の / 前のタブへ", category: "学習"),
        h("d", "プレフィックス: 削除", "dd / dj / dk", category: "学習"),
        h("y", "プレフィックス: コピー", "yy / yj / yk", category: "学習"),
        h("Ctrl+w", "プレフィックス: ペイン移動", "h / j / k / l / w", category: "学習")
    ]

    /// Hints that can follow `prefix` (which-key popup). The returned hints have `keys`
    /// replaced by just the remaining key(s) so they can be shown next to the prefix.
    public static func hints(forPrefix prefix: String) -> [KeyHint] {
        let tokens = prefix.lowercased().split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return [] }
        return all.compactMap { hint in
            guard hint.sequence.count > tokens.count else { return nil }
            // First-level prefixes show only one more key (diw etc. appear after `di`).
            if tokens.count == 1, hint.sequence.count != 2 { return nil }
            let matched = hint.sequence.prefix(tokens.count).map { $0.lowercased() }
            guard Array(matched) == tokens else { return nil }
            let remainder = hint.sequence.dropFirst(tokens.count).joined(separator: " ")
            return KeyHint(keys: remainder, sequence: hint.sequence, title: hint.title, detail: hint.detail, category: hint.category)
        }
    }

    public static func entries(in category: String) -> [KeyHint] {
        all.filter { $0.category == category }
    }

    /// Command names with descriptions, used for `:` completion hints.
    public static let commands: [(name: String, detail: String)] = [
        ("cd", "パスにズームイン（例: :cd /work/article/主張）"),
        ("e", "ドキュメント / ノードを開く"),
        ("touch", "新しい Markdown ファイルを作る（例: :touch work/idea）"),
        ("mkdir", "ディレクトリを作る（例: :mkdir work/notes）"),
        ("pwd", "現在のパスを表示"),
        ("vsplit", "左右に分割"),
        ("split", "分割して開く"),
        ("tabnew", "新しいタブを開く（例: :tabnew work/note）"),
        ("tabclose", "現在のタブを閉じる"),
        ("tabnext", "次のタブへ"),
        ("tabprevious", "前のタブへ"),
        ("q", "ペインを閉じる"),
        ("sidebar", "サイドバーの表示を切り替える（Cmd+Shift+B）"),
        ("w", "保存する"),
        ("wq", "保存して閉じる"),
        ("help", "キー一覧を開く"),
        ("tutorial", "練習帳（準備中）")
    ]
}
