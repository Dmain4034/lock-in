# NowPlaying.ps1 - a small floating music widget: song, artist, cover, seek bar, prev / play-pause / next.
# Works with anything that shows up in Windows media controls (Spotify in Opera GX, the Spotify app, YouTube...).
# Run it on its own, or Lock In shows it automatically while you're locked in.

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Runtime.WindowsRuntime

[void][Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
[void][Windows.Storage.Streams.IRandomAccessStreamWithContentType, Windows.Storage.Streams, ContentType = WindowsRuntime]

$script:NP_AsTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

$script:NP_AsStream = [System.IO.WindowsRuntimeStreamExtensions].GetMethod('AsStreamForRead', [Type[]]@([Windows.Storage.Streams.IInputStream]))

function Wait-WinRT($op, [Type]$type) {
    $task = $script:NP_AsTask.MakeGenericMethod($type).Invoke($null, @($op))
    if (-not $task.Wait(2000)) { return $null }
    $task.Result
}

$npXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Now Playing" Width="412" Height="164" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize"
        FontFamily="Segoe UI" Foreground="White">
  <Window.Resources>
    <Style x:Key="Fill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton">
        <Border Height="4" CornerRadius="2" Background="White"/>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Empty" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton">
        <Border Background="Transparent"/>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Knob" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="k" Width="12" Height="12" Fill="White"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="k" Property="Width" Value="14"/>
            <Setter TargetName="k" Property="Height" Value="14"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Seek" TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="IsMoveToPointEnabled" Value="True"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="16" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="#33FFFFFF" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource Fill}"/></Track.DecreaseRepeatButton>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource Empty}"/></Track.IncreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource Knob}"/></Track.Thumb>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Ctl" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="#D0D0D0"/>
      <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Width="34" Height="34" CornerRadius="17" Background="Transparent">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Background" Value="#1FFFFFFF"/>
            <Setter Property="Foreground" Value="White"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False">
            <Setter Property="Opacity" Value="0.3"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Main" TargetType="Button" BasedOn="{StaticResource Ctl}">
      <Setter Property="Foreground" Value="Black"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="b" Width="38" Height="38" CornerRadius="19" Background="White">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="b" Property="Opacity" Value="0.85"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False">
            <Setter Property="Opacity" Value="0.3"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="NPRoot" Margin="16" CornerRadius="20" Background="#F20A0A0A" BorderBrush="#26FFFFFF" BorderThickness="1" Padding="14">
    <Border.Effect><DropShadowEffect Color="Black" ShadowDepth="6" BlurRadius="28" Opacity="0.7"/></Border.Effect>
    <Grid>
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="102"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <Border x:Name="Cover" Width="102" Height="102" CornerRadius="12" Background="#1AFFFFFF">
        <TextBlock x:Name="CoverGlyph" Text="&#xE8D6;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="34"
                   Foreground="#55FFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>

      <Grid Grid.Column="1" Margin="14,0,0,0">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Grid Grid.Row="0">
          <TextBlock x:Name="SongTitle" Text="Nothing playing" FontSize="15" FontWeight="Bold"
                     TextTrimming="CharacterEllipsis" Margin="0,0,22,0"/>
          <Button x:Name="NPClose" Style="{StaticResource Ctl}" Content="&#xE711;" FontSize="10"
                  HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-8,-8,0" ToolTip="Hide"/>
        </Grid>
        <TextBlock x:Name="Artist" Grid.Row="1" Text="play something in Opera GX or Spotify" FontSize="12"
                   Foreground="#9A9A9A" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>

        <StackPanel Grid.Row="3" Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,2">
          <Button x:Name="Prev" Style="{StaticResource Ctl}" Content="&#xE892;" FontSize="14" ToolTip="Previous"/>
          <Button x:Name="PlayPause" Style="{StaticResource Main}" Content="&#xE768;" FontSize="16" Margin="10,0" ToolTip="Play / pause"/>
          <Button x:Name="Next" Style="{StaticResource Ctl}" Content="&#xE893;" FontSize="14" ToolTip="Next"/>
        </StackPanel>

        <Grid Grid.Row="4">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="34"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="34"/>
          </Grid.ColumnDefinitions>
          <TextBlock x:Name="PosText" Text="0:00" FontSize="10" Foreground="#9A9A9A" VerticalAlignment="Center"/>
          <Slider x:Name="SeekBar" Grid.Column="1" Style="{StaticResource Seek}" Minimum="0" Maximum="1" Value="0" Margin="4,0"/>
          <TextBlock x:Name="LenText" Grid.Column="2" Text="0:00" FontSize="10" Foreground="#9A9A9A"
                     VerticalAlignment="Center" HorizontalAlignment="Right"/>
        </Grid>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

$script:NP = $null          # widget window
$script:NPE = @{}           # widget elements
$script:NP_Mgr = $null
$script:NP_Session = $null
$script:NP_Key = ''         # current song (to know when to reload the cover)
$script:NP_Seeking = $false
$script:NP_Tick = 0

function Format-Time([TimeSpan]$t) {
    if ($t.TotalHours -ge 1) { '{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds }
    else { '{0}:{1:00}' -f [int][math]::Floor($t.TotalMinutes), $t.Seconds }
}

# Prefer a session from Opera / Spotify / browsers, playing ones first.
function Get-NPSession {
    if (-not $script:NP_Mgr) {
        $script:NP_Mgr = Wait-WinRT ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) `
            ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
        if (-not $script:NP_Mgr) { return $null }
    }
    $sessions = @($script:NP_Mgr.GetSessions())
    if ($sessions.Count -eq 0) { return $null }
    $ranked = $sessions | Sort-Object `
        @{ e = { $_.GetPlaybackInfo().PlaybackStatus -ne 'Playing' } },
        @{ e = { $_.SourceAppUserModelId -notmatch 'Opera|Spotify|Chrome|Edge|Firefox' } }
    @($ranked)[0]
}

function Set-NPCover($props) {
    $img = $null
    try {
        if ($props.Thumbnail) {
            $ras = Wait-WinRT ($props.Thumbnail.OpenReadAsync()) ([Windows.Storage.Streams.IRandomAccessStreamWithContentType])
            if ($ras) {
                # PowerShell can't pass the WinRT stream directly, so call the converter through reflection.
                $s = $script:NP_AsStream.Invoke($null, @($ras))
                $ms = New-Object System.IO.MemoryStream
                $s.CopyTo($ms); $ms.Position = 0; $s.Dispose()
                $img = New-Object System.Windows.Media.Imaging.BitmapImage
                $img.BeginInit(); $img.CacheOption = 'OnLoad'; $img.StreamSource = $ms; $img.EndInit(); $img.Freeze()
            }
        }
    } catch { $img = $null }
    if ($img) {
        $brush = New-Object System.Windows.Media.ImageBrush $img
        $brush.Stretch = 'UniformToFill'
        $script:NPE.Cover.Background = $brush
        $script:NPE.CoverGlyph.Visibility = 'Collapsed'
    } else {
        $script:NPE.Cover.Background = (New-Object System.Windows.Media.BrushConverter).ConvertFromString('#1AFFFFFF')
        $script:NPE.CoverGlyph.Visibility = 'Visible'
    }
}

function Update-NowPlaying {
    $E = $script:NPE
    $s = Get-NPSession
    $script:NP_Session = $s
    if (-not $s) {
        $E.SongTitle.Text = 'Nothing playing'; $E.Artist.Text = 'play something in Opera GX or Spotify'
        $E.PosText.Text = '0:00'; $E.LenText.Text = '0:00'; $E.SeekBar.Value = 0
        foreach ($b in 'Prev', 'PlayPause', 'Next') { $E[$b].IsEnabled = $false }
        $E.SeekBar.IsEnabled = $false
        if ($script:NP_Key) { $script:NP_Key = ''; Set-NPCover $null }
        return
    }
    $info = $s.GetPlaybackInfo()
    $tl = $s.GetTimelineProperties()
    $playing = "$($info.PlaybackStatus)" -eq 'Playing'

    # Title/artist/cover: ask every ~1s (cheap), reload the cover only when the song changes.
    $script:NP_Tick++
    if ($script:NP_Tick % 2 -eq 1 -or -not $script:NP_Key) {
        $props = Wait-WinRT ($s.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        if ($props) {
            $E.SongTitle.Text = if ($props.Title) { $props.Title } else { 'Unknown song' }
            $E.Artist.Text = $props.Artist
            $key = "$($s.SourceAppUserModelId)|$($props.Title)|$($props.Artist)"
            if ($key -ne $script:NP_Key) { $script:NP_Key = $key; Set-NPCover $props }
        }
    }

    $c = $info.Controls
    $E.Prev.IsEnabled = $c.IsPreviousEnabled
    $E.Next.IsEnabled = $c.IsNextEnabled
    $E.PlayPause.IsEnabled = $c.IsPlayPauseToggleEnabled -or $c.IsPlayEnabled -or $c.IsPauseEnabled
    $E.PlayPause.Content = if ($playing) { [string][char]0xE769 } else { [string][char]0xE768 }

    $len = $tl.EndTime - $tl.StartTime
    $pos = $tl.Position
    if ($playing -and $tl.LastUpdatedTime.Year -gt 2000) {
        $pos = $pos + ([DateTimeOffset]::Now - $tl.LastUpdatedTime)
    }
    if ($len.TotalSeconds -gt 0 -and $pos -gt $len) { $pos = $len }
    if ($pos.TotalSeconds -lt 0) { $pos = [TimeSpan]::Zero }
    $E.SeekBar.IsEnabled = $c.IsPlaybackPositionEnabled -and $len.TotalSeconds -gt 0
    if (-not $script:NP_Seeking) {
        $E.SeekBar.Maximum = [math]::Max(1, $len.TotalSeconds)
        $E.SeekBar.Value = $pos.TotalSeconds
        $E.PosText.Text = Format-Time $pos
    }
    $E.LenText.Text = Format-Time $len
}

# Keep the card fully on screen (the window has a 16px see-through shadow margin around the card).
function Limit-NPPosition {
    $w = $script:NP; $m = 16
    $minX = [System.Windows.SystemParameters]::VirtualScreenLeft - $m
    $minY = [System.Windows.SystemParameters]::VirtualScreenTop - $m
    $maxX = [System.Windows.SystemParameters]::VirtualScreenLeft + [System.Windows.SystemParameters]::VirtualScreenWidth - $w.Width + $m
    $maxY = [System.Windows.SystemParameters]::VirtualScreenTop + [System.Windows.SystemParameters]::VirtualScreenHeight - $w.Height + $m
    $w.Left = [math]::Min([math]::Max($w.Left, $minX), $maxX)
    $w.Top  = [math]::Min([math]::Max($w.Top, $minY), $maxY)
}

function New-NowPlayingWidget {
    $script:NP = [Windows.Markup.XamlReader]::Parse($npXaml)
    foreach ($n in 'NPRoot', 'Cover', 'CoverGlyph', 'SongTitle', 'Artist', 'Prev', 'PlayPause', 'Next', 'PosText', 'LenText', 'SeekBar', 'NPClose') {
        $script:NPE[$n] = $script:NP.FindName($n)
    }
    $E = $script:NPE
    $E.NPRoot.Add_MouseLeftButtonDown({ try { $script:NP.DragMove() } catch { }; Limit-NPPosition })
    $E.Prev.Add_Click({ if ($script:NP_Session) { [void]$script:NP_Session.TrySkipPreviousAsync() } })
    $E.Next.Add_Click({ if ($script:NP_Session) { [void]$script:NP_Session.TrySkipNextAsync() } })
    $E.PlayPause.Add_Click({ if ($script:NP_Session) { [void]$script:NP_Session.TryTogglePlayPauseAsync() } })

    # Seek: while the mouse is down on the bar, show the time under it; on release, jump there.
    $E.SeekBar.Add_PreviewMouseLeftButtonDown({ $script:NP_Seeking = $true })
    $E.SeekBar.Add_ValueChanged({ if ($script:NP_Seeking) { $script:NPE.PosText.Text = Format-Time ([TimeSpan]::FromSeconds($script:NPE.SeekBar.Value)) } })
    $E.SeekBar.Add_PreviewMouseLeftButtonUp({
        if ($script:NP_Seeking -and $script:NP_Session) {
            $ticks = [int64]([TimeSpan]::FromSeconds($script:NPE.SeekBar.Value).Ticks)
            [void]$script:NP_Session.TryChangePlaybackPositionAsync($ticks)
        }
        $script:NP_Seeking = $false
    })
    $E.SeekBar.Add_LostMouseCapture({ $script:NP_Seeking = $false })

    $script:NP_Timer = New-Object System.Windows.Threading.DispatcherTimer
    $script:NP_Timer.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:NP_Timer.Add_Tick({ try { Update-NowPlaying } catch { } })

    # Bottom-right corner, above where the taskbar / lock bar sit.
    $script:NP.Left = [System.Windows.SystemParameters]::PrimaryScreenWidth - $script:NP.Width - 8
    $script:NP.Top  = [System.Windows.SystemParameters]::PrimaryScreenHeight - $script:NP.Height - 96
    $script:NP
}

function Show-NowPlaying {
    if (-not $script:NP) { New-NowPlayingWidget | Out-Null }
    try { Update-NowPlaying } catch { }
    $script:NP.Show()
    Limit-NPPosition
    $script:NP_Timer.Start()
}

function Hide-NowPlaying {
    if ($script:NP) { $script:NP_Timer.Stop(); $script:NP.Hide() }
}

# Run on its own (not dot-sourced by Lock In): just the widget.
if ($MyInvocation.InvocationName -ne '.') {
    $created = $false
    $mutex = New-Object System.Threading.Mutex($true, 'Local\LockInNowPlaying', [ref]$created)
    if (-not $created) { exit }
    $app = New-Object System.Windows.Application
    $app.ShutdownMode = 'OnExplicitShutdown'
    New-NowPlayingWidget | Out-Null
    $script:NPE.NPClose.ToolTip = 'Close'
    $script:NPE.NPClose.Add_Click({ $script:NP_Timer.Stop(); [System.Windows.Application]::Current.Shutdown() })
    Show-NowPlaying
    $app.Run() | Out-Null
    $mutex.ReleaseMutex()
}
