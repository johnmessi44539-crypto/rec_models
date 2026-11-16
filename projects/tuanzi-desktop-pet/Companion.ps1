. (Join-Path $AppRoot 'LifeCore.ps1')
$script:lifePath = Join-Path $DataRoot 'life.json'
try { $loadedLife = Read-Json $lifePath $null } catch { $loadedLife = $null }
$script:life = Repair-PetLife $loadedLife
Update-PetNeeds $life
$script:companionInitializing = $true
$script:gesturePose = 'idle'
$script:gestureUntil = [DateTimeOffset]::MinValue
$script:walkState = $null
$script:petDragging = $false
$script:petFrameName = ''
$script:nextWalk = [DateTimeOffset]::UtcNow.AddSeconds((Get-Random -Minimum 20 -Maximum 40))
$script:nextIdleLine = [DateTimeOffset]::UtcNow.AddSeconds(35)
$script:lastLifeSave = [DateTimeOffset]::UtcNow
$script:renderClock = [Diagnostics.Stopwatch]::StartNew()
$script:lastRender = 0.0
$script:petSprites = @{}
$sheet = [Windows.Media.Imaging.BitmapImage]::new()
$sheet.BeginInit()
$sheet.UriSource = [uri]([IO.Path]::GetFullPath((Join-Path $AppRoot 'assets/tuanzi-life-v3.png')))
$sheet.CacheOption = 'OnLoad'
$sheet.EndInit()
$sheet.Freeze()
$spriteNames = 'idle','happy','eat','drink','sleep','walk'
for ($i=0; $i -lt $spriteNames.Count; $i++) {
    $rect = [Windows.Int32Rect]::new(($i % 3)*512, [int][Math]::Floor($i/3)*512, 512, 512)
    $frame = [Windows.Media.Imaging.CroppedBitmap]::new($sheet,$rect)
    $frame.Freeze()
    $petSprites[$spriteNames[$i]] = $frame
}

function Get-PetArea([double]$left = $pet.Left, [double]$top = $pet.Top) {
    # WinForms reports physical pixels; WPF positions use device independent units.
    $factorX = [Windows.SystemParameters]::PrimaryScreenWidth / [Windows.Forms.Screen]::PrimaryScreen.Bounds.Width
    $factorY = [Windows.SystemParameters]::PrimaryScreenHeight / [Windows.Forms.Screen]::PrimaryScreen.Bounds.Height
    $source = [Windows.PresentationSource]::FromVisual($pet)
    if ($source -and $source.CompositionTarget) {
        $factorX = $source.CompositionTarget.TransformFromDevice.M11
        $factorY = $source.CompositionTarget.TransformFromDevice.M22
    }
    $selected = $null
    foreach ($screen in [Windows.Forms.Screen]::AllScreens) {
        $b = $screen.Bounds
        if (($left+$pet.Width/2) -ge $b.Left*$factorX -and ($left+$pet.Width/2) -lt $b.Right*$factorX -and
            ($top+$pet.Height/2) -ge $b.Top*$factorY -and ($top+$pet.Height/2) -lt $b.Bottom*$factorY) { $selected=$screen; break }
    }
    if (-not $selected) { $selected=[Windows.Forms.Screen]::PrimaryScreen }
    $r=$selected.WorkingArea
    [pscustomobject]@{Left=$r.Left*$factorX;Top=$r.Top*$factorY;Right=$r.Right*$factorX;Bottom=$r.Bottom*$factorY}
}

function Limit-PetPosition {
    $point = Get-BoundedPetPosition $pet.Left $pet.Top $pet.Width $pet.Height (Get-PetArea)
    $pet.Left=$point.left; $pet.Top=$point.top
}

function Save-Companion {
    $life.left=$pet.Left
    $life.top=if ($walkState) { $walkState.baseTop } else { $pet.Top }
    Save-Json $lifePath $life
    $script:lastLifeSave=[DateTimeOffset]::UtcNow
}

function Stop-PetWalk {
    if ($walkState) { $pet.Top=$walkState.baseTop }
    $script:walkState=$null
    $script:nextWalk=[DateTimeOffset]::UtcNow.AddSeconds((Get-Random -Minimum 22 -Maximum 48))
}

function Move-PetHome {
    Stop-PetWalk
    $area=Get-PetArea
    $pet.Left=$area.Right-$pet.Width-16
    $pet.Top=$area.Bottom-$pet.Height-8
    Limit-PetPosition
    Save-Companion
}

function Set-CompanionSize([double]$scale) {
    Stop-PetWalk
    $life.scale=$scale
    $pet.Width=226*$scale; $pet.Height=170*$scale+56
    $petArt.Width=170*$scale; $petArt.Height=170*$scale
    $petArt.Margin=[Windows.Thickness]::new(0,0,0,26)
    $pet.FindName('PetSpeech').MaxWidth=218*$scale
    Limit-PetPosition
}

function Get-PetCaption {
    if ($life.focus.phase -in 'work','break') {
        if ($life.focus.paused) { return '暂停一会儿，团子等你。' }
        $seconds=Get-FocusSeconds $life
        $clock='{0:00}:{1:00}' -f [Math]::Floor($seconds/60),($seconds%60)
        if ($life.focus.phase -eq 'work') { return "陪你专注 · $clock" }
        return "起来伸伸懒腰 · $clock"
    }
    if ($life.sleeping) { return '小猫充电中 · 呼噜呼噜' }
    if ($life.water -lt 30) { return '水碗空了，添一点点水？' }
    if ($life.fullness -lt 30) { return '想吃一口小鱼干，喵。' }
    if ($life.energy -lt 30) { return '眼皮有点重，想打个盹。' }
    return '团子值班中 · 点我'
}

function Show-PetGesture([string]$pose, [string]$phrase) {
    Stop-PetWalk
    $script:gesturePose=$pose
    $script:gestureUntil=[DateTimeOffset]::UtcNow.AddSeconds(4)
    if ($phrase) {
        $petLine.Text=$phrase
        $pet.FindName('PetSpeech').ToolTip=$phrase
        $fishTimer.Stop(); $fishTimer.Start()
    }
    Render-PetFrame
}

function Invoke-CompanionCare([string]$action) {
    $result=Invoke-PetCare $life $action
    if ($result.reward) { Add-Fish $result.reward $result.phrase }
    Show-PetGesture $result.pose $result.phrase
    $ui.LifeHint.Text=$result.phrase
    Set-Status $result.phrase
    Save-Companion
    Update-CompanionView
}

function Get-CompanionChat([string]$message) {
    if ($message -match '^(摸摸|摸摸头|给你摸摸头)[！!。~～]*$') {
        Invoke-CompanionCare 'pat'
        return $ui.LifeHint.Text
    }
    if ($message -match '你.*(饿|饱|渴|心情|困|状态)|睡着了|睡醒了吗') {
        Update-PetNeeds $life
        $feeling=if ($life.sleeping) { '正在蜷成一团充电' } elseif ($life.energy -lt 30) { '有点困，想眯一会儿' } elseif ($life.fullness -lt 30) { '肚子有点空，想吃小鱼干' } elseif ($life.water -lt 30) { '想喝一口清水' } else { '精神很好，想陪在你身边' }
        return "团子$feeling，喵。饱食$([int]$life.fullness)、饮水$([int]$life.water)、精力$([int]$life.energy)、心情$([int]$life.mood)；满分都是100。"
    }
    return ''
}

function Update-FocusTasks {
    $chosen = if ($ui.FocusTask.SelectedItem) { [string]$ui.FocusTask.SelectedItem.Tag } else { '' }
    $ui.FocusTask.Items.Clear()
    $free=[Windows.Controls.ComboBoxItem]::new()
    $free.Content='自由专注 · 先做眼前的一件事'; $free.Tag='自由专注'
    $null=$ui.FocusTask.Items.Add($free)
    foreach ($task in @($taskBook.items | Where-Object { $_ -and -not $_.done })) {
        $option=[Windows.Controls.ComboBoxItem]::new()
        $option.Content='待办 · '+$task.title
        $option.Tag=[string]$task.title
        $option.ToolTip=$task.title
        $null=$ui.FocusTask.Items.Add($option)
    }
    $ui.FocusTask.SelectedIndex=0
    foreach ($option in $ui.FocusTask.Items) {
        if ($option.Tag -eq $chosen) { $ui.FocusTask.SelectedItem=$option; break }
    }
}

function Update-CompanionView {
    $now=[DateTimeOffset]::UtcNow
    $stats=@(@('fullness','Fullness','饱食'),@('water','Water','饮水'),@('energy','Energy','精力'),@('mood','Mood','心情'))
    foreach ($row in $stats) {
        $number=[int][Math]::Round($life.($row[0]))
        $ui[($row[1]+'Value')].Text="$($row[2])  $number"
        $ui[($row[1]+'Bar')].Value=$number
    }
    $days=[Math]::Max(1,[Math]::Floor(($now-(Convert-LifeTime $life.adoptedUtc $now)).TotalDays)+1)
    $ui.LifeAge.Text="相伴第 $days 天"
    $ui.SleepCat.Content=if ($life.sleeping) { '叫醒团子' } else { '睡一觉' }
    $pet.FindName('QuickSleep').Content=if ($life.sleeping) { '叫醒' } else { '休息' }
    $ui.LifeState.Text=if ($life.sleeping) { '团子 · 小猫充电中' } elseif ($life.focus.phase -eq 'work') { '团子 · 陪你专注' } else { '团子 · 元气值班中' }
    $today=$now.ToLocalTime().ToString('yyyy-MM-dd')
    $dailyMinutes=0
    foreach ($s in $life.sessions) {
        if ((Convert-LifeTime $s.completedUtc ([DateTimeOffset]::MinValue)).ToLocalTime().ToString('yyyy-MM-dd') -eq $today) { $dailyMinutes += [int]$s.minutes }
    }
    $ui.FocusStats.Text="今日 $dailyMinutes 分钟 · 累计 $($life.totalSessions) 轮"
    $active=$life.focus.phase -in 'work','break'
    $seconds=if ($active) { Get-FocusSeconds $life $now } elseif ($life.focus.phase -eq 'awaitBreak') { $life.focus.breakMinutes*60 } else { [int]$ui.FocusLength.SelectedItem.Tag*60 }
    $ui.FocusClock.Text='{0:00}:{1:00}' -f [Math]::Floor($seconds/60),($seconds%60)
    $ui.PauseFocus.IsEnabled=$active
    $ui.EndFocus.IsEnabled=$life.focus.phase -ne 'idle'
    $ui.StartFocus.IsEnabled=-not $active
    $ui.FocusTask.IsEnabled=$life.focus.phase -in 'idle','awaitWork'
    $ui.FocusLength.IsEnabled=$life.focus.phase -in 'idle','awaitWork'
    $ui.PauseFocus.Content=if ($life.focus.paused) { '继续' } else { '暂停' }
    $ui.StartFocus.Content=switch ($life.focus.phase) { 'awaitBreak' { '休息 5 分钟' }; 'awaitWork' { '再来一轮' }; default { '开始专注' } }
    $ui.FocusState.Text=switch ($life.focus.phase) {
        'work' { if ($life.focus.paused) { "已暂停 · $($life.focus.title)" } else { "安静陪你 · $($life.focus.title)" } }
        'break' { if ($life.focus.paused) { '休息已暂停，等你回来。' } else { '看看远处，喝口水，伸个懒腰。' } }
        'awaitBreak' { "完成 $($life.focus.workMinutes) 分钟，奖励 1 条小鱼干！" }
        'awaitWork' { '休息好啦，准备好再来一轮。' }
        default { '从一件小事开始，喵。' }
    }
    $total=if ($life.focus.phase -eq 'break') { $life.focus.breakMinutes*60 } else { $life.focus.workMinutes*60 }
    $ui.FocusProgress.Value=if ($active) { [Math]::Max(0,[Math]::Min(100,100*(1-$seconds/[double]$total))) } elseif ($life.focus.phase -in 'awaitBreak','awaitWork') { 100 } else { 0 }
    $entries=@($life.journal | Select-Object -First 3 | ForEach-Object {
        $when=(Convert-LifeTime $_.time $now).ToLocalTime().ToString('MM-dd HH:mm')
        "$when  $($_.text)"
    })
    $ui.LifeJournal.Text=if ($entries.Count) { $entries -join "`n" } else { '把鼠标移到桌角的小猫身上，会出现快捷互动。' }
    if (-not $fishTimer.IsEnabled) { $petLine.Text=Get-PetCaption }
}

function Finish-CompanionFocus {
    $completed=Complete-PetFocus $life
    if (-not $completed) { return }
    Save-Companion
    if ($completed -eq 'work') {
        $phrase="叮，这轮 $($life.focus.workMinutes) 分钟专注完成啦，起来喝口水吧。"
        Add-Fish 1 '专注完成，小鱼干 +1！'
    } else { $phrase='叮，休息结束啦，团子准备好陪你继续。'; Show-PetGesture 'happy' '休息好啦，再一起加油。' }
    $ui.LifeHint.Text=$phrase
    Set-Status $phrase
    if ($life.focus.voice) {
        try { Speak-Message $phrase ($ui.VoiceStyle.SelectedIndex -eq 0) } catch { Set-Status ($phrase+' 可在系统设置中安装中文语音。') }
    }
}

function Dispatch-Companion([string]$name) {
    Finish-CompanionFocus
    switch ($name) {
        'PatCat' { Invoke-CompanionCare 'pat' }
        'FeedCat' { Invoke-CompanionCare 'feed' }
        'WaterCat' { Invoke-CompanionCare 'water' }
        'SleepCat' { Invoke-CompanionCare 'sleep' }
        'PetHome' { Move-PetHome; Show-PetGesture 'idle' '回到桌角，陪在你旁边。' }
        'StartFocus' {
            if ($life.focus.phase -eq 'awaitBreak') { Start-PetBreak $life; Show-PetGesture 'happy' '一起伸个懒腰吧。' }
            else {
                Start-PetFocus $life ([int]$ui.FocusLength.SelectedItem.Tag) ([string]$ui.FocusTask.SelectedItem.Tag)
                Show-PetGesture 'idle' '我陪你，先做好这一件。'
            }
            Save-Companion
        }
        'PauseFocus' { Switch-PetFocusPause $life; Save-Companion }
        'EndFocus' { Stop-PetFocus $life; Save-Companion; Show-PetGesture 'idle' '这一轮先到这里，想开始时叫我。' }
    }
    Update-CompanionView
}

function Render-PetFrame {
    $now=[DateTimeOffset]::UtcNow
    $elapsed=$renderClock.Elapsed.TotalSeconds
    $delta=[Math]::Max(0,[Math]::Min(.15,$elapsed-$lastRender))
    $script:lastRender=$elapsed
    $canWalk=$pet.IsVisible -and $life.wander -and -not $life.sleeping -and -not $petDragging -and
        -not $pet.IsMouseOver -and -not $petArt.ContextMenu.IsOpen -and $life.focus.phase -notin 'work','break' -and $now -gt $gestureUntil
    if (-not $canWalk -and $walkState) { Stop-PetWalk }
    if ($canWalk -and -not $walkState -and $now -ge $nextWalk) {
        $area=Get-PetArea
        $step=(Get-Random -Minimum 45 -Maximum 110)*(Get-Random -InputObject @(-1,1))
        $target=Get-BoundedPetPosition ($pet.Left+$step) $pet.Top $pet.Width $pet.Height $area
        if ([Math]::Abs($target.left-$pet.Left) -gt 12) {
            $script:walkState=@{target=$target.left;baseTop=$pet.Top;direction=[Math]::Sign($target.left-$pet.Left)}
        } else { Stop-PetWalk }
    }
    if ($walkState) {
        $nextLeft=$pet.Left+$walkState.direction*$delta*25
        if (($walkState.direction -gt 0 -and $nextLeft -ge $walkState.target) -or ($walkState.direction -lt 0 -and $nextLeft -le $walkState.target)) {
            $pet.Left=$walkState.target
            Stop-PetWalk
            Save-Companion
        } else {
            $pet.Left=$nextLeft
            $pet.Top=$walkState.baseTop-[Math]::Abs([Math]::Sin($elapsed*9))*2
        }
    }
    $pose=if ($now -lt $gestureUntil) { $gesturePose } elseif ($life.sleeping) { 'sleep' } elseif ($walkState) { 'walk' } else { 'idle' }
    if ($pose -ne $petFrameName) {
        $petArt.Source=$petSprites[$pose]
        $ui.LifeCat.Source=$petSprites[$pose]
        $script:petFrameName=$pose
    }
    $breath=1+[Math]::Sin($elapsed*2)*.012
    if ($pose -eq 'happy') { $breath=1+[Math]::Abs([Math]::Sin($elapsed*5))*.045 }
    $petArt.RenderTransform.ScaleY=$breath
    $petArt.RenderTransform.ScaleX=if ($walkState -and $walkState.direction -lt 0) { -1.0 } else { 1.0 }
}

$script:petRenderTimer=[Windows.Threading.DispatcherTimer]::new()
$petRenderTimer.Interval=[TimeSpan]::FromMilliseconds(50)
$petRenderTimer.Add_Tick({
    try { Render-PetFrame } catch { $petRenderTimer.Stop(); Set-Status ('小猫动画暂时停下了：'+$_.Exception.GetBaseException().Message) }
})
$script:lifeTimer=[Windows.Threading.DispatcherTimer]::new()
$lifeTimer.Interval=[TimeSpan]::FromSeconds(1)
$lifeTimer.Add_Tick({
    try {
        $now=[DateTimeOffset]::UtcNow
        Update-PetNeeds $life $now
        Finish-CompanionFocus
        Update-CompanionView
        if ($now -ge $nextIdleLine -and -not $fishTimer.IsEnabled -and -not $life.sleeping -and $life.focus.phase -notin 'work','break') {
            $line=Get-Random -InputObject @('不着急，一件一件来，喵。','我就在桌角，随时叫我。','记得喝口水，肩膀放松一点。','今天的小事，也值得被认真对待。')
            $petLine.Text=$line; $fishTimer.Start()
            $script:nextIdleLine=$now.AddSeconds((Get-Random -Minimum 45 -Maximum 90))
        }
        if (($now-$lastLifeSave).TotalSeconds -ge 30) { Save-Companion }
    } catch { $lifeTimer.Stop(); Set-Status ('陪伴状态暂未更新：'+$_.Exception.GetBaseException().Message) }
})

function Start-Companion {
    Limit-PetPosition
    Finish-CompanionFocus
    Update-CompanionView
    $script:lastRender=$renderClock.Elapsed.TotalSeconds
    $lifeTimer.Start(); $petRenderTimer.Start()
}

function Stop-Companion {
    $lifeTimer.Stop(); $petRenderTimer.Stop(); $fishTimer.Stop()
    Stop-PetWalk
    try { Update-PetNeeds $life; Save-Companion } catch {}
}

$petArt.Add_MouseLeftButtonDown({
    param($sender,$eventArgs)
    $eventArgs.Handled=$true
    Stop-PetWalk
    $script:petDragging=$true
    $origin=[Windows.Forms.Cursor]::Position
    try { $pet.DragMove() } catch {} finally { $script:petDragging=$false }
    Limit-PetPosition
    Save-Companion
    $end=[Windows.Forms.Cursor]::Position
    if (([Math]::Abs($end.X-$origin.X)+[Math]::Abs($end.Y-$origin.Y)) -lt 6) { Show-Workbench }
})
$pet.Add_MouseEnter({ $pet.FindName('PetQuick').Visibility='Visible'; Stop-PetWalk })
$pet.Add_MouseLeave({ $pet.FindName('PetQuick').Visibility='Collapsed' })
foreach ($quickName in 'QuickPat','QuickFeed','QuickSleep','QuickOpen') {
    $pet.FindName($quickName).Add_Click({
        param($sender,$eventArgs)
        try {
            switch ($sender.Name) {
                'QuickPat' { Invoke-CompanionCare 'pat' }
                'QuickFeed' { Invoke-CompanionCare 'feed' }
                'QuickSleep' { Invoke-CompanionCare 'sleep' }
                'QuickOpen' { Show-Workbench }
            }
        } catch { Set-Status $_.Exception.Message }
    })
}
foreach ($menuItem in $petArt.ContextMenu.Items) {
    if ($menuItem -isnot [Windows.Controls.MenuItem]) { continue }
    $menuItem.Add_Click({
        param($sender,$eventArgs)
        try {
            switch ([string]$sender.Tag) {
                'open' { Show-Workbench }
                'home' { Move-PetHome }
                'wander' { $life.wander=-not $life.wander; $ui.PetWander.IsChecked=$life.wander; Stop-PetWalk; Save-Companion }
                'exit' { $script:exiting=$true; [Windows.Application]::Current.Shutdown() }
                default { Invoke-CompanionCare ([string]$sender.Tag) }
            }
        } catch { Set-Status $_.Exception.Message }
    })
}
$ui.PetWander.IsChecked=$life.wander
$ui.PetTopmost.IsChecked=$life.topmost
$pet.Topmost=$life.topmost
$ui.FocusVoice.IsChecked=$life.focus.voice
$ui.PetSize.SelectedIndex=1
foreach ($option in $ui.PetSize.Items) { if ([Math]::Abs([double]$option.Tag-$life.scale) -lt .01) { $ui.PetSize.SelectedItem=$option } }
foreach ($option in $ui.FocusLength.Items) { if ([int]$option.Tag -eq $life.focus.workMinutes) { $ui.FocusLength.SelectedItem=$option } }
if ($null -ne $life.left -and $null -ne $life.top) { $pet.Left=$life.left; $pet.Top=$life.top }
Set-CompanionSize $life.scale
if ($null -eq $life.left) { $area=Get-PetArea; $pet.Left=$area.Right-$pet.Width-16; $pet.Top=$area.Bottom-$pet.Height-8; Limit-PetPosition }
Update-FocusTasks
Update-CompanionView
Render-PetFrame
$script:companionInitializing=$false
$ui.PetWander.Add_Click({ $life.wander=[bool]$ui.PetWander.IsChecked; Stop-PetWalk; Save-Companion })
$ui.PetTopmost.Add_Click({ $life.topmost=[bool]$ui.PetTopmost.IsChecked; $pet.Topmost=$life.topmost; Save-Companion })
$ui.PetSize.Add_SelectionChanged({ if (-not $companionInitializing) { Set-CompanionSize ([double]$ui.PetSize.SelectedItem.Tag); Save-Companion } })
$ui.FocusLength.Add_SelectionChanged({ if (-not $companionInitializing) { Update-CompanionView } })
$ui.FocusVoice.Add_Click({ $life.focus.voice=[bool]$ui.FocusVoice.IsChecked; Save-Companion })
