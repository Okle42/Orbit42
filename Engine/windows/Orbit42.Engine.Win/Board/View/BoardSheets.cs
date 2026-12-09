using System.Drawing.Drawing2D;

namespace Orbit42;

// 11-02 P8 第二輪：Mac 的對話框（SendBackSheet、ParkSheet、DispatchSheet、NewTaskSheet）的 WinForms 轉寫。T1210010827：卡片工具列拆掉後，
// 退回／丟回待辦／派工從衛星右鍵選單開（BoardForm.ShowCardMenu），新任務從球體「＋新衛星」開；交給秘書走球體的輸入框。
// Mac 的 sheet 從視窗上緣滑下來；Windows 用置中在Orbit42上的強制回應對話框（同樣擋住後面、Esc 取消、預設鈕是送出）。
// 多行輸入框裡 Enter 是換行（同 Mac 的 TextEditor）；Ctrl+Enter 送出。

/// 對話框的底：標題、說明、內容、右下角「取消／送出」（Mac 的 sheet：padding 20、寬 420–520）
abstract class SheetForm : Form
{
    protected readonly BoardTheme Th;
    protected readonly TableLayoutPanel Body;
    protected readonly Button Ok, Cancel;
    protected readonly Label Busy, Error;
    readonly FlowLayoutPanel buttons;

    protected SheetForm(BoardForm owner, string title, string okText, int width)
    {
        Th = owner.Theme;
        Text = "Orbit42";
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = false;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.CenterParent;
        AutoScaleMode = AutoScaleMode.Dpi;
        Font = new Font(BoardFonts.Family, 10f);
        BackColor = Th.Back;
        ForeColor = Th.Text;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(20);
        Body = new TableLayoutPanel { ColumnCount = 1, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Dock = DockStyle.Fill, Width = width };
        Body.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, width));
        Controls.Add(Body);
        AddLabel(title, bold: true, size: 12f);
        Ok = new Button { Text = okText, AutoSize = true, Enabled = false, FlatStyle = FlatStyle.System };
        Cancel = new Button { Text = "取消", AutoSize = true, DialogResult = DialogResult.Cancel, FlatStyle = FlatStyle.System };
        Busy = new Label { AutoSize = true, ForeColor = Th.Secondary, Visible = false, Margin = new Padding(0, 8, 12, 0) };
        Error = new Label { AutoSize = true, ForeColor = Color.FromArgb(0xFF, 0x45, 0x3A), Visible = false, MaximumSize = new Size(width, 0), Margin = new Padding(0, 4, 0, 0) };
        buttons = new FlowLayoutPanel { FlowDirection = FlowDirection.RightToLeft, AutoSize = true, Dock = DockStyle.Fill, WrapContents = false, Margin = new Padding(0, 10, 0, 0) };
        buttons.Controls.Add(Ok); buttons.Controls.Add(Cancel); buttons.Controls.Add(Busy);
        AcceptButton = Ok;
        CancelButton = Cancel;
        Ok.Click += (_, _) => Submit();
        KeyPreview = true;
        KeyDown += (_, e) => { if (e.Control && e.KeyCode == Keys.Enter && Ok.Enabled) { e.SuppressKeyPress = true; Submit(); } };
        HandleCreated += (_, _) =>
        {
            int dark = Th.Dark ? 1 : 0;
            DwmSetWindowAttribute(Handle, 20, ref dark, sizeof(int));
        };
    }

    /// 子類別加完內容後叫：錯誤訊息與按鈕列放最後
    protected void Finish() { Body.Controls.Add(Error); Body.Controls.Add(buttons); }

    protected Label AddLabel(string text, bool bold = false, float size = 10f, bool secondary = false, Color? color = null)
    {
        var l = new Label
        {
            Text = text, AutoSize = true, MaximumSize = new Size(Body.ColumnStyles[0].Width is var w ? (int)w : 460, 0),
            Font = new Font(BoardFonts.Family, size, bold ? FontStyle.Bold : FontStyle.Regular), ForeColor = color ?? (secondary ? Th.Secondary : Th.Text),
            Margin = new Padding(0, 0, 0, 8), UseMnemonic = false,
        };
        Body.Controls.Add(l);
        return l;
    }

    protected TextBox AddText(int lines, string? placeholder = null)
    {
        var t = new TextBox
        {
            Multiline = lines > 1, AcceptsReturn = lines > 1, ScrollBars = lines > 1 ? ScrollBars.Vertical : ScrollBars.None, Dock = DockStyle.Fill,
            Height = lines > 1 ? lines * 22 : 26, PlaceholderText = placeholder ?? "", BackColor = Th.Bubble, ForeColor = Th.Text, BorderStyle = BorderStyle.FixedSingle,
            Margin = new Padding(0, 0, 0, 8),
        };
        Body.Controls.Add(t);
        return t;
    }

    protected CheckBox AddCheck(string text)
    {
        var c = new CheckBox { Text = text, AutoSize = true, ForeColor = Th.Text, Margin = new Padding(0, 0, 0, 8), UseMnemonic = false };
        Body.Controls.Add(c);
        return c;
    }

    protected void ShowError(string? m) { Error.Text = m ?? ""; Error.Visible = m != null; }
    protected void SetBusy(bool on, string text = "")
    {
        Busy.Text = on ? "⏳ " + text : ""; Busy.Visible = on;
        Ok.Enabled = !on && CanSubmit(); Cancel.Enabled = !on;
    }

    protected abstract bool CanSubmit();
    protected abstract void Submit();
    protected void Recheck() => Ok.Enabled = !Busy.Visible && CanSubmit();

    /// 背景跑（會等的：開 session、送訊息、打字進終端機），回 UI 執行緒收尾
    protected void Background<T>(Func<T> work, Action<T> done)
    {
        Task.Run(work).ContinueWith(t =>
        {
            if (IsDisposed) return;
            try { BeginInvoke(() => { if (!IsDisposed) done(t.IsCompletedSuccessfully ? t.Result : default!); }); } catch { }
        });
    }

    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}

/// 退回並補指示（Mac SendBackSheet）
sealed class SendBackSheet : SheetForm
{
    readonly BoardCard card;
    readonly TextBox text;
    readonly Action<string> onDone;

    public SendBackSheet(BoardForm owner, BoardCard card, Action<string> onDone) : base(owner, $"退回「{card.Title}」", "送出", 420)
    {
        this.card = card; this.onDone = onDone;
        AddLabel("這句話會打進那個 session 的輸入框並送出；打不進去（例如以系統管理員開的終端機）會拷貝到剪貼簿並跳過去。", secondary: true);
        text = AddText(5);
        text.TextChanged += (_, _) => Recheck();
        Finish();
    }

    protected override bool CanSubmit() => text.Text.Trim().Length > 0;
    protected override void Submit()
    {
        if (!CanSubmit()) return;
        SetBusy(true, "送出中⋯");
        var t = text.Text;
        Background(() => BoardActions.SendBack(card, t), r => { onDone(r.Message); Close(); });
    }
}

/// 丟回待辦（Mac ParkSheet）
sealed class ParkSheet : SheetForm
{
    readonly BoardCard card;
    readonly TextBox note;
    readonly Action onDone;

    public ParkSheet(BoardForm owner, BoardCard card, Action onDone) : base(owner, $"把「{card.Title}」丟回待辦", "丟回待辦", 380)
    {
        this.card = card; this.onDone = onDone;
        note = AddText(1, "備註（選填），例如：下週再看");
        AddLabel("這個 session 一有新動靜，就會自動回到它該在的欄。", secondary: true);
        Finish();
        Ok.Enabled = true;
    }

    protected override bool CanSubmit() => true;
    protected override void Submit() { BoardActions.Park(card, note.Text.Trim()); onDone(); Close(); }
}

/// 看板上直接派工（可設接力：它做完自動交給下一個；Mac DispatchSheet）
sealed class DispatchSheet : SheetForm
{
    readonly BoardCard card;
    readonly string? captain;
    readonly TextBox text, thenText;
    readonly CheckBox relay;
    readonly ComboBox thenTo;
    readonly Action<string> onDone;

    public DispatchSheet(BoardForm owner, BoardCard card, List<string> others, string? captain, Action<string> onDone)
        : base(owner, $"派工給 {card.Name ?? card.Title}", "派出", 440)
    {
        this.card = card; this.captain = captain; this.onDone = onDone;
        AddLabel($"{card.Project}・{card.Title}", secondary: true);
        if (card.SameProject.Count > 0) AddLabel($"‼ 同專案還有 {string.Join("、", card.SameProject)}", color: Th.Warn);
        AddLabel("訊息會排進它的收件匣，下一次它用工具時讀到，不會打進輸入框。" + (captain == null ? "回報會用系統通知告訴你。" : "回報會傳給秘書。"), secondary: true);
        text = AddText(5);
        relay = AddCheck("做完後自動交給下一個（接力）");
        relay.Enabled = others.Count > 0;
        thenTo = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Dock = DockStyle.Fill, Visible = false, Margin = new Padding(0, 0, 0, 8) };
        thenTo.Items.Add("請選擇");
        foreach (var o in others) thenTo.Items.Add(o);
        thenTo.SelectedIndex = 0;
        Body.Controls.Add(thenTo);
        thenText = AddText(1, "下一棒要做什麼（會附上這一棒的回報）");
        thenText.Visible = false;
        relay.CheckedChanged += (_, _) => { thenTo.Visible = thenText.Visible = relay.Checked; Recheck(); };
        foreach (var c in new Control[] { text, thenText }) c.TextChanged += (_, _) => Recheck();
        thenTo.SelectedIndexChanged += (_, _) => Recheck();
        Finish();
    }

    protected override bool CanSubmit() =>
        text.Text.Trim().Length > 0 && (!relay.Checked || (thenTo.SelectedIndex > 0 && thenText.Text.Trim().Length > 0));

    protected override void Submit()
    {
        if (!CanSubmit()) return;
        SetBusy(true);
        ShowError(null);
        string t = text.Text, cap = captain ?? "";
        string? nt = relay.Checked ? (string)thenTo.SelectedItem! : null, nx = relay.Checked ? thenText.Text : null;
        Background(() => BoardActions.Dispatch(card, t, nt, nx, captain), r =>
        {
            SetBusy(false);
            if (r.Id is { } id)
            {
                BoardHistory.Append(new Dictionary<string, string> { ["ev"] = "dispatch", ["id"] = id, ["to"] = card.SessionId, ["text"] = t });
                onDone($"已派工 {id} 給 {card.Name ?? card.Title}");
                Close();
            }
            else ShowError($"送不出去：{r.Error}");
        });
    }
}

/// 新任務：在選的資料夾開 Claude 背景 session（Mac NewTaskSheet）
sealed class NewTaskSheet : SheetForm
{
    readonly ComboBox folder;
    readonly Label path;
    readonly TextBox prompt;
    readonly CheckBox fullAuto;
    readonly List<string> folders;
    readonly Action<string> onDone;

    public NewTaskSheet(BoardForm owner, List<string> folders, Action<string> onDone) : base(owner, "新任務", "開始", 480)
    {
        this.folders = folders.ToList(); this.onDone = onDone;
        AddLabel("在選的資料夾開一個 Claude 背景 session（不開視窗），看板上看得到；要看細節用 claude attach。", secondary: true);
        var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Dock = DockStyle.Fill, Margin = new Padding(0, 0, 0, 4) };
        row.Controls.Add(new Label { Text = "資料夾", AutoSize = true, ForeColor = Th.Text, Margin = new Padding(0, 6, 8, 0) });
        folder = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 300 };
        var pick = new Button { Text = "選擇⋯", AutoSize = true, FlatStyle = FlatStyle.System };
        row.Controls.Add(folder); row.Controls.Add(pick);
        Body.Controls.Add(row);
        path = AddLabel("", size: 8.5f, secondary: true);
        AddLabel("要它做什麼");
        prompt = AddText(6);
        fullAuto = AddCheck("全自動（不問權限，等同 bypassPermissions）");
        Finish();
        Fill(null);
        folder.SelectedIndexChanged += (_, _) => { path.Text = Selected ?? ""; Recheck(); };
        prompt.TextChanged += (_, _) => Recheck();
        pick.Click += (_, _) =>
        {
            using var d = new FolderBrowserDialog { UseDescriptionForTitle = true, Description = "新任務要在哪個資料夾跑" };
            if (d.ShowDialog(this) != DialogResult.OK) return;
            if (!this.folders.Contains(d.SelectedPath, StringComparer.OrdinalIgnoreCase)) this.folders.Add(d.SelectedPath);
            Fill(d.SelectedPath);
        };
    }

    string? Selected => folder.SelectedIndex > 0 ? folders[folder.SelectedIndex - 1] : null;

    void Fill(string? select)
    {
        folder.Items.Clear();
        folder.Items.Add("請選擇");
        foreach (var f in folders) folder.Items.Add(BoardPath.LastComponent(f));
        folder.SelectedIndex = select == null ? 0 : folders.FindIndex(f => string.Equals(f, select, StringComparison.OrdinalIgnoreCase)) + 1;
    }

    protected override bool CanSubmit() => Selected != null && prompt.Text.Trim().Length > 0;
    protected override void Submit()
    {
        if (!CanSubmit()) return;
        SetBusy(true);
        ShowError(null);
        string f = Selected!, p = prompt.Text; bool a = fullAuto.Checked;
        Background(() => BoardActions.NewTask(f, p, a), r =>
        {
            SetBusy(false);
            if (r.Id is { } id)
            {
                BoardHistory.Append(new Dictionary<string, string> { ["ev"] = "newtask", ["folder"] = f, ["bg"] = id, ["prompt"] = p });
                onDone($"已開背景 session {id}");
                Close();
            }
            else ShowError(r.Error?.Contains("not trusted") == true ? "這個資料夾還沒信任過：先在終端機進去跑一次 claude 並同意。" : r.Error);
        });
    }
}
