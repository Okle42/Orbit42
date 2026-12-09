using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210024130（同 Mac PushGuardTextTests）：只有「真的會跑」的 git push 才檢查——here-doc 內文、註解、印字指令（含帶路徑的 orbit）的字串參數
/// 寫到 git push 不算；bash／sh 讀的 here-doc、bash -c、eval、xargs 這類真的會跑的照舊拆開看、看不出 repo 照舊擋
public sealed class PushGuardTextTests
{
    const string W = "/w";
    static string R(string p) => PushGuard.Resolve(p, W);
    static List<PushCall> Calls(string cmd) => PushGuard.Calls(cmd, W);

    [Fact] // ① 12-10 Fiona2：git commit -F - 搭 here-doc，說明有「- 」開頭的行又寫到 git push ⇒ 不擋
    public void HeredocCommitMessage()
    {
        Assert.Empty(Calls("git commit -q -F - <<'EOF'\n推送守門移植\n\n- 跟著 pushd、迴圈算資料夾\n- xargs git push、GIT_DIR 這類包起來的直接擋\n- 測試：git push origin main 之前先掃\n\nCo-Authored-By: x\nEOF"));
        Assert.Empty(Calls("git commit -F - <<EOF\n- git push\nEOF\n"));
        Assert.Empty(Calls("git commit -F - <<-\"EOF\"\n\t- git push\n\tEOF\ngit status"));
        Assert.Empty(Calls("git commit -F - <<EOF\r\n- git push\r\nEOF\r\n"));                       // Windows 換行
    }

    [Fact] // ② 12-10 秘書：帶路徑的 orbit card --ask 文字裡有 git push ⇒ 不擋
    public void OrbitCardQuotedText()
    {
        Assert.Empty(Calls("\"C:/Users/someone/AppData/Local/Orbit42/bin/orbit.exe\" card --task T1 --doing \"派工\" --status review "
            + "--ask \"推送守門誤擋：要派 Milo 修嗎？（git push 的字被當成指令）\" --options \"好，派 Milo 修 git push 誤擋（建議）|先不要\""));
        Assert.Empty(Calls("/opt/homebrew/bin/orbit task add \"修 git push 守門\""));
        Assert.Empty(Calls("/bin/echo 'git push 之後'"));
        Assert.Empty(Calls("ls -la # 之後再 git push"));
        Assert.Empty(Calls("# git push\ngit status"));
        Assert.Empty(Calls("cat > notes.md <<'EOF'\n先 git push 再說\nEOF"));
        Assert.Empty(Calls("cat <<EOF | tee out.txt\ngit push\nEOF"));
    }

    [Fact] // 真的會跑的照舊抓：shell 讀的 here-doc、pipe 給 shell、python／xargs 讀的、here-doc 之後的指令、帶路徑的 git
    public void StillCaught()
    {
        Assert.Equal(new[] { R("/r/a") }, Calls("bash <<EOF\ncd /r/a && git push\nEOF").Select(c => c.Dir));
        var sh = Assert.Single(Calls("cat <<'EOF' | sh\ngit -C /r/b push origin main\nEOF"));
        Assert.Equal(R("/r/b"), sh.Dir); Assert.Equal(new[] { "origin", "main" }, sh.Args);
        Assert.Equal(new[] { W }, Calls("cat <<EOF | tee x | bash\ngit push\nEOF").Select(c => c.Dir));
        Assert.Equal(new[] { W }, Calls("cat > f <<EOF\nhi\nEOF\ngit push").Select(c => c.Dir));
        Assert.Equal(new[] { R("/r/a") }, Calls("git commit -F - <<EOF\nmsg\nEOF\ncd /r/a && git push").Select(c => c.Dir));
        Assert.Equal(R("/r/a"), Assert.Single(Calls("/usr/bin/git -C /r/a push")).Dir);
        Assert.All(Calls("export GIT_DIR=/r/a/.git; bash <<EOF\ngit push\nEOF"), c => Assert.NotNull(c.Opaque));
        foreach (var cmd in new[] { "python3 <<'EOF'\nimport os\nos.system('git push')\nEOF", "cat <<EOF | xargs -I{} git -C {} push\n/r/a\nEOF",
                                    "cat <<EOF | python3\nimport subprocess; subprocess.run(['git', 'push'])\nEOF", "ssh host <<EOF\ncd /r/a && git push\nEOF",
                                    "\"C:/Python312/python.exe\" -c \"import os; os.system('git push')\"", "bash <<< 'git push'" })
        {
            var cs = Calls(cmd);
            Assert.True(cs.Count > 0 && cs.All(c => c.Opaque != null), cmd);
        }
    }
}
