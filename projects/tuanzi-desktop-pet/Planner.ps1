$script:bookPath=Join-Path $DataRoot 'tasks.json'
$loadedBook=Read-FeatureBook $bookPath (New-TaskBook)
$script:taskBook=Repair-TaskBook $loadedBook.value
$script:bookLocked=$loadedBook.locked
$ui.TaskLibraryNote.Text=$loadedBook.notice
$script:reminderWindow=$null

function Save-TaskBook { Save-FeatureBook $bookPath $taskBook $bookLocked }
function Import-PlannerTasks($tasks,[string]$sourceId,[string]$title) {
    if ($bookLocked) { throw '待办存档暂不可写，请先恢复本机存档。' }
    $added=Add-BookTasks $taskBook $tasks $sourceId $title
    Save-TaskBook
    return $added
}
function Get-VisibleTasks {
    $items=@($taskBook.items)
    switch ($ui.TaskView.SelectedIndex) {
        1 { $items=@($items | Where-Object { -not $_.done }) }
        2 { $items=@($items | Where-Object done) }
        3 { $items=@($items | Where-Object sourceId -eq $taskBook.activeSource) }
    }
    return $items
}
function Get-PlannerChat([string]$message) {
    if ($message -match '^(\d{1,5})(秒|分钟|小时)后提醒我[：:]?\s*(.+)$') {
        $amount=[int]$Matches[1]; $unit=$Matches[2]; $title=Limit-BookText $Matches[3] 180
        $seconds=switch ($unit) { '秒' { $amount }; '分钟' { $amount*60 }; '小时' { $amount*3600 } }
        if ($seconds -lt 5 -or $seconds -gt 86400) { return '聊天提醒支持5秒到24小时，更远的日期可以在「新建待办」里确认。' }
        $when=[DateTimeOffset]::Now.AddSeconds($seconds)
        $added=Import-PlannerTasks @([pscustomobject]@{title=$title;owner='我';due=$when.ToString('MM-dd HH:mm');evidence='用户在聊天中主动设置';evidenceKind='manual';done=$false}) ('manual/'+[Guid]::NewGuid().ToString('N')) '聊天随手记'
        Set-BookReminder $added.items[0] $when
        Save-TaskBook; Render-Tasks; Update-FocusTasks
        return "记好啦，$($when.ToString('MM-dd HH:mm:ss')) 提醒你：$title。保持团子运行，就会弹窗提醒。"
    }
    if ($message -match '^(新增待办|记个待办)[：:]\s*(.+)$') {
        $title=Limit-BookText $Matches[2] 180
        $null=Import-PlannerTasks @([pscustomobject]@{title=$title;owner='我';due='待确认';evidence='用户在聊天中主动记录';evidenceKind='manual';done=$false}) ('manual/'+[Guid]::NewGuid().ToString('N')) '聊天随手记'
        Render-Tasks; Update-FocusTasks
        return '已经加入待办库啦。没设提醒时间，可以点「编辑 / 提醒」补上。'
    }
    if ($message -match '^(我有哪些待办|查看待办|我的待办)[？?。！!]*$') {
        $open=@($taskBook.items | Where-Object { -not $_.done })
        if (-not $open.Count) { return '现在没有未完成的待办，可以安心歇一会儿，喵。' }
        return "还有 $($open.Count) 件小事：`n"+(@($open | Select-Object -First 10 | ForEach-Object { '· '+$_.title+'（'+$_.due+'）' }) -join "`n")
    }
    return ''
}
function Sync-PlannerTask($task) {
    foreach ($legacy in @($state.tasks)) {
        if ($legacy.id -and $legacy.id -eq $task.id) {
            foreach ($property in 'title','owner','due','done','remindAtUtc','notifiedFor') {
                if ($legacy.PSObject.Properties[$property]) { $legacy.$property=$task.$property }
            }
        }
    }
    Persist-State
    Save-TaskBook
}
function Set-PlannerDone($task,[bool]$done) {
    if ($bookLocked) { throw '待办存档暂不可写，原文件已保留。' }
    $task.done=$done
    Sync-PlannerTask $task
    Render-Tasks
    Update-FocusTasks
}
function New-FeatureWindow([string]$body) {
    $context=[Windows.Markup.ParserContext]::new()
    $context.BaseUri=[uri]([IO.Path]::GetFullPath($AppRoot)+[IO.Path]::DirectorySeparatorChar)
    $stream=[IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($body))
    try { return [Windows.Markup.XamlReader]::Load($stream,$context) } finally { $stream.Dispose() }
}
function Show-TaskEditor($task=$null) {
    if ($bookLocked) { Set-Status '待办存档暂不可写，请先恢复本机存档。'; return }
    if ($script:taskEditorState -and $script:taskEditorState.window.IsVisible) { $null=$script:taskEditorState.window.Activate(); return }
    $dialog=New-FeatureWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="团子的待办与提醒" Width="470" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="CenterOwner" Background="#F5F6F0" FontFamily="Microsoft YaHei UI" FontSize="13" ShowInTaskbar="False">
  <Window.Resources><ResourceDictionary><ResourceDictionary.MergedDictionaries><ResourceDictionary Source="Theme.xaml"/></ResourceDictionary.MergedDictionaries></ResourceDictionary></Window.Resources>
  <StackPanel Margin="24">
    <TextBlock Text="把这一件事，记下来。" Style="{StaticResource SectionTitle}" Margin="0,0,0,18"/>
    <TextBlock Text="待办事项" Style="{StaticResource FieldLabel}"/><TextBox x:Name="TitleInput" MaxLength="180"/>
    <Grid Margin="0,13,0,16"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><StackPanel><TextBlock Text="负责人" Style="{StaticResource FieldLabel}"/><TextBox x:Name="OwnerInput" MaxLength="40"/></StackPanel><StackPanel Grid.Column="2"><TextBlock Text="原文中的截止时间" Style="{StaticResource FieldLabel}"/><TextBox x:Name="DueInput" MaxLength="100"/></StackPanel></Grid>
    <CheckBox x:Name="RemindCheck" Content="到时提醒我" Margin="0,0,0,11"/>
    <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="125"/></Grid.ColumnDefinitions><TextBox x:Name="DateInput" ToolTip="日期格式：2026-11-12"/><TextBox x:Name="TimeInput" Grid.Column="2" ToolTip="24小时制，例如 15:30"/></Grid>
    <TextBlock Text="提醒时间由你确认；未注明的截止时间不会自动推测。团子运行时提醒，退出期间到期的事项下次打开补提醒一次。" Style="{StaticResource Caption}" Margin="0,11,0,0"/>
    <TextBlock x:Name="ErrorLine" Foreground="#AE7453" TextWrapping="Wrap" Margin="0,12,0,0"/>
    <WrapPanel HorizontalAlignment="Right" Margin="0,14,0,0"><Button x:Name="CancelTask" Content="取消" IsCancel="True"/><Button x:Name="SaveTask" Content="保存待办" Style="{StaticResource MainButton}" IsDefault="True" Margin="0"/></WrapPanel>
  </StackPanel>
</Window>
'@
    $dialog.Owner=$window
    $edit=@{}; foreach ($name in 'TitleInput','OwnerInput','DueInput','RemindCheck','DateInput','TimeInput','ErrorLine','CancelTask','SaveTask') { $edit[$name]=$dialog.FindName($name) }
    $edit.OwnerInput.Text='我'; $edit.DueInput.Text='待确认'
    $suggested=[DateTimeOffset]::Now.AddMinutes(15)
    if ($task) {
        $edit.TitleInput.Text=$task.title; $edit.OwnerInput.Text=$task.owner; $edit.DueInput.Text=$task.due
        if ($task.remindAtUtc) { $suggested=(Get-BookTime $task.remindAtUtc).ToLocalTime(); $edit.RemindCheck.IsChecked=$true }
    }
    $edit.DateInput.Text=$suggested.ToString('yyyy-MM-dd'); $edit.TimeInput.Text=$suggested.ToString('HH:mm')
    $script:taskEditorState=@{window=$dialog;fields=$edit}
    $edit.SaveTask.Add_Click({
        $editor=$script:taskEditorState
        $fields=$editor.fields
        try {
            $title=$fields.TitleInput.Text.Trim()
            if (-not $title) { throw '先写下待办事项吧。' }
            $when=$null
            if ($fields.RemindCheck.IsChecked) {
                $date=[DateTime]::MinValue
                if (-not [DateTime]::TryParseExact(($fields.DateInput.Text.Trim()+' '+$fields.TimeInput.Text.Trim()),'yyyy-MM-dd HH:mm',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::None,[ref]$date)) { throw '请填写正确的日期和时间，例如 2026-11-12 15:30。' }
                $when=[DateTimeOffset]::new([DateTime]::SpecifyKind($date,[DateTimeKind]::Local))
                if ($when -le [DateTimeOffset]::Now) { throw '提醒时间需要晚于现在。' }
            }
            $editor.window.Tag=@{title=$title;owner=$fields.OwnerInput.Text.Trim();due=$fields.DueInput.Text.Trim();when=$when}
            $editor.window.Close()
        } catch { $fields.ErrorLine.Text=$_.Exception.Message }
    })
    $null=$dialog.ShowDialog()
    $answer=$dialog.Tag
    $script:taskEditorState=$null
    if (-not $answer) { return }
    if (-not $task) {
        $sourceId='manual/'+[Guid]::NewGuid().ToString('N')
        $added=Import-PlannerTasks @([pscustomobject]@{title=$answer.title;owner=$answer.owner;due=$answer.due;evidence='用户手动记录';evidenceKind='manual';done=$false}) $sourceId '随手记'
        $task=$added.items[0]
    } else { $task.title=$answer.title; $task.owner=if ($answer.owner) { $answer.owner } else { '待确认' }; $task.due=if ($answer.due) { $answer.due } else { '待确认' } }
    if ($answer.when) { Set-BookReminder $task $answer.when } else { $task.remindAtUtc=''; $task.notifiedFor='' }
    Sync-PlannerTask $task
    Render-Tasks; Update-FocusTasks
    Set-Status '记好啦，团子会替你看着这件小事。'
}
function Show-TaskReminder($task) {
    $script:reminderWindow=New-FeatureWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="团子提醒" Width="380" SizeToContent="Height" ResizeMode="NoResize" WindowStartupLocation="Manual" Topmost="True" ShowInTaskbar="False" Background="#F7F9F0" FontFamily="Microsoft YaHei UI" FontSize="13">
  <Window.Resources><ResourceDictionary><ResourceDictionary.MergedDictionaries><ResourceDictionary Source="Theme.xaml"/></ResourceDictionary.MergedDictionaries></ResourceDictionary></Window.Resources>
  <StackPanel Margin="21"><TextBlock Text="叮，这件事到时间啦。" Style="{StaticResource SectionTitle}" Margin="0,0,0,12"/><TextBlock x:Name="ReminderTitle" TextWrapping="Wrap" FontSize="16" Foreground="#3B5E45"/><TextBlock x:Name="ReminderMeta" Style="{StaticResource Caption}" Margin="0,9,0,16"/><WrapPanel><Button x:Name="ReminderDone" Content="已完成" Style="{StaticResource MainButton}"/><Button x:Name="ReminderLater" Content="10分钟后再提醒"/></WrapPanel></StackPanel>
</Window>
'@
    $reminderWindow.Tag=$task.id
    $reminderWindow.FindName('ReminderTitle').Text=$task.title
    $reminderWindow.FindName('ReminderMeta').Text="负责人：$($task.owner) · 截止：$($task.due)"
    $reminderWindow.FindName('ReminderDone').Add_Click({
        $item=$taskBook.items | Where-Object id -eq $reminderWindow.Tag | Select-Object -First 1
        if ($item) { Set-PlannerDone $item $true }
        $reminderWindow.Close()
    })
    $reminderWindow.FindName('ReminderLater').Add_Click({
        $item=$taskBook.items | Where-Object id -eq $reminderWindow.Tag | Select-Object -First 1
        if ($item) { Set-BookReminder $item ([DateTimeOffset]::Now.AddMinutes(10)); Sync-PlannerTask $item; Render-Tasks }
        $reminderWindow.Close()
    })
    $reminderWindow.Add_Closed({ $script:reminderWindow=$null })
    $area=Get-PetArea
    $reminderWindow.Left=[Math]::Max($area.Left,$area.Right-400)
    $reminderWindow.Top=[Math]::Max($area.Top,$area.Bottom-260)
    $reminderWindow.Show()
    $reminderWindow.UpdateLayout()
    $reminderWindow.Left=[Math]::Max($area.Left,$area.Right-$reminderWindow.ActualWidth-18)
    $reminderWindow.Top=[Math]::Max($area.Top,$area.Bottom-$reminderWindow.ActualHeight-18)
    Show-PetGesture 'happy' '有一件小事，到时间啦。'
    if ($taskBook.reminderVoice) { try { Speak-Message ('叮，待办提醒。'+$task.title) ($ui.VoiceStyle.SelectedIndex -eq 0) } catch {} }
}
function Check-TaskReminders([DateTimeOffset]$now=[DateTimeOffset]::UtcNow) {
    if ($bookLocked -or $reminderWindow) { return }
    $task=Get-DueBookTasks $taskBook $now | Select-Object -First 1
    if (-not $task) { return }
    $task.notifiedFor=$task.remindAtUtc
    Save-TaskBook
    try { Show-TaskReminder $task } catch { $task.notifiedFor=''; Save-TaskBook; throw }
}
if (-not $taskBook.sources.Count -and @($state.tasks).Count -and -not $bookLocked) {
    $key='text/'+(Get-ContentId ([string]$state.transcript))
    $migrated=Import-PlannerTasks $state.tasks $key ([string]$state.source)
    $state.tasks=@($migrated.items); $taskBook.activeSource=$key; Save-TaskBook; Persist-State
}
$ui.TaskView.Add_SelectionChanged({ Render-Tasks })
$ui.AddTask.Add_Click({ try { Show-TaskEditor } catch { Set-Status $_.Exception.Message } })
$ui.ReminderVoice.IsChecked=$taskBook.reminderVoice
$ui.ReminderVoice.Add_Click({ $taskBook.reminderVoice=[bool]$ui.ReminderVoice.IsChecked; Save-TaskBook })
