. (Join-Path $AppRoot 'Voice.ps1')
. (Join-Path $AppRoot 'Minutes.ps1')
$script:inbox = Join-Path $DataRoot '会议收件箱'
$script:archive = Join-Path $DataRoot '会议纪要'
$null = [IO.Directory]::CreateDirectory($inbox)
$null = [IO.Directory]::CreateDirectory($archive)
$script:livePath = Join-Path $DataRoot 'live.json'
$script:live = Read-Json $livePath ([pscustomobject]@{voice=$false; watch=$false; cloud=$false; from=''; provider=0; model='qwen3.5:2b'; processed=@()})
if (-not $live.PSObject.Properties['voiceStyle']) { $live | Add-Member -NotePropertyName voiceStyle -NotePropertyValue 0 }
if (-not $live.PSObject.Properties['extractTasks']) { $live | Add-Member -NotePropertyName extractTasks -NotePropertyValue $true }
$script:voiceTask = $null
$script:voiceTimer = [Windows.Threading.DispatcherTimer]::new()
$voiceTimer.Interval = [TimeSpan]::FromMilliseconds(1800)
$script:seenNotices = @{}
$script:noticeStart = [DateTimeOffset]::MaxValue
$script:minutesTimer = [Windows.Threading.DispatcherTimer]::new()
$minutesTimer.Interval = [TimeSpan]::FromSeconds(8)
$script:nextCloud = [DateTimeOffset]::MinValue
$script:retryFile = @{}
$script:retryMinutesUntil = [DateTime]::MinValue
$script:activeMinutesId = ''
$script:minutesInitializing = $true

function Save-Live { Save-Json $livePath $live }

function Start-Voice {
    if ($voiceTimer.IsEnabled) { return }
    try {
        Initialize-VoiceListener
        if ($notificationListener.GetAccessStatus() -ne 'Allowed') {
            $ui.VoiceState.Text = 'Windows 没有授予通知访问权限'
            $ui.VoiceLast.Text = '如愿意授予权限，请在 Windows 设置 → 隐私和安全性 → 通知中检查访问设置，然后重试。'
            return
        }
        $null = Get-VoiceSynth
        $script:noticeStart = [DateTimeOffset]::Now
        $seenNotices.Clear()
        $script:voiceTask = Start-NotificationRead
        $voiceTimer.Start()
        $ui.VoiceState.Text = '播报中 · 等待微信或 QQ 的新通知'
        $live.voice = $true
        Save-Live
    } catch {
        $ui.VoiceState.Text = '暂时无法开始播报'
        $ui.VoiceLast.Text = $_.Exception.GetBaseException().Message
    }
}

function Pause-Voice {
    $voiceTimer.Stop()
    Stop-MessageVoice
    $script:voiceTask = $null
    $live.voice = $false
    Save-Live
    $ui.VoiceState.Text = '播报已暂停'
}

$voiceTimer.Add_Tick({
    try {
        if ($notificationListener.GetAccessStatus() -ne 'Allowed') {
            Pause-Voice
            $ui.VoiceState.Text = '通知访问权限已关闭'
            return
        }
        if ($voiceTask -and -not $voiceTask.IsCompleted) { return }
        if ($voiceTask) {
            $items = $voiceTask.GetAwaiter().GetResult()
            foreach ($n in @($items | Sort-Object CreationTime)) {
                $platform = Get-MessageApp $n.AppInfo.DisplayInfo.DisplayName
                if (-not $platform -or $n.CreationTime -lt $noticeStart) { continue }
                $id = "$($n.Id)/$($n.CreationTime.UtcTicks)"
                if ($seenNotices.ContainsKey($id)) { continue }
                $seenNotices[$id] = [DateTime]::UtcNow
                if (($platform -eq 'QQ' -and -not $ui.VoiceQQ.IsChecked) -or ($platform -eq '微信' -and -not $ui.VoiceWeChat.IsChecked)) { continue }
                $fields = @()
                if ($ui.VoiceBody.IsChecked) {
                    $binding = $n.Notification.Visual.GetBinding('ToastGeneric')
                    if ($binding) { $fields = @($binding.GetTextElements() | ForEach-Object Text) }
                }
                Speak-Message (Convert-MessageToast $platform $fields) ($ui.VoiceStyle.SelectedIndex -eq 0)
                if (-not $life.sleeping) { Show-PetGesture 'idle' "$platform 有新来信，团子帮你念。" }
                $ui.VoiceLast.Text = "最近播报：$platform · $(Get-Date -Format 'HH:mm:ss')"
            }
            foreach ($oldId in @($seenNotices.Keys)) {
                if ($seenNotices[$oldId] -lt [DateTime]::UtcNow.AddHours(-12)) { $seenNotices.Remove($oldId) }
            }
        }
        $script:voiceTask = Start-NotificationRead
    } catch {
        Pause-Voice
        $ui.VoiceState.Text = '通知读取失败，播报已暂停'
        $ui.VoiceLast.Text = '可再次点击「开始播报」重试。'
    }
})

function Set-MinutesOptions {
    if ($minutesInitializing) { return }
    $live.provider = [int]$ui.MinutesProvider.SelectedIndex
    $live.model = $ui.OllamaModel.Text.Trim()
    $live.watch = [bool]$ui.WatchMinutes.IsChecked
    $live.extractTasks=[bool]$ui.MinutesToTasks.IsChecked
    if ($ui.WatchCloud.IsChecked -and -not $live.cloud) {
        if (-not (Find-Tmeet $DataRoot)) {
            $ui.WatchCloud.IsChecked = $false
            $ui.MinutesState.Text = '请按教程安装官方 tmeet CLI，并执行 tmeet auth login 后再开启。'
            return
        }
        $live.from = [DateTimeOffset]::Now.AddHours(-2).ToString('o')
        $script:nextCloud = [DateTimeOffset]::MinValue
    }
    $live.cloud = [bool]$ui.WatchCloud.IsChecked
    Save-Live
    if ($live.watch -or $live.cloud) { $ui.MinutesState.Text = '自动整理已开启，等候新逐字稿。' }
    else { $ui.MinutesState.Text = '自动整理已暂停。' }
}

function Get-MinutesConfig {
    if ($ui.MinutesProvider.SelectedIndex -eq 2) { return @{provider='tencent';extractTasks=[bool]$ui.MinutesToTasks.IsChecked} }
    if ($ui.MinutesProvider.SelectedIndex -in 1,3) {
        $wanted=if ($ui.MinutesProvider.SelectedIndex -eq 3) { 'deepseek' } else { 'openai' }
        $label=if ($wanted -eq 'deepseek') { 'DeepSeek' } else { 'OpenAI' }
        if (-not $apiKey -or (Get-ApiProvider $apiSettings) -ne $wanted) { throw "请先在「设置」连接 $label，或选择腾讯原生纪要。" }
        return @{provider=$wanted; chat=$apiSettings.chat;extractTasks=[bool]$ui.MinutesToTasks.IsChecked}
    }
    $model = $ui.OllamaModel.Text.Trim()
    if (-not $model -or $model -match 'cloud') { throw '请填写已安装的本机 Ollama 模型名。' }
    return @{provider='local'; model=$model;extractTasks=[bool]$ui.MinutesToTasks.IsChecked}
}

function Start-MinutesFile([string]$file, [string]$id) {
    $cfg = Get-MinutesConfig
    if ($cfg.provider -eq 'tencent') { throw '导入本地逐字稿时，请选 DeepSeek、本机 Ollama 或 OpenAI；腾讯原生纪要用于云录制。' }
    $script:retryMinutesUntil = [DateTime]::MinValue
    $script:activeMinutesId = $id
    Start-Work 'minutes' @{ config=$cfg; archive=$archive; file=$file } '正在逐段阅读完整逐字稿，再合并整场纪要……'
    $ui.MinutesState.Text = '正在逐段阅读完整逐字稿……'
}

function Finish-Minutes($result) {
    if (-not $result) { $ui.MinutesState.Text = '未发现可读取的新云录制逐字稿。稍后重试。'; Set-Status $ui.MinutesState.Text; return }
    $ui.MinutesResult.Text = $result.text
    $ui.CopyMinutes.IsEnabled=$true
    $id = if ($result.cloudId) { "cloud/$($result.cloudId)" } else { $activeMinutesId }
    if ($id) {
        $live.processed = @(@($live.processed) + @($id) | Where-Object { $_ } | Select-Object -Last 3000)
        Save-Live
    }
    $ui.MinutesState.Text = "已归档：$([IO.Path]::GetFileName($result.path))"
    if ($result.tasksReady) {
        $sourceId=if ($result.cloudId) { 'cloud/'+$result.cloudId } elseif ($result.sourceId) { $result.sourceId } else { 'minutes/'+(Get-ContentId $result.path) }
        $title=if ($result.title) { $result.title } else { [IO.Path]::GetFileNameWithoutExtension($result.path) }
        $added=Import-PlannerTasks $result.tasks $sourceId $title
        $taskBook.activeSource=$sourceId; Save-TaskBook
        $ui.MinutesState.Text+=" · 新增 $($added.added) 条待办"
        Render-Tasks; Update-FocusTasks
    }
    if ($result.taskError) { $ui.MinutesState.Text+=' · '+$result.taskError }
    Set-Status '会后纪要已经写好。'
    Show-PetGesture 'happy' '会后纪要写好了，喵。'
}

$minutesTimer.Add_Tick({
    if ($pending -or (-not $live.watch -and -not $live.cloud) -or [DateTime]::UtcNow -lt $script:retryMinutesUntil) { return }
    try {
        if ($live.watch) {
            foreach ($file in (Get-ChildItem -LiteralPath $inbox -File | Where-Object { $_.Extension -in '.txt','.md','.srt','.vtt' } | Sort-Object LastWriteTimeUtc)) {
                if ($file.LastWriteTimeUtc -gt [DateTime]::UtcNow.AddSeconds(-10) -or $file.Length -lt 1) { continue }
                $id = "inbox/$($file.Name)/$($file.Length)/$($file.LastWriteTimeUtc.Ticks)"
                if ($id -in $live.processed -or ($retryFile.ContainsKey($id) -and $retryFile[$id] -gt [DateTime]::UtcNow)) { continue }
                $retryFile[$id] = [DateTime]::UtcNow.AddMinutes(2)
                Start-MinutesFile $file.FullName $id
                return
            }
        }
        if ($live.cloud -and [DateTimeOffset]::Now -ge $nextCloud) {
            $script:nextCloud = [DateTimeOffset]::Now.AddMinutes(3)
            $cfg = Get-MinutesConfig
            $since = [DateTimeOffset]::Parse($live.from)
            if ($since -lt [DateTimeOffset]::Now.AddDays(-7)) { $since = [DateTimeOffset]::Now.AddDays(-7) }
            $ids = @($live.processed | Where-Object { $_ -like 'cloud/*' } | ForEach-Object { $_.Substring(6) })
            Start-Work 'cloudMinutes' @{config=$cfg; archive=$archive; ids=$ids; since=$since; cli=(Find-Tmeet $DataRoot)} '正在检查腾讯会议有无新的完整逐字稿……'
        }
    } catch { $ui.MinutesState.Text = $_.Exception.GetBaseException().Message; $script:retryMinutesUntil = [DateTime]::UtcNow.AddMinutes(2) }
})

function Dispatch-Live([string]$name) {
    switch ($name) {
        'StartVoice' { Start-Voice }
        'PauseVoice' { Pause-Voice }
        'TestVoice' { Speak-Message (Convert-MessageToast '微信' @('张三','今天吃饭了没有')) ($ui.VoiceStyle.SelectedIndex -eq 0) }
        'AuthorizeMeeting' {
            $cli = Find-Tmeet $DataRoot
            if (-not $cli) { throw '未找到官方 tmeet CLI，请按教程安装后重试。' }
            Start-Process -FilePath $cli -ArgumentList @('auth','login')
            $ui.MinutesState.Text = '请在打开的授权窗口和浏览器里完成腾讯会议登录，再开启自动拉取。'
        }
        'CancelMinutes' {
            if ($pending -and $pending.type -in 'minutes','cloudMinutes') {
                $pending.cancelled = $true
                $pending.progress.cancel = $true
                $null = $pending.worker.BeginStop($null,$null)
                $ui.CancelMinutes.IsEnabled = $false
                $ui.MinutesState.Text = '正在停止本次生成……'
            }
        }
        'OpenInbox' { Start-Process -FilePath explorer.exe -ArgumentList ('"' + $inbox + '"') }
        'OpenMinutes' { Start-Process -FilePath explorer.exe -ArgumentList ('"' + $archive + '"') }
        'CopyMinutes' { if ($ui.CopyMinutes.IsEnabled) { [Windows.Clipboard]::SetText($ui.MinutesResult.Text); Set-Status '完整纪要已复制。' } }
        'ImportMinutes' {
            if ($pending) { return }
            $null = Get-MinutesConfig
            $dialog = [Microsoft.Win32.OpenFileDialog]::new()
            $dialog.Title = '打开腾讯会议导出的完整逐字稿'
            $dialog.Filter = '逐字稿|*.txt;*.md;*.srt;*.vtt'
            if ($dialog.ShowDialog($window)) { Start-MinutesFile $dialog.FileName '' }
        }
    }
}

$ui.MinutesProvider.SelectedIndex = [int]$live.provider
$ui.VoiceStyle.SelectedIndex = [int]$live.voiceStyle
$ui.OllamaModel.Text = $live.model
$ui.WatchMinutes.IsChecked = [bool]$live.watch
$ui.WatchCloud.IsChecked = [bool]$live.cloud
$ui.MinutesToTasks.IsChecked=[bool]$live.extractTasks
$script:minutesInitializing = $false
if ($live.watch -or $live.cloud) { $ui.MinutesState.Text = '自动整理已开启，等候新逐字稿。' }
$latest = Get-ChildItem -LiteralPath $archive -Filter '*.md' -File | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($latest) { $ui.MinutesResult.Text = [IO.File]::ReadAllText($latest.FullName); $ui.MinutesState.Text = "最近归档：$($latest.Name)"; $ui.CopyMinutes.IsEnabled=$true }
$ui.WatchMinutes.Add_Click({ Set-MinutesOptions })
$ui.VoiceStyle.Add_SelectionChanged({ $live.voiceStyle = [int]$ui.VoiceStyle.SelectedIndex; Save-Live })
$ui.WatchCloud.Add_Click({ Set-MinutesOptions })
$ui.MinutesToTasks.Add_Click({ Set-MinutesOptions })
$ui.MinutesProvider.Add_SelectionChanged({ Set-MinutesOptions })
$ui.OllamaModel.Add_LostFocus({ Set-MinutesOptions })
$minutesTimer.Start()
