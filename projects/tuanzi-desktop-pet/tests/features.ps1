param([string]$PreviewDirectory='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$qa=Join-Path $env:TEMP ('TuanziFeatures-'+[Guid]::NewGuid().ToString('N'))
. (Join-Path $root 'Tuanzi.ps1') -NoRun -DataRoot $qa
function Assert($ok,[string]$label) { if (-not $ok) { throw "FAILED: $label" }; "PASS: $label" }
function Pump([double]$seconds=.1) {
    $frame=[Windows.Threading.DispatcherFrame]::new(); $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[TimeSpan]::FromSeconds($seconds); $timer.Add_Tick({$frame.Continue=$false}); $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $timer.Stop() }
}
function Capture($visual,[string]$name) {
    if (-not $PreviewDirectory) { return }
    $null=[IO.Directory]::CreateDirectory($PreviewDirectory)
    $visual.UpdateLayout(); Pump
    $bmp=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$visual.ActualWidth,[int]$visual.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32); $bmp.Render($visual)
    $png=[Windows.Media.Imaging.PngBitmapEncoder]::new(); $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $stream=[IO.File]::Create((Join-Path $PreviewDirectory "$name.png")); try { $png.Save($stream) } finally { $stream.Dispose() }
}
try {
    $minutesTimer.Stop(); $window.Show(); Pump
    Dispatch 'Sample'
    $original=$state.tasks[0]
    Set-PlannerDone $original $true
    Set-BookReminder $state.tasks[1] ([DateTimeOffset]::Now.AddMinutes(20))
    Save-TaskBook
    Set-Meeting '小明负责检查按钮，截止周五。' @(Get-LocalTasks '小明负责检查按钮，截止周五。') '第二场合成会议'
    Assert ($taskBook.items.Count -eq 4 -and ($taskBook.items | Where-Object id -eq $original.id).done) 'new meeting preserves prior tasks and completion'
    $before=$taskBook.items.Count
    Dispatch 'Sample'
    Assert ($taskBook.items.Count -eq $before -and $state.tasks[0].done -and $state.tasks[1].remindAtUtc) 'duplicate transcript preserves completion and reminders'
    $restored=Repair-TaskBook (Read-Json $bookPath $null)
    Assert ($restored.items.Count -eq 4 -and $restored.items[0].done) 'task library survives restart'
    Select-Page 'Life'; Update-FocusTasks
    Assert ($ui.FocusTask.Items.Count -eq 4) 'focus picker includes open tasks from all meetings'
    $ui.TaskView.SelectedIndex=1
    Assert (@(Get-VisibleTasks).Count -eq 3) 'open task filter works'
    $ui.TaskView.SelectedIndex=2
    Assert (@(Get-VisibleTasks).Count -eq 1) 'completed task filter works'
    $ui.TaskView.SelectedIndex=0
    Select-Page 'Meeting'; Capture $window 'TaskLibrary'
    $ui.MemoryNickname.Text='小林'
    $ui.SaveNickname.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Submit-Chat '记住：我喜欢简短的回答'
    Submit-Chat '记住：我喜欢简短的回答'
    Assert ($memoryBook.facts.Count -eq 1 -and $memoryBook.nickname -eq '小林') 'explicit memory commands deduplicate and store nickname'
    Assert ($chatLog.Count -eq 0) 'local memory commands are excluded from remote chat history'
    $change=$ui.MemoryFacts.Children[0].Child.Children[1]
    $change.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    $ui.MemoryInput.Text='我喜欢简短、直接的回答'
    $ui.AddMemory.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Assert ($memoryBook.facts.Count -eq 1 -and $memoryBook.facts[0].text -eq '我喜欢简短、直接的回答' -and -not $editingMemoryId) 'memory editing updates the existing fact through its controls'
    $savedMemory=Repair-MemoryBook (Read-Json $memoryPath $null)
    Assert ($savedMemory.facts[0].text -eq '我喜欢简短、直接的回答') 'explicit memories survive restart'
    Assert ((Get-MemoryPrompt $memoryBook) -like '*小林*简短*回答*') 'chat context uses saved preferences'
    $memoryBook.share=$false
    Assert (-not (Get-MemoryPrompt $memoryBook)) 'memory sharing can be disabled'
    $memoryBook.share=$true
    Select-Page 'Chat'; Toggle-MemoryPanel $true; Pump
    Assert ($ui.MemoryPanel.IsVisible -and [Math]::Abs($ui.MemoryColumn.ActualWidth-294) -lt 1) 'memory drawer opens'
    Capture $window 'Memory'
    Submit-Chat '忘记：我喜欢简短、直接的回答'
    Assert ($memoryBook.facts.Count -eq 0) 'explicit forgetting removes a memory'
    $refused=$false
    try { $null=Save-UserMemory ('sk-'+('x'*32)) } catch { $refused=$true }
    Assert $refused 'API secrets cannot be added as memory facts'
    $textReply=Get-PlannerChat '20分钟后提醒我看看远处'
    $chatReminder=$taskBook.items | Where-Object title -eq '看看远处' | Select-Object -First 1
    Assert ($textReply -like '*记好啦*' -and (Get-BookTime $chatReminder.remindAtUtc) -gt [DateTimeOffset]::Now.AddMinutes(19)) 'explicit chat timer creates a real local reminder'
    $beforeInvalid=$taskBook.items.Count
    $null=Get-PlannerChat '0分钟后提醒我喝水'
    Assert ($taskBook.items.Count -eq $beforeInvalid) 'invalid chat timer creates no phantom task'
    Submit-Chat '查看待办'
    Assert ($chatLog.Count -eq 0) 'local task listings are excluded from remote chat history'
    $when=[DateTimeOffset]::UtcNow
    $item=$taskBook.items | Where-Object { -not $_.done } | Select-Object -First 1
    Set-BookReminder $item $when.AddSeconds(2) $when
    Assert (@(Get-DueBookTasks $taskBook $when).Count -eq 0) 'reminder does not fire early'
    $item.notifiedFor=$item.remindAtUtc
    Assert (@(Get-DueBookTasks $taskBook $when.AddSeconds(3)).Count -eq 0) 'a dismissed reminder cannot fire twice'
    $item.notifiedFor=''; $taskBook.reminderVoice=$false
    Check-TaskReminders $when.AddSeconds(3)
    Assert ($reminderWindow -and $item.notifiedFor -eq $item.remindAtUtc) 'due reminder is committed before displaying'
    Capture $reminderWindow 'Reminder'
    $reminderWindow.FindName('ReminderLater').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Assert (-not $reminderWindow -and (Get-BookTime $item.remindAtUtc) -gt [DateTimeOffset]::Now.AddMinutes(9)) 'snooze reschedules and closes the popup'
    $again=Repair-TaskBook (Read-Json $bookPath $null)
    Assert (@(Get-DueBookTasks $again $when.AddSeconds(4)).Count -eq 0) 'restart preserves snoozed reminders'
    $editorTimer=[Windows.Threading.DispatcherTimer]::new(); $editorTimer.Interval=[TimeSpan]::FromMilliseconds(100)
    $editorTimer.Add_Tick({
        $editor=$script:taskEditorState.window
        if ($editor -and $editor.IsVisible) {
            $editorTimer.Stop()
            $editor.FindName('TitleInput').Text='测试新建待办'
            $future=[DateTimeOffset]::Now.AddMinutes(25)
            $editor.FindName('RemindCheck').IsChecked=$true
            $editor.FindName('DateInput').Text=$future.ToString('yyyy-MM-dd')
            $editor.FindName('TimeInput').Text=$future.ToString('HH:mm')
            $editor.FindName('SaveTask').RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            if ($editor.IsVisible) { Write-Output ('Editor error: '+$editor.FindName('ErrorLine').Text); $editor.Close() }
        }
    })
    $editorTimer.Start()
    Show-TaskEditor
    Assert (@($taskBook.items | Where-Object title -eq '测试新建待办').Count -eq 1) 'task editor saves through its actual button'
    Assert ((Get-BookTime ($taskBook.items | Where-Object title -eq '测试新建待办').remindAtUtc) -gt [DateTimeOffset]::Now.AddMinutes(24)) 'task editor validates and saves the selected reminder time'
    $recoverPath=Join-Path $qa 'recover.json'
    Save-FeatureBook $recoverPath (New-MemoryBook)
    [IO.File]::WriteAllText($recoverPath,'broken')
    $recovered=Read-FeatureBook $recoverPath (New-MemoryBook)
    Assert (-not $recovered.locked -and $recovered.notice) 'corrupt primary recovers from backup'
    [IO.File]::WriteAllText("$recoverPath.bak",'broken')
    $locked=Read-FeatureBook $recoverPath (New-MemoryBook)
    $refused=$false
    try { Save-FeatureBook $recoverPath (New-MemoryBook) $locked.locked } catch { $refused=$true }
    Assert ($refused -and [IO.File]::ReadAllText($recoverPath) -eq 'broken') 'unreadable books cannot overwrite the originals'
    $game=New-PlayBook
    $r1=Settle-CatGame $game 'one' 15 $when
    $r2=Settle-CatGame $game 'one' 15 $when
    $r3=Settle-CatGame $game 'two' 15 $when
    Assert ($r1 -eq 3 -and $r2 -eq 0 -and $r3 -eq 0) 'game settles once and caps daily fish rewards'
    Assert ((Settle-CatGame $game 'three' 8 $when.AddDays(1)) -eq 2) 'game rewards reset on the next local day'
    Show-CatGame; Pump
    Hit-GameFish; Hit-GameFish
    Assert ($gameRun.score -eq 2 -and $gameUi.GameScore.Text -like '2*') 'game target clicks change score'
    Capture $gameView 'Game'
    $gameView.Close()
    Assert ($gameRun.phase -eq 'cancelled' -and -not $gameTimer.IsEnabled) 'closing an unfinished game grants no reward'
    $fishBefore=$state.fish
    Show-CatGame; Pump; Hit-GameFish; Hit-GameFish; Finish-CatRound; Finish-CatRound
    Assert ($state.fish -eq $fishBefore+1 -and $gameRun.phase -eq 'finished' -and $gameUi.Again.IsVisible) 'finished game saves and awards once through the live game controller'
    $gameView.Close()
    $native=[pscustomobject]@{meeting_minute=[pscustomobject]@{todos=@([pscustomobject]@{content='检查演示按钮';executor_list=@([pscustomobject]@{name='小明'})})}}
    $actions=@(Get-TmeetNativeTasks $native '小明说要检查演示按钮。')
    Assert ($actions.Count -eq 1 -and $actions[0].owner -eq '小明' -and $actions[0].evidenceKind -eq 'native') 'native Tencent tasks remain clearly identified'
    $result=Save-FullMinutes $archive '原生测试' '合成' '小明说要检查演示按钮。' @{provider='tencent';extractTasks=$true} '' '## 测试纪要' -nativeTasks $actions
    Finish-Minutes $result
    Assert ($result.tasksReady -and @($taskBook.items | Where-Object title -eq '检查演示按钮').Count -eq 1) 'completed minutes add structured tasks to the persistent library'
    Finish-Minutes $result
    Assert (@($taskBook.items | Where-Object title -eq '检查演示按钮').Count -eq 1) 'reopening minutes cannot duplicate its tasks'
    Start-DesktopHub
    Assert ($trayIcon.Visible -and $bookTimer.IsEnabled) 'system tray and reminder service start'
    Stop-DesktopHub
    Assert (-not $trayIcon -and -not $bookTimer.IsEnabled) 'system tray and reminder service dispose cleanly'
} finally {
    if ($editorTimer) { $editorTimer.Stop() }
    Stop-DesktopHub; Stop-Companion; $minutesTimer.Stop(); $voiceTimer.Stop(); $workTimer.Stop(); $window.Hide(); $pet.Close()
}
'All feature checks passed.'
