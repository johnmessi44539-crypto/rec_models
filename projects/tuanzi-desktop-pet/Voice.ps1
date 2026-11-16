function Initialize-VoiceListener {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $script:notificationListener = [Windows.UI.Notifications.Management.UserNotificationListener,Windows.UI.Notifications,ContentType=WindowsRuntime]::Current
    $script:toastKind = [Windows.UI.Notifications.NotificationKinds,Windows.UI.Notifications,ContentType=WindowsRuntime]::Toast
    $itemType = [Windows.UI.Notifications.UserNotification,Windows.UI.Notifications,ContentType=WindowsRuntime]
    $listType = [Collections.Generic.IReadOnlyList`1].MakeGenericType($itemType)
    $toTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $_.GetGenericArguments().Count -eq 1 -and
        $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
    } | Select-Object -First 1
    $script:notificationTaskMethod = $toTask.MakeGenericMethod($listType)
}

function Start-NotificationRead {
    $operation = $notificationListener.GetNotificationsAsync($toastKind)
    return ,($notificationTaskMethod.Invoke($null, @($operation)))
}

function Get-MessageApp([string]$name) {
    switch -Regex ($name.Trim()) {
        '^(微信|WeChat|Weixin)$' { return '微信' }
        '^(QQ|腾讯QQ|Tencent QQ)$' { return 'QQ' }
    }
}

function Convert-MessageToast([string]$platform, [string[]]$fields) {
    $pieces = @($fields | ForEach-Object { ($_ -replace '\s+', ' ').Trim() } | Where-Object { $_ })
    if (-not $pieces.Count) { return "叮，$platform 有一条新通知。" }
    $sender = ''
    $body = ''
    if ($pieces.Count -ge 2 -and -not (Get-MessageApp $pieces[0])) {
        $sender = $pieces[0]
        $body = $pieces[1..($pieces.Count - 1)] -join '，'
    } else {
        $body = if ($pieces.Count -gt 1) { $pieces[1..($pieces.Count - 1)] -join '，' } else { $pieces[0] }
        if ($body -match '^(?<from>[^:：!?！？。]{1,50})[:：]\s*(?<body>.+)$') {
            $sender = $Matches.from.Trim()
            $body = $Matches.body.Trim()
        }
    }
    if ($body.Length -gt 280) { $body = $body.Substring(0, 280) + '。后面的内容请打开客户端查看。' }
    if (-not $sender) { return "叮，$platform 有新通知。$body" }
    if ($body -match '[？?吗呢么]$|了没有$|有没有|是不是|能不能|是否') {
        if ($body -notmatch '[？?]$') { $body += '？' }
        return "叮，${sender}在${platform}上给你发了消息，问你：$body"
    }
    return "叮，${sender}在${platform}上给你发了消息。消息是：$body"
}

function Get-VoiceSynth {
    if ($script:voiceSynth) { return $script:voiceSynth }
    Add-Type -AssemblyName System.Speech
    $synth = [System.Speech.Synthesis.SpeechSynthesizer]::new()
    $voices = @($synth.GetInstalledVoices() | Where-Object { $_.Enabled -and $_.VoiceInfo.Culture.Name -like 'zh-*' })
    $zh = $voices | Where-Object { $_.VoiceInfo.Name -like '*Yaoyao*' } | Select-Object -First 1
    if (-not $zh) { $zh = $voices | Select-Object -First 1 }
    if (-not $zh) { $synth.Dispose(); throw 'Windows 未安装中文语音，请在系统的语言设置中安装中文语音包。' }
    $synth.SelectVoice($zh.VoiceInfo.Name)
    $synth.Rate = 0
    $script:voiceSynth = $synth
    return $synth
}

function Get-TuanziSsml([string]$line, [string]$culture) {
    $safe = [Security.SecurityElement]::Escape($line)
    $safe = $safe -replace '^叮[，。]', '叮！<break time="170ms"/>'
    return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='$culture'><prosody pitch='+25%' rate='+9%'>$safe</prosody></speak>"
}

function Speak-Message([string]$line, [bool]$character = $true) {
    $synth = Get-VoiceSynth
    if ($character) { $null = $synth.SpeakSsmlAsync((Get-TuanziSsml $line $synth.Voice.Culture.Name)) }
    else { $null = $synth.SpeakAsync($line) }
}

function Stop-MessageVoice {
    if ($script:voiceSynth) { $script:voiceSynth.SpeakAsyncCancelAll() }
}
