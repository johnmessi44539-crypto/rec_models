param([switch]$Quiet)
$ErrorActionPreference='Stop'
$project=[IO.Path]::GetFullPath($PSScriptRoot)
$entry=Join-Path $project 'Tuanzi.ps1'
if (-not [IO.File]::Exists($entry)) { throw '请先完整解压团子桌宠，再创建快捷方式。' }
$executable=Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
$iconPath=Join-Path $project 'assets\tuanzi.ico'
if (-not [IO.File]::Exists($iconPath)) {
    Add-Type -AssemblyName System.Drawing
    if (-not ('TuanziShortcutNative' -as [type])) {
        Add-Type 'using System; using System.Runtime.InteropServices; public static class TuanziShortcutNative { [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr handle); }'
    }
    $source=[Drawing.Bitmap]::new((Join-Path $project 'assets\tuanzi.png'))
    $bitmap=[Drawing.Bitmap]::new(128,128,[Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics=[Drawing.Graphics]::FromImage($bitmap)
    try {
        $graphics.Clear([Drawing.Color]::Transparent)
        $graphics.InterpolationMode=[Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $ratio=[Math]::Min(120.0/$source.Width,120.0/$source.Height)
        $width=[int][Math]::Round($source.Width*$ratio)
        $height=[int][Math]::Round($source.Height*$ratio)
        $graphics.DrawImage($source,[int]((128-$width)/2),[int]((128-$height)/2),$width,$height)
        $handle=$bitmap.GetHicon()
        try {
            $borrowed=[Drawing.Icon]::FromHandle($handle)
            $icon=$borrowed.Clone()
            $stream=[IO.File]::Create($iconPath)
            try { $icon.Save($stream) } finally { $stream.Dispose(); $icon.Dispose() }
        } finally { $null=[TuanziShortcutNative]::DestroyIcon($handle) }
    } finally { $graphics.Dispose(); $bitmap.Dispose(); $source.Dispose() }
}
$desktop=[Environment]::GetFolderPath('DesktopDirectory')
$programs=Join-Path ([Environment]::GetFolderPath('Programs')) '团子桌宠'
$null=[IO.Directory]::CreateDirectory($desktop)
$null=[IO.Directory]::CreateDirectory($programs)
$shell=New-Object -ComObject WScript.Shell
$created=@()
try {
    foreach ($directory in @($desktop,$programs)) {
        $path=Join-Path $directory '团子桌宠.lnk'
        $shortcut=$shell.CreateShortcut($path)
        try {
            $shortcut.TargetPath=$executable
            $shortcut.Arguments='-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "'+$entry+'"'
            $shortcut.WorkingDirectory=$project
            $shortcut.IconLocation=$iconPath+',0'
            $shortcut.Description='团子桌宠 · 聊天、待办提醒和会议纪要'
            $shortcut.WindowStyle=7
            $shortcut.Save()
            $created+=$path
        } finally { $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($shortcut) }
    }
} finally { $null=[Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) }
if (-not $Quiet) {
    Write-Host '快捷方式已创建，桌面上双击「团子桌宠」即可启动。' -ForegroundColor Green
    Write-Host '开始菜单中也可以搜索「团子桌宠」。'
    $created | ForEach-Object { Write-Host $_ }
}
