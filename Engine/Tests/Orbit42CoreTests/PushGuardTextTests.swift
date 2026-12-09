import Foundation
import Testing
@testable import Orbit42Core

/// T1210024130（Keng 12-10 決定要修）：只有「真的會跑」的 git push 才檢查——here-doc 內文、註解、印字指令（含帶路徑的 orbit）的字串參數
/// 寫到 git push 不算；bash／sh 讀的 here-doc、bash -c、eval、xargs 這類真的會跑的照舊拆開看、看不出 repo 照舊擋
@Suite("PushGuard 文字不算")
struct PushGuardTextTests {
    func calls(_ c: String) -> [PushCall] { PushGuard.calls(command: c, cwd: "/w") }

    @Test("① 12-10 Fiona2：git commit -F - 搭 here-doc，說明有「- 」開頭的行又寫到 git push ⇒ 不擋")
    func heredocCommitMessage() {
        let cmd = "git commit -q -F - <<'EOF'\n推送守門移植\n\n- 跟著 pushd、迴圈算資料夾\n- xargs git push、GIT_DIR 這類包起來的直接擋\n- 測試：git push origin main 之前先掃\n\nCo-Authored-By: x\nEOF"
        #expect(calls(cmd).isEmpty)
        #expect(calls("git commit -F - <<EOF\n- git push\nEOF\n").isEmpty)
        #expect(calls("git commit -F - <<-\"EOF\"\n\t- git push\n\tEOF\ngit status").isEmpty, "<<- 去掉 tab")
    }

    @Test("② 12-10 秘書：帶路徑的 orbit card --ask 文字裡有 git push ⇒ 不擋")
    func orbitCardQuotedText() {
        let cmd = "\"/Users/someone/Library/Application Support/Orbit42/bin/orbit\" card --task T1 --doing \"派工\" --status review "
            + "--ask \"推送守門誤擋：要派 Milo 修嗎？（git push 的字被當成指令）\" --options \"好，派 Milo 修 git push 誤擋（建議）|先不要\""
        #expect(calls(cmd).isEmpty)
        #expect(calls("/opt/homebrew/bin/orbit task add \"修 git push 守門\"").isEmpty)
        #expect(calls("/bin/echo 'git push 之後'").isEmpty)
        #expect(calls("ls -la # 之後再 git push").isEmpty, "註解")
        #expect(calls("# git push\ngit status").isEmpty)
        #expect(calls("cat > notes.md <<'EOF'\n先 git push 再說\nEOF").isEmpty)
        #expect(calls("cat <<EOF | tee out.txt\ngit push\nEOF").isEmpty)
    }

    @Test("真的會跑的照舊抓：shell 讀的 here-doc、pipe 給 shell、python／xargs 讀的、here-doc 之後的指令、帶路徑的 git")
    func stillCaught() {
        #expect(calls("bash <<EOF\ncd /r/a && git push\nEOF").map(\.dir) == ["/r/a"])
        #expect(calls("cat <<'EOF' | sh\ngit -C /r/b push origin main\nEOF") == [PushCall(dir: "/r/b", args: ["origin", "main"])])
        #expect(calls("cat <<EOF | tee x | bash\ngit push\nEOF").map(\.dir) == ["/w"])
        #expect(calls("cat > f <<EOF\nhi\nEOF\ngit push").map(\.dir) == ["/w"], "here-doc 結束後的指令照常看")
        #expect(calls("git commit -F - <<EOF\nmsg\nEOF\ncd /r/a && git push").map(\.dir) == ["/r/a"])
        #expect(calls("/usr/bin/git -C /r/a push") == [PushCall(dir: "/r/a", args: [])])
        #expect(calls("export GIT_DIR=/r/a/.git; bash <<EOF\ngit push\nEOF").allSatisfy { $0.opaque != nil })
        for cmd in ["python3 <<'EOF'\nimport os\nos.system('git push')\nEOF",
                    "cat <<EOF | xargs -I{} git -C {} push\n/r/a\nEOF",
                    "cat <<EOF | python3\nimport subprocess; subprocess.run(['git', 'push'])\nEOF",
                    "ssh host <<EOF\ncd /r/a && git push\nEOF",
                    "\"/usr/local/bin/python3\" -c \"import os; os.system('git push')\""] {
            let cs = calls(cmd)
            #expect(!cs.isEmpty && cs.allSatisfy { $0.opaque != nil }, "\(cmd)")
        }
        // <<< 不是 here-doc（here-string）：照舊
        #expect(calls("bash <<< 'git push'").allSatisfy { $0.opaque != nil } && !calls("bash <<< 'git push'").isEmpty)
    }
}
