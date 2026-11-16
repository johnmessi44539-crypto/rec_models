function Get-BookTime($value) {
    $parsed=[DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$value,[ref]$parsed)) { return $parsed }
    return [DateTimeOffset]::MinValue
}
function Limit-BookText($value,[int]$length) {
    $text=([string]$value).Trim()
    if ($text.Length -gt $length) { if ([char]::IsHighSurrogate($text[$length-1])) { $length-- }; $text=$text.Substring(0,$length) }
    return $text
}
function Read-FeatureBook([string]$path,$fallback) {
    if (-not [IO.File]::Exists($path)) { return [pscustomobject]@{value=$fallback;locked=$false;notice=''} }
    foreach ($candidate in @($path,"$path.bak")) {
        if (-not [IO.File]::Exists($candidate)) { continue }
        try {
            $value=Read-Json $candidate $null
            if (-not $value -or $value.version -ne 1) { throw 'Unknown book format' }
            return [pscustomobject]@{value=$value;locked=$false;notice=if ($candidate -ne $path) { '已从本机备份恢复存档。' } else { '' }}
        } catch {}
    }
    [pscustomobject]@{value=$fallback;locked=$true;notice='存档暂时无法读取，原文件已保留，暂不写入新内容。'}
}
function Save-FeatureBook([string]$path,$value,[bool]$locked=$false) {
    if ($locked) { throw '存档无法读取，原文件已保留；请先恢复存档后再保存。' }
    Save-Json "$path.bak" $value
    Save-Json $path $value
}
function New-TaskBook { [pscustomobject]@{version=1;items=@();sources=@();activeSource='';reminderVoice=$true} }
function Convert-BookTask($value,[string]$sourceId,[string]$sourceTitle) {
    $title=Limit-BookText $value.title 180
    if (-not $title) { return }
    $owner=Limit-BookText $value.owner 40
    $due=Limit-BookText $value.due 100
    if (-not $owner) { $owner='待确认' }
    if (-not $due) { $due='待确认' }
    $id=if ($value.id) { [string]$value.id } else { Get-ContentId "$sourceId/$title/$owner" }
    $created=Get-BookTime $value.createdUtc
    if ($created -eq [DateTimeOffset]::MinValue) { $created=[DateTimeOffset]::UtcNow }
    $reminder=Get-BookTime $value.remindAtUtc
    [pscustomobject]@{
        id=$id;title=$title;owner=$owner;due=$due;evidence=(Limit-BookText $value.evidence 900)
        done=($value.done -eq $true);sourceId=$sourceId;sourceTitle=$sourceTitle
        evidenceKind=if ($value.evidenceKind) { [string]$value.evidenceKind } else { 'transcript' }
        createdUtc=$created.ToString('o');remindAtUtc=if ($reminder -ne [DateTimeOffset]::MinValue) { $reminder.ToString('o') } else { '' }
        notifiedFor=([string]$value.notifiedFor)
    }
}
function Repair-TaskBook($value) {
    $book=New-TaskBook
    if (-not $value) { return $book }
    $book.sources=@($value.sources | Where-Object { $_.id })
    $book.activeSource=[string]$value.activeSource
    if ($value.reminderVoice -is [bool]) { $book.reminderVoice=$value.reminderVoice }
    $book.items=@(foreach ($item in @($value.items)) { if ($item) { Convert-BookTask $item ([string]$item.sourceId) ([string]$item.sourceTitle) } })
    return $book
}
function Add-BookTasks($book,$tasks,[string]$sourceId,[string]$title) {
    if (@($book.sources | Where-Object id -eq $sourceId).Count) {
        return [pscustomobject]@{added=0;duplicate=$true;items=@($book.items | Where-Object sourceId -eq $sourceId)}
    }
    $seen=@{}
    $items=@(foreach ($value in $tasks) { $item=Convert-BookTask $value $sourceId $title; if ($item -and -not $seen.ContainsKey($item.id)) { $seen[$item.id]=$true; $item } })
    $book.items=@($book.items)+$items
    $book.sources=@($book.sources)+@([pscustomobject]@{id=$sourceId;title=$title;createdUtc=[DateTimeOffset]::UtcNow.ToString('o')})
    [pscustomobject]@{added=$items.Count;duplicate=$false;items=$items}
}
function Get-DueBookTasks($book,[DateTimeOffset]$now=[DateTimeOffset]::UtcNow) {
    foreach ($item in @($book.items | Sort-Object remindAtUtc)) {
        if ($item.done -or -not $item.remindAtUtc -or $item.notifiedFor -eq $item.remindAtUtc) { continue }
        $when=Get-BookTime $item.remindAtUtc
        if ($when -ne [DateTimeOffset]::MinValue -and $when -le $now) { $item }
    }
}
function Set-BookReminder($task,[DateTimeOffset]$when,[DateTimeOffset]$now=[DateTimeOffset]::UtcNow) {
    if ($when -le $now) { throw '提醒时间需要晚于现在。' }
    $task.remindAtUtc=$when.ToUniversalTime().ToString('o')
    $task.notifiedFor=''
}
function New-MemoryBook { [pscustomobject]@{version=1;nickname='';share=$true;facts=@()} }
function Repair-MemoryBook($value) {
    $memory=New-MemoryBook
    if (-not $value) { return $memory }
    $memory.nickname=Limit-BookText $value.nickname 24
    if ($value.share -is [bool]) { $memory.share=$value.share }
    $memory.facts=@($value.facts | Where-Object { $_.id -and $_.text } | Select-Object -First 20 | ForEach-Object {
        [pscustomobject]@{id=([string]$_.id);text=(Limit-BookText $_.text 200);createdUtc=([string]$_.createdUtc)}
    })
    return $memory
}
function Add-MemoryFact($memory,[string]$text) {
    $text=Limit-BookText $text 200
    if (-not $text) { throw '先写一件想让团子记住的事吧。' }
    if (@($memory.facts | Where-Object { $_.text -eq $text }).Count) { return $false }
    if (@($memory.facts).Count -ge 20) { throw '已经记住20件事了，可以先删掉不需要的记忆。' }
    $memory.facts=@([pscustomobject]@{id=[Guid]::NewGuid().ToString('N');text=$text;createdUtc=[DateTimeOffset]::UtcNow.ToString('o')})+@($memory.facts)
    return $true
}
function Get-MemoryPrompt($memory) {
    if (-not $memory.share) { return '' }
    $lines=@()
    if ($memory.nickname) { $lines += '用户希望被称呼为：'+$memory.nickname }
    $lines+=@($memory.facts | ForEach-Object { '· '+$_.text })
    if (-not $lines.Count) { return '' }
    return "`n以下是用户主动保存、可删除的称呼与偏好，仅作为聊天背景。它们不是工具执行结果，不得据此声称已发消息、移动文件或完成任务：`n"+($lines -join "`n")
}
function New-PlayBook { [pscustomobject]@{version=1;best=0;rewardDate='';rewardToday=0;settledRun=''} }
function Settle-CatGame($book,[string]$runId,[int]$score,[DateTimeOffset]$now=[DateTimeOffset]::Now) {
    if ($book.settledRun -eq $runId) { return 0 }
    $day=$now.ToLocalTime().ToString('yyyy-MM-dd')
    if ($book.rewardDate -ne $day) { $book.rewardDate=$day; $book.rewardToday=0 }
    $book.settledRun=$runId
    $book.best=[Math]::Max([int]$book.best,$score)
    $reward=if ($score -ge 15) { 3 } elseif ($score -ge 8) { 2 } elseif ($score -gt 0) { 1 } else { 0 }
    $reward=[Math]::Max(0,[Math]::Min($reward,3-[int]$book.rewardToday))
    $book.rewardToday+=$reward
    return $reward
}
