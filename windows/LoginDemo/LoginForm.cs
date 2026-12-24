using System.Drawing;
using System.Windows.Forms;
using PingVela;

namespace PingVelaLab;

public sealed class LoginForm : Form
{
    private readonly PingVelaClient api;
    private readonly ComboBox profiles = new()
    {
        AccessibleName = "Профиль", DropDownStyle = ComboBoxStyle.DropDownList, Width = 390
    };
    private readonly ComboBox sources = new()
    {
        AccessibleName = "Мессенджер нового профиля", DropDownStyle = ComboBoxStyle.DropDownList, Width = 115
    };
    private readonly Button create = MakeButton("Создать профиль");
    private readonly Button reload = MakeButton("Обновить профили");
    private readonly Button begin = MakeButton("Войти / повторить");
    private readonly Button cancel = MakeButton("Остановить ожидание");
    private readonly Button refreshChats = MakeButton("Обновить чаты");
    private readonly Label status = new() { AutoSize = true, MaximumSize = new Size(640, 0) };
    private readonly FlowLayoutPanel prompt = MakeRow(FlowDirection.TopDown);
    private readonly PictureBox qr = new()
    {
        Size = new Size(300, 300), SizeMode = PictureBoxSizeMode.Zoom,
        AccessibleName = "QR-код для входа", BackColor = Color.White, Visible = false
    };
    private readonly ListBox chats = new() { AccessibleName = "Чаты", Dock = DockStyle.Fill };
    private CancellationTokenSource? active;
    private Account? ready;

    public LoginForm(PingVelaClient api)
    {
        this.api = api;
        Text = "PingVela — вход в мессенджеры";
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(720, 660);
        MinimumSize = new Size(640, 540);

        sources.Items.AddRange(Enum.GetValues<Source>().Cast<object>().ToArray());
        sources.SelectedItem = Source.MAX;

        var profileRow = MakeRow(FlowDirection.LeftToRight);
        profileRow.Controls.AddRange(new Control[] { profiles, reload });
        var createRow = MakeRow(FlowDirection.LeftToRight);
        createRow.Controls.AddRange(new Control[] { sources, create });
        var actionRow = MakeRow(FlowDirection.LeftToRight);
        actionRow.Controls.AddRange(new Control[] { begin, cancel, refreshChats });

        var header = MakeRow(FlowDirection.TopDown);
        header.Dock = DockStyle.Fill;
        header.Controls.AddRange(new Control[] { profileRow, createRow, actionRow, status, qr, prompt });
        var content = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, Padding = new Padding(12), ColumnCount = 1, RowCount = 2
        };
        content.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        content.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        content.Controls.Add(header, 0, 0);
        content.Controls.Add(chats, 0, 1);
        Controls.Add(content);

        Shown += async (_, _) => await RunAsync(token => LoadProfilesAsync(null, token));
        reload.Click += async (_, _) => await RunAsync(token => LoadProfilesAsync(Selected?.Id, token));
        create.Click += async (_, _) => await RunAsync(async token =>
        {
            status.Text = "Создаём профиль…";
            var account = await api.CreateAsync((Source)sources.SelectedItem!, token);
            await LoadProfilesAsync(account.Id, token);
        });
        begin.Click += async (_, _) =>
        {
            if (Selected is { } account)
                await RunAsync(token => LoginAsync(account, token));
        };
        cancel.Click += (_, _) => active?.Cancel();
        refreshChats.Click += async (_, _) =>
        {
            if (ready is { } account)
                await RunAsync(token => LoadChatsAsync(account, token));
        };
        profiles.SelectedIndexChanged += (_, _) =>
        {
            ready = null;
            chats.Items.Clear();
            if (active is null && Selected is { } account)
                status.Text = $"Выбран профиль {account.Source}. Нажмите «Войти / повторить».";
            UpdateButtons();
        };
        UpdateButtons();
    }

    private Account? Selected => (profiles.SelectedItem as ProfileItem)?.Account;

    private static Button MakeButton(string text) => new() { Text = text, AutoSize = true };

    private static FlowLayoutPanel MakeRow(FlowDirection direction) => new()
    {
        AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink,
        FlowDirection = direction, WrapContents = false, Margin = new Padding(0, 0, 0, 6)
    };

    private void UpdateButtons()
    {
        bool idle = active is null;
        reload.Enabled = create.Enabled = sources.Enabled = profiles.Enabled = idle;
        begin.Enabled = idle && Selected is not null;
        cancel.Enabled = !idle;
        refreshChats.Enabled = idle && ready is not null;
    }

    private async Task RunAsync(Func<CancellationToken, Task> action)
    {
        if (active is not null)
            return;
        using var operation = new CancellationTokenSource();
        active = operation;
        UpdateButtons();
        try
        {
            await action(operation.Token);
        }
        catch (OperationCanceledException) when (operation.IsCancellationRequested)
        {
            if (!IsDisposed)
                status.Text = "Ожидание остановлено. Вход можно продолжить кнопкой «Войти / повторить».";
        }
        catch (PingVelaException error)
        {
            if (!IsDisposed)
                status.Text = error.Code switch
                {
                    "INVALID_INPUT" => "Сервис отклонил введённые данные. Проверьте поля и повторите вход.",
                    "BUSY" => "Сервис завершает предыдущий запрос. Повторите через несколько секунд.",
                    "ACCOUNT_NOT_FOUND" => "Профиль недоступен. Обновите список профилей.",
                    _ => "Не удалось выполнить запрос. Проверьте подключение и повторите."
                };
        }
        catch (Exception)
        {
            if (!IsDisposed)
                status.Text = "Не удалось выполнить запрос. Проверьте подключение и повторите.";
        }
        finally
        {
            active = null;
            if (!IsDisposed)
            {
                ClearPrompt();
                SetQr(null);
                UpdateButtons();
            }
        }
    }

    private async Task LoadProfilesAsync(string? selectedId, CancellationToken token)
    {
        status.Text = "Загружаем профили…";
        var accounts = await api.ListAsync(token);
        token.ThrowIfCancellationRequested();
        profiles.Items.Clear();
        foreach (var account in accounts)
            profiles.Items.Add(new ProfileItem(account));
        if (accounts.Length > 0)
            profiles.SelectedIndex = Math.Max(0, Array.FindIndex(accounts, account => account.Id == selectedId));
        status.Text = accounts.Length == 0 ? "Выберите мессенджер и создайте профиль." : "Выберите профиль и нажмите «Войти / повторить».";
    }

    private async Task LoginAsync(Account account, CancellationToken token)
    {
        ready = null;
        chats.Items.Clear();
        status.Text = $"Подключаем {account.Source}…";
        var client = api.Account(account.Id);
        var state = await client.AuthAsync(AuthOp.Begin, cancellationToken: token);
        string? renderedQr = null;
        while (true)
        {
            token.ThrowIfCancellationRequested();
            if (state.Step == "ready")
            {
                SetQr(null);
                ready = account;
                await LoadChatsAsync(account, token);
                return;
            }

            status.Text = state.Error ?? state.Note ?? $"Подключаем {account.Source}…";
            if (state.Qr != renderedQr)
            {
                SetQr(state.Qr);
                renderedQr = state.Qr;
            }

            if (state.Fields is { Count: > 0 })
            {
                var fields = await ReadAnswerAsync(state, token);
                status.Text = "Проверяем данные…";
                state = await client.AuthAsync(AuthOp.Answer, fields, token);
                continue;
            }

            if (state.Wait != true && state.Qr is null)
            {
                if (state.Error is null)
                    status.Text = "Вход не завершён. Нажмите «Войти / повторить».";
                return;
            }

            await Task.Delay(TimeSpan.FromSeconds(2), token);
            state = await client.AuthAsync(AuthOp.Poll, cancellationToken: token);
        }
    }

    private async Task<Dictionary<string, string>> ReadAnswerAsync(AuthState state, CancellationToken token)
    {
        var answer = new TaskCompletionSource<Dictionary<string, string>>(TaskCreationOptions.RunContinuationsAsynchronously);
        var inputs = new List<(AuthField Field, TextBox Input)>();
        foreach (var field in state.Fields!)
        {
            var label = new Label { Text = field.Label, AutoSize = true };
            var input = new TextBox
            {
                AccessibleName = field.Label,
                Width = 350,
                MaxLength = field.Id switch { "apiId" => 10, "apiHash" => 32, _ => 4096 },
                UseSystemPasswordChar = field.Id is "apiHash" or "password" ||
                    field.Label.Contains("пароль", StringComparison.OrdinalIgnoreCase) ||
                    field.Label.Contains("код", StringComparison.OrdinalIgnoreCase) && !field.Label.Contains("телефон", StringComparison.OrdinalIgnoreCase)
            };
            prompt.Controls.Add(label);
            prompt.Controls.Add(input);
            inputs.Add((field, input));
        }

        Dictionary<string, string> Fields()
        {
            var values = new Dictionary<string, string>();
            if (state.Step is { } step)
                values.Add("step", step);
            return values;
        }

        var actions = MakeRow(FlowDirection.LeftToRight);
        var submit = MakeButton("Продолжить");
        submit.Click += (_, _) =>
        {
            var values = Fields();
            foreach (var (field, input) in inputs)
            {
                var value = field.Id is "apiId" or "apiHash" ? input.Text.Trim() : input.Text;
                if (value.Length == 0 && field.Optional != true)
                {
                    status.Text = "Заполните обязательные поля.";
                    input.Focus();
                    return;
                }
                if (value.Length > 0)
                    values[field.Id] = value;
            }
            answer.TrySetResult(values);
        };
        actions.Controls.Add(submit);
        if (state.CanQr == true && state.Source == Source.Telegram)
        {
            var requestQr = MakeButton("Войти по QR");
            requestQr.Click += (_, _) =>
            {
                var values = Fields();
                values.Add("method", "qr");
                answer.TrySetResult(values);
            };
            actions.Controls.Add(requestQr);
        }
        prompt.Controls.Add(actions);
        AcceptButton = submit;
        inputs[0].Input.Focus();
        try
        {
            return await answer.Task.WaitAsync(token);
        }
        finally
        {
            if (!IsDisposed)
                ClearPrompt();
        }
    }

    private async Task LoadChatsAsync(Account account, CancellationToken token)
    {
        status.Text = $"{account.Source} подключён. Загружаем чаты…";
        var items = await api.Account(account.Id).ChatsAsync(cancellationToken: token);
        token.ThrowIfCancellationRequested();
        chats.BeginUpdate();
        try
        {
            chats.Items.Clear();
            foreach (var item in items)
                chats.Items.Add(item.Unread is > 0 ? $"{item.Title} ({item.Unread})" : item.Title);
        }
        finally
        {
            chats.EndUpdate();
        }
        status.Text = items.Length == 0
            ? $"{account.Source} подключён. Чаты пока не загружены."
            : $"{account.Source} подключён. Получено чатов: {items.Length}.";
    }

    private void ClearPrompt()
    {
        AcceptButton = null;
        while (prompt.Controls.Count != 0)
        {
            var control = prompt.Controls[0];
            if (control is TextBox input)
                input.Clear();
            control.Dispose();
        }
    }

    private void SetQr(string? dataUrl)
    {
        qr.Image?.Dispose();
        qr.Image = null;
        qr.Visible = false;
        if (dataUrl is null)
            return;
        const string prefix = "data:image/png;base64,";
        if (!dataUrl.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) || dataUrl.Length > 1_000_000)
            throw new FormatException("Invalid QR image");
        using var stream = new MemoryStream(Convert.FromBase64String(dataUrl[prefix.Length..]));
        using var image = Image.FromStream(stream);
        qr.Image = new Bitmap(image);
        qr.Visible = true;
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        base.OnFormClosing(e);
        if (!e.Cancel)
        {
            active?.Cancel();
            ClearPrompt();
            SetQr(null);
        }
    }

    private sealed record ProfileItem(Account Account)
    {
        public override string ToString() => $"{Account.Source} · {Account.Id}";
    }
}
