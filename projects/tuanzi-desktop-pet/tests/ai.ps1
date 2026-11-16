param([switch]$LiveApi)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$qa=Join-Path $env:TEMP ('TuanziAiVerify-'+[Guid]::NewGuid().ToString('N'))
. (Join-Path $root 'Tuanzi.ps1') -NoRun -DataRoot $qa
function Assert($ok,[string]$label) { if (-not $ok) { throw "FAILED: $label" }; "PASS: $label" }
function Wait-AiWorker {
    $frame=[Windows.Threading.DispatcherFrame]::new()
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $timer.Interval=[TimeSpan]::FromMilliseconds(70)
    $timer.Add_Tick({ if (-not $pending -or $watch.Elapsed.TotalSeconds -gt 55) { $frame.Continue=$false } })
    $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $timer.Stop() }
    Assert (-not $pending) 'AI worker settled'
}
function Click([string]$name) { $ui[$name].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)) }
try {
    $syntheticKey='sk-test-'+[Guid]::NewGuid().ToString('N')
    Save-ApiSecret $qa 'deepseek' $syntheticKey
    $cipher=[IO.File]::ReadAllBytes((Get-ApiSecretPath $qa 'deepseek'))
    Assert ((Read-ApiSecret $qa 'deepseek') -ceq $syntheticKey -and -not [Text.Encoding]::UTF8.GetString($cipher).Contains($syntheticKey)) 'Windows encryption round trip keeps plaintext out of credential file'
    Assert (-not (Read-ApiSecret $qa 'openai')) 'provider credentials remain separate'
    $refused=$false
    try { $null=Invoke-Api 'chat' @() @{provider='deepseek'} $syntheticKey 'https://api.openai.com/v1' } catch { $refused=$_.Exception.Message -like '*地址与服务不匹配*' }
    Assert $refused 'mismatched provider cannot receive a key'
    $refused=$false
    try { $null=Invoke-Api 'audio' 'missing.wav' @{provider='deepseek'} $syntheticKey } catch { $refused=$_.Exception.Message -like '*不能转写录音*' }
    Assert $refused 'DeepSeek audio is rejected before opening or sending a file'
    $workerDir=Join-Path $qa 'worker'
    $null=[IO.Directory]::CreateDirectory($workerDir)
    Copy-Item -LiteralPath (Join-Path $root 'Core.ps1') -Destination $workerDir
    $stub=@'
function Invoke-Api($kind,$data,$settings,$key) {
    if ($key -eq 'bad') { throw 'API 密钥未通过验证，请到设置检查。' }
    '连接成功。'
}
'@
    [IO.File]::AppendAllText((Join-Path $workerDir 'Core.ps1'),("`r`n"+$stub),[Text.UTF8Encoding]::new($false))
    $savedRoot=$script:AppRoot
    try {
        $script:AppRoot=$workerDir
        $ui.ApiKey.Password=$syntheticKey
        Click 'EnableApi'
        Wait-AiWorker
        Assert ($apiSettings.provider -eq 'deepseek' -and $ui.ApiKey.Password.Length -eq 0 -and $ui.ApiConnection.Text -like '*已启用*') 'connect button verifies and activates selected provider'
        $metadata=[IO.File]::ReadAllText($aiConfigPath)
        Assert (-not $metadata.Contains($syntheticKey) -and ($metadata | ConvertFrom-Json).enabled) 'preferences contain no API key'
        $ui.MinutesProvider.SelectedIndex=3
        Assert ((Get-MinutesConfig).provider -eq 'deepseek') 'DeepSeek minutes use the active DeepSeek settings'
        $ui.MinutesProvider.SelectedIndex=1
        $refused=$false
        try { $null=Get-MinutesConfig } catch { $refused=$true }
        Assert $refused 'minutes cannot send a key to a different provider'
        $ui.ApiKey.Password='bad'
        Click 'TestApi'
        Wait-AiWorker
        Assert ($apiKey -ceq $syntheticKey -and $ui.ApiConnection.Text -like '*未通过验证*' -and $ui.EnableApi.IsEnabled) 'failed connection leaves current AI and controls usable'
    } finally { $script:AppRoot=$savedRoot }
    Click 'ForgetApi'
    Assert (-not $apiKey -and -not [IO.File]::Exists((Get-ApiSecretPath $qa 'deepseek'))) 'forget removes encrypted key and active memory configuration'
    $ui.ApiKey.Password='not-persisted'
    $ui.ApiProvider.SelectedIndex=1
    Assert ($ui.ApiKey.Password.Length -eq 0 -and $ui.AudioSettings.Visibility -eq 'Visible') 'provider switch clears password and shows relevant capabilities'
    $ui.ApiProvider.SelectedIndex=0
    Assert ($ui.AudioSettings.Visibility -eq 'Collapsed') 'DeepSeek settings avoid an unsupported audio model'
    if ($LiveApi) {
        $realKey=Read-ApiSecret (Join-Path $env:LOCALAPPDATA 'TuanziDesk') 'deepseek'
        Assert ([bool]$realKey) 'local DeepSeek credential is available'
        $candidate=@{key=$realKey;settings=@{provider='deepseek';chat='deepseek-flash';audio=''};remember=$false;activate=$true}
        Use-AiCandidate $candidate
        Submit-Chat '你好团子，请用一句话鼓励我开始整理桌面。'
        Wait-AiWorker
        Assert ($chatLog.Count -eq 2 -and $chatLog[1].role -eq 'assistant' -and $chatLog[1].content.Length -gt 2) 'live DeepSeek chat returns through the UI worker'
        $ui.Incoming.Text='请问这周什么时候能发给我资料？'
        Submit-Draft
        Wait-AiWorker
        Assert ($ui.Outgoing.Text.Length -gt 2) 'live DeepSeek reply draft renders'
        Start-Work 'text' $SampleText '合成会议待办验证'
        Wait-AiWorker
        Assert ($state.tasks.Count -eq 3 -and @($state.tasks | Where-Object { $_.owner -eq '小周' -and $_.due -eq '待确认' }).Count -eq 1) 'live DeepSeek task extraction preserves missing deadlines'
        $report=Save-FullMinutes $archive '合成AI会议' '合成转写' $SampleText @{provider='deepseek';chat='deepseek-flash';extractTasks=$true} $realKey
        Assert ($report.text -match '小林' -and $report.text -match '待办|行动') 'live DeepSeek full text minutes cover the synthetic meeting'
        Assert ($report.tasksReady -and $report.tasks.Count -eq 3) 'live DeepSeek minutes also extract verified action items'
        $beforeImport=$taskBook.items.Count
        Finish-Minutes $report
        Assert ($taskBook.items.Count -eq $beforeImport) 'same text from transcript and minutes is deduplicated'
        $realKey=''; $candidate=$null
    }
} finally {
    Stop-Companion; $minutesTimer.Stop(); $voiceTimer.Stop(); $workTimer.Stop()
    if ($pending) { $pending.worker.Stop(); $pending.worker.Dispose(); $script:pending=$null }
    $script:apiKey=''; $script:apiSettings=$null
}
'All AI checks passed.'
