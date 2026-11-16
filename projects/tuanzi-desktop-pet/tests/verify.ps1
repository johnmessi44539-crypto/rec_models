param([switch]$LiveNotifications)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$qa = Join-Path $env:TEMP ('TuanziVerify-' + [Guid]::NewGuid().ToString('N'))
. (Join-Path $root 'Tuanzi.ps1') -NoRun -DataRoot $qa
function Assert($ok,[string]$label) {
    if (-not $ok) { throw "FAILED: $label" }
    Write-Output "PASS: $label"
}
function Wait-Worker {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $timer.Interval = [TimeSpan]::FromMilliseconds(60)
    $timer.Add_Tick({ if (-not $pending -or $clock.Elapsed.TotalSeconds -gt 8) { $frame.Continue=$false } })
    $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $timer.Stop() }
    Assert (-not $pending) 'worker settled'
}
Dispatch 'NavVoice'
Assert ($ui.Voice.Visibility -eq 'Visible') 'voice route'
$line = Convert-MessageToast '微信' @('张三','今天吃饭了没有')
Assert ($line -like '*张三在微信*问你：今天吃饭了没有？') 'question phrasing'
$xml = [xml](Get-TuanziSsml '<xml>&消息' 'zh-CN')
Assert ($xml.speak.prosody.InnerText -eq '<xml>&消息') 'SSML escapes message content'
if ($LiveNotifications) {
    Start-Voice
    Assert ($voiceTimer.IsEnabled) 'notification access'
    $null = $voiceTask.GetAwaiter().GetResult()
    Pause-Voice
    Assert (-not $voiceTimer.IsEnabled) 'pause listener'
}
$transcript = ("小林(00:01:05)：负责周五前修改图。`n" * 500)
$chunks = @(Split-Transcript $transcript)
Assert ($chunks.Count -gt 1 -and ($chunks -join '') -ceq $transcript) 'long transcript split without loss'
$script:calls = 0
function Invoke-MinutesModel($prompt,$body,$config,$key) { $script:calls++; '讨论、行动与待确认问题。' }
$first = Save-FullMinutes $archive '测试会议' '合成逐字稿' $transcript @{} ''
$count = $calls
$second = Save-FullMinutes $archive '测试会议' '合成逐字稿' $transcript @{} ''
Assert ($first.path -eq $second.path -and $calls -eq $count) 'archive skips identical transcript'
$payload = '{"minutes":{"paragraphs":[{"start_time":65000,"speaker_info":{"username":"小林"},"sentences":[{"words":[{"text":"修改图。"}]}]}]},"more":false}' | ConvertFrom-Json
Assert ((Get-TmeetTranscript $payload) -eq '小林 (00:01:05)：修改图。') 'Tencent words, speaker and timestamp'
$translated = '{"minutes":{"paragraphs":[{"start_time":"00:06","speaker":"小林","sentences":[{"words":[{"text":"修改图。"}]}]}]},"more":false}' | ConvertFrom-Json
Assert ((Get-TmeetTranscript $translated) -eq '小林 (00:06)：修改图。') 'actual CLI display timestamps and speaker'
$payload.more = $true
$refused = $false
try { $null=Get-TmeetTranscript $payload } catch { $refused=$true }
Assert $refused 'incomplete transcript refused'
$script:pages = 0
function Invoke-TmeetRead($cli,$argv) {
    $script:pages++
    $data = [pscustomobject]@{records=@([pscustomobject]@{
        meeting_record_id='record_1';meeting_id='meeting_1';subject='同一场会议';record_file_id="file_$pages"
    });next_page_token=''}
    if ($pages -eq 1) { $data.next_page_token='next_page' }
    $data
}
$records = @(Get-TmeetRecordCandidates 'mock' ([DateTimeOffset]::Now.AddDays(-1)) ([DateTimeOffset]::Now))
Assert ($pages -eq 2 -and $records.Count -eq 1 -and $records[0].files.Count -eq 2) 'cloud pages grouped before summary'
Dispatch 'Sample'
Assert ($state.tasks.Count -eq 3 -and $state.tasks[2].due -eq '待确认') 'original meeting demo'
Dispatch 'DemoFolder'
Assert ($plan.Count -eq 4) 'file preview'
Dispatch 'ApplyMoves'
Assert ($plan.Count -eq 0) 'file moves'
Dispatch 'Undo'
Assert ($plan.Count -eq 4) 'file rollback'
$ui.AutoReplyCheck.IsChecked=$true
Dispatch 'DemoMessage'
Assert ($replyLog.Count -eq 1) 'receipt sent to demo only'
# Verify the same background worker used by the UI, with synthetic input.
$workerDir = Join-Path $qa 'worker'
$null=[IO.Directory]::CreateDirectory($workerDir)
Copy-Item -LiteralPath (Join-Path $root 'Core.ps1'),(Join-Path $root 'Minutes.ps1') -Destination $workerDir
$stub = @'
function Get-FullMinutes($body,$config,$key) {
    if ($body -eq 'cancel') { Start-Sleep -Seconds 5 }
    return '合成测试纪要'
}
'@
[IO.File]::AppendAllText((Join-Path $workerDir 'Minutes.ps1'), ("`r`n"+$stub), [Text.UTF8Encoding]::new($false))
$savedRoot=$script:AppRoot
$script:AppRoot=$workerDir
try {
    $file=Join-Path $qa 'synthetic.txt'
    [IO.File]::WriteAllText($file,'正常测试',[Text.UTF8Encoding]::new($false))
    Start-Work 'minutes' @{archive=$archive;file=$file;config=@{}} '测试'
    Wait-Worker
    Assert ($ui.MinutesResult.Text -like '*合成测试纪要*') 'worker result rendered'
    [IO.File]::WriteAllText($file,'cancel',[Text.UTF8Encoding]::new($false))
    $before=@(Get-ChildItem -LiteralPath $archive -Filter '*.md').Count
    Start-Work 'minutes' @{archive=$archive;file=$file;config=@{}} '测试取消'
    Dispatch 'CancelMinutes'
    Wait-Worker
    Assert (@(Get-ChildItem -LiteralPath $archive -Filter '*.md').Count -eq $before -and $ui.ImportMinutes.IsEnabled) 'cancel leaves archives intact and UI usable'
} finally { $script:AppRoot=$savedRoot; $voiceTimer.Stop(); $minutesTimer.Stop(); if ($voiceSynth) { $voiceSynth.Dispose() } }
Write-Output 'All verification checks passed.'
