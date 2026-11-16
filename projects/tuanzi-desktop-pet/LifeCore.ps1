$ErrorActionPreference = 'Stop'

function New-PetLife([DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    [pscustomobject]@{
        version=1; adoptedUtc=$now.ToString('o'); lastUtc=$now.ToString('o')
        fullness=82.0; water=82.0; energy=85.0; mood=88.0; sleeping=$false
        wander=$true; topmost=$true; scale=1.0; left=$null; top=$null
        lastFeedUtc=''; lastPatUtc=''; lastWaterUtc=''
        totalSessions=0; totalMinutes=0; sessions=@(); journal=@()
        focus=[pscustomobject]@{
            phase='idle'; paused=$false; deadline=''; remaining=0
            workMinutes=25; breakMinutes=5; title='自由专注'; voice=$true
        }
    }
}

function Get-LifeNumber($value, [double]$fallback, [double]$minimum, [double]$maximum) {
    try { $number = [double]$value } catch { return $fallback }
    if ($null -eq $value -or [double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $fallback }
    return [Math]::Max($minimum, [Math]::Min($maximum, $number))
}

function Convert-LifeTime($value, [DateTimeOffset]$fallback) {
    $parsed = [DateTimeOffset]::MinValue
    if ([DateTimeOffset]::TryParse([string]$value, [ref]$parsed)) { return $parsed }
    return $fallback
}

function Repair-PetLife($value, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    $clean = New-PetLife $now
    if (-not $value) { return $clean }
    foreach ($key in 'fullness','water','energy','mood') { $clean.$key = Get-LifeNumber $value.$key $clean.$key 0 100 }
    foreach ($key in 'sleeping','wander','topmost') { if ($value.$key -is [bool]) { $clean.$key = $value.$key } }
    $clean.scale = Get-LifeNumber $value.scale 1 .7 1.4
    foreach ($key in 'left','top') {
        if ($null -ne $value.$key) { $clean.$key = Get-LifeNumber $value.$key 0 -100000 100000 }
    }
    foreach ($key in 'adoptedUtc','lastUtc','lastFeedUtc','lastPatUtc','lastWaterUtc') {
        $fallback = if ($key -like 'last*Utc' -and $key -ne 'lastUtc') { [DateTimeOffset]::MinValue } else { $now }
        $clean.$key = (Convert-LifeTime $value.$key $fallback).ToString('o')
    }
    $clean.totalSessions = [int](Get-LifeNumber $value.totalSessions 0 0 1000000)
    $clean.totalMinutes = [int](Get-LifeNumber $value.totalMinutes 0 0 100000000)
    $clean.sessions = @($value.sessions | Where-Object { $_.minutes -gt 0 -and $_.completedUtc } | Select-Object -First 60)
    $clean.journal = @($value.journal | Where-Object { $_.time -and $_.text } | Select-Object -First 8)
    if ($value.focus) {
        $f = $value.focus
        if ($f.phase -in 'idle','work','break','awaitBreak','awaitWork') { $clean.focus.phase = [string]$f.phase }
        if ($f.paused -is [bool]) { $clean.focus.paused = $f.paused }
        if ($f.voice -is [bool]) { $clean.focus.voice = $f.voice }
        $clean.focus.workMinutes = [int](Get-LifeNumber $f.workMinutes 25 1 180)
        $clean.focus.breakMinutes = [int](Get-LifeNumber $f.breakMinutes 5 1 60)
        $clean.focus.remaining = [int](Get-LifeNumber $f.remaining 0 0 10800)
        $clean.focus.title = if ($f.title) { ([string]$f.title).Substring(0,[Math]::Min(120,([string]$f.title).Length)) } else { '自由专注' }
        $deadline = Convert-LifeTime $f.deadline ([DateTimeOffset]::MinValue)
        if ($clean.focus.phase -in 'work','break' -and -not $clean.focus.paused -and $deadline -eq [DateTimeOffset]::MinValue) {
            $clean.focus.phase = 'idle'
        } else { $clean.focus.deadline = $deadline.ToString('o') }
    }
    return $clean
}

function Update-PetNeeds($life, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    $last = Convert-LifeTime $life.lastUtc $now
    # A long absence only counts as two hours of gentle decay.
    $minutes = [Math]::Max(0, [Math]::Min(120, ($now - $last).TotalMinutes))
    $life.fullness = Get-LifeNumber ($life.fullness - .035 * $minutes) 80 0 100
    $life.water = Get-LifeNumber ($life.water - .05 * $minutes) 80 0 100
    $delta = if ($life.sleeping) { .5 } else { -.045 }
    $life.energy = Get-LifeNumber ($life.energy + $delta * $minutes) 80 0 100
    $life.mood = Get-LifeNumber ($life.mood - .015 * $minutes) 80 0 100
    $life.lastUtc = $now.ToString('o')
}

function Add-PetJournal($life, [string]$text, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    $life.journal = @([pscustomobject]@{time=$now.ToString('o');text=$text}) + @($life.journal | Select-Object -First 7)
}

function Invoke-PetCare($life, [string]$action, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    Update-PetNeeds $life $now
    $phrase = ''; $pose = 'happy'; $reward = 0
    switch ($action) {
        'feed' {
            if (($now - (Convert-LifeTime $life.lastFeedUtc ([DateTimeOffset]::MinValue))).TotalSeconds -lt 20) {
                return [pscustomobject]@{ok=$false;phrase='嘴里还有小鱼，等我嚼完喵。';pose='eat';reward=0}
            }
            $life.lastFeedUtc = $now.ToString('o'); $life.sleeping = $false
            $life.fullness = [Math]::Min(100, $life.fullness + 22)
            $life.mood = [Math]::Min(100, $life.mood + 4)
            $phrase='咔嚓咔嚓，谢谢小鱼干！'; $pose='eat'; $reward=1
        }
        'water' {
            if (($now - (Convert-LifeTime $life.lastWaterUtc ([DateTimeOffset]::MinValue))).TotalSeconds -lt 10) {
                return [pscustomobject]@{ok=$false;phrase='水碗满满的，留着慢慢喝。';pose='drink';reward=0}
            }
            $life.lastWaterUtc=$now.ToString('o'); $life.sleeping=$false
            $life.water=[Math]::Min(100, $life.water+25)
            $phrase='咕噜咕噜，你也喝口水吧。'; $pose='drink'
        }
        'pat' {
            if (($now - (Convert-LifeTime $life.lastPatUtc ([DateTimeOffset]::MinValue))).TotalSeconds -lt 8) {
                return [pscustomobject]@{ok=$false;phrase='呼噜呼噜，已经很开心啦。';pose='happy';reward=0}
            }
            $life.lastPatUtc=$now.ToString('o'); $life.sleeping=$false
            $life.mood=[Math]::Min(100,$life.mood+8)
            $phrase='蹭蹭你的手，今天也喜欢你。'
        }
        'sleep' {
            $life.sleeping = -not $life.sleeping
            if ($life.sleeping) { $phrase='蜷成一团，陪你安静待着。'; $pose='sleep' }
            else { $phrase='伸个懒腰，团子回来啦！'; $pose='idle' }
        }
        default { throw '没有这个小猫互动。' }
    }
    Add-PetJournal $life $phrase $now
    [pscustomobject]@{ok=$true;phrase=$phrase;pose=$pose;reward=$reward}
}

function Get-FocusSeconds($life, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    if ($life.focus.phase -notin 'work','break') { return 0 }
    if ($life.focus.paused) { return [int]$life.focus.remaining }
    $deadline = Convert-LifeTime $life.focus.deadline $now
    return [int][Math]::Max(0, [Math]::Ceiling(($deadline - $now).TotalSeconds))
}

function Start-PetFocus($life, [int]$minutes, [string]$title, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    if ($life.focus.phase -notin 'idle','awaitWork') { throw '本轮还在进行，先结束或完成它吧。' }
    if ($minutes -lt 1 -or $minutes -gt 180) { throw '专注时长需要在 1 到 180 分钟之间。' }
    $life.focus.phase='work'; $life.focus.paused=$false; $life.focus.workMinutes=$minutes
    $life.focus.remaining=$minutes*60; $life.focus.deadline=$now.AddMinutes($minutes).ToString('o')
    $life.focus.title = if ($title) { $title.Substring(0,[Math]::Min(120,$title.Length)) } else { '自由专注' }
    $life.sleeping=$false
}

function Start-PetBreak($life, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    if ($life.focus.phase -ne 'awaitBreak') { throw '先完成这一轮专注吧。' }
    $life.focus.phase='break'; $life.focus.paused=$false
    $life.focus.remaining=$life.focus.breakMinutes*60
    $life.focus.deadline=$now.AddMinutes($life.focus.breakMinutes).ToString('o')
}

function Switch-PetFocusPause($life, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    if ($life.focus.phase -notin 'work','break') { return }
    if ($life.focus.paused) {
        $life.focus.deadline=$now.AddSeconds($life.focus.remaining).ToString('o')
        $life.focus.paused=$false
    } else {
        $life.focus.remaining=Get-FocusSeconds $life $now
        $life.focus.paused=$true
    }
}

function Complete-PetFocus($life, [DateTimeOffset]$now = [DateTimeOffset]::UtcNow) {
    if ($life.focus.phase -notin 'work','break' -or $life.focus.paused -or (Get-FocusSeconds $life $now) -gt 0) { return '' }
    $phase=$life.focus.phase
    $life.focus.remaining=0; $life.focus.paused=$false
    if ($phase -eq 'work') {
        $life.focus.phase='awaitBreak'
        $life.totalSessions++; $life.totalMinutes += $life.focus.workMinutes
        $life.mood=[Math]::Min(100,$life.mood+5)
        $record=[pscustomobject]@{title=$life.focus.title;minutes=$life.focus.workMinutes;completedUtc=$life.focus.deadline}
        $life.sessions=@($record)+@($life.sessions | Select-Object -First 59)
        Add-PetJournal $life ("一起专注了 $($record.minutes) 分钟：$($record.title)") $now
    } else { $life.focus.phase='awaitWork' }
    return $phase
}

function Stop-PetFocus($life) {
    $life.focus.phase='idle'; $life.focus.paused=$false; $life.focus.deadline=''; $life.focus.remaining=0
}

function Get-BoundedPetPosition([double]$left,[double]$top,[double]$width,[double]$height,$area) {
    [pscustomobject]@{
        left=[Math]::Max($area.Left,[Math]::Min($left,[Math]::Max($area.Left,$area.Right-$width)))
        top=[Math]::Max($area.Top,[Math]::Min($top,[Math]::Max($area.Top,$area.Bottom-$height)))
    }
}
