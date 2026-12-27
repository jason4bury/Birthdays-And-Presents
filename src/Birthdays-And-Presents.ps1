<#
.SYNOPSIS
    Birthdays and Presents - Birthday countdowns, present ideas and what you gave in past years.

.DESCRIPTION
    PowerShell/WPF tool for birthday countdowns, present ideas and a record of past presents.

    Keeps a list of people with their birthdays (and the year they were born, if you know it).
    The list shows who's next and how many days to go, and the app warns you when a birthday or
    Christmas is close and you've no present yet.
    Each person has a list of present ideas and a record of the presents you gave them (and got
    from them, with a thank-you tick), year by year, with what you spent against a budget.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Birthdays and Presents v<version>\" release folders, their zips and
                                        "Birthdays and Presents.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Birthdays and Presents

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Birthdays and Presents v<version>".
$script:AppName     = 'Birthdays and Presents'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for birthday countdowns, present ideas and a record of past presents'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Birthdays-And-Presents'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Birthdays-And-Presents'   # taskbar ID; the shortcut made by New-BirthdaysAndPresentsShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Birthdays and Presents v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). BAP_DATA_DIR overrides it (for tests). #>
    if ($env:BAP_DATA_DIR) { return $env:BAP_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:PeoplePath   = Join-Path $script:DataDir 'people.json'
$script:BackupsDir   = Join-Path $script:DataDir 'Backups'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look          = 'Light'    # Light, Dark or System
        WarnDays      = '14'       # days before a birthday
        Christmas     = 'True'     # Christmas presents on the list
        ChristmasDays = '30'       # days before Christmas
        Window        = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (BAP_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }   # no Windows look setting to read: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#C8553D'   # Coral
if ($env:BAP_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:BAP_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B97'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('BapDwm' -as [type])) { Add-Type -Namespace '' -Name 'BapDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][BapDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Birthdays-And-Presents.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Birthdays-And-Presents.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "People, presents and settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Birthdays and Presents keeps everyone's birthday in one place, counts down the days and warns you in time to get a present. Each person has a list of present ideas, so a good idea in June isn't forgotten by December, and a record of what you gave them (and what they gave you) year by year, so you never give the same thing twice.
## Adding people
Add person (or Ctrl+N) opens a form:
- The name, and a group (such as Family, Friends or Work; the arrow lists the ones you've used).
- The birthday's day and month and, if you know it, the year they were born, so the app can say how old they'll be. A birthday on 29 February is kept on 28 February in the years that don't have one.
- Presents for says whether you buy them a present for their birthday, at Christmas or both.
- Cards for says whether you send them a card for their birthday, at Christmas, both or none; tick Just a card (no present) for people who only get a card: they're warned about the card only, not a present. The warnings then say when there's no card yet, until you press Card got in their details (it's for their next birthday or Christmas, and starts again the year after).
- Choose picture... puts a photo (or any picture) in their circle, cut to a square from the middle; until you do, and after Clear picture, the circle shows their initials.
- The usual spend is what you'd normally spend on a present for them; presents that cost more are shown in orange.
- Likes and sizes is for anything that helps choose: clothes and shoe sizes, favourite authors or colours, things they've said they'd like.
When the list is empty, the Add a person button in the middle does the same as Add person.
## The list
- Coming up shows the birthdays in the next 60 days, the soonest first. A row gets a warning badge (Birthday soon, Christmas soon, or today) when it's inside the warning time, two weeks to start with; hover over it for the days.
- Everyone shows everybody A to Z, and By month shows the year's birthdays from January to December.
- The Christmas tab lists everyone who gets a Christmas present this year, with what you've got them so far.
- Group shows one group only. Find shows only the people with all the words you type (name, group, likes, notes, ideas and presents); Clear empties it.
Orange means it's inside its warning time (14 days to start with; 30 days for Christmas). The banner at the top lists what's close, and says when there's no present for it yet.

=== Ideas and presents
## Present ideas
- Add idea... keeps an idea for a person: what it is, roughly what it costs, where to get it (a shop or a web link, which Open link opens) and which occasion it's for.
- Got it... turns an idea into a present for the next occasion and takes it off the ideas list.
## Presents
Add present... records a present for a year and an occasion: what it was, what it cost and where it came from. Choose I gave for a present you gave, or They gave me for one you got from them. A present you got has a Thank-you sent tick, and the banner reminds you of any not yet ticked.
The total for this year is shown under the presents, against the usual spend if there is one. Spending... shows every person's total for any year.

=== More
## Export, calendar and backups
- Export... saves the people and their birthdays, or every present, as a spreadsheet (CSV, opens in Excel). It can also save a calendar file (.ics) with everyone's birthdays repeating every year, to add to Outlook, Google Calendar or a phone.
- Backup... saves everything as one zip file, and Restore a backup puts one back (what you had is saved first in the Backups folder, just in case).
## Settings
- How many days before a birthday to warn you.
- Christmas presents on the list (untick it if you don't buy Christmas presents: the Christmas tab and its warnings go) and how early to warn about Christmas.
- The look (Light, Dark or the same as Windows; the look is used from the next start).
Settings stays open after Save, so you can change something else; Close shuts it.
## Where your list is kept
Everything is kept on this PC in %APPDATA%\Birthdays and Presents: people.json, settings.json and the Backups folder. About shows the full path. Nothing is sent anywhere.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region DATA
# ---------------------------------------------------------------------------
#  The list: people.json in the data folder
# ---------------------------------------------------------------------------
$script:UK = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:People = New-Object 'System.Collections.Generic.List[object]'
$script:MonthNames = @('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December')
$script:DefaultGroups = @('Family', 'Friends', 'Work', 'Neighbours')

function Get-Today {
    <# Today (BAP_TODAY sets a made-up today, for tests and screenshots). #>
    if ($env:BAP_TODAY) { $d = [datetime]::MinValue; if ([datetime]::TryParseExact($env:BAP_TODAY, 'yyyy-MM-dd', $script:Inv, 'None', [ref]$d)) { return $d } }
    return (Get-Date).Date
}

function Get-OnDate([int]$Day, [int]$Month, [int]$Year) {
    <# The date in a given year; 29 February falls on 28 February when the year has none. #>
    if ($Month -eq 2 -and $Day -eq 29 -and -not [datetime]::IsLeapYear($Year)) { $Day = 28 }
    return (New-Object datetime $Year, $Month, $Day)
}
function Get-NextOn([int]$Day, [int]$Month) {
    <# The next time a day and month comes round, today included. #>
    $t = Get-Today
    $d = Get-OnDate $Day $Month $t.Year
    if ($d -lt $t) { $d = Get-OnDate $Day $Month ($t.Year + 1) }
    return $d
}
function Format-DayMonth([int]$Day, [int]$Month) { if ($Day -and $Month) { return "$Day $($script:MonthNames[$Month - 1])" }; return '' }

function ConvertTo-Money([string]$Text) {
    <# '£1,234.50', '1234.5', '12' -> 1234.5 (a [double]); '' for empty; $null if it isn't a sum of money. #>
    $t = ("$Text" -replace '[£,\s]', '').Trim()
    if (-not $t) { return '' }
    $v = 0.0
    if ([double]::TryParse($t, [Globalization.NumberStyles]::Number, $script:Inv, [ref]$v) -and $v -ge 0) { return [Math]::Round($v, 2) }
    return $null
}
function Format-Money($Value) {
    if ($null -eq $Value -or "$Value" -eq '') { return '' }
    $v = [double]$Value
    if ($v -eq [Math]::Floor($v)) { return '£' + $v.ToString('N0', $script:UK) }
    return '£' + $v.ToString('N2', $script:UK)
}
function Format-MoneyBox($Value) { if ("$Value" -eq '') { return '' }; return ([double]$Value).ToString('0.00', $script:Inv) }
function Get-Number($Value) { if ($null -eq $Value -or "$Value" -eq '') { return 0.0 }; return [double]$Value }
function Get-Int($Value) { $n = 0; if ([int]::TryParse("$Value", [ref]$n)) { return $n }; return 0 }

function New-List($Items) {
    $l = New-Object System.Collections.ArrayList
    foreach ($x in @($Items)) { if ($null -ne $x) { [void]$l.Add($x) } }
    return , $l
}
function New-Id { return [guid]::NewGuid().ToString('N') }

function ConvertTo-Person($o) {
    <# A person from people.json (or a fresh one), with every field present. #>
    $p = [pscustomobject][ordered]@{
        Id = if ($o.Id) { [string]$o.Id } else { New-Id }
        Name = [string]$o.Name; Group = [string]$o.Group
        Day = Get-Int $o.Day; Month = Get-Int $o.Month; Year = Get-Int $o.Year
        PresentsFor = if ($o.PresentsFor -in 'Both', 'Birthday', 'Christmas') { [string]$o.PresentsFor } elseif ($null -ne $o.Christmas -and -not [bool]$o.Christmas) { 'Birthday' } else { 'Both' }
        CardOnly = [bool]$o.CardOnly
        CardsFor = if ($o.CardsFor -in 'None', 'Birthday', 'Christmas', 'Both') { [string]$o.CardsFor } else { '' }   # older lists: filled in below from Presents for
        CardsGot = $null
        Picture = if ("$($o.Picture)" -match '^[\w.-]+\.png$') { [string]$o.Picture } else { '' }
        Budget = if ("$($o.Budget)" -ne '') { [double]$o.Budget } else { '' }
        Likes = [string]$o.Likes; Notes = [string]$o.Notes
        Added = if ($o.Added) { [string]$o.Added } else { (Get-Today).ToString('yyyy-MM-dd') }
        Ideas = $null; Presents = $null
    }
    if (-not $p.CardsFor) { $p.CardsFor = if ([bool]$o.GetCard -or [bool]$o.CardOnly) { $p.PresentsFor } else { 'None' } }
    $p.CardsGot = New-List @(foreach ($c in @($o.CardsGot)) { if ("$c" -match '^(Birthday|Christmas) \d{4}$') { [string]$c } })
    $p.Ideas = New-List @(foreach ($i in @($o.Ideas)) { if ($i -and $i.What) {
                [pscustomobject][ordered]@{ Id = if ($i.Id) { [string]$i.Id } else { New-Id }; What = [string]$i.What
                    Price = if ("$($i.Price)" -ne '') { [double]$i.Price } else { '' }; Where = [string]$i.Where; For = [string]$i.For
                    Added = if ($i.Added) { [string]$i.Added } else { (Get-Today).ToString('yyyy-MM-dd') } } } })
    $p.Presents = New-List @(foreach ($g in @($o.Presents)) { if ($g -and $g.What) {
                [pscustomobject][ordered]@{ Id = if ($g.Id) { [string]$g.Id } else { New-Id }; Way = if ($g.Way -eq 'Got') { 'Got' } else { 'Gave' }
                    Year = Get-Int $g.Year; Occasion = if ($g.Occasion) { [string]$g.Occasion } else { 'Birthday' }; What = [string]$g.What
                    Price = if ("$($g.Price)" -ne '') { [double]$g.Price } else { '' }; Where = [string]$g.Where; Thanked = [bool]$g.Thanked } } })
    return $p
}

function Read-People {
    $script:People.Clear()
    if (-not (Test-Path -LiteralPath $script:PeoplePath)) { return }
    $raw = Get-Content -LiteralPath $script:PeoplePath -Raw -Encoding UTF8
    if (-not "$raw".Trim()) { return }
    foreach ($o in @($raw | ConvertFrom-Json)) { foreach ($x in @($o)) { if ($x.Name) { $script:People.Add((ConvertTo-Person $x)) } } }
}

function Save-People {
    $json = if ($script:People.Count) { ConvertTo-Json -InputObject $script:People.ToArray() -Depth 6 } else { '[]' }
    $tmp = "$script:PeoplePath.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    if (Test-Path -LiteralPath $script:PeoplePath) { [IO.File]::Replace($tmp, $script:PeoplePath, [NullString]::Value) } else { [IO.File]::Move($tmp, $script:PeoplePath) }
}

function Test-ChristmasOn { return ($script:Settings.Christmas -ne 'False') }
function Test-ChristmasPresent($Person) { return ($Person.PresentsFor -ne 'Birthday') }   # they get a present at Christmas
function Test-BirthdayPresent($Person) { return ($Person.PresentsFor -ne 'Christmas') -or -not (Test-ChristmasOn) }   # they get a present on their birthday
function Get-SettingDays([string]$Name, [int]$Default) { $v = "$($script:Settings[$Name])"; if ($v -match '^\d{1,3}$') { return [int]$v }; return $Default }

function Get-PersonEvent($Person, [switch]$NoChristmas) {
    <# The next birthday and Christmas for a person, soonest first.
       Occasion is what a present is filed under; Year is the year it falls in. #>
    $list = New-Object System.Collections.ArrayList
    if ($Person.Day -and $Person.Month) {
        $d = Get-NextOn $Person.Day $Person.Month
        $n = if ($Person.Year) { $d.Year - $Person.Year } else { 0 }
        [void]$list.Add([pscustomobject]@{ Person = $Person; When = $d; Kind = 'Birthday'; Occasion = 'Birthday'; Label = 'Birthday'; Count = $n })
    }
    if (-not $NoChristmas -and (Test-ChristmasOn) -and ((Test-ChristmasPresent $Person) -or (Test-CardFor $Person 'Christmas'))) {
        [void]$list.Add([pscustomobject]@{ Person = $Person; When = (Get-NextOn 25 12); Kind = 'Christmas'; Occasion = 'Christmas'; Label = 'Christmas'; Count = 0 })
    }
    return @($list | Sort-Object When)
}

function Get-EventTitle($Ev, [switch]$WithName) {
    <# 'Birthday (turns 41)', 'Christmas'; with -WithName: "Sam's birthday". #>
    $who = if ($WithName) { "$($Ev.Person.Name)'s " } else { '' }
    switch ($Ev.Kind) {
        'Birthday' { $t = "$($who)$(if ($WithName) { 'birthday' } else { 'Birthday' })"; if ($Ev.Count -gt 0) { $t += " (turns $($Ev.Count))" }; return $t }
        default { return 'Christmas' }
    }
}

function Get-WarnDays($Ev) { if ($Ev.Kind -eq 'Christmas') { return (Get-SettingDays 'ChristmasDays' 30) }; return (Get-SettingDays 'WarnDays' 14) }

function Get-DueInfo($Ev) {
    <# How soon an event is, as words and a tone: Accent (today), Warn (inside its warning time) or Soft. #>
    $days = [int]($Ev.When.Date - (Get-Today)).TotalDays
    $warn = Get-WarnDays $Ev
    if ($days -eq 0) { return @{ Text = 'Today'; Tone = 'Accent'; Days = 0; Due = $true } }
    $text = if ($days -eq 1) { 'Tomorrow' } elseif ($days -le 99) { "In $days days" } else { "In about $([Math]::Round($days / 30.4)) months" }
    return @{ Text = $text; Tone = $(if ($days -le $warn) { 'Warn' } else { 'Soft' }); Days = $days; Due = ($days -le $warn) }
}

function Get-PresentFor($Person, [string]$Occasion, [int]$Year) {
    return @($Person.Presents | Where-Object { $_.Way -eq 'Gave' -and $_.Occasion -eq $Occasion -and $_.Year -eq $Year })
}
function Test-NeedsPresent($Ev) {
    <# A card-only person never needs one; anyone else does until a present is down for that occasion and year. #>
    if ($Ev.Person.CardOnly) { return $false }
    if ($Ev.Kind -eq 'Birthday' -and -not (Test-BirthdayPresent $Ev.Person)) { return $false }
    if ($Ev.Kind -eq 'Christmas' -and -not (Test-ChristmasPresent $Ev.Person)) { return $false }
    return -not @(Get-PresentFor $Ev.Person $Ev.Occasion $Ev.When.Year).Count
}

function Test-WantsCard($Person) { return ($Person.CardsFor -ne 'None' -or $Person.CardOnly) }
function Test-CardFor($Person, [string]$Kind) {
    <# Whether you get them a card for this occasion (Just a card with no choice made follows Presents for). #>
    $for = if ($Person.CardsFor -eq 'None' -and $Person.CardOnly) { $Person.PresentsFor } else { $Person.CardsFor }
    return ($for -eq 'Both' -or $for -eq $Kind)
}
function Get-CardKey($Ev) { return "$($Ev.Occasion) $($Ev.When.Year)" }
function Test-CardGot($Ev) { return ($Ev.Person.CardsGot -contains (Get-CardKey $Ev)) }
function Test-NeedsCard($Ev) {
    <# Someone you get a card for needs one until Card got is pressed for that occasion and year. #>
    return ((Test-CardFor $Ev.Person $Ev.Kind) -and -not (Test-CardGot $Ev))
}
function Get-StillToGet($Ev) {
    <# 'present', 'card', 'present or card' or '' : what's still to get for an occasion. #>
    $p = Test-NeedsPresent $Ev; $c = Test-NeedsCard $Ev
    if ($p -and $c) { return 'present or card' } elseif ($p) { return 'present' } elseif ($c) { return 'card' } else { return '' }
}

function Get-YearSpend($Person, [int]$Year) {
    $t = 0.0; foreach ($g in $Person.Presents) { if ($g.Way -eq 'Gave' -and $g.Year -eq $Year) { $t += Get-Number $g.Price } }
    return $t
}

function Get-Initials([string]$Name) {
    $w = @("$Name" -split '\s+' | Where-Object { $_ -match '\w' })
    if (-not $w.Count) { return '?' }
    $s = $w[0].Substring(0, 1)
    if ($w.Count -gt 1) { $s += $w[-1].Substring(0, 1) }
    return $s.ToUpperInvariant()
}

# Pictures: each person's picture is a small square PNG in the Pictures folder; no picture shows their initials.
$script:PicturesDir = Join-Path $script:DataDir 'Pictures'
$script:PictureCache = @{}
function Get-PicturePath([string]$Name) { if ($Name) { return (Join-Path $script:PicturesDir $Name) } else { return $null } }
function Get-PictureBrush([string]$Name) {
    <# The person's picture as a round-ready brush, or $null (initials show instead). #>
    $path = Get-PicturePath $Name
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
    if ($script:PictureCache.ContainsKey($Name)) { return $script:PictureCache[$Name] }
    try {
        $ms = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
        $bi = New-Object Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.StreamSource = $ms; $bi.EndInit(); $bi.Freeze()
        $b = [Windows.Media.ImageBrush]::new($bi)   # ::new, not New-Object: a list binding can't use a wrapped brush
        $b.Stretch = 'UniformToFill'; $b.Freeze()
        $script:PictureCache[$Name] = $b
        return $b
    } catch { Write-AppLog "Picture $Name can't be read: $($_.Exception.Message)"; return $null }
}
function New-PictureFile([string]$Source) {
    <# Turns any picture (JPG, PNG, BMP, GIF, TIFF) into a 200px square PNG in the Pictures folder: the middle of it, the right way up. Returns the new file's name. #>
    $ms = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($Source))
    $frame = [Windows.Media.Imaging.BitmapFrame]::Create($ms, [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    [Windows.Media.Imaging.BitmapSource]$img = $frame
    $turn = 0
    try { switch ([int]$frame.Metadata.GetQuery('/app1/ifd/{ushort=274}')) { 3 { $turn = 180 } 6 { $turn = 90 } 8 { $turn = 270 } } } catch { $turn = 0 }   # no camera turn noted (PNG, BMP and so on)
    if ($turn) { $img = New-Object Windows.Media.Imaging.TransformedBitmap $img, (New-Object Windows.Media.RotateTransform $turn) }
    $side = [Math]::Min($img.PixelWidth, $img.PixelHeight)
    if ($side -lt 1) { throw 'The picture is empty.' }
    $img = New-Object Windows.Media.Imaging.CroppedBitmap $img, (New-Object Windows.Int32Rect ([int][Math]::Floor(($img.PixelWidth - $side) / 2)), ([int][Math]::Floor(($img.PixelHeight - $side) / 2)), $side, $side)
    if ($side -gt 200) { $k = 200.0 / $side; $img = New-Object Windows.Media.Imaging.TransformedBitmap $img, (New-Object Windows.Media.ScaleTransform $k, $k) }
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($img))
    if (-not (Test-Path -LiteralPath $script:PicturesDir)) { New-Item -ItemType Directory -Path $script:PicturesDir -Force | Out-Null }
    $name = "$(New-Id).png"
    $fs = [IO.File]::Create((Get-PicturePath $name))
    try { $enc.Save($fs) } finally { $fs.Dispose() }
    return $name
}
function Remove-PictureFile([string]$Name) {
    $path = Get-PicturePath $Name
    if ($path -and (Test-Path -LiteralPath $path)) { try { Remove-Item -LiteralPath $path -Force } catch { Write-AppLog "Couldn't remove picture $($Name): $($_.Exception.Message)" } }
    if ($Name) { $script:PictureCache.Remove($Name) }
}
function Get-PictureToOpen($Owner) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Choose a picture'; $dlg.Filter = 'Pictures|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff|All files|*.*'
    if ($dlg.ShowDialog($Owner)) { return $dlg.FileName } else { return $null }
}

function Get-KnownGroup {
    $a = @($script:DefaultGroups) + @($script:People | ForEach-Object { $_.Group } | Where-Object { $_ -and "$_".Trim() } | ForEach-Object { "$_".Trim() })
    return @($a | Sort-Object -Unique)
}

function Get-OccasionList($Person) {
    <# What a present or idea can be for: Birthday, Christmas, the person's own dates and Other. #>
    $o = New-Object System.Collections.ArrayList
    [void]$o.Add('Birthday'); [void]$o.Add('Christmas')
    foreach ($g in $Person.Presents) { if ($g.Occasion -and $o -notcontains $g.Occasion) { [void]$o.Add($g.Occasion) } }
    if ($o -notcontains 'Other') { [void]$o.Add('Other') }
    return , $o
}

function Test-Link([string]$Text) { return ("$Text".Trim() -match '^(https?://|www\.)\S+$') }
function Open-Link([string]$Text) {
    $u = "$Text".Trim(); if ($u -notmatch '^[a-z]+://') { $u = "https://$u" }
    try { Start-Process $u } catch { Set-Status "Couldn't open $u" 'Bad' }
}

function New-MenuResource([Windows.FrameworkElement]$Anchor) {
    <# A pop-up isn't inside the window, so it gets the window's styles this way. #>
    $rd = New-Object Windows.ResourceDictionary
    $win = [Windows.Window]::GetWindow($Anchor)
    if ($win) { $rd.MergedDictionaries.Add($win.Resources) }
    return $rd
}

function Show-ValueMenu {
    <# A drop-down of earlier values under a small arrow button; picking one fills the box. #>
    param([Windows.Controls.Button]$Button, [Windows.Controls.TextBox]$Box, [string[]]$Values, [string]$Empty)
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    if (-not $Values.Count) { $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Empty; $mi.IsEnabled = $false; [void]$menu.Items.Add($mi) }
    foreach ($v in $Values) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $v; $mi.Tag = $Box
        $mi.Add_Click({ $this.Tag.Text = [string]$this.Header; $this.Tag.Focus() | Out-Null; $this.Tag.CaretIndex = $this.Tag.Text.Length })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Box; $menu.Placement = 'Bottom'; $menu.MinWidth = $Box.ActualWidth
    $menu.IsOpen = $true
}

function Set-DayMonthBox($DayBox, $MonthBox, [int]$Day, [int]$Month) {
    <# Fills a day drop-down (1-31) and a month drop-down, with the given day and month picked. #>
    $DayBox.Items.Clear(); $MonthBox.Items.Clear()
    [void]$DayBox.Items.Add('Day'); for ($n = 1; $n -le 31; $n++) { [void]$DayBox.Items.Add("$n") }
    [void]$MonthBox.Items.Add('Month'); foreach ($m in $script:MonthNames) { [void]$MonthBox.Items.Add($m) }
    $DayBox.SelectedIndex = [Math]::Max(0, [Math]::Min(31, $Day)); $MonthBox.SelectedIndex = [Math]::Max(0, [Math]::Min(12, $Month))
}
function Test-DayMonth([int]$Day, [int]$Month) {
    <# '' when the day fits the month (29 February counts), or what's wrong. #>
    if (-not $Day -and -not $Month) { return '' }
    if (-not $Day -or -not $Month) { return 'Pick both the day and the month (or neither).' }
    $max = [datetime]::DaysInMonth(2024, $Month)
    if ($Day -gt $max) { return "$($script:MonthNames[$Month - 1]) has only $max days." }
    return ''
}
function Test-YearText([string]$Text, [int]$Day, [int]$Month) {
    <# A year: '' (unknown) or 1900 to this year; returns @{ Ok; Year; Message }. #>
    $t = "$Text".Trim()
    if (-not $t) { return @{ Ok = $true; Year = 0 } }
    $y = Get-Int $t
    $now = (Get-Today).Year
    if ($t -notmatch '^\d{4}$' -or $y -lt 1900 -or $y -gt $now) { return @{ Ok = $false; Message = "The year: four figures, such as 1986, up to $now (or leave it empty)." } }
    if ($Day -eq 29 -and $Month -eq 2 -and -not [datetime]::IsLeapYear($y)) { return @{ Ok = $false; Message = "$y had no 29 February." } }
    return @{ Ok = $true; Year = $y }
}
#endregion DATA

#region FORMS
# ---------------------------------------------------------------------------
#  Add or change a person, a date, an idea or a present; Settings; Spending
# ---------------------------------------------------------------------------
$script:PersonXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,14,22,16">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <DockPanel Margin="0,2,0,0">
          <Grid DockPanel.Dock="Left" Width="60" Height="60" Margin="0,0,14,0">
            <Ellipse Fill="{Band}"/>
            <TextBlock x:Name="EdInitials" FontSize="20" FontWeight="SemiBold" Foreground="{Accent}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            <Ellipse x:Name="EdPicture"/>
          </Grid>
          <StackPanel VerticalAlignment="Center">
            <WrapPanel>
              <Button x:Name="BtnPicture" Content="Choose picture..." Style="{StaticResource Small}" Margin="0,0,6,0" ToolTip="A photo or any picture: the middle of it is used, in a circle"/>
              <Button x:Name="BtnNoPicture" Content="Clear picture" Style="{StaticResource Small}" Margin="0" ToolTip="Take the picture off and show their initials"/>
            </WrapPanel>
          </StackPanel>
        </DockPanel>
        <TextBlock Text="Name" Style="{StaticResource Label}"/>
        <TextBox x:Name="EdName" Style="{StaticResource ClearBox}" ToolTip="Such as Mum, or Sam Smith"/>
        <TextBlock Text="Group" Style="{StaticResource Label}"/>
        <DockPanel>
          <Button x:Name="BtnGroup" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Groups you've used"/>
          <TextBox x:Name="EdGroup" Style="{StaticResource ClearBox}" ToolTip="Such as Family, Friends or Work (or leave it empty)"/>
        </DockPanel>
        <TextBlock Text="Birthday" Style="{StaticResource Label}"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="80"/><ColumnDefinition Width="8"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <ComboBox x:Name="EdDay" Margin="0"/>
          <ComboBox x:Name="EdMonth" Grid.Column="2" Margin="0"/>
        </Grid>
        <TextBlock Text="Year born (if you know it, for their age)" Style="{StaticResource Label}"/>
        <TextBox x:Name="EdYear" Style="{StaticResource ClearBox}" ToolTip="Such as 1986 (or leave it empty)"/>
        <StackPanel x:Name="EdForRow">
          <TextBlock Text="Presents for" Style="{StaticResource Label}"/>
          <StackPanel Orientation="Horizontal">
            <RadioButton x:Name="EdForBoth" Content="Both" GroupName="For" Margin="0,2,20,0"/>
            <RadioButton x:Name="EdForBirthday" Content="Birthday" GroupName="For" Margin="0,2,20,0"/>
            <RadioButton x:Name="EdForChristmas" Content="Christmas" GroupName="For" Margin="0,2,0,0"/>
          </StackPanel>
        </StackPanel>
        <TextBlock Text="Cards for" Style="{StaticResource Label}"/>
        <StackPanel Orientation="Horizontal" ToolTip="Warns you until you press Card got for that birthday or Christmas">
          <RadioButton x:Name="EdCardBoth" Content="Both" GroupName="Card" Margin="0,2,16,0"/>
          <RadioButton x:Name="EdCardBirthday" Content="Birthday" GroupName="Card" Margin="0,2,16,0"/>
          <RadioButton x:Name="EdCardChristmas" Content="Christmas" GroupName="Card" Margin="0,2,16,0"/>
          <RadioButton x:Name="EdCardNone" Content="None" GroupName="Card" Margin="0,2,0,0"/>
        </StackPanel>
        <CheckBox x:Name="EdCardOnly" Content="Just a card (no present)" Margin="0,8,0,0" ToolTip="Warns about the card only, not a present"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Usual spend on a present" Style="{StaticResource Label}"/>
        <TextBox x:Name="EdBudget" Style="{StaticResource ClearBox}" ToolTip="Such as 30 (or leave it empty)"/>
        <TextBlock Text="Likes, sizes and wishes" Style="{StaticResource Label}"/>
        <TextBox x:Name="EdLikes" Style="{StaticResource ClearBox}" Height="96" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6,30,6" VerticalScrollBarVisibility="Auto"
                 ToolTip="Clothes and shoe sizes, favourite things, things they've said they'd like"/>
        <TextBlock Text="Notes" Style="{StaticResource Label}"/>
        <TextBox x:Name="EdNotes" Style="{StaticResource ClearBox}" Height="96" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6,30,6" VerticalScrollBarVisibility="Auto"/>
      </StackPanel>
    </Grid>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="EdMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-EditPerson {
    <# The form for a new person ($Person = $null) or an existing one. Returns the person saved, or $null. #>
    param($Person)
    $w = New-XamlWindow $script:PersonXaml $script:Window
    $w.Title = if ($Person) { "Change: $($Person.Name)" } else { 'Add a person' }
    $f = @{}
    foreach ($n in 'EdName', 'BtnGroup', 'EdGroup', 'EdDay', 'EdMonth', 'EdYear', 'EdForRow', 'EdForBoth', 'EdForBirthday', 'EdForChristmas', 'EdCardOnly', 'EdCardNone', 'EdCardBoth', 'EdCardBirthday', 'EdCardChristmas', 'EdBudget', 'EdLikes', 'EdNotes', 'EdMessage', 'BtnSave', 'BtnCancel', 'EdInitials', 'EdPicture', 'BtnPicture', 'BtnNoPicture') { $f[$n] = $w.FindName($n) }
    $src = if ($Person) { $Person } else { ConvertTo-Person ([pscustomobject]@{ Name = '' }) }
    $f.EdName.Text = $src.Name; $f.EdGroup.Text = $src.Group
    Set-DayMonthBox $f.EdDay $f.EdMonth $src.Day $src.Month
    $f.EdYear.Text = if ($src.Year) { "$($src.Year)" } else { '' }
    switch ($src.PresentsFor) { 'Birthday' { $f.EdForBirthday.IsChecked = $true } 'Christmas' { $f.EdForChristmas.IsChecked = $true } default { $f.EdForBoth.IsChecked = $true } }
    $f.EdCardOnly.IsChecked = $src.CardOnly
    $cf = if ($src.CardsFor -eq 'None' -and $src.CardOnly) { $src.PresentsFor } else { $src.CardsFor }
    $f["EdCard$cf"].IsChecked = $true
    if (-not (Test-ChristmasOn)) { $f.EdCardBoth.Visibility = 'Collapsed'; $f.EdCardChristmas.Visibility = 'Collapsed'; if ($cf -ne 'None') { $f.EdCardBirthday.IsChecked = $true } }
    $cardOnly = {
        # Just a card means some card: None isn't a choice then.
        if ($f.EdCardOnly.IsChecked) { if ($f.EdCardNone.IsChecked) { if (-not (Test-ChristmasOn) -or $f.EdForBirthday.IsChecked) { $f.EdCardBirthday.IsChecked = $true } elseif ($f.EdForChristmas.IsChecked) { $f.EdCardChristmas.IsChecked = $true } else { $f.EdCardBoth.IsChecked = $true } }; $f.EdCardNone.IsEnabled = $false }
        else { $f.EdCardNone.IsEnabled = $true }
    }
    & $cardOnly
    $f.EdCardOnly.Add_Click({ & $cardOnly })
    $f.EdForRow.Visibility = if (Test-ChristmasOn) { 'Visible' } else { 'Collapsed' }
    $f.EdBudget.Text = Format-MoneyBox $src.Budget
    $f.EdLikes.Text = $src.Likes; $f.EdNotes.Text = $src.Notes
    $f.BtnGroup.Add_Click({ Show-ValueMenu $f.BtnGroup $f.EdGroup (Get-KnownGroup) 'No groups yet' })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $state = @{ Saved = $null; Picture = $src.Picture; New = @() }
    $showPic = {
        $f.EdInitials.Text = Get-Initials $f.EdName.Text
        $f.EdPicture.Fill = Get-PictureBrush $state.Picture
        $f.BtnNoPicture.Visibility = if ($state.Picture) { 'Visible' } else { 'Collapsed' }
    }
    & $showPic
    $f.EdName.Add_TextChanged({ $f.EdInitials.Text = Get-Initials $f.EdName.Text })
    $f.BtnPicture.Add_Click({
            $file = Get-PictureToOpen $w
            if (-not $file) { return }
            try { $n = New-PictureFile $file }
            catch { $f.EdMessage.Text = "That picture can't be opened: $($_.Exception.Message)"; return }
            $state.New += $n; $state.Picture = $n; $f.EdMessage.Text = ''
            & $showPic
        })
    $f.BtnNoPicture.Add_Click({ $state.Picture = ''; & $showPic })
    $w.Add_Closed({
            # Pictures chosen but not kept are tidied away.
            foreach ($n in $state.New) { if (-not $state.Saved -or $n -ne $state.Saved.Picture) { Remove-PictureFile $n } }
        })
    $f.BtnSave.Add_Click({
            $name = $f.EdName.Text.Trim()
            if (-not $name) { $f.EdMessage.Text = 'Type their name.'; $f.EdName.Focus() | Out-Null; return }
            $day = $f.EdDay.SelectedIndex; $month = $f.EdMonth.SelectedIndex
            $bad = Test-DayMonth $day $month
            if ($bad) { $f.EdMessage.Text = $bad; $f.EdDay.Focus() | Out-Null; return }
            $yr = Test-YearText $f.EdYear.Text $day $month
            if (-not $yr.Ok) { $f.EdMessage.Text = $yr.Message; $f.EdYear.Focus() | Out-Null; return }
            if ($yr.Year -and -not $day) { $f.EdMessage.Text = 'Pick the birthday too, or leave the year empty.'; $f.EdDay.Focus() | Out-Null; return }
            $budget = ConvertTo-Money $f.EdBudget.Text
            if ($null -eq $budget) { $f.EdMessage.Text = 'The usual spend can''t be read: type it like 30, or leave it empty.'; $f.EdBudget.Focus() | Out-Null; return }
            $twin = @($script:People | Where-Object { $_ -ne $Person -and $_.Name -eq $name })
            if ($twin.Count -and -not (Show-AppMessage "There's already someone called $name on the list. Add another?" 'Add a person' 'Add another' 'Go back' $w)) { return }
            $t = if ($Person) { $Person } else { $src }
            if ($t.Picture -and $t.Picture -ne $state.Picture) { Remove-PictureFile $t.Picture }
            $t.Picture = $state.Picture
            $t.Name = $name; $t.Group = $f.EdGroup.Text.Trim(); $t.Day = $day; $t.Month = $month; $t.Year = $yr.Year
            $t.PresentsFor = if ($f.EdForBirthday.IsChecked) { 'Birthday' } elseif ($f.EdForChristmas.IsChecked) { 'Christmas' } else { 'Both' }; $t.CardOnly = [bool]$f.EdCardOnly.IsChecked
            $was = $t.CardsFor
            $t.CardsFor = @('None', 'Both', 'Birthday', 'Christmas' | Where-Object { $f["EdCard$_"].IsChecked })[0]; if (-not $t.CardsFor) { $t.CardsFor = 'None' }
            if (-not (Test-ChristmasOn) -and $t.CardsFor -eq 'Birthday' -and $was -in 'Both', 'Christmas') { $t.CardsFor = $was }   # keep their Christmas card for when it's back on
            $t.Budget = $budget; $t.Likes = $f.EdLikes.Text.Trim(); $t.Notes = $f.EdNotes.Text.Trim()
            $state.Saved = $t
            $w.Close()
        })
    $w.Add_ContentRendered({ $f.EdName.Focus() | Out-Null })
    [void]$w.ShowDialog()
    return $state.Saved
}

$script:IdeaXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="500" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,12,22,16">
    <TextBlock Text="The idea" Style="{StaticResource Label}"/>
    <TextBox x:Name="IdWhat" Style="{StaticResource ClearBox}" ToolTip="Such as the new book by their favourite author"/>
    <TextBlock Text="Roughly what it costs" Style="{StaticResource Label}"/>
    <TextBox x:Name="IdPrice" Style="{StaticResource ClearBox}" ToolTip="Such as 20 (or leave it empty)"/>
    <TextBlock Text="Where to get it (a shop or a web link)" Style="{StaticResource Label}"/>
    <TextBox x:Name="IdWhere" Style="{StaticResource ClearBox}"/>
    <TextBlock Text="For" Style="{StaticResource Label}"/>
    <ComboBox x:Name="IdFor" Margin="0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="IdMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-EditIdea {
    <# Add a present idea ($Idea = $null) or change one. Returns $true when saved. #>
    param($Person, $Idea)
    $w = New-XamlWindow $script:IdeaXaml $script:Window
    $w.Title = if ($Idea) { 'Change the idea' } else { "An idea for $($Person.Name)" }
    $f = @{}
    foreach ($n in 'IdWhat', 'IdPrice', 'IdWhere', 'IdFor', 'IdMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    [void]$f.IdFor.Items.Add('Any time')
    foreach ($o in (Get-OccasionList $Person)) { if ($o -ne 'Other') { [void]$f.IdFor.Items.Add($o) } }
    $f.IdFor.SelectedIndex = 0
    if ($Idea) {
        $f.IdWhat.Text = $Idea.What; $f.IdPrice.Text = Format-MoneyBox $Idea.Price; $f.IdWhere.Text = $Idea.Where
        if ($Idea.For -and $f.IdFor.Items.Contains($Idea.For)) { $f.IdFor.SelectedItem = $Idea.For }
    }
    $f.BtnCancel.Add_Click({ $w.Close() })
    $state = @{ Saved = $false }
    $f.BtnSave.Add_Click({
            $what = $f.IdWhat.Text.Trim()
            if (-not $what) { $f.IdMessage.Text = 'What''s the idea?'; $f.IdWhat.Focus() | Out-Null; return }
            $price = ConvertTo-Money $f.IdPrice.Text
            if ($null -eq $price) { $f.IdMessage.Text = 'The price can''t be read: type it like 20, or leave it empty.'; $f.IdPrice.Focus() | Out-Null; return }
            $i = $Idea
            if (-not $i) { $i = [pscustomobject][ordered]@{ Id = New-Id; What = ''; Price = ''; Where = ''; For = ''; Added = (Get-Today).ToString('yyyy-MM-dd') }; [void]$Person.Ideas.Add($i) }
            $i.What = $what; $i.Price = $price; $i.Where = $f.IdWhere.Text.Trim()
            $i.For = if ($f.IdFor.SelectedIndex -gt 0) { [string]$f.IdFor.SelectedItem } else { '' }
            $state.Saved = $true
            $w.Close()
        })
    $w.Add_ContentRendered({ $f.IdWhat.Focus() | Out-Null })
    [void]$w.ShowDialog()
    return $state.Saved
}

$script:PresentXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="520" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,12,22,16">
    <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
      <RadioButton x:Name="PrGave" Content="I gave" GroupName="Way" Margin="0,4,26,0"/>
      <RadioButton x:Name="PrGot" GroupName="Way" Margin="0,4,0,0"/>
    </StackPanel>
    <Grid Margin="0,4,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="110"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Occasion" Style="{StaticResource Label}"/>
        <ComboBox x:Name="PrOccasion" Margin="0"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Year" Style="{StaticResource Label}"/>
        <TextBox x:Name="PrYear" Height="32"/>
      </StackPanel>
    </Grid>
    <TextBlock Text="The present" Style="{StaticResource Label}"/>
    <TextBox x:Name="PrWhat" Style="{StaticResource ClearBox}"/>
    <StackPanel x:Name="PrPriceRow">
      <TextBlock Text="What it cost" Style="{StaticResource Label}"/>
      <TextBox x:Name="PrPrice" Style="{StaticResource ClearBox}" ToolTip="Such as 24.99 (or leave it empty)"/>
    </StackPanel>
    <TextBlock Text="Where it came from" Style="{StaticResource Label}"/>
    <TextBox x:Name="PrWhere" Style="{StaticResource ClearBox}"/>
    <CheckBox x:Name="PrThanked" Content="Thank-you sent" Margin="0,14,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="PrMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-EditPresent {
    <# Add a present ($Present = $null; $Start fills it in, such as from an idea) or change one. Returns $true when saved. #>
    param($Person, $Present, [hashtable]$Start)
    $w = New-XamlWindow $script:PresentXaml $script:Window
    $w.Title = if ($Present) { 'Change the present' } else { "A present: $($Person.Name)" }
    $f = @{}
    foreach ($n in 'PrGave', 'PrGot', 'PrOccasion', 'PrYear', 'PrWhat', 'PrPriceRow', 'PrPrice', 'PrWhere', 'PrThanked', 'PrMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    $f.PrGot.Content = "$($Person.Name) gave me"
    foreach ($o in (Get-OccasionList $Person)) { [void]$f.PrOccasion.Items.Add($o) }
    $src = if ($Present) { @{ Way = $Present.Way; Occasion = $Present.Occasion; Year = $Present.Year; What = $Present.What; Price = $Present.Price; Where = $Present.Where; Thanked = $Present.Thanked } }
           elseif ($Start) { $Start } else { @{} }
    if (-not $src.Occasion -or -not $src.Year) {
        # The next occasion that has no present yet (or simply the next one).
        $ev = @(Get-PersonEvent $Person)
        $pick = @($ev | Where-Object { Test-NeedsPresent $_ })[0]; if (-not $pick) { $pick = $ev[0] }
        if (-not $src.Occasion) { $src.Occasion = if ($pick) { $pick.Occasion } else { 'Birthday' } }
        if (-not $src.Year) { $src.Year = if ($pick -and $pick.Occasion -eq $src.Occasion) { $pick.When.Year } else { (Get-Today).Year } }
    }
    if (-not $f.PrOccasion.Items.Contains($src.Occasion)) { [void]$f.PrOccasion.Items.Insert($f.PrOccasion.Items.Count - 1, $src.Occasion) }
    $f.PrOccasion.SelectedItem = $src.Occasion
    $f.PrYear.Text = "$($src.Year)"
    $f.PrWhat.Text = "$($src.What)"; $f.PrPrice.Text = Format-MoneyBox $src.Price; $f.PrWhere.Text = "$($src.Where)"
    $f.PrThanked.IsChecked = [bool]$src.Thanked
    if ($src.Way -eq 'Got') { $f.PrGot.IsChecked = $true } else { $f.PrGave.IsChecked = $true }
    $showWay = {
        $got = [bool]$f.PrGot.IsChecked
        $f.PrThanked.Visibility = if ($got) { 'Visible' } else { 'Collapsed' }
        $f.PrPriceRow.Visibility = if ($got) { 'Collapsed' } else { 'Visible' }
    }
    & $showWay
    $f.PrGave.Add_Checked({ & $showWay }); $f.PrGot.Add_Checked({ & $showWay })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $state = @{ Saved = $false }
    $f.BtnSave.Add_Click({
            $what = $f.PrWhat.Text.Trim()
            if (-not $what) { $f.PrMessage.Text = 'What was the present?'; $f.PrWhat.Focus() | Out-Null; return }
            $yt = $f.PrYear.Text.Trim()
            if ($yt -notmatch '^\d{4}$' -or [int]$yt -lt 1900 -or [int]$yt -gt (Get-Today).Year + 1) { $f.PrMessage.Text = 'The year: four figures, such as 2026.'; $f.PrYear.Focus() | Out-Null; return }
            $got = [bool]$f.PrGot.IsChecked
            $price = if ($got) { '' } else { ConvertTo-Money $f.PrPrice.Text }
            if ($null -eq $price) { $f.PrMessage.Text = 'The price can''t be read: type it like 24.99, or leave it empty.'; $f.PrPrice.Focus() | Out-Null; return }
            $g = $Present
            if (-not $g) { $g = [pscustomobject][ordered]@{ Id = New-Id; Way = 'Gave'; Year = 0; Occasion = ''; What = ''; Price = ''; Where = ''; Thanked = $false }; [void]$Person.Presents.Add($g) }
            $g.Way = if ($got) { 'Got' } else { 'Gave' }
            $g.Occasion = [string]$f.PrOccasion.SelectedItem; $g.Year = [int]$yt; $g.What = $what; $g.Price = $price; $g.Where = $f.PrWhere.Text.Trim()
            $g.Thanked = $got -and [bool]$f.PrThanked.IsChecked
            $state.Saved = $true
            $w.Close()
        })
    $w.Add_ContentRendered({ $f.PrWhat.Focus() | Out-Null; $f.PrWhat.SelectAll() })
    [void]$w.ShowDialog()
    return $state.Saved
}

$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="540" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Warnings" Style="{StaticResource Section}"/>
    <DockPanel Margin="0,4,0,0">
      <TextBox x:Name="StWarn" DockPanel.Dock="Right" Width="70" Height="32"/>
      <TextBlock Text="Days before a birthday" VerticalAlignment="Center"/>
    </DockPanel>
    <TextBlock Text="Christmas" Style="{StaticResource Section}"/>
    <CheckBox x:Name="StChristmas" Content="Christmas presents on the list" Margin="0,4,0,0"/>
    <DockPanel x:Name="StXmasRow" Margin="0,10,0,0">
      <TextBox x:Name="StXmas" DockPanel.Dock="Right" Width="70" Height="32"/>
      <TextBlock Text="Days before Christmas" VerticalAlignment="Center"/>
    </DockPanel>
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts." Foreground="{Soft}" FontSize="12" Margin="0,10,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    <# Settings: stays open after Save (house rule); Close shuts it. #>
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StWarn', 'StChristmas', 'StXmasRow', 'StXmas', 'StLight', 'StDark', 'StSystem', 'StMessage', 'BtnSave', 'BtnClose') { $f[$n] = $w.FindName($n) }
    $f.StWarn.Text = $script:Settings.WarnDays; $f.StXmas.Text = $script:Settings.ChristmasDays
    $f.StChristmas.IsChecked = Test-ChristmasOn
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'System' { $f.StSystem.IsChecked = $true } default { $f.StLight.IsChecked = $true } }
    $showXmas = { $f.StXmasRow.IsEnabled = [bool]$f.StChristmas.IsChecked }
    & $showXmas
    $f.StChristmas.Add_Click({ & $showXmas })
    $clear = { $f.StMessage.Text = '' }
    foreach ($b in $f.StWarn, $f.StXmas) { $b.Add_TextChanged($clear) }
    foreach ($b in $f.StChristmas, $f.StLight, $f.StDark, $f.StSystem) { $b.Add_Click($clear) }
    $f.BtnClose.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            foreach ($b in $f.StWarn, $f.StXmas) {
                if ($b.Text.Trim() -notmatch '^\d{1,3}$') { $f.StMessage.Foreground = Get-Brush 'Bad'; $f.StMessage.Text = 'Warnings: a number of days, such as 14.'; $b.Focus() | Out-Null; return }
            }
            $script:Settings.WarnDays = $f.StWarn.Text.Trim(); $script:Settings.ChristmasDays = $f.StXmas.Text.Trim()
            $script:Settings.Christmas = if ($f.StChristmas.IsChecked) { 'True' } else { 'False' }
            $script:Settings.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StSystem.IsChecked) { 'System' } else { 'Light' }
            Save-AppSetting
            if ($script:Tab -eq 'Christmas' -and -not (Test-ChristmasOn)) { $script:Tab = 'All' }
            Show-People
            $f.StMessage.Foreground = Get-Brush 'Good'
            $f.StMessage.Text = if ($script:Settings.Look -ne $script:StartLook) { 'Saved. The new look is used the next time the app starts.' } else { 'Saved.' }
        })
    [void]$w.ShowDialog()
}

$script:SpendXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="620" Height="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <DockPanel DockPanel.Dock="Top">
      <ComboBox x:Name="SpYear" DockPanel.Dock="Right" Width="110" Margin="0"/>
      <TextBlock Text="Presents given in" VerticalAlignment="Center" Foreground="{Soft}" HorizontalAlignment="Right" Margin="0,0,10,0"/>
    </DockPanel>
    <Border DockPanel.Dock="Top" CornerRadius="8" Background="{Band}" Padding="12,9" Margin="0,12,0,10">
      <TextBlock x:Name="SpTotal" FontWeight="SemiBold" TextWrapping="Wrap"/>
    </Border>
    <Button x:Name="SpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,12,0,0" IsCancel="True" IsDefault="True"/>
    <ListBox x:Name="SpList" Style="{StaticResource MiniList}">
      <ListBox.ItemTemplate><DataTemplate>
        <DockPanel>
          <StackPanel DockPanel.Dock="Right" Margin="12,0,0,0">
            <TextBlock Text="{Binding Spent}" FontWeight="SemiBold" HorizontalAlignment="Right"/>
            <TextBlock Text="{Binding Over}" Foreground="{Warn}" FontSize="12" HorizontalAlignment="Right"/>
          </StackPanel>
          <StackPanel>
            <TextBlock Text="{Binding Name}" FontWeight="SemiBold"/>
            <TextBlock Text="{Binding What}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap"/>
          </StackPanel>
        </DockPanel>
      </DataTemplate></ListBox.ItemTemplate>
    </ListBox>
  </DockPanel>
</Window>
'@

function Show-Spending {
    <# Every person's presents and spend for a year, most first. #>
    $w = New-XamlWindow $script:SpendXaml $script:Window
    $w.Title = 'Spending'
    $f = @{}
    foreach ($n in 'SpYear', 'SpTotal', 'SpList', 'SpClose') { $f[$n] = $w.FindName($n) }
    $years = @(@((Get-Today).Year) + @($script:People | ForEach-Object { $_.Presents } | Where-Object { $_.Way -eq 'Gave' } | ForEach-Object { $_.Year })) | Sort-Object -Unique -Descending
    foreach ($y in $years) { [void]$f.SpYear.Items.Add("$y") }
    $fill = {
        $y = [int]$f.SpYear.SelectedItem
        $total = 0.0; $count = 0
        $rows = foreach ($p in $script:People.ToArray()) {
            $gs = @($p.Presents | Where-Object { $_.Way -eq 'Gave' -and $_.Year -eq $y })
            if (-not $gs.Count) { continue }
            $sum = 0.0; foreach ($g in $gs) { $sum += Get-Number $g.Price }
            $total += $sum; $count += $gs.Count
            $over = @($gs | Where-Object { "$($p.Budget)" -ne '' -and (Get-Number $_.Price) -gt [double]$p.Budget }).Count
            [pscustomobject]@{ Name = $p.Name; Sum = $sum; Spent = Format-Money $sum
                What = (@($gs | ForEach-Object { "$($_.Occasion): $($_.What)" }) -join '  ·  ')
                Over = if ($over) { "$over over the usual $(Format-Money $p.Budget)" } else { '' } }
        }
        $f.SpList.ItemsSource = @($rows | Sort-Object Sum -Descending)
        $f.SpTotal.Text = if ($count) { "$y`: $count present$(if ($count -ne 1) { 's' }) for $(@($rows).Count) $(if (@($rows).Count -eq 1) { 'person' } else { 'people' }), $(Format-Money $total) in all" } else { "No presents written down for $y yet." }
    }
    $f.SpYear.Add_SelectionChanged({ & $fill })
    $f.SpYear.SelectedIndex = 0
    $f.SpClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
}
#endregion FORMS

#region EXPORT
# ---------------------------------------------------------------------------
#  Spreadsheets, a calendar file and backups
# ---------------------------------------------------------------------------
function Get-ExcelText([string]$Value) {
    <# Excel turns 1-2 into a date and 007 into 7: values like those are written as ="..." so they stay as typed. #>
    $v = "$Value"
    if ($v -match '^\s*[-+]?[\d\s./:,-]+\s*$' -and $v -notmatch '^[1-9]\d{0,14}$' -and $v -notmatch '^\d+\.\d{2}$') { return '="' + $v.Replace('"', '""') + '"' }
    if ($v -match '^[=+\-@]') { return '="' + $v.Replace('"', '""') + '"' }
    return $v
}

function Write-Csv([string]$Path, [string[]]$Head, [object[]]$Rows, [string[]]$AsIs) {
    <# Rows are ordered hashtables in the order of $Head; keys in $AsIs are numbers Excel should read as numbers. #>
    $q = { param($s) '"' + "$s".Replace('"', '""') + '"' }
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine((($Head | ForEach-Object { & $q $_ }) -join ','))
    foreach ($r in $Rows) {
        $cells = foreach ($k in $r.Keys) { if ($AsIs -contains $k) { & $q $r[$k] } else { & $q (Get-ExcelText (("$($r[$k])") -replace "`r?`n", ' ')) } }
        [void]$sb.AppendLine(($cells -join ','))
    }
    [IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
}

function Get-SavePath([string]$Title, [string]$Filter, [string]$Name, [string]$Path) {
    if ($Path) { return $Path }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = $Title; $dlg.Filter = $Filter; $dlg.FileName = $Name
    if ($dlg.ShowDialog($script:Window)) { return $dlg.FileName }
    return $null
}

function Export-PeopleCsv {
    param([string]$Path)   # given: skip the save box
    $file = Get-SavePath 'Save the people as a spreadsheet' 'CSV spreadsheet (opens in Excel)|*.csv' "Birthdays $((Get-Today).ToString('yyyy-MM-dd')).csv" $Path
    if (-not $file) { return }
    $rows = foreach ($p in ($script:People.ToArray() | Sort-Object Name)) {
        $b = @(Get-PersonEvent $p -NoChristmas | Where-Object { $_.Kind -eq 'Birthday' })[0]
        [ordered]@{ Name = $p.Name; Group = $p.Group; Birthday = (Format-DayMonth $p.Day $p.Month); Born = $(if ($p.Year) { "$($p.Year)" } else { '' })
            Next = $(if ($b) { $b.When.ToString('dd/MM/yyyy') } else { '' }); Age = $(if ($b -and $b.Count) { "$($b.Count)" } else { '' })
            For = $(if ($p.PresentsFor -eq 'Both') { 'Birthday and Christmas' } else { $p.PresentsFor }); Card = $(switch ($p.CardsFor) { 'Both' { 'Birthday and Christmas' } 'None' { $(if ($p.CardOnly) { 'Birthday and Christmas' } else { 'No' }) } default { $p.CardsFor } }) + $(if ($p.CardOnly) { ' (just a card)' } else { '' })
            Budget = $(if ("$($p.Budget)" -ne '') { ([double]$p.Budget).ToString('0.00', $script:Inv) } else { '' })
            Ideas = (@($p.Ideas | ForEach-Object { $_.What }) -join '; '); Likes = $p.Likes; Notes = $p.Notes }
    }
    Write-Csv $file @('Name', 'Group', 'Birthday', 'Year born', 'Next birthday', 'Turns', 'Presents for', 'Card', 'Usual spend', 'Present ideas', 'Likes and sizes', 'Notes') @($rows) @('Next', 'Age', 'Born', 'Budget')
    Set-Status "Saved $($script:People.Count) people to $file." 'Good'
}

function Export-PresentsCsv {
    param([string]$Path)
    $file = Get-SavePath 'Save every present as a spreadsheet' 'CSV spreadsheet (opens in Excel)|*.csv' "Presents $((Get-Today).ToString('yyyy-MM-dd')).csv" $Path
    if (-not $file) { return }
    $all = foreach ($p in $script:People.ToArray()) { foreach ($g in $p.Presents) { [pscustomobject]@{ P = $p; G = $g } } }
    $rows = foreach ($x in (@($all) | Sort-Object { $_.G.Year }, { $_.P.Name } -Descending)) {
        [ordered]@{ Year = "$($x.G.Year)"; Person = $x.P.Name; Way = $(if ($x.G.Way -eq 'Got') { 'They gave me' } else { 'I gave' }); Occasion = $x.G.Occasion; What = $x.G.What
            Price = $(if ("$($x.G.Price)" -ne '') { ([double]$x.G.Price).ToString('0.00', $script:Inv) } else { '' }); Where = $x.G.Where
            Thanked = $(if ($x.G.Way -eq 'Got') { if ($x.G.Thanked) { 'Yes' } else { 'Not yet' } } else { '' }) }
    }
    Write-Csv $file @('Year', 'Person', 'Gave or got', 'Occasion', 'Present', 'Cost', 'Where from', 'Thank-you sent') @($rows) @('Year', 'Price')
    Set-Status "Saved $(@($rows).Count) presents to $file." 'Good'
}

function Export-Calendar {
    <# An .ics file: every birthday as an all-day event that repeats every year. #>
    param([string]$Path)
    $file = Get-SavePath 'Save a calendar file' 'Calendar file (.ics)|*.ics' 'Birthdays.ics' $Path
    if (-not $file) { return }
    $esc = { param($s) "$s".Replace('\', '\\').Replace(';', '\;').Replace(',', '\,') -replace "`r?`n", '\n' }
    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMdd'T'HHmmss'Z'")
    $lines = New-Object System.Collections.ArrayList
    foreach ($l in 'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//jason4bury//Birthdays and Presents//EN', 'CALSCALE:GREGORIAN', 'X-WR-CALNAME:Birthdays') { [void]$lines.Add($l) }
    $n = 0
    foreach ($p in $script:People.ToArray()) {
        $items = @()
        if ($p.Day -and $p.Month) { $items += @{ Key = 'birthday'; Title = "$($p.Name)'s birthday"; Day = $p.Day; Month = $p.Month; Year = $p.Year } }
        foreach ($i in $items) {
            $y = (Get-Today).Year
            $start = Get-OnDate $i.Day $i.Month $y
            $rule = if ($i.Day -eq 29 -and $i.Month -eq 2) { 'RRULE:FREQ=YEARLY;BYMONTH=2;BYMONTHDAY=-1' } else { 'RRULE:FREQ=YEARLY' }
            $desc = if ($i.Year) { "Since $($i.Year)" } else { '' }
            foreach ($l in 'BEGIN:VEVENT', "UID:$($p.Id)-$($i.Key)@birthdays-and-presents", "DTSTAMP:$stamp", "DTSTART;VALUE=DATE:$($start.ToString('yyyyMMdd'))",
                "DTEND;VALUE=DATE:$($start.AddDays(1).ToString('yyyyMMdd'))", $rule, "SUMMARY:$(& $esc $i.Title)", 'TRANSP:TRANSPARENT') { [void]$lines.Add($l) }
            if ($desc) { [void]$lines.Add("DESCRIPTION:$(& $esc $desc)") }
            [void]$lines.Add('END:VEVENT'); $n++
        }
    }
    [void]$lines.Add('END:VCALENDAR')
    [IO.File]::WriteAllText($file, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding $false))
    Set-Status "Saved $n birthdays to $file. Open it with your calendar to add them." 'Good'
}

function New-BackupZip([string]$Path) {
    Save-People
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $script:PeoplePath, 'people.json')
        if (Test-Path -LiteralPath $script:SettingsPath) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $script:SettingsPath, 'settings.json') }
        foreach ($p in $script:People) {
            $pic = Get-PicturePath $p.Picture
            if ($pic -and (Test-Path -LiteralPath $pic)) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $pic, "Pictures/$($p.Picture)") }
        }
    } finally { $zip.Dispose() }
}

function Save-Backup {
    param([string]$Path)
    $file = Get-SavePath 'Save a backup' 'Backup (zip)|*.zip' "$script:AppName backup $((Get-Today).ToString('yyyy-MM-dd')).zip" $Path
    if (-not $file) { return }
    New-BackupZip $file
    Set-Status "Backup saved: $file ($($script:People.Count) people)." 'Good'
}

function Restore-Backup {
    param([string]$Path, [switch]$Yes)   # given: skip the open box (and, with -Yes, the question)
    $file = $Path
    if (-not $file) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Restore a backup'; $dlg.Filter = 'Backup (zip)|*.zip'
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $file = $dlg.FileName
    }
    $zip = $null
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($file)
        $entry = $zip.GetEntry('people.json')
        if (-not $entry) { [void](Show-AppMessage "That zip isn't a $script:AppName backup (it has no people.json)." 'Restore'); return }
        $sr = New-Object IO.StreamReader $entry.Open(); $json = $sr.ReadToEnd(); $sr.Close()
        $count = @(@($json | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object { $_.Name }).Count
        if (-not $Yes -and -not (Show-AppMessage "Put back the $count people in this backup? What you have now ($($script:People.Count) people) is replaced, but it's saved first in the Backups folder, just in case." 'Restore' 'Restore' 'Cancel')) { return }
        if (-not (Test-Path -LiteralPath $script:BackupsDir)) { New-Item -ItemType Directory -Path $script:BackupsDir -Force | Out-Null }
        $before = Join-Path $script:BackupsDir "Before restore $((Get-Date).ToString('yyyy-MM-dd HHmmss')).zip"
        New-BackupZip $before
        [IO.File]::WriteAllText($script:PeoplePath, $json, (New-Object Text.UTF8Encoding $false))
        foreach ($en in @($zip.Entries | Where-Object { $_.FullName -match '^Pictures/[\w.-]+\.png$' })) {
            if (-not (Test-Path -LiteralPath $script:PicturesDir)) { New-Item -ItemType Directory -Path $script:PicturesDir -Force | Out-Null }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($en, (Get-PicturePath $en.Name), $true)
            $script:PictureCache.Remove($en.Name)
        }
    } finally { if ($zip) { $zip.Dispose() } }
    Read-People; Show-People
    Set-Status "Restored $($script:People.Count) people. What you had before is in $before." 'Good'
}
#endregion EXPORT

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1240" Height="800" MinWidth="980" MinHeight="600" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <DataTemplate x:Key="RowTemplate">
      <DockPanel>
        <Grid DockPanel.Dock="Left" Width="40" Height="40" Margin="0,0,14,0">
          <Ellipse Fill="{Band}"/>
          <TextBlock Text="{Binding Initials}" FontSize="14" FontWeight="SemiBold" Foreground="{Accent}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          <Ellipse Fill="{Binding Picture}"/>
        </Grid>
        <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,6,0" MinWidth="190">
          <TextBlock Text="{Binding WhenText}" HorizontalAlignment="Right" FontSize="13" TextTrimming="CharacterEllipsis"/>
          <TextBlock Text="{Binding DueText}" Foreground="{Binding DueBrush}" HorizontalAlignment="Right" FontSize="12" FontWeight="SemiBold" Margin="0,2,0,0"/>
          <TextBlock Text="{Binding XmasText}" Foreground="{Binding XmasBrush}" Visibility="{Binding XmasShow}" HorizontalAlignment="Right" FontSize="12" Margin="0,2,0,0"/>
        </StackPanel>
        <Border DockPanel.Dock="Right" Visibility="{Binding SoonShow}" ToolTip="{Binding SoonTip}" VerticalAlignment="Center" CornerRadius="11" BorderThickness="1.5" BorderBrush="{Binding SoonBrush}" Padding="8,2,10,3" Margin="10,0,0,0">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&#xE7BA;" FontFamily="Segoe MDL2 Assets" FontSize="13" Foreground="{Binding SoonBrush}" VerticalAlignment="Center" Margin="0,1,6,0"/>
            <TextBlock Text="{Binding SoonText}" Foreground="{Binding SoonBrush}" FontSize="12" FontWeight="SemiBold" VerticalAlignment="Center"/>
          </StackPanel>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="{Binding Name}" FontWeight="SemiBold" FontSize="15" TextTrimming="CharacterEllipsis"/>
          <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,3,0,0"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
    <DataTemplate x:Key="IdeaTemplate">
      <DockPanel>
        <TextBlock DockPanel.Dock="Right" Text="{Binding PriceText}" FontWeight="SemiBold" Margin="10,0,0,0"/>
        <StackPanel>
          <TextBlock Text="{Binding What}" FontWeight="SemiBold" TextWrapping="Wrap"/>
          <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Visibility="{Binding InfoShown}"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
    <DataTemplate x:Key="PresentTemplate">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Margin="10,0,0,0">
          <TextBlock Text="{Binding PriceText}" Foreground="{Binding PriceBrush}" FontWeight="SemiBold" HorizontalAlignment="Right"/>
          <TextBlock Text="{Binding ThanksText}" Foreground="{Binding ThanksBrush}" FontSize="12" HorizontalAlignment="Right"/>
        </StackPanel>
        <StackPanel>
          <TextBlock Text="{Binding Head}" Foreground="{Accent}" FontSize="12" FontWeight="SemiBold"/>
          <TextBlock Text="{Binding What}" FontWeight="SemiBold" TextWrapping="Wrap"/>
          <TextBlock Text="{Binding Where}" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Visibility="{Binding WhereShown}"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSpending" Content="Spending..." ToolTip="What you spent on presents, person by person, for any year"/>
          <Button x:Name="BtnExport" Content="Export..." ToolTip="A spreadsheet of the people or the presents, or a calendar file of the birthdays"/>
          <Button x:Name="BtnBackup" Content="Backup..." ToolTip="Save or restore everything"/>
          <Button x:Name="BtnAdd" Style="{StaticResource Accent}" Margin="0" ToolTip="Ctrl+N">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8FA;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Add person"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Birthdays and Presents" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="470"/></Grid.ColumnDefinitions>

      <!-- The list -->
      <DockPanel>
        <Border x:Name="DuePanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed" BorderBrush="{Warn}">
          <DockPanel>
            <TextBlock DockPanel.Dock="Left" Text="&#xE787;" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="{Accent}" VerticalAlignment="Center" Margin="0,0,12,0"/>
            <TextBlock x:Name="TxtDue" TextWrapping="Wrap" VerticalAlignment="Center" LineHeight="20"/>
          </DockPanel>
        </Border>
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Group" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbGroup" Width="160" Margin="0"/>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only people with these words (name, group, likes, notes, ideas and presents)"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border Style="{StaticResource Card}" Padding="8">
          <Grid>
            <StackPanel x:Name="EmptyPanel" Margin="12,10" Visibility="Collapsed">
              <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" TextWrapping="Wrap"/>
              <StackPanel x:Name="EmptyButtons" Orientation="Horizontal" Margin="0,14,0,0">
                <Button x:Name="BtnEmptyAdd" Content="Add a person" Style="{StaticResource Accent}"/>
              </StackPanel>
            </StackPanel>
            <ListBox x:Name="LstPeople" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     ItemTemplate="{StaticResource RowTemplate}" VirtualizingPanel.ScrollUnit="Pixel"/>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Details -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid Margin="18,14,8,14">
          <TextBlock x:Name="TxtPick" Text="Pick someone to see their dates, present ideas and the presents you've given." Foreground="{Soft}" TextWrapping="Wrap" Margin="0,0,10,0"/>
          <ScrollViewer x:Name="DetailPanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,10,0">
              <DockPanel>
                <Grid DockPanel.Dock="Left" Width="56" Height="56" Margin="0,0,12,0">
                  <Ellipse Fill="{Accent}"/>
                  <TextBlock x:Name="DtInitials" FontSize="19" FontWeight="SemiBold" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  <Ellipse x:Name="DtPicture"/>
                </Grid>
                <StackPanel VerticalAlignment="Center">
                  <TextBlock x:Name="DtName" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
                  <TextBlock x:Name="DtGroup" Foreground="{Soft}" FontSize="12"/>
                </StackPanel>
              </DockPanel>
              <Border CornerRadius="8" Background="{Band}" Padding="12,9" Margin="0,12,0,0">
                <StackPanel>
                  <TextBlock x:Name="DtWhen" FontWeight="SemiBold" TextWrapping="Wrap"/>
                  <TextBlock x:Name="DtDue" FontWeight="SemiBold" FontSize="13" Margin="0,2,0,0" TextWrapping="Wrap"/>
                </StackPanel>
              </Border>
              <TextBlock x:Name="DtFacts" TextWrapping="Wrap" LineHeight="21" Margin="0,10,0,0"/>
              <WrapPanel Margin="0,12,0,0">
                <Button x:Name="BtnEdit" Content="Change..." Margin="0,0,6,6" ToolTip="Change their details (Enter)"/>
                <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Take them off the list"/>
                <Button x:Name="BtnCard" Content="Card got" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Tick or untick the card for their next birthday or Christmas"/>
              </WrapPanel>

              <TextBlock x:Name="IdeasHead" Text="Present ideas" Style="{StaticResource Section}"/>
              <TextBlock x:Name="IdeasEmpty" Foreground="{Soft}" TextWrapping="Wrap" FontSize="13" Text="No ideas yet. Add one whenever something comes to mind, so it's there when you need it."/>
              <ListBox x:Name="LstIdeas" Style="{StaticResource MiniList}" MaxHeight="230" ItemTemplate="{StaticResource IdeaTemplate}"/>
              <WrapPanel Margin="0,8,0,0">
                <Button x:Name="BtnAddIdea" Content="Add idea..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnEditIdea" Content="Change" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnRemoveIdea" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnGotIdea" Content="Got it..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Make it a present for the next occasion"/>
                <Button x:Name="BtnOpenIdea" Content="Open link" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              </WrapPanel>

              <TextBlock Text="Presents" Style="{StaticResource Section}"/>
              <TextBlock x:Name="PresentsEmpty" Foreground="{Soft}" TextWrapping="Wrap" FontSize="13" Text="Nothing yet. Add present keeps what you gave (and what they gave you), year by year."/>
              <ListBox x:Name="LstPresents" Style="{StaticResource MiniList}" MaxHeight="300" ItemTemplate="{StaticResource PresentTemplate}"/>
              <Border x:Name="SpendBox" CornerRadius="6" Background="{Band}" Padding="10,7" Margin="0,6,0,0">
                <TextBlock x:Name="TxtSpend" TextWrapping="Wrap" LineHeight="20"/>
              </Border>
              <WrapPanel Margin="0,8,0,0">
                <Button x:Name="BtnAddPresent" Content="Add present..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnEditPresent" Content="Change" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnRemovePresent" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnThanked" Content="Thank-you sent" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Tick or untick the thank-you for a present you got"/>
              </WrapPanel>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function New-Row($Person) {
    <# What one line of the list shows, for the tab that's open. #>
    $ev = @(Get-PersonEvent $Person -NoChristmas)
    $next = if ($ev.Count) { $ev[0] } else { $null }
    $bday = @($ev | Where-Object { $_.Kind -eq 'Birthday' })[0]
    $info = New-Object System.Collections.ArrayList
    if ($Person.Group) { [void]$info.Add($Person.Group) }
    if ($bday -and $bday.Count) { [void]$info.Add("turns $($bday.Count)") }
    if ($Person.CardOnly) { [void]$info.Add('just a card') }
    elseif ((Test-ChristmasOn) -and $Person.PresentsFor -ne 'Both') { [void]$info.Add("$($Person.PresentsFor.ToLowerInvariant()) present only") }
    if ($Person.Ideas.Count) { [void]$info.Add("$($Person.Ideas.Count) idea$(if ($Person.Ideas.Count -ne 1) { 's' })") }
    $row = [pscustomobject]@{
        Person = $Person; Name = $Person.Name; Initials = Get-Initials $Person.Name; Picture = Get-PictureBrush $Person.Picture; Info = ($info -join '  ·  ')
        WhenText = 'No birthday yet'; DueText = ''; DueBrush = Get-Brush 'Soft'; Sort = [datetime]::MaxValue; Soon = $false
        MonthSort = if ($Person.Month) { $Person.Month * 100 + $Person.Day } else { 9999 }
        XmasText = ''; XmasBrush = Get-Brush 'Soft'; XmasShow = 'Collapsed'
        SoonShow = 'Collapsed'; SoonText = ''; SoonTip = ''; SoonBrush = Get-Brush 'Warn'
    }
    if ($next) {
        $d = Get-DueInfo $next
        $row.WhenText = "$(if ($next.Kind -eq 'Birthday') { 'Birthday' } else { $next.Label }) $($next.When.ToString('ddd d MMM', $script:UK))"
        $row.DueText = $d.Text; $row.DueBrush = Get-Brush $d.Tone; $row.Sort = $next.When
        $row.Soon = $d.Days -le [Math]::Max(60, (Get-WarnDays $next))
        $still = Get-StillToGet $next
        if ($d.Due -and $still) { $row.DueText += "  ·  no $still yet" }
    }
    # A warning badge when their birthday or Christmas is inside the warning time (two weeks to start with).
    $near = @(Get-PersonEvent $Person | Where-Object { [int]($_.When.Date - (Get-Today)).TotalDays -le (Get-SettingDays 'WarnDays' 14) })
    if ($near.Count) {
        $row.SoonShow = 'Visible'
        $row.SoonText = (@($near | ForEach-Object { $_.Kind }) -join ' and ') + ' soon'
        $row.SoonTip = (@($near | ForEach-Object { "$(Get-EventTitle $_): $((Get-DueInfo $_).Text.ToLowerInvariant())" }) -join "`n")
        if (@($near | Where-Object { $_.When.Date -eq (Get-Today) }).Count) { $row.SoonText = "$(@($near | Where-Object { $_.When.Date -eq (Get-Today) })[0].Kind) today"; $row.SoonBrush = Get-Brush 'Accent' }
    }
    # Christmas as a line of its own (the Christmas tab shows it already).
    $xmas = if ($script:Tab -ne 'Christmas') { @(Get-PersonEvent $Person | Where-Object Kind -eq 'Christmas')[0] }
    if ($xmas) {
        $still = Get-StillToGet $xmas
        $row.XmasShow = 'Visible'
        if ($still) {
            $row.XmasText = "Christmas  ·  no $still yet"
            $row.XmasBrush = Get-Brush $(if ((Get-DueInfo $xmas).Due) { 'Warn' } else { 'Soft' })
        } else {
            $row.XmasText = "Christmas  ·  $(if ($Person.CardOnly) { 'card' } elseif (Test-CardFor $Person 'Christmas') { $(if (Test-ChristmasPresent $Person) { 'present and card' } else { 'card' }) } else { 'present' }) got"
            $row.XmasBrush = Get-Brush 'Good'
        }
    }
    switch ($script:Tab) {
        'Months' {
            $row.WhenText = if ($Person.Month) { Format-DayMonth $Person.Day $Person.Month } else { 'No birthday yet' }
            if ($bday) { $d = Get-DueInfo $bday; $row.DueText = $d.Text; $row.DueBrush = Get-Brush $d.Tone } else { $row.DueText = '' }
        }
        'Christmas' {
            $y = (Get-NextOn 25 12).Year
            $gs = @(Get-PresentFor $Person 'Christmas' $y)
            if ($gs.Count) {
                $row.WhenText = ($gs | ForEach-Object { $_.What }) -join ', '
                $sum = 0.0; foreach ($g in $gs) { $sum += Get-Number $g.Price }
                $row.DueText = if ($sum -gt 0) { "Got  ·  $(Format-Money $sum)" } else { 'Got' }; $row.DueBrush = Get-Brush 'Good'
            } elseif ($Person.CardOnly) { $row.WhenText = 'Just a card'; $row.DueText = '' }
            else {
                $row.WhenText = if ($Person.Ideas.Count) { "Ideas: $(@($Person.Ideas | ForEach-Object { $_.What }) -join ', ')" } else { 'No ideas yet' }
                $row.DueText = 'Nothing yet'; $row.DueBrush = Get-Brush $(if ((Get-DueInfo ([pscustomobject]@{ Kind = 'Christmas'; When = (Get-NextOn 25 12) })).Due) { 'Warn' } else { 'Soft' })
            }
        }
    }
    return $row
}

function Test-InTab($Row, [string]$Tab) {
    switch ($Tab) {
        'Soon' { return $Row.Soon }
        'Christmas' { return (Test-ChristmasPresent $Row.Person) }
        default { return $true }
    }
}

function Update-GroupList {
    $ui = $script:UI
    $keep = [string]$ui.CmbGroup.SelectedItem
    $script:GroupLoading = $true
    $ui.CmbGroup.Items.Clear()
    [void]$ui.CmbGroup.Items.Add('Everyone')
    foreach ($g in @($script:People | ForEach-Object { $_.Group } | Where-Object { $_ } | Sort-Object -Unique)) { [void]$ui.CmbGroup.Items.Add($g) }
    $ui.CmbGroup.SelectedItem = if ($keep -and $ui.CmbGroup.Items.Contains($keep)) { $keep } else { 'Everyone' }
    $script:GroupLoading = $false
}

function Get-DueLine {
    <# The banner's lines: what's inside its warning time, Christmas as one line, and thank-yous still to send. #>
    $lines = New-Object System.Collections.ArrayList
    $all = $script:People.ToArray()
    $due = @(@(foreach ($p in $all) { foreach ($e in (Get-PersonEvent $p -NoChristmas)) { if ((Get-DueInfo $e).Due) { $e } } }) | Sort-Object When)
    foreach ($e in ($due | Select-Object -First 5)) {
        $d = Get-DueInfo $e
        $when = if ($d.Days -eq 0) { 'is today' } elseif ($d.Days -eq 1) { "is tomorrow, $($e.When.ToString('dddd', $script:UK))" } else { "is on $($e.When.ToString('dddd d MMMM', $script:UK)), in $($d.Days) days" }
        $t = "$(Get-EventTitle $e -WithName) $when"
        $still = Get-StillToGet $e
        if ($still) { $t += ". No $still yet." } else { $t += '.' }
        [void]$lines.Add($t)
    }
    if ($due.Count -gt 5) { [void]$lines.Add("And $($due.Count - 5) more.") }
    if (Test-ChristmasOn) {
        $x = [pscustomobject]@{ Kind = 'Christmas'; When = (Get-NextOn 25 12) }
        $d = Get-DueInfo $x
        $list = @($all | Where-Object { (Test-ChristmasPresent $_) -and -not $_.CardOnly })
        if ($d.Due -and $list.Count) {
            $got = @($list | Where-Object { @(Get-PresentFor $_ 'Christmas' $x.When.Year).Count }).Count
            $when = if ($d.Days -eq 0) { 'Christmas Day is today' } else { "Christmas is in $($d.Days) day$(if ($d.Days -ne 1) { 's' })" }
            [void]$lines.Add("$when. Presents got for $got of $($list.Count) $(if ($list.Count -eq 1) { 'person' } else { 'people' }).")
        }
        $cards = @(foreach ($p in $all) { if (Test-CardFor $p 'Christmas') { @(Get-PersonEvent $p | Where-Object Kind -eq 'Christmas')[0] } }) | Where-Object { $_ }
        if ($d.Due -and @($cards).Count) {
            $cgot = @($cards | Where-Object { Test-CardGot $_ }).Count
            if ($cgot -lt @($cards).Count) { [void]$lines.Add("Christmas cards got for $cgot of $(@($cards).Count).") }
        }
    }
    $thanks = @(@(foreach ($p in $all) { foreach ($g in $p.Presents) { if ($g.Way -eq 'Got' -and -not $g.Thanked -and $g.Year -ge (Get-Today).Year - 1) { $p.Name } } }) | Sort-Object -Unique)
    if ($thanks.Count) { [void]$lines.Add("Thank-you still to send: $($thanks -join ', ').") }
    return , $lines
}

function Show-People {
    <# Rebuilds the list, the tabs, the summary and the banner, and keeps the same person picked. #>
    param($Select)
    $ui = $script:UI
    if (-not $ui) { return }
    if (-not $Select -and $ui.LstPeople.SelectedItem) { $Select = $ui.LstPeople.SelectedItem.Person }
    Update-GroupList
    $group = if ($ui.CmbGroup.SelectedIndex -gt 0) { [string]$ui.CmbGroup.SelectedItem } else { '' }
    $words = @($ui.TxtFind.Text.Trim().ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $pass = {
        param($p)
        if ($group -and $p.Group -ne $group) { return $false }
        if ($words.Count) {
            $t = (@($p.Name, $p.Group, $p.Likes, $p.Notes) + @($p.Ideas | ForEach-Object { $_.What, $_.Where }) + @($p.Presents | ForEach-Object { $_.What, $_.Where }) -join ' ').ToLowerInvariant()
            foreach ($w in $words) { if (-not $t.Contains($w)) { return $false } }
        }
        return $true
    }
    $base = @($script:People.ToArray() | Where-Object { & $pass $_ })
    # Tabs with counts (the counts use the rows for each tab)
    if ($script:Tab -eq 'Christmas' -and -not (Test-ChristmasOn)) { $script:Tab = 'All' }
    $keys = @(@('Soon', 'Coming up'), @('All', 'Everyone'), @('Months', 'By month'))
    if (Test-ChristmasOn) { $keys += , @('Christmas', "Christmas $((Get-NextOn 25 12).Year)") }
    $tabs = foreach ($t in $keys) {
        $n = @($base | Where-Object { Test-InTab ([pscustomobject]@{ Person = $_; Soon = (New-Row $_).Soon }) $t[0] }).Count
        [pscustomobject]@{ Key = $t[0]; Name = $t[1]; Count = $n }
    }
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = @($tabs)
    $ui.LstTabs.SelectedItem = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    $script:TabsLoading = $false
    $rows = @(foreach ($p in $base) { New-Row $p })
    $shown = @($rows | Where-Object { Test-InTab $_ $script:Tab })
    $shown = @(switch ($script:Tab) {
        'Soon' { $shown | Sort-Object Sort, Name }
        'Months' { $shown | Sort-Object MonthSort, Name }
        default { $shown | Sort-Object Name }
    })
    $script:Loading = $true
    $ui.LstPeople.ItemsSource = $shown
    $pick = @($shown | Where-Object { $Select -and $_.Person -eq $Select })[0]
    if ($pick) { $ui.LstPeople.SelectedItem = $pick; $ui.LstPeople.ScrollIntoView($pick) }
    $script:Loading = $false
    # Summary
    $all = $script:People.ToArray()
    $parts = @("$($all.Count) $(if ($all.Count -eq 1) { 'person' } else { 'people' })")
    $next = @(foreach ($p in $all) { @(Get-PersonEvent $p -NoChristmas | Where-Object { $_.Kind -eq 'Birthday' })[0] }) | Where-Object { $_ } | Sort-Object When | Select-Object -First 1
    if ($next) { $d = Get-DueInfo $next; $parts += "next birthday: $($next.Person.Name), $(if ($d.Days -eq 0) { 'today' } else { "$($next.When.ToString('d MMM', $script:UK)) ($($d.Text.ToLowerInvariant()))" })" }
    $y = (Get-Today).Year
    $spent = 0.0; foreach ($p in $all) { $spent += Get-YearSpend $p $y }
    if ($spent -gt 0) { $parts += "$(Format-Money $spent) on presents in $y" }
    $ui.TxtSummary.Text = $parts -join '  ·  '
    # Banner
    $lines = Get-DueLine
    if ($lines.Count) { $ui.TxtDue.Text = $lines -join "`n"; $ui.DuePanel.Visibility = 'Visible' } else { $ui.DuePanel.Visibility = 'Collapsed' }
    # Empty list
    $ui.EmptyPanel.Visibility = if ($shown.Count) { 'Collapsed' } else { 'Visible' }
    # The empty list sits on top of the message, so it's hidden too, or it would catch the clicks meant for its button.
    $ui.LstPeople.Visibility = if ($shown.Count) { 'Visible' } else { 'Collapsed' }
    $ui.EmptyButtons.Visibility = if ($all.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtEmpty.Text = if (-not $all.Count) { 'Nobody on the list yet. Add the people whose birthdays you want to remember, with the day and month of each birthday.' }
        elseif ($words.Count -or $group) { 'Nobody matches. Clear empties the find box; Group > Everyone shows every group.' }
        elseif ($script:Tab -eq 'Soon') { 'No birthdays in the next 60 days. Everyone shows the whole list.' }
        elseif ($script:Tab -eq 'Christmas') { 'Nobody gets a Christmas present. Change... a person and set Presents for to Both or Christmas.' }
        else { 'Nobody here.' }
    Show-Detail
}

function Get-SelectedPerson { $r = $script:UI.LstPeople.SelectedItem; if ($r) { return $r.Person } else { return $null } }

function Show-Detail {
    $ui = $script:UI
    $p = Get-SelectedPerson
    $ui.DetailPanel.Visibility = if ($p) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPick.Visibility = if ($p) { 'Collapsed' } else { 'Visible' }
    if (-not $p) { return }
    $ui.DtInitials.Text = Get-Initials $p.Name
    $ui.DtPicture.Fill = Get-PictureBrush $p.Picture
    $ui.DtName.Text = $p.Name
    $ui.DtGroup.Text = (@($p.Group, $(if ($p.CardOnly) { 'Just a card' } elseif ((Test-ChristmasOn) -and $p.PresentsFor -ne 'Both') { "$($p.PresentsFor) present only" })) | Where-Object { $_ }) -join '  ·  '
    # When
    $ev = @(Get-PersonEvent $p)
    if ($ev.Count) {
        $lines = foreach ($e in $ev) { "$(Get-EventTitle $e): $($e.When.ToString('dddd d MMMM yyyy', $script:UK))" }
        $ui.DtWhen.Text = $lines -join "`n"
        $first = @($ev | Where-Object { $_.Kind -ne 'Christmas' })[0]; if (-not $first) { $first = $ev[0] }
        $d = Get-DueInfo $first
        $t = "$(Get-EventTitle $first): $($d.Text.ToLowerInvariant())"
        $still = Get-StillToGet $first
        if ($d.Due -and $still) { $t += ", no $still yet" }
        if (-not (Test-NeedsPresent $first) -and -not $p.CardOnly) { $t += ', present got' }
        if ((Test-CardFor $p $first.Kind) -and (Test-CardGot $first)) { $t += ', card got' }
        $script:CardEvent = @($ev | Where-Object { Test-CardFor $p $_.Kind })[0]   # the soonest occasion they get a card for
        $ui.DtDue.Text = $t
        $ui.DtDue.Foreground = Get-Brush $d.Tone
    } else {
        $script:CardEvent = $null
        $ui.DtWhen.Text = 'No birthday yet'
        $ui.DtDue.Text = 'Change... adds the day and month of their birthday, so it can count down.'
        $ui.DtDue.Foreground = Get-Brush 'Soft'
    }
    $ui.BtnCard.Visibility = if ($script:CardEvent) { 'Visible' } else { 'Collapsed' }
    if ($script:CardEvent) { $ui.BtnCard.Content = if (Test-CardGot $script:CardEvent) { "Card not got yet ($($script:CardEvent.Kind.ToLowerInvariant()))" } else { "Card got ($($script:CardEvent.Kind.ToLowerInvariant()))" } }
    # Facts
    $facts = @(
        $(if ($p.Day) { "Born: $(Format-DayMonth $p.Day $p.Month)$(if ($p.Year) { " $($p.Year)" })" }),
        $(if ("$($p.Budget)" -ne '') { "Usual spend: $(Format-Money $p.Budget) a present" }),
        $(if ($p.Likes) { "Likes and sizes: $($p.Likes)" }),
        $(if ($p.Notes) { "Notes: $($p.Notes)" })) | Where-Object { $_ }
    $ui.DtFacts.Text = $facts -join "`n"
    $ui.DtFacts.Visibility = if ($facts) { 'Visible' } else { 'Collapsed' }
    # Ideas
    $irows = foreach ($i in $p.Ideas) {
        $info = @($(if ($i.For) { "For: $($i.For)" }), $i.Where) | Where-Object { $_ }
        [pscustomobject]@{ Idea = $i; What = $i.What; PriceText = Format-Money $i.Price; Info = ($info -join '  ·  '); InfoShown = $(if ($info) { 'Visible' } else { 'Collapsed' }) }
    }
    $keep = if ($ui.LstIdeas.SelectedItem) { $ui.LstIdeas.SelectedItem.Idea } else { $null }
    $ui.LstIdeas.ItemsSource = @($irows)
    if ($keep) { $ui.LstIdeas.SelectedItem = @($irows | Where-Object { $_.Idea -eq $keep })[0] }
    $ui.LstIdeas.Visibility = if ($p.Ideas.Count) { 'Visible' } else { 'Collapsed' }
    $ui.IdeasEmpty.Visibility = if ($p.Ideas.Count) { 'Collapsed' } else { 'Visible' }
    $ui.IdeasHead.Text = if ($p.Ideas.Count) { "Present ideas ($($p.Ideas.Count))" } else { 'Present ideas' }
    # Presents, newest year first
    $budget = if ("$($p.Budget)" -ne '') { [double]$p.Budget } else { $null }
    $prows = foreach ($g in ($p.Presents | Sort-Object @{ Expression = 'Year'; Descending = $true }, Occasion)) {
        $got = $g.Way -eq 'Got'
        $over = (-not $got) -and $null -ne $budget -and (Get-Number $g.Price) -gt $budget
        [pscustomobject]@{ Present = $g; Head = "$($g.Year)  ·  $($g.Occasion)  ·  $(if ($got) { 'they gave me' } else { 'I gave' })"; What = $g.What
            Where = $g.Where; WhereShown = $(if ($g.Where) { 'Visible' } else { 'Collapsed' })
            PriceText = Format-Money $g.Price; PriceBrush = Get-Brush $(if ($over) { 'Warn' } else { 'Ink' })
            ThanksText = if ($got) { if ($g.Thanked) { 'Thank-you sent' } else { 'Thank-you to send' } } elseif ($over) { 'over the usual' } else { '' }
            ThanksBrush = Get-Brush $(if ($got -and $g.Thanked) { 'Good' } elseif ($got -or $over) { 'Warn' } else { 'Soft' }) }
    }
    $keep = if ($ui.LstPresents.SelectedItem) { $ui.LstPresents.SelectedItem.Present } else { $null }
    $ui.LstPresents.ItemsSource = @($prows)
    if ($keep) { $ui.LstPresents.SelectedItem = @($prows | Where-Object { $_.Present -eq $keep })[0] }
    $ui.LstPresents.Visibility = if ($p.Presents.Count) { 'Visible' } else { 'Collapsed' }
    $ui.PresentsEmpty.Visibility = if ($p.Presents.Count) { 'Collapsed' } else { 'Visible' }
    $y = (Get-Today).Year
    $gave = @($p.Presents | Where-Object { $_.Way -eq 'Gave' })
    if ($gave.Count) {
        $t = "Spent in $($y): $(Format-Money (Get-YearSpend $p $y))"
        $last = Get-YearSpend $p ($y - 1)
        if ($last -gt 0) { $t += "  ·  $($y - 1): $(Format-Money $last)" }
        if ($null -ne $budget) { $t += "`nUsual spend: $(Format-Money $budget) a present" }
        $ui.TxtSpend.Text = $t; $ui.SpendBox.Visibility = 'Visible'
    } else { $ui.SpendBox.Visibility = 'Collapsed' }
    Update-SubButtons
}

function Update-SubButtons {
    $ui = $script:UI
    foreach ($b in $ui.BtnEditIdea, $ui.BtnRemoveIdea, $ui.BtnGotIdea) { $b.IsEnabled = [bool]$ui.LstIdeas.SelectedItem }
    $ui.BtnOpenIdea.IsEnabled = [bool]($ui.LstIdeas.SelectedItem -and (Test-Link $ui.LstIdeas.SelectedItem.Idea.Where))
    foreach ($b in $ui.BtnEditPresent, $ui.BtnRemovePresent) { $b.IsEnabled = [bool]$ui.LstPresents.SelectedItem }
    $sel = $ui.LstPresents.SelectedItem
    $ui.BtnThanked.IsEnabled = [bool]($sel -and $sel.Present.Way -eq 'Got')
    $ui.BtnThanked.Content = if ($sel -and $sel.Present.Way -eq 'Got' -and $sel.Present.Thanked) { 'Not thanked yet' } else { 'Thank-you sent' }
}

function Save-AndShow($Person, [string]$Message) {
    Save-People
    # Keep them picked: move to Everyone when they're no longer on this tab.
    if ($Person -and -not (Test-InTab (New-Row $Person) $script:Tab)) { $script:Tab = 'All' }
    Show-People -Select $Person
    if ($Message) { Set-Status $Message 'Good' }
}

function Add-Person {
    $new = Show-EditPerson
    if (-not $new) { return }
    $script:People.Add($new)
    Save-AndShow $new "Added $($new.Name)."
}
function Edit-Person {
    $p = Get-SelectedPerson; if (-not $p) { return }
    if (Show-EditPerson $p) { Save-AndShow $p "Saved $($p.Name)." }
}
function Remove-Person {
    $p = Get-SelectedPerson; if (-not $p) { return }
    if (-not (Show-AppMessage "Take $($p.Name) off the list, with their ideas and presents? (A backup can bring them back.)" 'Remove' 'Remove' 'Cancel')) { return }
    [void]$script:People.Remove($p)
    Save-People; Remove-PictureFile $p.Picture; Show-People
    Set-Status "Removed $($p.Name)."
}
function Add-Idea { $p = Get-SelectedPerson; if ($p -and (Show-EditIdea $p)) { Save-AndShow $p "Idea added for $($p.Name)." } }
function Edit-Idea { $p = Get-SelectedPerson; $r = $script:UI.LstIdeas.SelectedItem; if ($p -and $r -and (Show-EditIdea $p $r.Idea)) { Save-AndShow $p 'Idea saved.' } }
function Remove-Idea {
    $p = Get-SelectedPerson; $r = $script:UI.LstIdeas.SelectedItem; if (-not $p -or -not $r) { return }
    [void]$p.Ideas.Remove($r.Idea)
    Save-AndShow $p "Removed the idea: $($r.What)."
}
function Invoke-GotIdea {
    <# The idea becomes a present for its occasion (or the next one), and leaves the ideas list. #>
    $p = Get-SelectedPerson; $r = $script:UI.LstIdeas.SelectedItem; if (-not $p -or -not $r) { return }
    $i = $r.Idea
    $start = @{ Way = 'Gave'; What = $i.What; Price = $i.Price; Where = $(if (Test-Link $i.Where) { '' } else { $i.Where }) }
    if ($i.For) {
        $start.Occasion = $i.For
        $e = @(Get-PersonEvent $p | Where-Object { $_.Occasion -eq $i.For })[0]
        $start.Year = if ($e) { $e.When.Year } else { (Get-Today).Year }
    }
    $before = $p.Presents.Count
    if (Show-EditPresent $p $null $start) {
        if ($p.Presents.Count -gt $before) { [void]$p.Ideas.Remove($i) }
        Save-AndShow $p "$($i.What): now a present, and off the ideas list."
    }
}
function Add-Present { $p = Get-SelectedPerson; if ($p -and (Show-EditPresent $p)) { Save-AndShow $p "Present added for $($p.Name)." } }
function Edit-Present { $p = Get-SelectedPerson; $r = $script:UI.LstPresents.SelectedItem; if ($p -and $r -and (Show-EditPresent $p $r.Present)) { Save-AndShow $p 'Present saved.' } }
function Remove-Present {
    $p = Get-SelectedPerson; $r = $script:UI.LstPresents.SelectedItem; if (-not $p -or -not $r) { return }
    if (-not (Show-AppMessage "Remove $($r.What) ($($r.Present.Year), $($r.Present.Occasion)) from $($p.Name)'s presents?" 'Remove' 'Remove' 'Cancel')) { return }
    [void]$p.Presents.Remove($r.Present)
    Save-AndShow $p "Removed $($r.What)."
}
function Switch-CardGot {
    $p = Get-SelectedPerson; $e = $script:CardEvent; if (-not $p -or -not $e) { return }
    $k = Get-CardKey $e
    if ($p.CardsGot -contains $k) { [void]$p.CardsGot.Remove($k); $m = "$($p.Name): card for $($k.ToLowerInvariant()) not got yet." }
    else { [void]$p.CardsGot.Add($k); $m = "Card got for $($p.Name) ($($k.ToLowerInvariant()))." }
    Save-AndShow $p $m
}
function Switch-Thanked {
    $p = Get-SelectedPerson; $r = $script:UI.LstPresents.SelectedItem; if (-not $p -or -not $r -or $r.Present.Way -ne 'Got') { return }
    $r.Present.Thanked = -not $r.Present.Thanked
    Save-AndShow $p $(if ($r.Present.Thanked) { "Thank-you sent for $($r.What)." } else { "$($r.What): thank-you still to send." })
}

function Show-MenuOn([Windows.Controls.Button]$Button, [object[]]$Items) {
    <# A small menu under a button: pairs of 'Text', { action }. #>
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    for ($n = 0; $n -lt $Items.Count; $n += 2) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Items[$n]; $mi.Tag = $Items[$n + 1]
        $mi.Add_Click({ $a = $this.Tag; Invoke-Safely { & $a } })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Button; $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}
#endregion SCREEN


# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
$script:StartLook = $script:Settings.Look
$script:Tab = 'Soon'
try {
    Read-People
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1240, $area.Width * 0.7))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(800, $area.Height * 0.8))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'BtnSpending', 'BtnExport', 'BtnBackup', 'BtnAdd', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'DuePanel', 'TxtDue', 'LstTabs', 'CmbGroup',
                   'BtnClearFind', 'TxtFind', 'TxtFindHint', 'EmptyPanel', 'TxtEmpty', 'EmptyButtons', 'BtnEmptyAdd', 'LstPeople', 'TxtPick', 'DetailPanel',
                   'DtInitials', 'DtPicture', 'BtnCard', 'DtName', 'DtGroup', 'DtWhen', 'DtDue', 'DtFacts', 'BtnEdit', 'BtnRemove',
                   'IdeasHead', 'IdeasEmpty', 'LstIdeas', 'BtnAddIdea', 'BtnEditIdea', 'BtnRemoveIdea', 'BtnGotIdea', 'BtnOpenIdea',
                   'PresentsEmpty', 'LstPresents', 'SpendBox', 'TxtSpend', 'BtnAddPresent', 'BtnEditPresent', 'BtnRemovePresent', 'BtnThanked') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Birthdays-And-Presents.png'

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-Person } })
    $ui.BtnEmptyAdd.Add_Click({ Invoke-Safely { Add-Person } })
    $ui.BtnSpending.Add_Click({ Invoke-Safely { Show-Spending } })
    $ui.BtnExport.Add_Click({ Show-MenuOn $ui.BtnExport @('People and birthdays (spreadsheet)...', { Export-PeopleCsv }, 'Every present (spreadsheet)...', { Export-PresentsCsv }, 'Birthdays for your calendar (.ics)...', { Export-Calendar }) })
    $ui.BtnBackup.Add_Click({ Show-MenuOn $ui.BtnBackup @('Save a backup (zip)...', { Save-Backup }, 'Restore a backup...', { Restore-Backup }) })
    $ui.LstTabs.Add_SelectionChanged({ if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }; $script:Tab = $ui.LstTabs.SelectedItem.Key; Invoke-Safely { Show-People } })
    $ui.CmbGroup.Add_SelectionChanged({ if (-not $script:GroupLoading -and $script:UI) { Invoke-Safely { Show-People } } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_TextChanged({ $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; Invoke-Safely { Show-People } })
    $ui.LstPeople.Add_SelectionChanged({ if (-not $script:Loading) { Invoke-Safely { Show-Detail } } })
    $ui.LstPeople.Add_MouseDoubleClick({ Invoke-Safely { Edit-Person } })
    $ui.LstPeople.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { Edit-Person } } elseif ($e.Key -eq 'Delete') { $e.Handled = $true; Invoke-Safely { Remove-Person } } })
    $ui.BtnEdit.Add_Click({ Invoke-Safely { Edit-Person } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Person } })
    $ui.LstIdeas.Add_SelectionChanged({ Update-SubButtons })
    $ui.LstIdeas.Add_MouseDoubleClick({ Invoke-Safely { Edit-Idea } })
    $ui.BtnAddIdea.Add_Click({ Invoke-Safely { Add-Idea } })
    $ui.BtnEditIdea.Add_Click({ Invoke-Safely { Edit-Idea } })
    $ui.BtnRemoveIdea.Add_Click({ Invoke-Safely { Remove-Idea } })
    $ui.BtnGotIdea.Add_Click({ Invoke-Safely { Invoke-GotIdea } })
    $ui.BtnOpenIdea.Add_Click({ $r = $ui.LstIdeas.SelectedItem; if ($r) { Open-Link $r.Idea.Where } })
    $ui.LstPresents.Add_SelectionChanged({ Update-SubButtons })
    $ui.LstPresents.Add_MouseDoubleClick({ Invoke-Safely { Edit-Present } })
    $ui.BtnAddPresent.Add_Click({ Invoke-Safely { Add-Present } })
    $ui.BtnEditPresent.Add_Click({ Invoke-Safely { Edit-Present } })
    $ui.BtnRemovePresent.Add_Click({ Invoke-Safely { Remove-Present } })
    $ui.BtnThanked.Add_Click({ Invoke-Safely { Switch-Thanked } })
    $ui.BtnCard.Add_Click({ Invoke-Safely { Switch-CardGot } })
    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control
            if ($ctrl -and $e.Key -eq 'N') { $e.Handled = $true; Invoke-Safely { Add-Person } }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; $ui.TxtFind.Focus() | Out-Null; $ui.TxtFind.SelectAll() }
            elseif ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                if (-not @($script:People.ToArray() | Where-Object { (New-Row $_).Soon }).Count) { $script:Tab = 'All' }
                Show-People
                if ($env:BAP_TEST_HOOK) { . $env:BAP_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
