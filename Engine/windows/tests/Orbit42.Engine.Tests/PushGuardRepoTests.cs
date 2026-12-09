using Orbit42.Hooks;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1209203508（Windows 移植 T1210011003）：push 守門看不出 repo 一律擋（寧可多擋不可漏擋）。
/// 對照 Mac 的 Engine/Tests/Orbit42CoreTests/PushGuardTests.swift（callsControlFlow／callsWrapped／opaqueAndAlias）。
/// 路徑：期望值用 PushGuard.Resolve 算（Windows 上 /r/a 會換成 R:\a，Mac 上就是 /r/a）。假金鑰拆字寫。
public sealed class PushGuardRepoTests : IDisposable
{
    static readonly DateTime T0 = DateTime.UnixEpoch.AddSeconds(1_792_650_000);
    readonly string root = Path.Combine(Path.GetTempPath(), "sw-pg-" + Guid.NewGuid().ToString("N")[..8]);
    const string W = "/w";
    static string R(string p) => PushGuard.Resolve(p, W);
    static List<PushCall> Calls(string cmd) => PushGuard.Calls(cmd, W);
    static string[] Dirs(string cmd) => Calls(cmd).Select(c => c.Dir).ToArray();

    public void Dispose() { try { Directory.Delete(root, true); } catch { } }

    [Fact] // 迴圈、if、{ }、子 shell、pushd：跟得到實際資料夾；子 shell／popd 出來就回原處
    public void CallsControlFlow()
    {
        Assert.Equal(new[] { true }, Calls("for d in /r/a; do cd $d && git push; done").Select(c => c.Dir.Contains("$d")));   // 迴圈變數展不開 ⇒ Check 擋
        Assert.Equal(new[] { R("/r/a") }, Dirs("if true; then cd /r/a && git push; fi"));
        Assert.Equal(new[] { R("/r/a") }, Dirs("while true; do cd /r/a && git push; break; done"));
        Assert.Equal(new[] { R("/r/a") }, Dirs("{ cd /r/a && git push; }"));
        Assert.Equal(new[] { R("/r/a"), W }, Dirs("(cd /r/a && git push); git push"));
        Assert.Equal(new[] { R("/r/a"), W }, Dirs("pushd /r/a && git push && popd && git push"));
        Assert.Contains("$", Calls("cd - && git push").First().Dir);
        Assert.All(Calls("cd $OLDPWD && git push; cd $PWD/x && git push"), c => Assert.Contains("$", c.Dir));     // hook 自己的 PWD／OLDPWD 不信
        Assert.DoesNotContain("$", Calls("cd $HOME/x && git push").First().Dir);
        Assert.Equal(new[] { R("/r/a") }, Dirs("export D=/r/a; cd $D && git push"));
        Assert.Contains("$(", Calls("cd $(git rev-parse --show-toplevel) && git push").First().Dir);
    }

    [Fact] // bash -c／sh -c／eval 拆開來看；xargs、python、GIT_DIR、--git-dir、inline alias ⇒ Opaque
    public void CallsWrapped()
    {
        var b = Assert.Single(Calls("bash -c \"cd /r/a && git push\""));
        Assert.True(b.Dir == R("/r/a") && b.Args.Count == 0 && b.Opaque == null && b.Alias == null);
        var s = Assert.Single(Calls("sh -lc 'git -C /r/a push origin main'"));
        Assert.True(s.Dir == R("/r/a") && s.Opaque == null && s.Alias == null);
        Assert.Equal(new[] { "origin", "main" }, s.Args);
        Assert.Equal(new[] { R("/r/a") }, Dirs("eval \"cd /r/a && git push\""));
        foreach (var cmd in new[] { "echo /r/a | xargs -I{} git -C {} push", "find /r -name .git -exec git -C {} push \\;",
                                    "python3 -c \"import subprocess; subprocess.run(['git','push'])\"", "timeout 60 git push",
                                    "GIT_DIR=/r/a/.git git push", "export GIT_DIR=/r/a/.git; git push", "git --git-dir=/r/a/.git push",
                                    "git --work-tree /r/a push", "git -c alias.x=push x", "env -C /r/a git push", "bash push-script.sh git push" })
        {
            var cs = Calls(cmd);
            Assert.True(cs.Count > 0 && cs.All(c => c.Opaque != null), cmd);
        }
        // 只是寫到 git push 的字：不算
        foreach (var cmd in new[] { "git commit -m \"fix git push guard\"", "echo 'git push'", "grep -rn \"git push\" .", "gh pr create --body \"git push 之後\"",
                                    "git status && git log -1", "git -c core.pager=cat log" })
            Assert.True(Calls(cmd).Count == 0, cmd);
        // 不認得的子指令 ⇒ alias 候選（ResolveAlias 再查）
        var p = Assert.Single(Calls("git p"));
        Assert.True(p.Dir == W && p.Args.Count == 0 && p.Opaque == null && p.Alias == "p");
    }

    static (int, string) RealGit(string dir, string[] a) => HookCli.RunGit(dir, a);
    void Sh(string dir, params string[] a) { var r = HookCli.RunExe(HookCli.FindExe("git"), new[] { "-C", dir }.Concat(a)); Assert.True(r.Code == 0, string.Join(" ", a)); }

    [Fact] // Opaque 一律擋；alias 是 push 的照常檢查，跟 push 無關的不管
    public void OpaqueAndAlias()
    {
        var remote = Path.Combine(root, "remotes", "ProjectA.git");
        var work = Path.Combine(root, "ProjectA");
        Directory.CreateDirectory(remote); Directory.CreateDirectory(work);
        Sh(remote, "init", "-q", "--bare");
        Sh(work, "init", "-q", "-b", "main");
        Sh(work, "config", "user.email", "demo@example.invalid"); Sh(work, "config", "user.name", "Demo User");
        Sh(work, "remote", "add", "origin", remote);
        File.WriteAllText(Path.Combine(work, "cfg.txt"), "key = \"" + "AKIA" + "ABCDEFGHIJKLMNOP\"\n");
        Sh(work, "add", "."); Sh(work, "commit", "-q", "-m", "one");

        var o = PushGuard.Check(new PushCall(work, new(), "xargs 包起來的 git push"), RealGit, new(), new(), T0);
        Assert.Equal("block", o.Verdict);
        Assert.Contains("看不出要推的是哪個 repo", o.Reasons.First());
        Sh(work, "config", "alias.p", "push");
        Sh(work, "config", "alias.sp", "!git status && git push");
        Sh(work, "config", "alias.st", "status -sb");
        var p = PushGuard.ResolveAlias(new PushCall(work, new() { "origin", "main" }, Alias: "p"), RealGit)!;
        Assert.True(p.Dir == work && p.Opaque == null && p.Alias == null);
        Assert.Equal(new[] { "origin", "main" }, p.Args);
        Assert.Equal("block", PushGuard.Check(p, RealGit, new(), new(), T0).Verdict);                 // alias 推出去的一樣掃到金鑰
        Assert.NotNull(PushGuard.ResolveAlias(new PushCall(work, new(), Alias: "sp"), RealGit)?.Opaque);
        Assert.Null(PushGuard.ResolveAlias(new PushCall(work, new(), Alias: "st"), RealGit));
        Assert.Null(PushGuard.ResolveAlias(new PushCall(work, new(), Alias: "nosuch"), RealGit));
        var plain = new PushCall(work, new() { "-f" });
        Assert.Same(plain, PushGuard.ResolveAlias(plain, RealGit));
    }
}
