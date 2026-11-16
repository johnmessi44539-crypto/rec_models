$script:memoryPath=Join-Path $DataRoot 'memory.json'
$loadedMemory=Read-FeatureBook $memoryPath (New-MemoryBook)
$script:memoryBook=Repair-MemoryBook $loadedMemory.value
$script:memoryLocked=$loadedMemory.locked
$script:editingMemoryId=''
$ui.MemoryNotice.Text=$loadedMemory.notice

function Save-MemoryBook { Save-FeatureBook $memoryPath $memoryBook $memoryLocked }
function Refresh-MemoryContext {
    $chatLog.Clear()
    if (-not $memoryLocked) { $ui.MemoryNotice.Text='记忆变更从下一次聊天生效，AI上下文已刷新。' }
}
function Render-Memories {
    $ui.MemoryFacts.Children.Clear()
    $ui.MemoryCount.Text="$(@($memoryBook.facts).Count) / 20 条主动保存的记忆"
    if (-not @($memoryBook.facts).Count) {
        $empty=New-Label '还没记下你的偏好。可以写「我喜欢简短的回答」，或在聊天里说「记住：我不吃香菜」。' '#7F9077' 12
        $empty.LineHeight=21
        $null=$ui.MemoryFacts.Children.Add($empty)
    }
    foreach ($fact in $memoryBook.facts) {
        $card=[Windows.Controls.Border]::new(); $card.Background='#F1F5EB'; $card.CornerRadius='10'; $card.Padding='11'; $card.Margin='0,0,0,8'
        $dock=[Windows.Controls.DockPanel]::new()
        $remove=[Windows.Controls.Button]::new(); $remove.Content='×'; $remove.Tag=$fact.id; $remove.Style=$window.Resources['QuietButton']; $remove.Padding='5,0'; $remove.MinHeight=24; $remove.Margin='7,0,0,0'; $remove.VerticalAlignment='Top'; $remove.ToolTip='删除这条记忆'
        [Windows.Controls.DockPanel]::SetDock($remove,'Right')
        $remove.Add_Click({
            param($sender,$eventArgs)
            try {
                if ($memoryLocked) { throw '记忆存档暂不可写，请先恢复存档。' }
                $memoryBook.facts=@($memoryBook.facts | Where-Object id -ne $sender.Tag)
                Refresh-MemoryContext
                if ($editingMemoryId -eq $sender.Tag) { Stop-MemoryEdit }
                Save-MemoryBook; Render-Memories
            } catch { Set-Status $_.Exception.Message }
        })
        $null=$dock.Children.Add($remove)
        $change=[Windows.Controls.Button]::new(); $change.Content='改'; $change.Tag=$fact.id; $change.Style=$window.Resources['QuietButton']; $change.Padding='4,0'; $change.MinHeight=24; $change.Margin='4,0,0,0'; $change.VerticalAlignment='Top'; $change.ToolTip='修改这条记忆'
        [Windows.Controls.DockPanel]::SetDock($change,'Right')
        $change.Add_Click({
            param($sender,$eventArgs)
            $entry=$memoryBook.facts | Where-Object id -eq $sender.Tag | Select-Object -First 1
            if ($entry) { $script:editingMemoryId=$entry.id; $ui.MemoryInput.Text=$entry.text; $ui.AddMemory.Content='保存修改'; $ui.CancelMemoryEdit.Visibility='Visible'; $null=$ui.MemoryInput.Focus() }
        })
        $null=$dock.Children.Add($change)
        $label=New-Label $fact.text '#4D6846' 12; $label.LineHeight=21
        $null=$dock.Children.Add($label)
        $card.Child=$dock
        $null=$ui.MemoryFacts.Children.Add($card)
    }
}
function Stop-MemoryEdit {
    $script:editingMemoryId=''; $ui.MemoryInput.Clear(); $ui.AddMemory.Content='记住这件事'; $ui.CancelMemoryEdit.Visibility='Collapsed'
}
function Save-UserMemory([string]$text,[string]$editId='') {
    if ($memoryLocked) { throw '记忆存档暂不可写，请先恢复存档。' }
    if ($text -match '(?i)\bsk-[a-z0-9_-]{16,}') { throw '密钥请保存在「AI 与连接」，不要放进聊天记忆。' }
    if ($editId) {
        $text=Limit-BookText $text 200
        if (-not $text) { throw '先写下希望团子记住的内容吧。' }
        $entry=$memoryBook.facts | Where-Object id -eq $editId | Select-Object -First 1
        if (-not $entry) { throw '这条记忆已经被删除，可以重新添加。' }
        if (@($memoryBook.facts | Where-Object { $_.id -ne $editId -and $_.text -eq $text }).Count) { throw '已经有一条相同的记忆。' }
        $entry.text=$text; $added=$true
    } else { $added=Add-MemoryFact $memoryBook $text }
    Save-MemoryBook; Render-Memories
    if ($added) { Refresh-MemoryContext }
    return $added
}
function Toggle-MemoryPanel([bool]$show) {
    $ui.MemoryPanel.Visibility=if ($show) { 'Visible' } else { 'Collapsed' }
    $ui.MemoryColumn.Width=if ($show) { [Windows.GridLength]::new(294) } else { [Windows.GridLength]::new(0) }
    $ui.ToggleMemory.Content=if ($show) { '收起记忆' } else { '我的记忆' }
    if ($show) { Render-Memories }
}
function Get-MemoryChat([string]$message) {
    if ($message -match '^记住[：:]\s*(.+)$') {
        $fact=$Matches[1]
        $added=Save-UserMemory $fact
        if ($added) { return '记住啦，喵。重新打开团子也还在，可以在「我的记忆」里查看或删除。' }
        return '这件事已经记住啦。'
    }
    if ($message -match '^忘记[：:]\s*(.+)$') {
        if ($memoryLocked) { throw '记忆存档暂不可写，请先恢复存档。' }
        $text=$Matches[1].Trim()
        $found=@($memoryBook.facts | Where-Object text -eq $text)
        if (-not $found.Count) { return '没有找到完全相同的记忆，可以打开「我的记忆」逐条查看和删除。' }
        $memoryBook.facts=@($memoryBook.facts | Where-Object text -ne $text)
        Refresh-MemoryContext
        Save-MemoryBook; Render-Memories
        return '已经忘记这件事啦。'
    }
    if ($message -match '^(你记得什么|你记住了什么|我的记忆|查看记忆)[？?。！!]*$') {
        $parts=@()
        if ($memoryBook.nickname) { $parts+='你希望我叫你：'+$memoryBook.nickname }
        $parts+=@($memoryBook.facts | ForEach-Object text)
        if (-not $parts.Count) { return '还没有主动保存的记忆。你可以说「记住：我喜欢简短的回答」。' }
        return "我记得这些，喵：`n"+($parts -join "`n")
    }
    return ''
}
$ui.MemoryNickname.Text=$memoryBook.nickname
$ui.ShareMemory.IsChecked=$memoryBook.share
$ui.ToggleMemory.Add_Click({ Toggle-MemoryPanel ($ui.MemoryPanel.Visibility -ne 'Visible') })
$ui.SaveNickname.Add_Click({
    try { if ($memoryLocked) { throw '记忆存档暂不可写。' }; $memoryBook.nickname=Limit-BookText $ui.MemoryNickname.Text 24; Save-MemoryBook; Refresh-MemoryContext; Set-Status '称呼记好啦。'; Render-Memories } catch { Set-Status $_.Exception.Message }
})
$ui.AddMemory.Add_Click({
    try { $added=Save-UserMemory $ui.MemoryInput.Text $editingMemoryId; Stop-MemoryEdit; Set-Status $(if ($added) { '这件事记住啦。' } else { '已经记住这件事啦。' }) } catch { Set-Status $_.Exception.Message }
})
$ui.CancelMemoryEdit.Add_Click({ Stop-MemoryEdit })
$ui.ShareMemory.Add_Click({ try { $memoryBook.share=[bool]$ui.ShareMemory.IsChecked; Save-MemoryBook; Refresh-MemoryContext } catch { Set-Status $_.Exception.Message } })
Render-Memories
