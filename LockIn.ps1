# LockIn.ps1 - one button, and your PC is only your chosen apps until you unlock.
#   -DryRun  : shows everything but never closes apps or changes wallpaper/taskbar (for testing)
#   -AutoLock: locks in immediately with the default length (50 min) or -Minutes N (0 = no limit)
param([switch]$DryRun, [switch]$AutoLock, [int]$Minutes = -1)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Drawing, System.Windows.Forms
. (Join-Path $PSScriptRoot 'LockIn.Core.ps1')
# Music widget (optional: Lock In still works if it can't load).
$script:HasMusic = $true
try { . (Join-Path $PSScriptRoot 'NowPlaying.ps1') } catch { $script:HasMusic = $false }

# One copy at a time.
$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, 'Local\LockInApp', [ref]$created)
if (-not $created) { exit }

# Last session crashed or the PC was shut down while locked? Put things back first.
if (-not $DryRun -and (Test-Path $script:StateFile)) { try { Restore-LockInLook } catch {} }

Import-AllowedApps

# ------------------------------------------------------------------ shared look
# Black & white. Fluent icons. Every window: rounded card + soft shadow.
$sharedStyles = @'
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="Text">Segoe UI Variable Display, Segoe UI</FontFamily>
    <SolidColorBrush x:Key="Muted" Color="#8C8C8C"/>
    <SolidColorBrush x:Key="Faint" Color="#5C5C5C"/>
    <SolidColorBrush x:Key="Line" Color="#1FFFFFFF"/>
    <DropShadowEffect x:Key="CardShadow" Color="Black" ShadowDepth="6" BlurRadius="32" Opacity="0.7"/>

    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="{StaticResource Faint}"/>
    </Style>

    <Style x:Key="Ghost" TargetType="Button">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="8" Background="Transparent" Padding="8,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#1AFFFFFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Outline" TargetType="Button">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="#C8C8C8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="12" Background="Transparent" BorderBrush="#2EFFFFFF" BorderThickness="1" Padding="16,10">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                TextElement.FontSize="13" TextElement.FontWeight="SemiBold"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#14FFFFFF"/>
                <Setter TargetName="b" Property="BorderBrush" Value="#66FFFFFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Solid" TargetType="Button">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Foreground" Value="Black"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="12" Background="White" Padding="18,10">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                TextElement.FontSize="13" TextElement.FontWeight="Bold"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#E6E6E6"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="b" Property="Background" Value="#CFCFCF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
'@

function New-Window([string]$xaml) {
    $w = [Windows.Markup.XamlReader]::Parse($xaml.Replace('<!--SHARED-->', $sharedStyles))
    if ($script:AppIcon) { $w.Icon = $script:AppIcon }     # your logo in the taskbar / Alt+Tab
    $w
}

# App icon (lockin.ico next to this script).
$script:AppIcon = $null
$iconFile = Join-Path $PSScriptRoot 'lockin.ico'
if (Test-Path $iconFile) {
    try { $script:AppIcon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri $iconFile)) } catch { }
}

# ------------------------------------------------------------------ home screen
$homeXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Lock In" Width="488" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" WindowStartupLocation="CenterScreen" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="White">
  <Window.Resources>
    <!--SHARED-->
    <Style x:Key="Chip" TargetType="RadioButton">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Foreground" Value="#8C8C8C"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="12" Background="#0FFFFFFF" BorderBrush="#1AFFFFFF" BorderThickness="1"
                    Padding="0,11" Margin="4,0">
              <ContentPresenter HorizontalAlignment="Center" TextElement.FontSize="14" TextElement.FontWeight="SemiBold"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="BorderBrush" Value="#4DFFFFFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="b" Property="Background" Value="White"/>
                <Setter TargetName="b" Property="BorderBrush" Value="White"/>
                <Setter Property="Foreground" Value="Black"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="Root" Margin="22" CornerRadius="26" Background="#0B0B0B" BorderBrush="#24FFFFFF" BorderThickness="1"
          Effect="{StaticResource CardShadow}">
    <Grid Margin="30,22,30,26">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <!-- header -->
      <Grid Grid.Row="0">
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Border Width="22" Height="22" CornerRadius="7" Background="White" Margin="0,0,9,0">
            <TextBlock Text="&#xE72E;" FontFamily="{StaticResource Icons}" FontSize="11" Foreground="Black"
                       HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <TextBlock Text="Lock In" FontSize="14" FontWeight="SemiBold" VerticalAlignment="Center"/>
          <Border x:Name="DryRunTag" CornerRadius="6" Background="#22FFFFFF" Padding="7,2" Margin="10,0,0,0"
                  VerticalAlignment="Center" Visibility="Collapsed">
            <TextBlock Text="TEST MODE" FontSize="10" FontWeight="Bold" Foreground="#CFCFCF"/>
          </Border>
        </StackPanel>
        <Button x:Name="CloseBtn" Style="{StaticResource Ghost}" HorizontalAlignment="Right" ToolTip="Close"
                Content="&#xE8BB;" FontFamily="{StaticResource Icons}" FontSize="11"/>
      </Grid>

      <!-- title -->
      <StackPanel Grid.Row="1" Margin="0,30,0,0">
        <!-- update available (shown only when GitHub has a newer version) -->
        <Border x:Name="UpdateBar" Visibility="Collapsed" CornerRadius="14" Background="#14FFFFFF"
                BorderBrush="#33FFFFFF" BorderThickness="1" Padding="14,10" Margin="0,-12,0,22">
          <StackPanel>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE896;" FontFamily="{StaticResource Icons}" FontSize="14" VerticalAlignment="Center" Margin="0,0,9,0"/>
              <TextBlock x:Name="UpdateText" Text="A new version of Lock In is out" FontSize="13" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBlock x:Name="UpdateNotes" Visibility="Collapsed" FontSize="12" Foreground="{StaticResource Muted}"
                       TextWrapping="Wrap" MaxHeight="34" TextTrimming="CharacterEllipsis" Margin="23,4,0,0"/>
            <StackPanel Orientation="Horizontal" Margin="0,9,0,0">
              <Button x:Name="UpdateNow" Style="{StaticResource Solid}" Content="Update now" Height="32" Padding="14,0" FontSize="12"/>
              <Button x:Name="UpdateLater" Style="{StaticResource Ghost}" Content="Later" Margin="6,0,0,0" FontSize="12"/>
              <Button x:Name="UpdateSkip" Style="{StaticResource Ghost}" Content="Skip this version" FontSize="12"/>
            </StackPanel>
          </StackPanel>
        </Border>
        <TextBlock Text="Time to" FontSize="20" Foreground="{StaticResource Muted}" FontWeight="SemiBold"/>
        <TextBlock Text="lock in." FontSize="60" FontWeight="Black" Foreground="White" Margin="-2,-10,0,0"/>
        <TextBlock x:Name="Status" Text="Everything goes dark except the apps below."
                   FontSize="14" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,2,0,0"/>
      </StackPanel>

      <!-- length -->
      <StackPanel Grid.Row="2" Margin="0,28,0,0">
        <TextBlock Text="SESSION LENGTH" Style="{StaticResource Label}" Margin="4,0,0,10"/>
        <UniformGrid Columns="4" Margin="-4,0">
          <RadioButton x:Name="D25" Style="{StaticResource Chip}" GroupName="dur" Content="25 min"/>
          <RadioButton x:Name="D50" Style="{StaticResource Chip}" GroupName="dur" Content="50 min" IsChecked="True"/>
          <RadioButton x:Name="D90" Style="{StaticResource Chip}" GroupName="dur" Content="90 min"/>
          <RadioButton x:Name="DInf" Style="{StaticResource Chip}" GroupName="dur" Content="No limit"/>
        </UniformGrid>
      </StackPanel>

      <!-- apps -->
      <StackPanel Grid.Row="3" Margin="0,24,0,0">
        <Grid Margin="4,0,0,8">
          <TextBlock Text="ALLOWED APPS" Style="{StaticResource Label}" VerticalAlignment="Center"/>
          <Button x:Name="EditApps" Style="{StaticResource Ghost}" HorizontalAlignment="Right" Margin="0,-6,-8,-6">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE70F;" FontFamily="{StaticResource Icons}" FontSize="12" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock Text="Choose apps" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </Grid>
        <WrapPanel x:Name="AppsPanel" Orientation="Horizontal"/>
      </StackPanel>

      <!-- lock button -->
      <Button FocusVisualStyle="{x:Null}" x:Name="LockBtn" Grid.Row="4" Height="68" Cursor="Hand" Margin="0,22,0,18">
        <Button.Template>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="18" Background="White">
              <Border.Effect>
                <DropShadowEffect Color="White" ShadowDepth="0" BlurRadius="20" Opacity="0.25"/>
              </Border.Effect>
              <Border.Triggers>
                <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                  <BeginStoryboard>
                    <Storyboard RepeatBehavior="Forever" AutoReverse="True">
                      <DoubleAnimation Storyboard.TargetProperty="(UIElement.Effect).(DropShadowEffect.Opacity)"
                                       From="0.12" To="0.4" Duration="0:0:1.6"/>
                    </Storyboard>
                  </BeginStoryboard>
                </EventTrigger>
              </Border.Triggers>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                <TextBlock Text="&#xE72E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="18"
                           Foreground="Black" VerticalAlignment="Center" Margin="0,0,12,0"/>
                <TextBlock Text="LOCK IN" FontSize="22" FontWeight="Black" Foreground="Black" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#EDEDED"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="b" Property="Background" Value="#D4D4D4"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Button.Template>
      </Button>

      <!-- today -->
      <Border Grid.Row="5" CornerRadius="14" BorderBrush="{StaticResource Line}" BorderThickness="1" Padding="0,12">
        <UniformGrid Columns="3">
          <StackPanel HorizontalAlignment="Center">
            <TextBlock x:Name="StatTime" Text="0m" FontSize="18" FontWeight="Bold" HorizontalAlignment="Center"/>
            <TextBlock Text="locked in today" Style="{StaticResource Label}" HorizontalAlignment="Center"/>
          </StackPanel>
          <StackPanel HorizontalAlignment="Center">
            <TextBlock x:Name="StatSessions" Text="0" FontSize="18" FontWeight="Bold" HorizontalAlignment="Center"/>
            <TextBlock Text="sessions" Style="{StaticResource Label}" HorizontalAlignment="Center"/>
          </StackPanel>
          <StackPanel HorizontalAlignment="Center">
            <TextBlock x:Name="StatBlocked" Text="0" FontSize="18" FontWeight="Bold" HorizontalAlignment="Center"/>
            <TextBlock Text="distractions blocked" Style="{StaticResource Label}" HorizontalAlignment="Center"/>
          </StackPanel>
        </UniformGrid>
      </Border>
    </Grid>
  </Border>
</Window>
'@

# ------------------------------------------------------------------ lock bar
$barXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Lock In" SizeToContent="Width" MinWidth="600" Height="112" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="White">
  <Window.Resources>
    <!--SHARED-->
    <Style x:Key="AppBtn" TargetType="Button">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="12" Background="{TemplateBinding Background}" Padding="10,0" Height="48" Margin="3,0">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#24FFFFFF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="b" Property="Opacity" Value="0.7"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="BarBtn" TargetType="Button" BasedOn="{StaticResource Outline}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="11" Background="Transparent" BorderBrush="#26FFFFFF" BorderThickness="1"
                    Padding="11,0" Height="36">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                TextElement.FontSize="12" TextElement.FontWeight="SemiBold"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#14FFFFFF"/>
                <Setter TargetName="b" Property="BorderBrush" Value="#66FFFFFF"/>
                <Setter Property="Foreground" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="BarRoot" Margin="20,14,20,22" CornerRadius="20" Background="#F20A0A0A" BorderBrush="#26FFFFFF"
          BorderThickness="1" Effect="{StaticResource CardShadow}">
    <Grid>
      <Grid Margin="18,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <!-- status + timer -->
        <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" MinWidth="118">
          <Ellipse Width="8" Height="8" Fill="White" Margin="0,0,11,0" VerticalAlignment="Center">
            <Ellipse.Triggers>
              <EventTrigger RoutedEvent="FrameworkElement.Loaded">
                <BeginStoryboard>
                  <Storyboard RepeatBehavior="Forever" AutoReverse="True">
                    <DoubleAnimation Storyboard.TargetProperty="Opacity" From="1" To="0.2" Duration="0:0:1"/>
                  </Storyboard>
                </BeginStoryboard>
              </EventTrigger>
            </Ellipse.Triggers>
          </Ellipse>
          <StackPanel VerticalAlignment="Center">
            <TextBlock x:Name="ModeText" Text="LOCKED IN" Style="{StaticResource Label}" Foreground="#9A9A9A"/>
            <TextBlock x:Name="TimerText" Text="50:00" FontSize="22" FontWeight="Bold" Foreground="White" Margin="0,-2,0,0"/>
          </StackPanel>
        </StackPanel>

        <Border Grid.Column="1" Width="1" Height="30" Background="{StaticResource Line}" Margin="16,0,10,0"/>

        <!-- apps -->
        <StackPanel x:Name="AppsBar" Grid.Column="2" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center"/>

        <!-- unlock prompt (replaces the apps) -->
        <StackPanel x:Name="UnlockPanel" Grid.Column="2" Orientation="Horizontal" HorizontalAlignment="Center"
                    VerticalAlignment="Center" Visibility="Collapsed" Margin="6,0,0,0">
          <Border CornerRadius="11" Background="#12FFFFFF" BorderBrush="#33FFFFFF" BorderThickness="1" Padding="12,0" Width="290" Height="36">
            <Grid>
              <TextBlock x:Name="Hint" Text="" Foreground="{StaticResource Faint}" FontSize="13" VerticalAlignment="Center" IsHitTestVisible="False"/>
              <TextBox FocusVisualStyle="{x:Null}" x:Name="PhraseBox" Background="Transparent" BorderThickness="0" Foreground="White"
                       CaretBrush="White" FontSize="13" VerticalContentAlignment="Center"/>
            </Grid>
          </Border>
          <Button x:Name="ConfirmUnlock" Style="{StaticResource BarBtn}" Content="Unlock" Margin="8,0,0,0"/>
          <Button x:Name="CancelUnlock" Style="{StaticResource BarBtn}" Content="Stay locked in" Margin="6,0,0,0"/>
        </StackPanel>

        <Border x:Name="RightDivider" Grid.Column="3" Width="1" Height="30" Background="{StaticResource Line}" Margin="10,0,16,0"/>

        <!-- right side -->
        <StackPanel x:Name="RightPanel" Grid.Column="4" Orientation="Horizontal" VerticalAlignment="Center">
          <StackPanel Margin="0,0,14,0" VerticalAlignment="Center" MinWidth="86">
            <TextBlock x:Name="BlockedCount" Text="0 blocked" FontSize="12" FontWeight="SemiBold" Foreground="#C8C8C8" HorizontalAlignment="Right"/>
            <TextBlock x:Name="LastBlocked" Text="" FontSize="11" Foreground="{StaticResource Faint}" HorizontalAlignment="Right"
                       MaxWidth="130" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
          <Button x:Name="MusicBtn" Style="{StaticResource BarBtn}" ToolTip="Show / hide music" Margin="0,0,6,0"
                  Content="&#xE8D6;" FontFamily="{StaticResource Icons}" FontSize="14" Width="36"/>
          <Button x:Name="UnlockBtn" Style="{StaticResource BarBtn}">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE785;" FontFamily="{StaticResource Icons}" FontSize="13" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock Text="Unlock" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
      </Grid>

      <!-- session progress -->
      <Grid VerticalAlignment="Bottom" Margin="22,0,22,7" Height="2">
        <Border x:Name="ProgressTrack" CornerRadius="1" Background="#14FFFFFF"/>
        <Border x:Name="ProgressFill" CornerRadius="1" Background="#B3FFFFFF" HorizontalAlignment="Left" Width="0"/>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

# ------------------------------------------------------------------ "these will close" screen
$confirmXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Lock In" Width="464" SizeToContent="Height" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="White">
  <Window.Resources>
    <!--SHARED-->
  </Window.Resources>
  <Border x:Name="Root" Margin="22" CornerRadius="24" Background="#0E0E0E" BorderBrush="#24FFFFFF" BorderThickness="1"
          Effect="{StaticResource CardShadow}">
    <StackPanel Margin="26,24,26,24">
      <Border Width="42" Height="42" CornerRadius="13" Background="#14FFFFFF" HorizontalAlignment="Left">
        <TextBlock Text="&#xE72E;" FontFamily="{StaticResource Icons}" FontSize="18" HorizontalAlignment="Center" VerticalAlignment="Center"/>
      </Border>
      <TextBlock Text="Ready to lock in?" FontSize="24" FontWeight="Bold" Margin="0,16,0,0"/>
      <TextBlock x:Name="Sub" Text="These apps will close. Save anything you need first." FontSize="13"
                 Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,4,0,16"/>
      <Border CornerRadius="14" BorderBrush="{StaticResource Line}" BorderThickness="1" Padding="6">
        <ScrollViewer MaxHeight="240" VerticalScrollBarVisibility="Hidden">
          <StackPanel x:Name="List"/>
        </ScrollViewer>
      </Border>
      <Grid Margin="0,20,0,0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="10"/>
          <ColumnDefinition Width="1.6*"/>
        </Grid.ColumnDefinitions>
        <Button x:Name="NoBtn" Style="{StaticResource Outline}" Content="Not yet"/>
        <Button x:Name="YesBtn" Grid.Column="2" Style="{StaticResource Solid}" Content="Close them &amp; lock in"/>
      </Grid>
    </StackPanel>
  </Border>
</Window>
'@

# ------------------------------------------------------------------ backdrop (covers Wallpaper Engine)
$backdropXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Lock In backdrop" WindowStyle="None" AllowsTransparency="True" ResizeMode="NoResize" ShowInTaskbar="False"
        Background="Black" Width="100" Height="100" Left="-20000" Top="-20000" ShowActivated="False">
  <Image x:Name="Img" Stretch="UniformToFill"/>
</Window>
'@

$homeWin = New-Window $homeXaml
$bar     = New-Window $barXaml
$H = @{}; foreach ($n in 'Root','CloseBtn','Status','D25','D50','D90','DInf','AppsPanel','LockBtn','DryRunTag','EditApps','StatTime','StatSessions','StatBlocked','UpdateBar','UpdateText','UpdateNotes','UpdateNow','UpdateLater','UpdateSkip') { $H[$n] = $homeWin.FindName($n) }
$B = @{}; foreach ($n in 'TimerText','ModeText','AppsBar','UnlockPanel','PhraseBox','Hint','ConfirmUnlock','CancelUnlock','BlockedCount','LastBlocked','UnlockBtn','MusicBtn','RightPanel','RightDivider','ProgressTrack','ProgressFill') { $B[$n] = $bar.FindName($n) }

if ($DryRun) { $H.DryRunTag.Visibility = 'Visible' }

# ------------------------------------------------------------------ app icons / buttons
$script:IconCache = @{}
$script:Brushes = New-Object System.Windows.Media.BrushConverter
function Get-Brush([string]$c) { $script:Brushes.ConvertFromString($c) }

# App icon, or a letter badge when Windows won't give us one.
function Get-IconElement($exe, $label, $size) {
    if ($exe -and -not $script:IconCache.ContainsKey($exe)) {
        $src = $null
        try {
            $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($exe)
            $src = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($ico.Handle, [System.Windows.Int32Rect]::Empty,
                [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
            $src.Freeze()
        } catch { }
        $script:IconCache[$exe] = $src
    }
    $src = if ($exe) { $script:IconCache[$exe] } else { $null }
    if ($src) {
        $img = New-Object System.Windows.Controls.Image
        $img.Width = $size; $img.Height = $size; $img.Source = $src
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
        return $img
    }
    $badge = New-Object System.Windows.Controls.Border
    $badge.Width = $size; $badge.Height = $size; $badge.CornerRadius = 6
    $badge.Background = Get-Brush '#26FFFFFF'
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = if ($label) { $label.Substring(0, 1).ToUpper() } else { '?' }
    $t.FontWeight = 'Bold'; $t.FontSize = [math]::Round($size * 0.55); $t.Foreground = 'White'
    $t.HorizontalAlignment = 'Center'; $t.VerticalAlignment = 'Center'
    $badge.Child = $t
    $badge
}

function New-AppLabel($icon, $text, $size) {
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
    $sp.Children.Add($icon) | Out-Null
    if ($text) {
        $t = New-Object System.Windows.Controls.TextBlock; $t.Text = $text; $t.Margin = '9,0,0,0'
        $t.FontSize = $size; $t.FontWeight = 'SemiBold'; $t.VerticalAlignment = 'Center'; $t.Foreground = 'White'
        $t.MaxWidth = 150; $t.TextTrimming = 'CharacterEllipsis'
        $sp.Children.Add($t) | Out-Null
    }
    $sp
}

$script:BarItems = @()   # one per allowed app: @{ App; Button; Dot }

# Allowed-app tiles on the home screen.
function Update-HomeTiles {
    $H.AppsPanel.Children.Clear()
    $apps = @($script:AllowedApps)
    if ($apps.Count -eq 0) {
        $t = New-Object System.Windows.Controls.TextBlock
        $t.Text = 'Nothing. Total lockdown.'; $t.Foreground = Get-Brush '#8C8C8C'; $t.FontSize = 13; $t.Margin = '4,4,0,0'
        $H.AppsPanel.Children.Add($t) | Out-Null
    }
    foreach ($a in $apps) {
        $tile = New-Object System.Windows.Controls.Border
        $tile.CornerRadius = 12; $tile.Padding = '11,8'; $tile.Margin = '0,0,8,8'
        $tile.Background = Get-Brush '#0FFFFFFF'; $tile.BorderBrush = Get-Brush '#1AFFFFFF'; $tile.BorderThickness = 1
        $tile.Child = New-AppLabel (Get-IconElement $a.Icon $a.Label 18) $a.Label 13
        $H.AppsPanel.Children.Add($tile) | Out-Null
    }
    $H.Status.Text = switch ($apps.Count) { 0 { 'Everything goes dark. No apps at all.' } 1 { 'Everything goes dark except the app below.' } default { "Everything goes dark except the $($apps.Count) apps below." } }
}

# Redraw the allowed apps on the home screen and the lock bar.
function Update-AppViews {
    Update-HomeTiles
    $B.AppsBar.Children.Clear()
    $script:BarItems = @()
    $apps = @($script:AllowedApps)
    $compact = $apps.Count -gt 4      # lots of apps: icons only on the bar

    foreach ($a in $apps) {
        # Bar button: icon (+ name), with a taskbar-style line under it when the app is open.
        $grid = New-Object System.Windows.Controls.Grid
        $grid.Children.Add((New-AppLabel (Get-IconElement $a.Icon $a.Label 24) $(if ($compact) { $null } else { $a.Label }) 13)) | Out-Null
        $dot = New-Object System.Windows.Controls.Border
        $dot.Height = 3; $dot.Width = 0; $dot.CornerRadius = 1.5; $dot.Background = 'White'
        $dot.VerticalAlignment = 'Bottom'; $dot.HorizontalAlignment = 'Center'; $dot.Margin = '0,0,0,-9'
        $grid.Children.Add($dot) | Out-Null

        $btn = New-Object System.Windows.Controls.Button
        $btn.Style = $bar.FindResource('AppBtn'); $btn.ToolTip = $a.Label; $btn.Tag = $a
        $btn.Background = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb(0, 255, 255, 255))
        $btn.RenderTransform = New-Object System.Windows.Media.TranslateTransform
        $btn.Content = $grid
        $btn.Add_Click({ param($s, $e)
            if ($script:JustDragged) { $script:JustDragged = $false; return }   # that was a drag, not a click
            Switch-LockInApp $s.Tag
        })
        # Drag to reorder
        $btn.Add_PreviewMouseLeftButtonDown({ param($s, $e)
            $script:Drag = @{ Btn = $s; StartX = $e.GetPosition($B.AppsBar).X; Grab = $e.GetPosition($s).X; Active = $false }
        })
        $btn.Add_PreviewMouseMove({ param($s, $e) Move-BarDrag $s $e })
        $btn.Add_PreviewMouseLeftButtonUp({ param($s, $e) Stop-BarDrag $s })
        $B.AppsBar.Children.Add($btn) | Out-Null
        $script:BarItems += @{ App = $a; Button = $btn; Dot = $dot; State = '' }
    }
    $bar.MaxWidth = [System.Windows.SystemParameters]::PrimaryScreenWidth - 20
}

# ------------------------------------------------------------------ drag to reorder (lock bar)
$script:Drag = $null
$script:JustDragged = $false

function Get-SlotX($el) { [System.Windows.Controls.Primitives.LayoutInformation]::GetLayoutSlot($el).X }

function New-Slide([double]$from, [double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation $from, $to, ([System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms)))
    $a.EasingFunction = $script:Ease
    $a
}

# Move a neighbouring icon to a new spot, and let it glide there from where it was.
function Move-BarNeighbour($n, [int]$newIndex) {
    $old = (Get-SlotX $n) + $n.RenderTransform.X
    $B.AppsBar.Children.Remove($n)
    $B.AppsBar.Children.Insert($newIndex, $n)
    $B.AppsBar.UpdateLayout()
    $n.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, (New-Slide ($old - (Get-SlotX $n)) 0 220))
}

function Move-BarDrag($s, $e) {
    $d = $script:Drag
    if (-not $d -or $d.Btn -ne $s -or $e.LeftButton -ne 'Pressed') { return }
    $x = $e.GetPosition($B.AppsBar).X
    if (-not $d.Active) {
        if ([math]::Abs($x - $d.StartX) -lt 6) { return }      # small wiggle = still a click
        $d.Active = $true
        [System.Windows.Controls.Panel]::SetZIndex($s, 10)
        $s.Opacity = 0.85
        $s.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $null)
        $s.CaptureMouse() | Out-Null
    }
    $kids = $B.AppsBar.Children
    # Keep swapping with neighbours while the dragged icon's middle has passed theirs.
    for ($guard = 0; $guard -lt 20; $guard++) {
        $i = $kids.IndexOf($s)
        $center = $x - $d.Grab + $s.ActualWidth / 2
        if ($i -lt $kids.Count - 1 -and $center -gt (Get-SlotX $kids[$i + 1]) + $kids[$i + 1].ActualWidth / 2) {
            Move-BarNeighbour $kids[$i + 1] $i; continue
        }
        if ($i -gt 0 -and $center -lt (Get-SlotX $kids[$i - 1]) + $kids[$i - 1].ActualWidth / 2) {
            Move-BarNeighbour $kids[$i - 1] $i; continue
        }
        break
    }
    # The dragged icon follows the mouse.
    $s.RenderTransform.X = $x - $d.Grab - (Get-SlotX $s)
}

function Stop-BarDrag($s) {
    $d = $script:Drag; $script:Drag = $null
    if (-not $d -or -not $d.Active) { return }
    $script:JustDragged = $true
    # A drag that ends off the button never produces a Click, so clear the flag once this input is done.
    $bar.Dispatcher.BeginInvoke([System.Windows.Threading.DispatcherPriority]::Background, [Action]{ $script:JustDragged = $false }) | Out-Null
    $s.ReleaseMouseCapture()
    [System.Windows.Controls.Panel]::SetZIndex($s, 0)
    $s.Opacity = 1
    $s.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, (New-Slide $s.RenderTransform.X 0 200))

    # Save the new order (bar + home screen + allowed.json).
    $order = @($B.AppsBar.Children | ForEach-Object { $_ })
    $script:AllowedApps = @($order | ForEach-Object { $_.Tag })
    $script:BarItems = @(foreach ($c in $order) { $script:BarItems | Where-Object { $_.Button -eq $c } })
    Save-AllowedApps
    Update-HomeTiles
}

# ------------------------------------------------------------------ taskbar-style switching
$script:LastFg = [IntPtr]::Zero    # last window you used that isn't Lock In

# Windows (top-level app windows) that belong to an allowed app.
function Get-AppWindowsFor($app, $wins, $info) {
    foreach ($w in $wins) {
        $i = $info[$w.Pid]
        if ($i -and (Test-AppMatch $app $i.Name $i.Path)) { $w }
    }
}

function Get-WindowInfo($wins) {
    $info = @{}
    foreach ($w in $wins) {
        if (-not $info.ContainsKey($w.Pid)) {
            $p = Get-Process -Id $w.Pid -ErrorAction SilentlyContinue
            $info[$w.Pid] = if ($p) { @{ Name = $p.ProcessName; Path = $p.Path } } else { $null }
        }
    }
    $info
}

# Click on a bar icon: open it, bring it up, or (if it's the one you're using) minimize it.
function Switch-LockInApp($app) {
    $wins = @([LockInNative]::AppWindows())
    $mine = @(Get-AppWindowsFor $app $wins (Get-WindowInfo $wins))
    if ($mine.Count -eq 0) { Open-LockInApp $app; return }
    $active = $mine | Where-Object { $_.Handle -eq $script:LastFg } | Select-Object -First 1
    if ($active -and -not [LockInNative]::IsIconic($active.Handle)) {
        [LockInNative]::ShowWindow($active.Handle, 6) | Out-Null      # SW_MINIMIZE
        $script:LastFg = [IntPtr]::Zero
    } else {
        $w = if ($active) { $active } else { $mine[0] }
        if ([LockInNative]::IsIconic($w.Handle)) { [LockInNative]::ShowWindow($w.Handle, 9) | Out-Null }   # SW_RESTORE
        [LockInNative]::SetForegroundWindow($w.Handle) | Out-Null
        $script:LastFg = $w.Handle
    }
    Update-AppIndicators
}

# Smoothly move one bar icon to closed / open / active (only animates when the state changes).
$script:Ease = New-Object System.Windows.Media.Animation.CubicEase
$script:Ease.EasingMode = 'EaseOut'
$script:Ease.Freeze()
function Set-IndicatorState($it, [string]$state) {
    if ($it.State -eq $state) { return }
    $it.State = $state
    $width, $opacity, $glow = switch ($state) {
        'active' { 18, 1.0, 20 }
        'open'   { 6, 0.55, 0 }
        default  { 0, 0.0, 0 }
    }
    $dur = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(320))
    $wa = New-Object System.Windows.Media.Animation.DoubleAnimation ([double]$width), $dur
    $wa.EasingFunction = $script:Ease
    $oa = New-Object System.Windows.Media.Animation.DoubleAnimation ([double]$opacity), $dur
    $oa.EasingFunction = $script:Ease
    $ca = New-Object System.Windows.Media.Animation.ColorAnimation ([System.Windows.Media.Color]::FromArgb($glow, 255, 255, 255)), $dur
    $ca.EasingFunction = $script:Ease
    $it.Dot.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $wa)
    $it.Dot.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $oa)
    $it.Button.Background.BeginAnimation([System.Windows.Media.SolidColorBrush]::ColorProperty, $ca)
}

# Lines under the bar icons: short = open, long = the one you're using.
function Update-AppIndicators {
    $fg = [LockInNative]::GetForegroundWindow()
    if ($fg -ne [IntPtr]::Zero -and [LockInNative]::PidOf($fg) -ne $PID) { $script:LastFg = $fg }
    $wins = @([LockInNative]::AppWindows())
    $info = Get-WindowInfo $wins
    foreach ($it in $script:BarItems) {
        $mine = @(Get-AppWindowsFor $it.App $wins $info)
        $active = $mine | Where-Object { $_.Handle -eq $script:LastFg -and -not [LockInNative]::IsIconic($_.Handle) }
        $state = if ($active) { 'active' } elseif ($mine.Count -gt 0) { 'open' } else { 'closed' }
        Set-IndicatorState $it $state
    }
}

# ------------------------------------------------------------------ app picker
$pickerXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Choose apps" Width="504" Height="680" WindowStyle="None" AllowsTransparency="True"
        Background="Transparent" WindowStartupLocation="CenterOwner" ShowInTaskbar="False" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Display, Segoe UI" Foreground="White">
  <Window.Resources>
    <!--SHARED-->
    <Style x:Key="Row" TargetType="ToggleButton">
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ToggleButton">
            <Border x:Name="b" CornerRadius="12" Background="Transparent" Padding="10,8" Margin="0,1">
              <Grid>
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="Auto"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Border x:Name="box" Width="20" Height="20" CornerRadius="6" BorderBrush="#40FFFFFF" BorderThickness="1.5"
                        Margin="0,0,12,0" VerticalAlignment="Center">
                  <TextBlock x:Name="tick" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="11"
                             Foreground="Black" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Hidden"/>
                </Border>
                <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#0FFFFFFF"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="White"/>
                <Setter TargetName="box" Property="BorderBrush" Value="White"/>
                <Setter TargetName="tick" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border x:Name="Root" Margin="22" CornerRadius="24" Background="#0E0E0E" BorderBrush="#24FFFFFF" BorderThickness="1"
          Effect="{StaticResource CardShadow}">
    <Grid Margin="24,22,24,22">
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="*"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>

      <TextBlock Grid.Row="0" Text="Pick your apps" FontSize="26" FontWeight="Bold"/>
      <TextBlock Grid.Row="1" Text="Checked apps stay open while you're locked in. Everything else gets closed."
                 FontSize="13" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,4,0,16"/>

      <Border Grid.Row="2" CornerRadius="12" Background="#0FFFFFFF" BorderBrush="#1FFFFFFF" BorderThickness="1"
              Padding="12,0" Margin="0,0,0,10">
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>
          <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" FontSize="13" Foreground="{StaticResource Faint}"
                     VerticalAlignment="Center" Margin="2,0,10,0"/>
          <TextBlock x:Name="SearchHint" Grid.Column="1" Text="Search apps" Foreground="{StaticResource Faint}" FontSize="14"
                     VerticalAlignment="Center" IsHitTestVisible="False"/>
          <TextBox FocusVisualStyle="{x:Null}" x:Name="Search" Grid.Column="1" Background="Transparent" BorderThickness="0" Foreground="White" CaretBrush="White"
                   FontSize="14" Height="40" VerticalContentAlignment="Center"/>
        </Grid>
      </Border>

      <Grid Grid.Row="3">
        <TextBlock x:Name="Loading" Text="Finding your apps…" Foreground="{StaticResource Muted}" FontSize="14"
                   HorizontalAlignment="Center" VerticalAlignment="Center"/>
        <ScrollViewer VerticalScrollBarVisibility="Hidden" Margin="-6,0">
          <StackPanel x:Name="List"/>
        </ScrollViewer>
      </Grid>

      <Grid Grid.Row="4" Margin="0,14,0,0">
        <TextBlock x:Name="Count" FontSize="13" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="CancelBtn" Style="{StaticResource Outline}" Content="Cancel" Margin="0,0,8,0"/>
          <Button x:Name="SaveBtn" Style="{StaticResource Solid}" Content="Save"/>
        </StackPanel>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

function Get-AppKey($a) { "$(@($a.Processes)[0])".ToLowerInvariant() }

function Update-PickerCount {
    $n = @($script:P.List.Children | Where-Object { $_.IsChecked }).Count
    $script:P.Count.Text = switch ($n) { 0 { 'no apps · total lockdown' } 1 { '1 app allowed' } default { "$n apps allowed" } }
}

function Build-PickerRows {
    if (-not $script:Catalog) { $script:Catalog = @(Get-AppCatalog) }
    $selected = @{}; foreach ($a in $script:AllowedApps) { $selected[(Get-AppKey $a)] = $true }
    $all = New-Object System.Collections.ArrayList
    $seen = @{}
    foreach ($c in $script:Catalog) { $seen[(Get-AppKey $c)] = $true; [void]$all.Add($c) }
    foreach ($a in $script:AllowedApps) { if (-not $seen[(Get-AppKey $a)]) { [void]$all.Add($a) } }
    # Checked first, then apps open right now, then A to Z.
    $sorted = $all | Sort-Object @{ e = { -not $selected[(Get-AppKey $_)] } }, @{ e = { -not $_.Running } }, Label

    $script:P.List.Children.Clear()
    foreach ($c in $sorted) {
        $row = New-Object System.Windows.Controls.Primitives.ToggleButton
        $row.Style = $script:Picker.FindResource('Row')
        $row.Tag = $c
        $row.IsChecked = [bool]$selected[(Get-AppKey $c)]
        $content = New-AppLabel (Get-IconElement $c.Icon $c.Label 24) $c.Label 14
        $content.Children[1].MaxWidth = 280
        if ($c.Running) {
            $pill = New-Object System.Windows.Controls.Border
            $pill.CornerRadius = 6; $pill.Padding = '6,1'; $pill.Margin = '8,0,0,0'; $pill.VerticalAlignment = 'Center'
            $pill.Background = Get-Brush '#1FFFFFFF'
            $pt = New-Object System.Windows.Controls.TextBlock
            $pt.Text = 'open now'; $pt.FontSize = 10; $pt.FontWeight = 'SemiBold'; $pt.Foreground = Get-Brush '#CFCFCF'
            $pill.Child = $pt
            $content.Children.Add($pill) | Out-Null
        }
        $row.Content = $content
        $row.Add_Checked({ Update-PickerCount })
        $row.Add_Unchecked({ Update-PickerCount })
        $script:P.List.Children.Add($row) | Out-Null
    }
    $script:P.Loading.Visibility = 'Collapsed'
    Update-PickerCount
}

function Show-AppPicker {
    $script:Picker = New-Window $pickerXaml
    $script:Picker.Owner = $homeWin
    $script:P = @{}
    foreach ($n in 'Root', 'Search', 'SearchHint', 'List', 'Loading', 'Count', 'SaveBtn', 'CancelBtn') { $script:P[$n] = $script:Picker.FindName($n) }

    $script:P.Root.Add_MouseLeftButtonDown({ try { $script:Picker.DragMove() } catch { } })
    $script:P.CancelBtn.Add_Click({ $script:Picker.Close() })
    $script:Picker.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Escape') { $script:Picker.Close() } })
    $script:P.Search.Add_TextChanged({
        $q = $script:P.Search.Text.Trim()
        $script:P.SearchHint.Visibility = if ($q) { 'Hidden' } else { 'Visible' }
        foreach ($r in $script:P.List.Children) {
            $r.Visibility = if (-not $q -or $r.Tag.Label -like "*$q*") { 'Visible' } else { 'Collapsed' }
        }
    })
    $script:P.SaveBtn.Add_Click({
        $script:AllowedApps = @($script:P.List.Children | Where-Object { $_.IsChecked } |
            ForEach-Object { $_.Tag | Select-Object Label, Processes, Dirs, Launch, Icon })
        Save-AllowedApps
        Update-AppViews
        $script:Picker.Close()
    })
    # Show the window first ("Finding your apps…"), then fill the list.
    $script:Picker.Add_ContentRendered({
        try { Build-PickerRows } catch { $script:P.Loading.Text = "Couldn't list apps: $_" }
        $script:P.Search.Focus() | Out-Null
    })
    $script:Picker.ShowDialog() | Out-Null
}

# ------------------------------------------------------------------ close-apps screen
# Returns $true if you want to go ahead. No Windows warning box, no error sound.
function Show-CloseConfirm($blocked) {
    $script:ConfirmOk = $false
    $script:Confirm = New-Window $confirmXaml
    $script:Confirm.Owner = $homeWin
    $C = @{}; foreach ($n in 'Root', 'Sub', 'List', 'NoBtn', 'YesBtn') { $C[$n] = $script:Confirm.FindName($n) }

    $groups = $blocked | Group-Object Name
    foreach ($g in $groups) {
        $w = $g.Group[0]
        $label = $w.Name
        if ($w.Path) { try { $d = (Get-Item $w.Path).VersionInfo.FileDescription; if ($d) { $label = $d } } catch { } }
        if ($w.Name -eq 'explorer') { $label = 'File Explorer' }
        $row = New-Object System.Windows.Controls.Border
        $row.Padding = '10,8'; $row.CornerRadius = 10
        $content = New-AppLabel (Get-IconElement $w.Path $label 22) $label 14
        $content.Children[1].MaxWidth = 300
        if ($g.Count -gt 1) {
            $n = New-Object System.Windows.Controls.TextBlock
            $n.Text = "$($g.Count) windows"; $n.FontSize = 11; $n.Foreground = Get-Brush '#8C8C8C'
            $n.VerticalAlignment = 'Center'; $n.Margin = '10,0,0,0'
            $content.Children.Add($n) | Out-Null
        }
        $row.Child = $content
        $C.List.Children.Add($row) | Out-Null
    }
    $C.Sub.Text = if ($groups.Count -eq 1) { 'This app will close. Save anything you need first.' } else { "These $($groups.Count) apps will close. Save anything you need first." }

    $C.Root.Add_MouseLeftButtonDown({ try { $script:Confirm.DragMove() } catch { } })
    $C.NoBtn.Add_Click({ $script:Confirm.Close() })
    $C.YesBtn.Add_Click({ $script:ConfirmOk = $true; $script:Confirm.Close() })
    $script:Confirm.Add_KeyDown({ param($s, $e)
        if ($e.Key -eq 'Escape') { $script:Confirm.Close() }
        elseif ($e.Key -eq 'Return') { $script:ConfirmOk = $true; $script:Confirm.Close() }
    })
    $script:Confirm.ShowDialog() | Out-Null
    $script:ConfirmOk
}

# ------------------------------------------------------------------ backdrop
# A black "LOCK IN." window at the very back of every screen. Needed because Wallpaper Engine
# draws over the normal Windows wallpaper.
$script:Backdrops = @()

function Show-Backdrops {
    Hide-Backdrops
    $src = New-Object System.Windows.Media.Imaging.BitmapImage
    $src.BeginInit(); $src.CacheOption = 'OnLoad'; $src.UriSource = New-Object Uri $script:WallpaperPng; $src.EndInit(); $src.Freeze()
    foreach ($scr in [System.Windows.Forms.Screen]::AllScreens) {
        $w = New-Window $backdropXaml
        $w.FindName('Img').Source = $src
        $w.Opacity = 0      # Start-LockIn fades it in once setup is finished
        $w.Show()
        $h = (New-Object System.Windows.Interop.WindowInteropHelper $w).Handle
        # Tool window (not in Alt+Tab) that never takes focus.
        $ex = [LockInNative]::GetStyle($h, -20)
        [LockInNative]::SetStyle($h, -20, ($ex -bor 0x80 -bor 0x08000000)) | Out-Null
        $b = $scr.Bounds
        [LockInNative]::SetWindowPos($h, [IntPtr]1, $b.X, $b.Y, $b.Width, $b.Height, 0x0010) | Out-Null   # bottom, no activate
        $script:Backdrops += @{ Window = $w; Handle = $h }
    }
    # Stay visible through Windows+D.
    [LockInDesktopGuard]::Start([IntPtr[]]@($script:Backdrops | ForEach-Object { $_.Handle }))
}

function Hide-Backdrops {
    [LockInDesktopGuard]::Stop()
    foreach ($b in $script:Backdrops) { try { $b.Window.Close() } catch { } }
    $script:Backdrops = @()
}

# Bottom of the pile normally; above the desktop while Windows+D is showing it.
function Send-BackdropsBack {
    if ($script:Backdrops.Count -gt 0) { [LockInDesktopGuard]::Apply() }
}

# ------------------------------------------------------------------ home stats
function Update-HomeStats {
    $s = Get-LockInStats
    $H.StatTime.Text = if ($s.seconds -gt 0) { Format-Duration $s.seconds } else { '0m' }
    $H.StatSessions.Text = "$($s.sessions)"
    $H.StatBlocked.Text = "$($s.blocked)"
}

Update-AppViews
Update-HomeStats

# ------------------------------------------------------------------ session
$script:Locked = $false
$script:Busy = $false
$script:End = $null
$script:Start = $null
$script:Blocked = 0
$script:Pending = @{}        # window handle -> time we asked it to close
$script:Seen = @{}           # dry-run: handles already logged
$script:AllowBarClose = $false
$script:Log = Join-Path $script:DataDir 'blocked.log'

# Instant watcher: hides blocked windows the moment they appear and swallows the Windows key.
function Start-Guard {
    $names = @($script:ExtraAllowed) + @($script:AllowedApps | ForEach-Object { @($_.Processes) }) | Where-Object { $_ }
    $dirs  = @($script:AllowedApps | ForEach-Object { @($_.Dirs) }) | Where-Object { $_ }
    try { [LockInGuard]::Start([string[]]@($names), [string[]]@($dirs), [string[]]@($script:Protected), [uint32]$PID, $true) }
    catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) guard: $_" }
}

# Windows the instant watcher already hid: count them, and force-close any that won't close.
function Invoke-GuardFollowUp([datetime]$now) {
    foreach ($hit in [LockInGuard]::Snapshot()) {
        if (-not $hit.Counted) {
            $hit.Counted = $true
            $script:Blocked++
            $B.LastBlocked.Text = "closed $($hit.Name)"
            Add-Content $script:Log "$($now.ToString('HH:mm:ss')) closed (instant): $($hit.Name) - $($hit.Title)"
        }
        if (-not [LockInNative]::IsWindow($hit.Handle)) { [LockInGuard]::Forget($hit.Handle); continue }
        if (($now - $hit.When).TotalSeconds -gt 2 -and $script:CloseOnly -notcontains $hit.Name) {
            try { Stop-Process -Id $hit.Pid -Force -ErrorAction Stop } catch { }
        }
    }
}

function Invoke-Enforce {
    $now = Get-Date
    if (-not $DryRun) { Invoke-GuardFollowUp $now }
    foreach ($w in @(Get-BlockedWindows)) {
        $key = [int64]$w.Handle
        if ($DryRun) {
            if (-not $script:Seen.ContainsKey($key)) {
                $script:Seen[$key] = $true; $script:Blocked++
                $B.LastBlocked.Text = "would close $($w.Name)"
                Add-Content $script:Log "$($now.ToString('HH:mm:ss')) [test] would close: $($w.Name) - $($w.Title)"
            }
            continue
        }
        if (-not $script:Pending.ContainsKey($key)) {
            [LockInNative]::PostMessage($w.Handle, 0x10, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null   # WM_CLOSE
            $script:Pending[$key] = $now
            $script:Blocked++
            $B.LastBlocked.Text = "closed $($w.Name)"
            Add-Content $script:Log "$($now.ToString('HH:mm:ss')) closed: $($w.Name) - $($w.Title)"
        }
        elseif (($now - $script:Pending[$key]).TotalSeconds -gt 2 -and $script:CloseOnly -notcontains $w.Name) {
            # Didn't listen. Force it.
            try { Stop-Process -Id $w.Pid -Force -ErrorAction Stop } catch { }
        }
    }
    # Forget windows that are gone.
    foreach ($k in @($script:Pending.Keys)) {
        if (-not [LockInNative]::IsWindow([IntPtr]$k)) { $script:Pending.Remove($k) }
    }
    if (-not $DryRun) { Set-ShellHidden $true; Send-BackdropsBack }   # Windows likes to bring the taskbar back; keep it gone.
}

function Format-Clock([TimeSpan]$t) {
    if ($t.TotalHours -ge 1) { '{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds }
    else { '{0:00}:{1:00}' -f [int][math]::Floor($t.TotalMinutes), $t.Seconds }
}

function Update-Timer {
    if ($script:End) {
        $left = $script:End - (Get-Date)
        if ($left.TotalSeconds -le 0) { Stop-LockIn -Finished; return }
        $B.TimerText.Text = Format-Clock $left
        $total = ($script:End - $script:Start).TotalSeconds
        $done = [math]::Min(1.0, [math]::Max(0.0, 1.0 - $left.TotalSeconds / $total))
        $B.ProgressFill.Width = $B.ProgressTrack.ActualWidth * $done
    } else {
        $B.TimerText.Text = Format-Clock ((Get-Date) - $script:Start)
    }
    $B.BlockedCount.Text = "$($script:Blocked) blocked"
}

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(500)
$timer.Add_Tick({
    try { Invoke-Enforce } catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) enforce: $_" }
    try { Update-AppIndicators } catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) indicators: $_" }
    try { Update-Timer } catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) timer: $_" }
})

# ------------------------------------------------------------------ transitions
function New-Fade([double]$to, [int]$ms) {
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation $to, ([System.Windows.Duration]::new([TimeSpan]::FromMilliseconds($ms)))
    $a.EasingFunction = $script:Ease
    $a
}

# Run something a little later without freezing the UI.
function Invoke-Later([int]$ms, [scriptblock]$action) {
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Tag = $action
    $t.Add_Tick({ param($s, $e) $s.Stop(); try { & $s.Tag } catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) later: $_" } })
    $t.Start()
}

$script:BarSlide = New-Object System.Windows.Media.TranslateTransform
$bar.FindName('BarRoot').RenderTransform = $script:BarSlide

function Start-LockIn {
    if ($script:Locked -or $script:Busy) { return }
    $minutes = if ($Minutes -ge 0) { $Minutes } elseif ($H.D25.IsChecked) { 25 } elseif ($H.D50.IsChecked) { 50 } elseif ($H.D90.IsChecked) { 90 } else { 0 }

    $toClose = @(Get-BlockedWindows)
    if ($toClose.Count -gt 0 -and -not $AutoLock) {
        if (-not (Show-CloseConfirm $toClose)) { return }
    }

    $script:Start = Get-Date
    $script:End = if ($minutes -gt 0) { $script:Start.AddMinutes($minutes) } else { $null }
    $script:Blocked = 0; $script:Pending = @{}; $script:Seen = @{}
    $B.LastBlocked.Text = ''
    $B.ModeText.Text = if ($DryRun) { 'LOCKED IN · TEST' } elseif ($minutes -gt 0) { 'LOCKED IN' } else { 'LOCKED IN · NO LIMIT' }
    $B.ProgressTrack.Parent.Visibility = if ($script:End) { 'Visible' } else { 'Collapsed' }
    $B.ProgressFill.Width = 0

    # 1) Home screen fades away.
    $homeWin.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 0 180))

    # 2) Lock the PC; the LOCK IN. screen is put in place, still invisible.
    if (-not $DryRun) {
        Enable-LockInLook
        try { Show-Backdrops } catch { Add-Content (Join-Path $script:DataDir 'error.log') "$(Get-Date -f s) backdrop: $_" }
        Start-Guard
    }
    $script:Locked = $true
    $homeWin.Hide()
    $homeWin.BeginAnimation([System.Windows.Window]::OpacityProperty, $null); $homeWin.Opacity = 1

    # 3) Bar slides up into place, music widget fades in.
    Hide-UnlockPrompt
    Update-Timer
    $bar.Opacity = 0
    $script:BarSlide.Y = 40
    $bar.Show()
    $bar.Top = [System.Windows.SystemParameters]::PrimaryScreenHeight - $bar.ActualHeight
    $bar.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $bar.ActualWidth) / 2
    if ($script:HasMusic) { try { Show-NowPlaying; $script:NP.Opacity = 0 } catch { } }
    Invoke-Enforce
    Update-AppIndicators

    # 4) All the slow setup is done, so the fades can play without skipping:
    #    LOCK IN. screen fades in, bar slides up, music widget fades in.
    Invoke-Later 30 {
        foreach ($bk in $script:Backdrops) { $bk.Window.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 1 450)) }
        $script:BarSlide.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-Slide 40 0 450))
        $bar.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 1 350))
        if ($script:HasMusic -and $script:NP) { $script:NP.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 1 450)) }
        $timer.Start()
    }
}

function Stop-LockIn([switch]$Finished) {
    if (-not $script:Locked -or $script:Busy) { return }
    $script:Busy = $true
    $timer.Stop()
    $secs = [int]((Get-Date) - $script:Start).TotalSeconds
    $script:EndSecs = $secs; $script:EndFinished = [bool]$Finished
    if (-not $DryRun) {
        [LockInGuard]::Stop()
        # 1) Put your wallpaper / Wallpaper Engine back *behind* the LOCK IN. screen, where you can't see it switch.
        Restore-LockInLook -KeepShellHidden
        Add-LockInStats $secs $script:Blocked
    }
    $script:Locked = $false

    # 2) Give the wallpaper a moment, then fade the LOCK IN. screen, bar and widget out together.
    Invoke-Later 250 {
        foreach ($bk in $script:Backdrops) { $bk.Window.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 0 550)) }
        $bar.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 0 380))
        $script:BarSlide.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-Slide 0 40 380))
        if ($script:HasMusic -and $script:NP -and $script:NP.IsVisible) {
            $script:NP.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 0 380))
        }

        # 3) Everything gone: taskbar and icons come back, home screen fades in.
        Invoke-Later 600 {
            Hide-Backdrops
            $bar.Hide()
            $bar.BeginAnimation([System.Windows.Window]::OpacityProperty, $null); $bar.Opacity = 1
            $script:BarSlide.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
            if ($script:HasMusic) {
                try { Hide-NowPlaying; $script:NP.BeginAnimation([System.Windows.Window]::OpacityProperty, $null); $script:NP.Opacity = 1 } catch { }
            }
            if (-not $DryRun) { Set-ShellHidden $false }

            $H.Status.Text = if ($script:EndFinished) { "Session done. $(Format-Duration $script:EndSecs) locked in, $($script:Blocked) distractions blocked." }
                             else { "Unlocked after $(Format-Duration $script:EndSecs). $($script:Blocked) distractions blocked." }
            Update-HomeStats
            $homeWin.Opacity = 0
            $homeWin.Show(); $homeWin.Activate() | Out-Null
            $homeWin.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 1 300))
            $script:Busy = $false
        }
    }
}
function Show-UnlockPrompt {
    $B.AppsBar.Visibility = 'Collapsed'
    $B.UnlockPanel.Visibility = 'Visible'
    $B.RightPanel.Visibility = 'Collapsed'
    $B.RightDivider.Visibility = 'Collapsed'
    $B.PhraseBox.Text = ''
    $B.Hint.Text = "type: $($script:UnlockPhrase)"
    $bar.Activate() | Out-Null
    $B.PhraseBox.Focus() | Out-Null
}
function Hide-UnlockPrompt {
    $B.UnlockPanel.Visibility = 'Collapsed'
    $B.AppsBar.Visibility = 'Visible'
    $B.RightPanel.Visibility = 'Visible'
    $B.RightDivider.Visibility = 'Visible'
}
function Test-UnlockPhrase {
    if ($B.PhraseBox.Text.Trim().ToLowerInvariant() -eq $script:UnlockPhrase) { Stop-LockIn }
    else { $B.PhraseBox.Text = ''; $B.Hint.Text = "not quite. type: $($script:UnlockPhrase)" }
}

# ------------------------------------------------------------------ updates
# On open: ask GitHub (in the background) for the newest release. If it's newer than this copy and
# not skipped, show the update bar. Nothing updates without a click.
$script:UpdateFile = Join-Path $script:DataDir 'update.json'
$script:Update = $null

function Start-UpdateCheck {
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript({
        param($repo)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $r = Invoke-RestMethod "https://api.github.com/repos/$repo/releases/latest" -TimeoutSec 8 -Headers @{ 'User-Agent' = 'LockIn-updater' }
        $asset = @($r.assets | Where-Object { $_.name -like '*Setup*.exe' })[0]
        if ($asset) {
            # "What's new": the first line of the release notes, without Markdown symbols.
            $note = @(([string]$r.body) -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })[0]
            if ($note) { $note = ($note -replace '\[([^\]]*)\]\([^)]*\)', '$1' -replace '[*_`#>]', '').Trim() }
            [pscustomobject]@{ Tag = $r.tag_name; Url = $asset.browser_download_url; Notes = $note }
        }
    }).AddArgument($script:UpdateRepo)
    $script:UpdateJob = @{ PS = $ps; Handle = $ps.BeginInvoke() }
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(400)
    $t.Add_Tick({ param($s, $e)
        $j = $script:UpdateJob
        if (-not $j.Handle.IsCompleted) { return }
        $s.Stop()
        try { $res = @($j.PS.EndInvoke($j.Handle))[0]; if ($res) { Show-UpdateBar $res } } catch { }   # offline etc.: just no bar
        $j.PS.Dispose()
    })
    $t.Start()
}

function Show-UpdateBar($release) {
    try { $latest = [version]($release.Tag.TrimStart('v')); $mine = [version]$script:AppVersion } catch { return }
    if ($latest -le $mine) { return }
    $skipped = $null
    if (Test-Path $script:UpdateFile) { try { $skipped = (Get-Content $script:UpdateFile -Raw | ConvertFrom-Json).skipped } catch { } }
    if ($skipped -eq $release.Tag) { return }
    $script:Update = $release
    $H.UpdateText.Text = "Lock In $($release.Tag.TrimStart('v')) is out"
    if ($release.Notes) { $H.UpdateNotes.Text = $release.Notes; $H.UpdateNotes.Visibility = 'Visible' }
    $H.UpdateBar.Opacity = 0
    $H.UpdateBar.Visibility = 'Visible'
    $H.UpdateBar.BeginAnimation([System.Windows.UIElement]::OpacityProperty, (New-Fade 1 300))
}

function Hide-UpdateBar { $H.UpdateBar.Visibility = 'Collapsed' }

# Download the new installer, run it, and close (the installer reopens Lock In when it's done).
function Install-Update {
    if (-not $script:Update -or $script:Locked) { return }
    $H.UpdateNow.IsEnabled = $false; $H.UpdateLater.IsEnabled = $false; $H.UpdateSkip.IsEnabled = $false
    $H.UpdateText.Text = 'Downloading update...'
    $script:UpdateSetup = Join-Path $env:TEMP 'LockIn-Setup.exe'
    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add('User-Agent', 'LockIn-updater')
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $wc.Add_DownloadProgressChanged({ param($s, $e) $H.UpdateText.Text = "Downloading update... $($e.ProgressPercentage)%" })
    $wc.Add_DownloadFileCompleted({ param($s, $e)
        if ($e.Error) {
            $H.UpdateText.Text = "Couldn't download the update. Try again later."
            $H.UpdateNow.IsEnabled = $true; $H.UpdateLater.IsEnabled = $true; $H.UpdateSkip.IsEnabled = $true
            return
        }
        $H.UpdateText.Text = 'Installing...'
        Start-Process $script:UpdateSetup -ArgumentList '/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
        $script:AllowBarClose = $true; $bar.Close(); $homeWin.Close(); [System.Windows.Application]::Current.Shutdown()
    })
    $wc.DownloadFileAsync([Uri]$script:Update.Url, $script:UpdateSetup)
}

$H.UpdateNow.Add_Click({ Install-Update })
$H.UpdateLater.Add_Click({ Hide-UpdateBar })
$H.UpdateSkip.Add_Click({
    if ($script:Update) { @{ skipped = $script:Update.Tag } | ConvertTo-Json | Set-Content $script:UpdateFile -Encoding UTF8 }
    Hide-UpdateBar
})

# ------------------------------------------------------------------ wiring
$H.Root.Add_MouseLeftButtonDown({ try { $homeWin.DragMove() } catch { } })
$H.LockBtn.Add_Click({ Start-LockIn })
$H.EditApps.Add_Click({ Show-AppPicker })
$H.CloseBtn.Add_Click({ $script:AllowBarClose = $true; $bar.Close(); $homeWin.Close(); [System.Windows.Application]::Current.Shutdown() })

$B.UnlockBtn.Add_Click({ Show-UnlockPrompt })
# Keep the bar centered whenever its width changes (more apps, unlock box, ...).
$bar.Add_SizeChanged({ $bar.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $bar.ActualWidth) / 2 })
if ($script:HasMusic) {
    $B.MusicBtn.Add_Click({ if ($script:NP -and $script:NP.IsVisible) { Hide-NowPlaying } else { Show-NowPlaying } })
    New-NowPlayingWidget | Out-Null
    $script:NPE.NPClose.Add_Click({ Hide-NowPlaying })
} else { $B.MusicBtn.Visibility = 'Collapsed' }
$B.CancelUnlock.Add_Click({ Hide-UnlockPrompt })
$B.ConfirmUnlock.Add_Click({ Test-UnlockPhrase })
$B.PhraseBox.Add_TextChanged({ $B.Hint.Visibility = if ($B.PhraseBox.Text) { 'Hidden' } else { 'Visible' } })
$B.PhraseBox.Add_KeyDown({ param($s, $e)
    if ($e.Key -eq 'Return') { Test-UnlockPhrase }
    elseif ($e.Key -eq 'Escape') { Hide-UnlockPrompt }
})
# Alt+F4 on the bar does nothing.
$bar.Add_Closing({ param($s, $e) if (-not $script:AllowBarClose) { $e.Cancel = $true } })
$homeWin.Add_Closing({ param($s, $e) if ($script:Locked) { $e.Cancel = $true } })

# ------------------------------------------------------------------ run
$app = New-Object System.Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
try {
    # Opening animation: the home window fades in and drifts up a few pixels.
    $homeWin.Opacity = 0
    $script:HomeSlide = New-Object System.Windows.Media.TranslateTransform 0, 14
    $H.Root.RenderTransform = $script:HomeSlide
    $homeWin.Add_ContentRendered({
        $homeWin.BeginAnimation([System.Windows.Window]::OpacityProperty, (New-Fade 1 320))
        $script:HomeSlide.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, (New-Slide 14 0 420))
    })
    if (-not $AutoLock) { $homeWin.Add_ContentRendered({ Start-UpdateCheck }) }
    if ($AutoLock) { $homeWin.Add_ContentRendered({ Start-LockIn }) }
    elseif ($script:FirstRun) {
        # First time on this PC: pick your apps before anything else.
        $H.Status.Text = 'Welcome! Pick the apps you want to keep while locked in.'
        $homeWin.Add_ContentRendered({ Show-AppPicker })
    }
    $homeWin.Show()
    $app.Run() | Out-Null
}
finally {
    if ($script:Locked -and -not $DryRun) { try { [LockInGuard]::Stop(); Hide-Backdrops; Restore-LockInLook } catch { } }
    $script:Mutex.ReleaseMutex()
}
