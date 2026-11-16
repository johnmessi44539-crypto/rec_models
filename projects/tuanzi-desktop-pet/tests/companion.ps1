param([string]$Screenshot = '')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$qa=Join-Path $env:TEMP ('TuanziLifeVerify-'+[Guid]::NewGuid().ToString('N'))
. (Join-Path $root 'Tuanzi.ps1') -NoRun -DataRoot $qa
function Assert($ok,[string]$label) {
    if (-not $ok) { throw "FAILED: $label" }
    Write-Output "PASS: $label"
}
function Click([string]$name) { $ui[$name].RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent)) }
function Pump([double]$seconds) {
    $frame=[Windows.Threading.DispatcherFrame]::new()
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[TimeSpan]::FromSeconds($seconds)
    $timer.Add_Tick({$frame.Continue=$false})
    $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $timer.Stop() }
}
try {
    Assert ($ui.Life.Visibility -eq 'Visible' -and $petSprites.Count -eq 6) 'daily page and six original poses load'
    $life.fullness=40; $life.water=40; $life.mood=40
    $fishBefore=$state.fish
    Click 'FeedCat'
    Click 'FeedCat'
    Assert ($state.fish -eq $fishBefore+1 -and $life.fullness -gt 61 -and $petFrameName -eq 'eat') 'feed changes pose, fills hunger and prevents repeated rewards'
    Click 'WaterCat'
    Click 'PatCat'
    Assert ($life.water -gt 64 -and $life.mood -gt 51 -and $petFrameName -eq 'happy') 'water and head pats update real state'
    $stateAnswer=Get-CompanionChat '你现在的心情怎么样'
    Assert ($stateAnswer -like '*心情52*' -and $stateAnswer -like '*饮水65*') 'chat reads current care values'
    Click 'SleepCat'
    $at=[DateTimeOffset]::UtcNow
    $before=$life.energy
    Update-PetNeeds $life $at.AddMinutes(5)
    Assert ($life.sleeping -and $life.energy -gt $before+2.4 -and $petFrameName -eq 'sleep') 'sleep recovers energy and uses sleeping pose'
    $cap=New-PetLife $at
    Update-PetNeeds $cap $at.AddDays(40)
    Assert ([Math]::Abs($cap.fullness-77.8) -lt .001 -and $cap.energy -gt 79) 'long offline absence has bounded gentle decay'
    Click 'SleepCat'
    Dispatch 'Sample'
    Select-Page 'Life'
    $ui.FocusTask.SelectedIndex=1
    $ui.FocusVoice.IsChecked=$false; $life.focus.voice=$false
    $ui.FocusLength.SelectedIndex=0
    Click 'StartFocus'
    Assert ($life.focus.phase -eq 'work' -and $life.focus.title -eq $state.tasks[0].title -and -not $ui.FocusTask.IsEnabled) 'real focus controls attach a meeting todo'
    Click 'PauseFocus'
    $remaining=Get-FocusSeconds $life $at.AddHours(3)
    Assert ($life.focus.paused -and $remaining -gt 890) 'paused countdown does not elapse'
    Click 'PauseFocus'
    Assert (-not $life.focus.paused -and (Get-FocusSeconds $life) -gt 890) 'resume creates a fresh deadline'
    $life.focus.deadline=[DateTimeOffset]::UtcNow.AddSeconds(1).ToString('o')
    $pet.Show(); $window.Show()
    $life.wander=$false
    Start-Companion
    Pump 2.4
    Assert ($lifeTimer.IsEnabled -and $petRenderTimer.IsEnabled) 'live state and animation timers remain healthy'
    Assert ($life.focus.phase -eq 'awaitBreak' -and $life.totalSessions -eq 1 -and $state.fish -eq $fishBefore+2) 'real dispatcher completes focus and awards once'
    $resumed=Repair-PetLife (Read-Json $lifePath $null)
    $again=Complete-PetFocus $resumed ([DateTimeOffset]::UtcNow.AddDays(1))
    Assert (-not $again -and $resumed.totalSessions -eq 1) 'restart cannot settle the same focus twice'
    Click 'StartFocus'
    Assert ($life.focus.phase -eq 'break' -and (Get-FocusSeconds $life) -gt 290) 'completed focus offers a five minute break'
    $life.focus.deadline=[DateTimeOffset]::UtcNow.AddSeconds(-1).ToString('o')
    Finish-CompanionFocus
    Assert ($life.focus.phase -eq 'awaitWork' -and $state.fish -eq $fishBefore+2) 'break completes without another fish reward'
    Click 'EndFocus'
    Assert ($life.focus.phase -eq 'idle' -and $ui.StartFocus.IsEnabled) 'end round leaves controls usable'
    $area=[pscustomobject]@{Left=-1920;Top=0;Right=0;Bottom=1040}
    $bounded=Get-BoundedPetPosition -2200 1200 226 226 $area
    Assert ($bounded.left -eq -1920 -and $bounded.top -eq 814) 'negative monitor coordinates clamp correctly'
    $ui.PetSize.SelectedIndex=0
    Assert ([Math]::Abs($pet.Width-180.8) -lt .01) 'small pet resize uses selected size'
    $pet.FindName('PetQuick').Visibility='Visible'
    $pet.UpdateLayout()
    Assert ($pet.FindName('PetQuick').ActualWidth -le $pet.Width -and $petArt.Margin.Bottom -ge 26) 'small pet keeps quick interaction buttons visible'
    $pet.FindName('PetQuick').Visibility='Collapsed'
    $ui.PetSize.SelectedIndex=2
    Click 'PetHome'
    $area=Get-PetArea
    Assert ($pet.Left -ge $area.Left -and $pet.Left+$pet.Width -le $area.Right+.01 -and $pet.Top+$pet.Height -le $area.Bottom+.01) 'large pet stays inside working area'
    $ui.PetSize.SelectedIndex=1
    Click 'PetHome'
    $life.wander=$true
    $script:gestureUntil=[DateTimeOffset]::MinValue
    $script:nextWalk=[DateTimeOffset]::UtcNow.AddSeconds(-1)
    $startLeft=$pet.Left
    Pump 1.0
    Assert ($petRenderTimer.IsEnabled -and ($walkState -or [Math]::Abs($pet.Left-$startLeft) -gt .1)) 'autonomous walk advances on live animation timer'
    $life.wander=$false
    Stop-PetWalk
    Save-Companion
    $saved=Repair-PetLife (Read-Json $lifePath $null)
    Assert ($saved.totalSessions -eq 1 -and $null -ne $saved.left -and -not $saved.wander) 'care, focus and desktop preferences persist together'
    $window.Height=$window.MinHeight
    $window.Width=$window.MinWidth
    $window.UpdateLayout()
    $navEnd=$ui.NavScroller.TranslatePoint([Windows.Point]::new(0,$ui.NavScroller.ActualHeight),$window).Y
    $bondTop=$ui.Bond.Parent.Parent.TranslatePoint([Windows.Point]::new(0,0),$window).Y
    Assert ($navEnd -le $bondTop) 'navigation and care card do not overlap at minimum window size'
    $window.Width=930; $window.Height=664
    if ($Screenshot) {
        $life.wander=$false
        $script:gestureUntil=[DateTimeOffset]::MinValue
        $ui.LifeHint.Text='蹭蹭你的手，今天也喜欢你。'
        Render-PetFrame
        Update-CompanionView
        Set-Status '团子：选一件待办，一起从眼前的小事开始吧。'
        $window.UpdateLayout()
        $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
        $bitmap.Render($window)
        $png=[Windows.Media.Imaging.PngBitmapEncoder]::new()
        $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
        $stream=[IO.File]::Create($Screenshot)
        try { $png.Save($stream) } finally { $stream.Dispose() }
        Write-Output "Screenshot: $Screenshot"
    }
} finally {
    Stop-Companion
    $voiceTimer.Stop(); $minutesTimer.Stop(); $workTimer.Stop()
    $window.Hide(); $pet.Close()
    if ($voiceSynth) { $voiceSynth.Dispose() }
}
Write-Output 'All companion checks passed.'
