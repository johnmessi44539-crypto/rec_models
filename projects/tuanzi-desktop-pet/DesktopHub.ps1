$script:trayIcon=$null
$script:bookTimer=[Windows.Threading.DispatcherTimer]::new()
$bookTimer.Interval=[TimeSpan]::FromSeconds(2)
$bookTimer.Add_Tick({ try { Check-TaskReminders } catch { $bookTimer.Stop(); Set-Status ('提醒暂未继续：'+$_.Exception.GetBaseException().Message) } })
function Start-DesktopHub {
    if ($trayIcon) { return }
    Add-Type -AssemblyName System.Drawing
    if (-not ('TuanziTrayNative' -as [type])) { Add-Type 'using System; using System.Runtime.InteropServices; public static class TuanziTrayNative { [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr handle); }' }
    $source=[Drawing.Bitmap]::new((Join-Path $AppRoot 'assets/tuanzi.png'))
    $small=[Drawing.Bitmap]::new(32,32)
    $graphics=[Drawing.Graphics]::FromImage($small)
    try {
        $graphics.DrawImage($source,0,0,32,32)
        $handle=$small.GetHicon()
        try { $owned=[Drawing.Icon]::FromHandle($handle); $icon=$owned.Clone() } finally { $null=[TuanziTrayNative]::DestroyIcon($handle) }
    } finally { $graphics.Dispose(); $small.Dispose(); $source.Dispose() }
    $script:trayIcon=[Windows.Forms.NotifyIcon]::new()
    $trayIcon.Icon=$icon; $trayIcon.Text='团子 · 你的桌角小伙伴'
    $menu=[Windows.Forms.ContextMenuStrip]::new()
    foreach ($entry in @(@('打开团子','open'),@('查看全部待办','tasks'),@('我的记忆','memory'),@('陪团子追小鱼','play'),@('找回桌角小猫','home'),@('退出团子','exit'))) {
        $item=[Windows.Forms.ToolStripMenuItem]::new($entry[0]); $item.Tag=$entry[1]
        $item.Add_Click({
            param($sender,$eventArgs)
            try {
                switch ([string]$sender.Tag) {
                    'open' { Show-Workbench }
                    'tasks' { Show-Workbench; Select-Page 'Meeting'; $ui.TaskView.SelectedIndex=0 }
                    'memory' { Show-Workbench; Select-Page 'Chat'; Toggle-MemoryPanel $true }
                    'play' { Show-CatGame }
                    'home' { $pet.Show(); Move-PetHome }
                    'exit' { $script:exiting=$true; [Windows.Application]::Current.Shutdown() }
                }
            } catch { Set-Status $_.Exception.Message }
        })
        $null=$menu.Items.Add($item)
    }
    $trayIcon.ContextMenuStrip=$menu
    $trayIcon.Add_DoubleClick({ Show-Workbench })
    $trayIcon.Visible=$true
    $bookTimer.Start()
}
function Stop-DesktopHub {
    $bookTimer.Stop(); $gameTimer.Stop()
    if ($gameView) { $gameView.Close() }
    if ($reminderWindow) { $reminderWindow.Close() }
    if ($trayIcon) { $trayIcon.Visible=$false; $trayIcon.ContextMenuStrip.Dispose(); $trayIcon.Icon.Dispose(); $trayIcon.Dispose(); $script:trayIcon=$null }
}
