param([string]$PreviewDirectory = '')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$qa=Join-Path $env:TEMP ('TuanziLayout-'+[Guid]::NewGuid().ToString('N'))
. (Join-Path $root 'Tuanzi.ps1') -NoRun -DataRoot $qa
function Assert($ok,[string]$label) { if (-not $ok) { throw "FAILED: $label" }; "PASS: $label" }
function Pump {
    $frame=[Windows.Threading.DispatcherFrame]::new()
    $timer=[Windows.Threading.DispatcherTimer]::new()
    $timer.Interval=[TimeSpan]::FromMilliseconds(90); $timer.Add_Tick({$frame.Continue=$false}); $timer.Start()
    try { [Windows.Threading.Dispatcher]::PushFrame($frame) } finally { $timer.Stop() }
}
function Capture([string]$name) {
    if (-not $PreviewDirectory) { return }
    $window.UpdateLayout(); Pump
    $bitmap=[Windows.Media.Imaging.RenderTargetBitmap]::new([int]$window.ActualWidth,[int]$window.ActualHeight,96,96,[Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($window)
    $png=[Windows.Media.Imaging.PngBitmapEncoder]::new(); $png.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream=[IO.File]::Create((Join-Path $PreviewDirectory "$name.png"))
    try { $png.Save($stream) } finally { $stream.Dispose() }
}
try {
    if ($PreviewDirectory) { $null=[IO.Directory]::CreateDirectory($PreviewDirectory) }
    $minutesTimer.Stop(); $voiceTimer.Stop()
    $window.Show(); $window.UpdateLayout(); Pump
    $routes='Life','Chat','Meeting','Minutes','Files','Reply','Voice','Settings'
    foreach ($route in $routes) {
        Select-Page $route
        $window.UpdateLayout(); Pump
        Assert ($ui[$route].IsVisible -and $ui["Nav$route"].Tag -eq 'selected') "$route route and selected navigation"
        if ($ui[$route] -is [Windows.Controls.ScrollViewer]) { Assert ($ui[$route].ScrollableWidth -eq 0) "$route has no horizontal overflow" }
        Capture $route
    }
    Select-Page 'Life'; $window.UpdateLayout(); Pump
    Assert ($ui.Life.ScrollableHeight -lt 1) 'daily care, focus and desktop settings fit at default size'
    Assert ($ui.FullnessBar.Template.FindName('PART_Indicator',$ui.FullnessBar).ActualWidth -gt 0) 'rounded status meters show actual values'
    $ui.PetSize.IsDropDownOpen=$true; Pump
    $popup=$ui.PetSize.Template.FindName('PART_Popup',$ui.PetSize)
    Assert ($popup.IsOpen -and $popup.Child.ActualWidth -ge $ui.PetSize.ActualWidth) 'custom dropdown opens at readable width'
    $ui.PetSize.IsDropDownOpen=$false
    Dispatch 'Sample'
    Select-Page 'Meeting'; Pump
    $doneBefore=@($state.tasks | Where-Object done).Count
    $check=$ui.TaskList.Children[1].Child.Children[0]
    $check.IsChecked=$true
    $check.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
    Assert (@($state.tasks | Where-Object done).Count -eq $doneBefore+1) 'redesigned task checkbox still persists completion'
    Capture 'MeetingWithTasks'
    Select-Page 'Chat'
    Submit-Chat '今天加班，好累'
    Pump
    Assert ($ui.Bubbles.Children.Count -ge 3) 'chat bubbles render user and companion turns'
    Capture 'ChatWithMessages'
    Dispatch 'DemoFolder'; Select-Page 'Files'; Pump
    Assert ($ui.PlanCount.Text -match '4') 'file preview shows its count'
    Capture 'FilesWithPlan'
    $ui.Incoming.Text='资料已经发给你啦，请查收。'; Submit-Draft; Select-Page 'Reply'; Pump
    Capture 'ReplyWithDraft'
    $window.Width=$window.MinWidth; $window.Height=$window.MinHeight
    foreach ($route in $routes) { Select-Page $route; $window.UpdateLayout(); Pump; Assert ($ui[$route].ActualWidth -gt 0 -and $ui.Status.IsVisible) "$route remains accessible at minimum size" }
    Select-Page 'Life'; Capture 'LifeCompact'
    $ui.Life.ScrollToBottom(); Pump
    $focusBottom=$ui.StartFocus.TranslatePoint([Windows.Point]::new(0,$ui.StartFocus.ActualHeight),$ui.Life).Y
    Assert ($focusBottom -le $ui.Life.ViewportHeight+1) 'compact daily page can scroll all focus actions into view'
    $navBottom=$ui.NavScroller.TranslatePoint([Windows.Point]::new(0,$ui.NavScroller.ActualHeight),$window).Y
    $bondTop=$ui.Bond.Parent.Parent.TranslatePoint([Windows.Point]::new(0,0),$window).Y
    Assert ($navBottom -le $bondTop) 'compact sidebar keeps navigation above the growth card'
    Assert ($ui.NavScroller.ScrollableHeight -lt 1) 'all navigation entries fit at minimum size'
} finally { Stop-Companion; $minutesTimer.Stop(); $voiceTimer.Stop(); $workTimer.Stop(); $window.Hide(); $pet.Close() }
'All layout checks passed.'
