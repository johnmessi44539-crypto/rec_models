$script:playPath=Join-Path $DataRoot 'play.json'
$loadedPlay=Read-FeatureBook $playPath (New-PlayBook)
$script:playBook=New-PlayBook
$playBook.best=[int](Get-LifeNumber $loadedPlay.value.best 0 0 100000)
$playBook.rewardDate=[string]$loadedPlay.value.rewardDate
$playBook.rewardToday=[int](Get-LifeNumber $loadedPlay.value.rewardToday 0 0 3)
$playBook.settledRun=[string]$loadedPlay.value.settledRun
$script:playLocked=$loadedPlay.locked
$script:gameView=$null; $script:gameRun=$null; $script:gameUi=@{}
$script:gameTimer=[Windows.Threading.DispatcherTimer]::new()
$gameTimer.Interval=[TimeSpan]::FromMilliseconds(100)

function Update-PlayStats {
    $earned=if ($playBook.rewardDate -eq (Get-Date -Format 'yyyy-MM-dd')) { $playBook.rewardToday } else { 0 }
    $ui.PlayStats.Text="追鱼纪录 $($playBook.best) 条 · 今日奖励 $earned / 3"
}
function Move-GameFish {
    if (-not $gameView -or $gameRun.phase -ne 'playing') { return }
    $width=[Math]::Max(1,$gameUi.Pond.ActualWidth-94)
    $height=[Math]::Max(1,$gameUi.Pond.ActualHeight-73)
    [Windows.Controls.Canvas]::SetLeft($gameUi.FishTarget,(Get-Random -Minimum 14 -Maximum ([int]$width+15)))
    [Windows.Controls.Canvas]::SetTop($gameUi.FishTarget,(Get-Random -Minimum 12 -Maximum ([int]$height+13)))
    $gameRun.nextMove=$gameRun.clock.Elapsed.TotalSeconds+1.15
}
function Start-CatRound {
    $script:gameRun=@{id=[Guid]::NewGuid().ToString('N');score=0;phase='playing';clock=[Diagnostics.Stopwatch]::StartNew();nextMove=0}
    $gameUi.GameScore.Text='0 条'; $gameUi.GameClock.Text='30.0 s'
    $gameUi.GameResult.Text='点中小鱼，团子就能抓住它。'; $gameUi.FishTarget.IsEnabled=$true
    $gameUi.Again.Visibility='Collapsed'
    $gameTimer.Start()
    $gameView.UpdateLayout(); Move-GameFish
}
function Finish-CatRound {
    if (-not $gameRun -or $gameRun.phase -ne 'playing') { return }
    $gameRun.phase='finished'; $gameTimer.Stop(); $gameRun.clock.Stop()
    $gameUi.GameClock.Text='0.0 s'; $gameUi.FishTarget.IsEnabled=$false
    $reward=0
    if (-not $playLocked) {
        $reward=Settle-CatGame $playBook $gameRun.id $gameRun.score
        Save-FeatureBook $playPath $playBook $playLocked
    }
    if ($reward) { Add-Fish $reward "抓鱼完成，小鱼干 +$reward！" }
    else { Show-PetGesture 'happy' '谢谢你陪我玩，喵！' }
    $gameUi.GameResult.Text="抓到 $($gameRun.score) 条！本轮奖励 $reward 条小鱼干。纪录：$($playBook.best) 条。"
    $gameUi.Again.Visibility='Visible'
    Update-PlayStats
}
function Hit-GameFish {
    if (-not $gameRun -or $gameRun.phase -ne 'playing') { return }
    if ($gameRun.clock.Elapsed.TotalSeconds -ge 30) { Finish-CatRound; return }
    $gameRun.score++
    $gameUi.GameScore.Text="$($gameRun.score) 条"
    $gameUi.GameResult.Text=Get-Random -InputObject @('喵，抓住啦！','爪法不错，再来！','小鱼干正在招手～')
    Move-GameFish
}
function Show-CatGame {
    if ($gameView) { $null=$gameView.Activate(); return }
    $script:gameView=New-FeatureWindow @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="陪团子追小鱼" Width="570" Height="470" MinWidth="500" MinHeight="420" WindowStartupLocation="CenterScreen" Background="#F4F7EC" FontFamily="Microsoft YaHei UI" FontSize="13">
  <Window.Resources><ResourceDictionary><ResourceDictionary.MergedDictionaries><ResourceDictionary Source="Theme.xaml"/></ResourceDictionary.MergedDictionaries></ResourceDictionary></Window.Resources>
  <Grid Margin="22"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <Grid Margin="0,0,0,16"><Grid.ColumnDefinitions><ColumnDefinition Width="70"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions><Image x:Name="GameCat" Width="64" Height="64"/><StackPanel Grid.Column="1" VerticalAlignment="Center"><TextBlock Text="陪团子追小鱼" Style="{StaticResource SectionTitle}"/><TextBlock Text="30秒小休息 · 每天最多奖励3条鱼干" Style="{StaticResource Caption}" Margin="0,6,0,0"/></StackPanel><StackPanel Grid.Column="2" VerticalAlignment="Center"><TextBlock x:Name="GameClock" Text="30.0 s" FontFamily="Consolas" FontSize="23" Foreground="#517742"/><TextBlock x:Name="GameScore" Text="0 条" HorizontalAlignment="Right" Foreground="#9A8554"/></StackPanel></Grid>
    <Border Grid.Row="1" Background="#E6EFD8" CornerRadius="19" BorderBrush="#D6E3C7" BorderThickness="1" ClipToBounds="True"><Canvas x:Name="Pond" Background="Transparent"><Button x:Name="FishTarget" Width="78" Height="57" Padding="8" Margin="0" Focusable="False" Background="#FFF6D6" BorderBrush="#E4D3A2" Cursor="Hand"><Viewbox Width="56" Height="34"><Grid Width="64" Height="38"><Path Data="M 8 19 C 17 0 41 0 50 16 L 63 5 L 61 32 L 49 23 C 38 41 16 36 8 19 Z" Fill="#D8AD57" Stroke="#A87837" StrokeThickness="1.5"/><Ellipse Width="4" Height="4" Fill="#77552D" HorizontalAlignment="Left" VerticalAlignment="Top" Margin="20,13,0,0"/><Path Data="M 35 7 Q 29 19 35 31" Stroke="#B78638" StrokeThickness="1.3"/></Grid></Viewbox></Button></Canvas></Border>
    <DockPanel Grid.Row="2" Margin="0,16,0,0"><Button x:Name="Again" DockPanel.Dock="Right" Content="再玩一轮" Style="{StaticResource MainButton}" Margin="12,0,0,0" Visibility="Collapsed"/><TextBlock x:Name="GameResult" Style="{StaticResource Caption}" VerticalAlignment="Center" Text="点中小鱼，团子就能抓住它。"/></DockPanel>
  </Grid>
</Window>
'@
    $script:gameUi=@{}
    foreach ($name in 'Pond','FishTarget','GameClock','GameScore','GameCat','GameResult','Again') { $gameUi[$name]=$gameView.FindName($name) }
    $gameUi.GameCat.Source=$petSprites.happy
    $gameUi.FishTarget.Add_Click({ Hit-GameFish })
    $gameUi.Again.Add_Click({ Start-CatRound })
    $gameView.Add_Closed({ $gameTimer.Stop(); if ($gameRun -and $gameRun.phase -eq 'playing') { $gameRun.phase='cancelled' }; $script:gameView=$null })
    $gameView.Show(); Start-CatRound
}
$gameTimer.Add_Tick({
    try {
        if (-not $gameView -or $gameRun.phase -ne 'playing') { $gameTimer.Stop(); return }
        $seconds=$gameRun.clock.Elapsed.TotalSeconds
        $gameUi.GameClock.Text=('{0:0.0} s' -f [Math]::Max(0,30-$seconds))
        if ($seconds -ge 30) { Finish-CatRound; return }
        if ($seconds -ge $gameRun.nextMove) { Move-GameFish }
    } catch { $gameTimer.Stop(); Set-Status '小游戏暂时停下了，关闭后可重新打开。' }
})
$ui.PlayCat.Add_Click({ try { Show-CatGame } catch { Set-Status $_.Exception.Message } })
Update-PlayStats
