<#
  Disk Cleaner - finds what fills your disk and cleans only what you tick.
  Start it with "Disk Cleaner.cmd" (or: powershell -STA -ExecutionPolicy Bypass -File DiskCleaner.ps1).
#>
param(
  [switch]$SelfTest,          # build the window and exit (checks the XAML)
  [switch]$InteractionTest,   # off-screen test of smooth scrolling and tick-moves-down
  [string]$Screenshot = '',   # render a preview with sample data to this PNG and exit
  [string]$PopupScreenshot = '', # render a preview of the clean-done popup to this PNG and exit
  [ValidateSet('', 'Light', 'Dark')][string]$Theme = ''
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
$script:AppDir = $PSScriptRoot
$script:EnginePath = Join-Path $PSScriptRoot 'Engine.ps1'
. $script:EnginePath
$script:Dot = "  $([char]0x00B7)  "   # middle dot, built from its code so the file stays plain ASCII (PS 5.1 reads scripts as ANSI)

# Shared vector app logo (matches build\make-icon.ps1 geometry and gradient).
$script:LogoCanvas = @'
<Canvas Width="100" Height="100">
  <Rectangle Canvas.Left="4" Canvas.Top="4" Width="92" Height="92" RadiusX="22.1" RadiusY="22.1">
    <Rectangle.Fill>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
        <GradientStop Color="#409CFF" Offset="0"/>
        <GradientStop Color="#0063D6" Offset="1"/>
      </LinearGradientBrush>
    </Rectangle.Fill>
  </Rectangle>
  <Ellipse Canvas.Left="17" Canvas.Top="17" Width="66" Height="66" Stroke="#50FFFFFF" StrokeThickness="6.5"/>
  <Path Data="M 50,17 A 33,33 0 1 1 18.99,61.29" Stroke="White" StrokeThickness="6.5" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  <Canvas Width="100" Height="100">
    <Canvas.RenderTransform><RotateTransform Angle="35" CenterX="50" CenterY="50"/></Canvas.RenderTransform>
    <Line X1="50" Y1="28" X2="50" Y2="55" Stroke="White" StrokeThickness="4.5" StrokeStartLineCap="Round" StrokeEndLineCap="Flat"/>
    <Rectangle Canvas.Left="43.5" Canvas.Top="54.5" Width="13" Height="4.5" Fill="White"/>
    <Polygon Points="44,59 56,59 61,74.5 39,74.5" Fill="White"/>
    <Line X1="47.3" Y1="62.5" X2="45.5" Y2="74.5" Stroke="#1473E8" StrokeThickness="1.2"/>
    <Line X1="50" Y1="62.5" X2="50" Y2="74.5" Stroke="#1473E8" StrokeThickness="1.2"/>
    <Line X1="52.7" Y1="62.5" X2="54.5" Y2="74.5" Stroke="#1473E8" StrokeThickness="1.2"/>
  </Canvas>
  <Polygon Points="33.5,30.5 35.1,35.4 40,37 35.1,38.6 33.5,43.5 31.9,38.6 27,37 31.9,35.4" Fill="White"/>
</Canvas>
'@

# The theme's resources are pasted into every window; MergedDictionaries[0] swaps between LightPalette and DarkPalette.
$script:ThemeXml = (Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $PSScriptRoot 'Theme.xaml')).Trim()
$script:CurrentTheme = if ($Theme) { $Theme } else { (Get-Settings).Theme }
if ($script:CurrentTheme -ne 'Light') { $script:CurrentTheme = 'Dark' }
function Set-WindowTheme($Window, [string]$ThemeName) {
  $isDark = ($ThemeName -eq 'Dark')
  $key = if ($isDark) { 'DarkPalette' } else { 'LightPalette' }
  $pal = $Window.Resources[$key]
  if ($pal) {
    if ($Window.Resources.MergedDictionaries.Count -gt 0) { $Window.Resources.MergedDictionaries[0] = $pal }
    else { [void]$Window.Resources.MergedDictionaries.Add($pal) }
  }
  try {
    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper $Window).Handle
    if ($hwnd -ne [IntPtr]::Zero) { [DiskCleaner.NativeWindow]::SetDarkTitleBar($hwnd, $isDark) }
  } catch {}
}
function New-Window([string]$Xaml) {
  [xml]$x = $Xaml.Replace('__THEME__', $script:ThemeXml).Replace('__LOGO__', $script:LogoCanvas)
  $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $x))
  Set-WindowTheme $w $script:CurrentTheme
  $w
}
$NS = 'xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"'

$win = New-Window @"
<Window $NS Title="Disk Cleaner" Width="1260" Height="830" MinWidth="1100" MinHeight="620" WindowStartupLocation="CenterScreen"
        Background="{DynamicResource Bg}" FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13" Foreground="{DynamicResource Ink}" UseLayoutRounding="True">
  <Window.Resources>__THEME__</Window.Resources>
  <Border x:Name="Root" Background="{DynamicResource Bg}" Padding="30,24,30,24">
    <Grid>
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

      <!-- Header -->
      <DockPanel Grid.Row="0" LastChildFill="False">
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal">
          <Viewbox x:Name="AppLogo" Width="56" Height="56" VerticalAlignment="Center" Margin="-2,2,14,0" Effect="{DynamicResource Tiny}">__LOGO__</Viewbox>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Disk Cleaner" FontFamily="{StaticResource Display}" FontSize="30" FontWeight="Bold"/>
            <TextBlock Text="Free up space safely. Nothing is deleted until you choose it." Foreground="{DynamicResource Ink2}" FontSize="14" Margin="1,2,0,0"/>
          </StackPanel>
        </StackPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top" Margin="0,6,0,0">
          <Button x:Name="ProtectBtn" Style="{StaticResource Link}" Content="Protected folders"/>
          <Button x:Name="ShortcutBtn" Style="{StaticResource Link}" Content="Add to desktop"/>
          <CheckBox x:Name="DarkMode" Style="{StaticResource Switch}" Content="Dark mode" VerticalAlignment="Center" Margin="16,0,0,0" ToolTip="Switch between light and dark mode"/>
        </StackPanel>
      </DockPanel>

      <!-- Storage card -->
      <Grid Grid.Row="1" Margin="0,18,0,16">
        <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
        <Grid Margin="24,16,24,18">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <StackPanel>
            <ListBox x:Name="DriveList" Style="{StaticResource Chips}">
              <ListBox.ItemTemplate><DataTemplate><TextBlock Text="{Binding Label}" FontSize="12.5" FontWeight="SemiBold"/></DataTemplate></ListBox.ItemTemplate>
            </ListBox>
            <StackPanel Orientation="Horizontal" Margin="0,14,0,0">
              <TextBlock x:Name="UsageBig" FontFamily="{StaticResource Display}" FontSize="28" FontWeight="SemiBold"/>
              <TextBlock x:Name="UsageSmall" Foreground="{DynamicResource Ink2}" FontSize="15" VerticalAlignment="Bottom" Margin="10,0,0,4"/>
            </StackPanel>
            <ProgressBar x:Name="UsageBar" Style="{StaticResource Bar}" Maximum="100" Margin="0,12,0,0"/>
            <StackPanel x:Name="ScanPanel" Visibility="Collapsed" Margin="0,12,0,0">
              <ProgressBar x:Name="ScanBar" Style="{StaticResource ScanBar}"/>
              <TextBlock x:Name="ScanBannerText" Foreground="{DynamicResource Accent}" FontSize="12" FontWeight="SemiBold" Margin="0,6,0,0" Text="Scanning... drive switching and cleaning are paused until complete."/>
            </StackPanel>
          </StackPanel>
          <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="36,0,0,0" MinWidth="230">
            <Button x:Name="ScanBtn" Style="{StaticResource Primary}" Content="Scan" FontSize="14" Padding="34,9" HorizontalAlignment="Right" Margin="0"/>
            <Button x:Name="ScanAllBtn" Style="{StaticResource Link}" Content="Scan all drives" FontSize="12.5" Padding="4,2" HorizontalAlignment="Right" Margin="0,4,0,0" Visibility="Collapsed"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
              <Grid x:Name="Busy" Width="14" Height="14" Margin="0,0,8,0" Visibility="Collapsed" VerticalAlignment="Center">
                <Ellipse Stroke="{DynamicResource TrackBg}" StrokeThickness="2"/>
                <Ellipse Stroke="{DynamicResource Accent}" StrokeThickness="2" StrokeDashArray="5 14" RenderTransformOrigin="0.5,0.5">
                  <Ellipse.RenderTransform><RotateTransform/></Ellipse.RenderTransform>
                  <Ellipse.Triggers>
                    <EventTrigger RoutedEvent="Loaded"><BeginStoryboard><Storyboard RepeatBehavior="Forever">
                      <DoubleAnimation Storyboard.TargetProperty="(UIElement.RenderTransform).(RotateTransform.Angle)" From="0" To="360" Duration="0:0:0.9"/>
                    </Storyboard></BeginStoryboard></EventTrigger>
                  </Ellipse.Triggers>
                </Ellipse>
              </Grid>
              <TextBlock x:Name="StatusText" Foreground="{DynamicResource Ink2}" FontSize="12.5" MaxWidth="320" TextWrapping="Wrap" TextAlignment="Right" Text="Scan to see what's taking up space."/>
            </StackPanel>
          </StackPanel>
        </Grid>
      </Grid>

      <!-- Content -->
      <TabControl x:Name="Tabs" Grid.Row="2">
        <TabItem Header="Clean up">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="200"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <ListBox x:Name="CatList" Style="{StaticResource Sidebar}">
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <TextBlock DockPanel.Dock="Right" Text="{Binding Detail}" Foreground="{DynamicResource Ink2}" FontSize="12" VerticalAlignment="Center"/>
                  <TextBlock Text="{Binding Name}" FontSize="13.5" TextTrimming="CharacterEllipsis"/>
                </DockPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
            <Grid Grid.Column="1" Margin="16,0,0,0">
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="1.75*" MinHeight="150"/>
                <RowDefinition Height="14"/>
                <RowDefinition Height="*" MinHeight="135"/>
              </Grid.RowDefinitions>
              <DockPanel Grid.Row="0" Margin="2,0,2,10" LastChildFill="False">
                <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center">
                  <Ellipse x:Name="ScopeDot" Width="8" Height="8" Fill="{DynamicResource Ink3}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                  <TextBlock x:Name="ScopeText" FontSize="13" FontWeight="SemiBold" Foreground="{DynamicResource Ink}" VerticalAlignment="Center"/>
                  <TextBlock x:Name="ScopeSub" FontSize="12" Foreground="{DynamicResource Ink2}" VerticalAlignment="Center" Margin="10,0,0,0"/>
                </StackPanel>
              </DockPanel>
              <Grid Grid.Row="1">
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                <Grid Grid.Column="0" Margin="0,0,7,0">
                  <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                  <DockPanel Margin="12,14,6,8">
                    <DockPanel DockPanel.Dock="Top" Margin="8,0,8,2">
                      <Button x:Name="AllSafe" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Select all" Padding="2,2" Margin="0" FontSize="12.5"/>
                      <Ellipse Width="9" Height="9" Fill="{DynamicResource DotSafe}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                      <TextBlock Text="Safe" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
                    </DockPanel>
                    <TextBlock x:Name="SumSafe" DockPanel.Dock="Top" Margin="25,0,8,10" FontSize="12" Foreground="{DynamicResource Ink2}" Text="Rebuilds itself. Ticked for you."/>
                    <Grid>
                      <ListBox x:Name="ListSafe" Style="{StaticResource Rows}" ItemTemplate="{StaticResource ItemRow}"/>
                      <TextBlock x:Name="EmptySafe" Text="Press Scan to begin" Foreground="{DynamicResource Ink3}" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
                    </Grid>
                  </DockPanel>
                </Grid>
                <Grid Grid.Column="1" Margin="7,0,7,0">
                  <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                  <DockPanel Margin="12,14,6,8">
                    <DockPanel DockPanel.Dock="Top" Margin="8,0,8,2">
                      <Button x:Name="AllLikely" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Select all" Padding="2,2" Margin="0" FontSize="12.5"/>
                      <Ellipse Width="9" Height="9" Fill="{DynamicResource DotLikely}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                      <TextBlock Text="Probably safe" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
                    </DockPanel>
                    <TextBlock x:Name="SumLikely" DockPanel.Dock="Top" Margin="25,0,8,10" FontSize="12" Foreground="{DynamicResource Ink2}" Text="Small cost to get back."/>
                    <Grid>
                      <ListBox x:Name="ListLikely" Style="{StaticResource Rows}" ItemTemplate="{StaticResource ItemRow}"/>
                      <TextBlock x:Name="EmptyLikely" Text="Press Scan to begin" Foreground="{DynamicResource Ink3}" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
                    </Grid>
                  </DockPanel>
                </Grid>
                <Grid Grid.Column="2" Margin="7,0,0,0">
                  <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                  <DockPanel Margin="12,14,6,8">
                    <DockPanel DockPanel.Dock="Top" Margin="8,0,8,2">
                      <Button x:Name="AllReview" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Select all" Padding="2,2" Margin="0" FontSize="12.5"/>
                      <Ellipse Width="9" Height="9" Fill="{DynamicResource DotReview}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                      <TextBlock Text="Your call" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
                    </DockPanel>
                    <TextBlock x:Name="SumReview" DockPanel.Dock="Top" Margin="25,0,8,10" FontSize="12" Foreground="{DynamicResource Ink2}" Text="Only you know if you need it."/>
                    <Grid>
                      <ListBox x:Name="ListReview" Style="{StaticResource Rows}" ItemTemplate="{StaticResource ItemRow}"/>
                      <TextBlock x:Name="EmptyReview" Text="Press Scan to begin" Foreground="{DynamicResource Ink3}" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False"/>
                    </Grid>
                  </DockPanel>
                </Grid>
              </Grid>
              <GridSplitter x:Name="CleanSplitter" Grid.Row="2" Style="{StaticResource HSplitter}" HorizontalAlignment="Stretch" VerticalAlignment="Stretch"
                            ResizeDirection="Rows" ResizeBehavior="PreviousAndNext" ToolTip="Drag to resize item lists and details"/>
              <Grid Grid.Row="3">
                <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                <ScrollViewer Margin="20,14,12,14" VerticalScrollBarVisibility="Auto">
                  <StackPanel>
                    <TextBlock x:Name="DetailTitle" FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap" Text="Select an item"/>
                    <TextBlock x:Name="DetailMeta" Foreground="{DynamicResource Ink2}" FontSize="12.5" Margin="0,2,0,6"/>
                    <TextBlock x:Name="DetailReason" TextWrapping="Wrap" LineHeight="19" Text="Click any item to see what it is, why it is safe or not, and exactly which files it covers."/>
                    <TextBlock x:Name="DetailPaths" FontFamily="Cascadia Mono, Consolas" FontSize="11.5" Foreground="{DynamicResource Ink2}" TextWrapping="Wrap" Margin="0,8,0,0"/>
                  </StackPanel>
                </ScrollViewer>
              </Grid>
            </Grid>
          </Grid>
        </TabItem>
        <TabItem Header="Space">
          <Grid>
            <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <TextBlock x:Name="SpaceScopeText" Grid.Row="0" FontSize="12.5" Foreground="{DynamicResource Ink2}" Margin="2,0,0,10"/>
            <Grid Grid.Row="1">
              <Grid.ColumnDefinitions><ColumnDefinition Width="3*" MinWidth="260"/><ColumnDefinition Width="14"/><ColumnDefinition Width="2*" MinWidth="220"/></Grid.ColumnDefinitions>
              <Grid Grid.Column="0">
                <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                <DockPanel Margin="18,16,10,8">
                  <TextBlock DockPanel.Dock="Top" Text="Largest folders" FontSize="15" FontWeight="SemiBold" Margin="2,0,0,8"/>
                  <DataGrid x:Name="TopGrid" IsReadOnly="True" RowHeight="36">
                    <DataGrid.Columns>
                      <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Bytes" Width="85" FontWeight="SemiBold"/>
                      <DataGridTemplateColumn Header="" Width="110" SortMemberPath="Bytes"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                        <ProgressBar Value="{Binding Share}" Maximum="100" Style="{StaticResource Bar}" Height="6"/>
                      </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
                      <DataGridTemplateColumn Header="Folder" Width="*" SortMemberPath="Path"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                        <TextBlock Text="{Binding Path}" Style="{StaticResource Strong}"/>
                      </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
                      <DataGridTemplateColumn Header="Changed" Width="100" SortMemberPath="Changed"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                        <TextBlock Text="{Binding Changed}" Style="{StaticResource Muted}"/>
                      </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
                    </DataGrid.Columns>
                  </DataGrid>
                </DockPanel>
              </Grid>
              <GridSplitter x:Name="SpaceSplitter" Grid.Column="1" Style="{StaticResource VSplitter}" HorizontalAlignment="Stretch" VerticalAlignment="Stretch"
                            ResizeDirection="Columns" ResizeBehavior="PreviousAndNext" ToolTip="Drag to resize folder and file tables"/>
              <Grid Grid.Column="2">
                <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
                <DockPanel Margin="18,16,10,8">
                  <TextBlock DockPanel.Dock="Top" Text="Largest files" FontSize="15" FontWeight="SemiBold" Margin="2,0,0,8"/>
                  <DataGrid x:Name="FilesGrid" IsReadOnly="True" RowHeight="36">
                    <DataGrid.Columns>
                      <DataGridTextColumn Header="Size" Binding="{Binding SizeText}" SortMemberPath="Bytes" Width="85" FontWeight="SemiBold"/>
                      <DataGridTemplateColumn Header="File" Width="*" SortMemberPath="Path"><DataGridTemplateColumn.CellTemplate><DataTemplate>
                        <TextBlock Text="{Binding Path}" Style="{StaticResource Strong}" ToolTip="{Binding Path}"/>
                      </DataTemplate></DataGridTemplateColumn.CellTemplate></DataGridTemplateColumn>
                    </DataGrid.Columns>
                  </DataGrid>
                </DockPanel>
              </Grid>
            </Grid>
          </Grid>
        </TabItem>
        <TabItem Header="Log">
          <Grid>
            <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
            <TextBox x:Name="LogBox" Margin="18,14" IsReadOnly="True" Background="Transparent" BorderThickness="0" FontFamily="Cascadia Mono, Consolas" FontSize="12"
                     Foreground="{DynamicResource Ink2}" CaretBrush="{DynamicResource Ink}" SelectionBrush="{DynamicResource Accent}" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto"/>
          </Grid>
        </TabItem>
      </TabControl>

      <!-- Footer -->
      <Grid Grid.Row="3" Margin="0,18,0,0">
        <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
        <DockPanel Margin="22,12,14,12" LastChildFill="False">
          <StackPanel DockPanel.Dock="Left" VerticalAlignment="Center">
            <TextBlock x:Name="SelText" FontSize="15" FontWeight="SemiBold" Text="Nothing selected"/>
            <TextBlock x:Name="SelSub" FontSize="12" Foreground="{DynamicResource Ink2}" Text="Tick items in the list to clean them."/>
          </StackPanel>
          <Button x:Name="CleanBtn" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Clean" Padding="30,8" IsEnabled="False"/>
          <CheckBox x:Name="TestRun" DockPanel.Dock="Right" Style="{StaticResource Switch}" Content="Test run" VerticalAlignment="Center" Margin="18,0,10,0"/>
          <Button x:Name="NoneBtn" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Clear all"/>
        </DockPanel>
      </Grid>
    </Grid>
  </Border>
</Window>
"@

# Window + taskbar icon: the broom icon unpacked by Disk Cleaner.exe (otherwise PowerShell's own icon would show)
$script:IconPath = Join-Path $PSScriptRoot 'DiskCleaner.ico'
if (Test-Path -LiteralPath $script:IconPath) {
  try {
    $ms = New-Object System.IO.MemoryStream (,[IO.File]::ReadAllBytes($script:IconPath))
    $win.Icon = [Windows.Media.Imaging.BitmapFrame]::Create($ms, [Windows.Media.Imaging.BitmapCreateOptions]::None, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
    $ms.Dispose()
  } catch {}
}

$ui = @{}
foreach ($n in 'Root', 'AppLogo', 'DriveList', 'ScanBtn', 'ScanAllBtn', 'ScanPanel', 'ScanBar', 'ScanBannerText', 'ShortcutBtn', 'ProtectBtn', 'DarkMode',
               'UsageBar', 'UsageBig', 'UsageSmall', 'Busy', 'StatusText', 'Tabs', 'CatList', 'ScopeDot', 'ScopeText', 'ScopeSub', 'CleanSplitter', 'SpaceScopeText', 'SpaceSplitter',
               'ListSafe', 'ListLikely', 'ListReview', 'SumSafe', 'SumLikely', 'SumReview', 'AllSafe', 'AllLikely', 'AllReview', 'EmptySafe', 'EmptyLikely', 'EmptyReview',
               'DetailTitle', 'DetailMeta', 'DetailReason', 'DetailPaths', 'TopGrid', 'FilesGrid', 'LogBox', 'SelText', 'SelSub', 'CleanBtn', 'TestRun', 'NoneBtn') {
  $ui[$n] = $win.FindName($n)
}
$win.Add_SourceInitialized({
  try { [DiskCleaner.NativeWindow]::SetDarkTitleBar((New-Object System.Windows.Interop.WindowInteropHelper $win).Handle, ($script:CurrentTheme -eq 'Dark')) } catch {}
})
function Set-AppTheme([string]$ThemeName, [switch]$Save) {
  $script:CurrentTheme = if ($ThemeName -eq 'Dark') { 'Dark' } else { 'Light' }
  Set-WindowTheme $win $script:CurrentTheme
  $ui.DarkMode.IsChecked = ($script:CurrentTheme -eq 'Dark')
  if ($Save) {
    $s = Get-Settings
    $s.Theme = $script:CurrentTheme
    Save-Settings $s
    Write-Log "Theme changed to $($script:CurrentTheme.ToLowerInvariant()) mode."
  }
}
$ui.DarkMode.IsChecked = ($script:CurrentTheme -eq 'Dark')

# ------------------------------------------------------------------ dialogs (same look as the app)
function Show-AppDialog([string]$Title, [string]$Message, [string]$Primary = 'OK', [string]$Secondary = '', [switch]$Danger) {
  if ($script:Quiet) { $script:LastDialog = "$Title | $Message"; return $true }   # tests: no blocking dialog
  $d = New-Window @"
<Window $NS WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" SizeToContent="Height" Width="480"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner" FontFamily="Segoe UI Variable Text, Segoe UI" Foreground="{DynamicResource Ink}">
  <Window.Resources>__THEME__</Window.Resources>
  <Grid Margin="24">
    <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
    <StackPanel Margin="28,26,26,22">
      <TextBlock x:Name="T" FontFamily="{StaticResource Display}" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock x:Name="M" Margin="0,10,0,0" FontSize="13.5" Foreground="{DynamicResource InkBody}" TextWrapping="Wrap" LineHeight="20"/>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
        <Button x:Name="No" IsCancel="True"/>
        <Button x:Name="Yes" Style="{StaticResource Primary}" IsDefault="True"/>
      </StackPanel>
    </StackPanel>
  </Grid>
</Window>
"@
  $d.FindName('T').Text = $Title; $d.FindName('M').Text = $Message
  $yes = $d.FindName('Yes'); $no = $d.FindName('No')
  $yes.Content = $Primary
  if ($Danger) { $yes.Style = $d.FindResource('Danger') }
  if ($Secondary) { $no.Content = $Secondary } else { $no.Visibility = 'Collapsed' }
  $d.Tag = $false
  $yes.Add_Click({ $d.Tag = $true; $d.Close() }.GetNewClosure())
  $no.Add_Click({ $d.Close() }.GetNewClosure())
  $d.Add_MouseLeftButtonDown({ try { $d.DragMove() } catch {} }.GetNewClosure())
  if ($win.IsLoaded) { $d.Owner = $win }
  [void]$d.ShowDialog()
  [bool]$d.Tag
}

function Show-ProtectedDialog {
  $d = New-Window @"
<Window $NS WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" Width="560" Height="460"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner" FontFamily="Segoe UI Variable Text, Segoe UI" Foreground="{DynamicResource Ink}">
  <Window.Resources>__THEME__</Window.Resources>
  <Grid Margin="24">
    <Border Background="{DynamicResource Card}" BorderBrush="{DynamicResource CardBorder}" BorderThickness="1" CornerRadius="16" Effect="{DynamicResource Soft}"/>
    <DockPanel Margin="28,26,26,22">
      <StackPanel DockPanel.Dock="Top">
        <TextBlock Text="Protected folders" FontFamily="{StaticResource Display}" FontSize="19" FontWeight="SemiBold"/>
        <TextBlock Margin="0,8,0,14" FontSize="13" Foreground="{DynamicResource InkBody}" TextWrapping="Wrap" LineHeight="19"
                   Text="Disk Cleaner never deletes anything inside these folders. System folders, your main user folders and code projects (folders with .git) are always protected, so add projects and anything precious that is not a git project."/>
      </StackPanel>
      <StackPanel DockPanel.Dock="Bottom" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
        <Button x:Name="Add" Content="Add folder..."/>
        <Button x:Name="Del" Content="Remove"/>
        <Button x:Name="Done" Style="{StaticResource Primary}" Content="Done" IsDefault="True"/>
      </StackPanel>
      <Border Background="{DynamicResource Bg}" CornerRadius="10" Padding="4">
        <Grid>
          <ListBox x:Name="L" Style="{StaticResource Sidebar}"/>
          <TextBlock x:Name="Empty" Text="No folders yet" Foreground="{DynamicResource Ink3}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
      </Border>
    </DockPanel>
  </Grid>
</Window>
"@
  # Plain handlers + $script: state (not GetNewClosure, whose separate scope cannot see this script's functions)
  $script:PD = $d; $script:PDList = $d.FindName('L'); $script:PDEmpty = $d.FindName('Empty')
  Update-ProtectedList
  $d.FindName('Add').Add_Click({
      $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
      $dlg.Description = 'Choose a folder Disk Cleaner must never touch'
      if ($dlg.ShowDialog() -eq 'OK') { $s = Get-Settings; $s.Protected = @(@($s.Protected) + $dlg.SelectedPath | Select-Object -Unique); Save-Settings $s; Write-Log "Protected: $($dlg.SelectedPath)"; Update-ProtectedList }
    })
  $d.FindName('Del').Add_Click({
      $p = $script:PDList.SelectedItem
      if ($p) { $s = Get-Settings; $s.Protected = @($s.Protected | Where-Object { $_ -ne $p }); Save-Settings $s; Write-Log "No longer protected: $p"; Update-ProtectedList }
    })
  $d.FindName('Done').Add_Click({ $script:PD.Close() })
  $d.Add_MouseLeftButtonDown({ try { $script:PD.DragMove() } catch {} })
  $d.Owner = $win
  [void]$d.ShowDialog()
}
function Update-ProtectedList {
  $s = Get-Settings
  $script:PDList.ItemsSource = @($s.Protected)
  $script:PDEmpty.Visibility = if (@($s.Protected).Count) { 'Collapsed' } else { 'Visible' }
}

$script:CleanRainTimer = $null
$script:CleanRainState = $null
function New-CleanDoneWindow([long]$FreedBytes, [bool]$IsTest, [string]$DetailText, [switch]$Instant) {
  $d = New-Window @"
<Window $NS WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" SizeToContent="Height" Width="460"
        ShowInTaskbar="False" WindowStartupLocation="CenterOwner" FontFamily="Segoe UI Variable Text, Segoe UI" Foreground="#F5F5F7">
  <Window.Resources>__THEME__</Window.Resources>
  <Grid x:Name="PopupShot">
  <Grid x:Name="PopupRoot" Margin="24">
    <Border Background="#060608" CornerRadius="20">
      <Border.Effect>
        <DropShadowEffect BlurRadius="36" ShadowDepth="6" Direction="270" Opacity="0.6" Color="#000000"/>
      </Border.Effect>
    </Border>
    <Grid x:Name="CardClip" MinHeight="340" Background="#060608">
      <Border IsHitTestVisible="False">
        <Border.Background>
          <RadialGradientBrush Center="0.5,0.42" GradientOrigin="0.5,0.42" RadiusX="0.65" RadiusY="0.65">
            <GradientStop Color="#180A84FF" Offset="0"/>
            <GradientStop Color="#00000000" Offset="1"/>
          </RadialGradientBrush>
        </Border.Background>
      </Border>
      <Canvas x:Name="RainCanvas" IsHitTestVisible="False"/>
      <Border IsHitTestVisible="False">
        <Border.Background>
          <RadialGradientBrush Center="0.5,0.48" GradientOrigin="0.5,0.48" RadiusX="0.58" RadiusY="0.55">
            <GradientStop Color="#EE060608" Offset="0"/>
            <GradientStop Color="#CC060608" Offset="0.48"/>
            <GradientStop Color="#00060608" Offset="0.95"/>
          </RadialGradientBrush>
        </Border.Background>
      </Border>
      <StackPanel Margin="32,34,32,28" HorizontalAlignment="Center" VerticalAlignment="Center">
        <StackPanel x:Name="HeroGroup" HorizontalAlignment="Center">
          <StackPanel.RenderTransform><TranslateTransform X="0" Y="0"/></StackPanel.RenderTransform>
          <Viewbox x:Name="PopupLogo" Width="56" Height="56" HorizontalAlignment="Center">
            <Viewbox.Effect>
              <DropShadowEffect BlurRadius="22" ShadowDepth="0" Direction="270" Opacity="0.4" Color="#0A84FF"/>
            </Viewbox.Effect>
            __LOGO__
          </Viewbox>
          <TextBlock x:Name="PopupTitle" Text="Disk-Cleaner" FontFamily="{StaticResource Display}" FontSize="34" FontWeight="Bold" Foreground="#F5F5F7" HorizontalAlignment="Center" Margin="0,12,0,0"/>
        </StackPanel>
        <StackPanel x:Name="BodyGroup" HorizontalAlignment="Center">
          <StackPanel.RenderTransform><TranslateTransform X="0" Y="0"/></StackPanel.RenderTransform>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0">
            <TextBlock x:Name="AmountNum" FontFamily="{StaticResource Display}" FontSize="28" FontWeight="SemiBold" Foreground="#F5F5F7" VerticalAlignment="Bottom"/>
            <TextBlock x:Name="AmountUnit" FontFamily="Cascadia Mono, Consolas" FontSize="14" Foreground="#A8A8B3" VerticalAlignment="Bottom" Margin="5,0,0,4"/>
            <TextBlock x:Name="AmountLabel" FontFamily="Cascadia Mono, Consolas" FontSize="11" Foreground="#72727E" VerticalAlignment="Bottom" Margin="11,0,0,5"/>
          </StackPanel>
          <TextBlock x:Name="SubMsg" Margin="0,12,0,0" FontSize="12.5" Foreground="#8C8C96" TextAlignment="Center" TextWrapping="Wrap" MaxWidth="360" LineHeight="19"/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,24,0,0">
            <Button x:Name="LogBtn" Content="View log" Margin="0,0,8,0">
              <Button.Template>
                <ControlTemplate TargetType="Button">
                  <Border x:Name="B" Background="#121216" BorderBrush="#2C2C34" BorderThickness="1" CornerRadius="16" Padding="16,7">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#D1D1D8"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#1B1B22"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.75"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Button.Template>
            </Button>
            <Button x:Name="DoneBtn" Style="{StaticResource Primary}" Content="Done" Padding="26,7" Margin="0" IsDefault="True" IsCancel="True"/>
          </StackPanel>
        </StackPanel>
      </StackPanel>
      <Border CornerRadius="20" BorderBrush="#282830" BorderThickness="1" IsHitTestVisible="False"/>
    </Grid>
  </Grid>
  </Grid>
</Window>
"@
  $cardClip = $d.FindName('CardClip')
  $cardClip.Add_SizeChanged({
    param($s, $e)
    $s.Clip = New-Object Windows.Media.RectangleGeometry (New-Object Windows.Rect 0, 0, $s.ActualWidth, $s.ActualHeight), 20, 20
  })

  if ($FreedBytes -le 0) {
    $numVal = 0.0; $decimals = 0; $unitStr = 'KB'; $numText = '0'
  } else {
    $formatted = Format-Size $FreedBytes
    $parts = $formatted -split ' '
    $numText = $parts[0]
    $unitStr = if ($parts.Count -gt 1) { $parts[1] } else { 'B' }
    $numVal = [double]::Parse($numText, [Globalization.CultureInfo]::InvariantCulture)
    $decimals = if ($numText -match '\.') { 1 } else { 0 }
  }
  $amountNum = $d.FindName('AmountNum')
  $amountUnit = $d.FindName('AmountUnit')
  $amountLabel = $d.FindName('AmountLabel')
  $subMsg = $d.FindName('SubMsg')
  $amountNum.Text = $numText
  $amountUnit.Text = $unitStr
  $amountLabel.Text = if ($IsTest) { 'RECLAIMABLE' } else { 'RECLAIMED' }
  $subMsg.Text = $DetailText

  # Build monochrome ASCII rain drops staggered across the card
  $rainCanvas = $d.FindName('RainCanvas')
  $glyphs = '0123456789ACEFTdesnr[]<>/\~*#^'
  $rng = New-Object System.Random 42
  $grad = New-Object Windows.Media.LinearGradientBrush
  $grad.StartPoint = New-Object Windows.Point 0, 0
  $grad.EndPoint = New-Object Windows.Point 0, 1
  [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#00FFFFFF')), 0.0))
  [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#20FFFFFF')), 0.45))
  [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#48FFFFFF')), 0.82))
  [void]$grad.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.ColorConverter]::ConvertFromString('#8CFFFFFF')), 1.0))

  $drops = @()
  for ($i = 0; $i -lt 15; $i++) {
    $chars = for ($j = 0; $j -lt 7; $j++) { $glyphs[$rng.Next($glyphs.Length)] }
    $tb = New-Object Windows.Controls.TextBlock
    $tb.Text = ($chars -join "`n")
    $tb.FontFamily = New-Object Windows.Media.FontFamily 'Cascadia Mono, Consolas'
    $tb.FontSize = 12
    $tb.LineHeight = 18
    $tb.LineStackingStrategy = 'BlockLineHeight'
    $tb.Foreground = $grad
    $x = 14 + $i * 26 + $rng.Next(-5, 6)
    $y = $rng.Next(-70, 270)
    $spd = 1.6 + ($rng.NextDouble() * 1.9)
    [Windows.Controls.Canvas]::SetLeft($tb, $x)
    [Windows.Controls.Canvas]::SetTop($tb, $y)
    [void]$rainCanvas.Children.Add($tb)
    $drops += @{ TB = $tb; X = $x; Y = [double]$y; Speed = $spd; TickCount = 0 }
  }

  $hero = $d.FindName('HeroGroup')
  $body = $d.FindName('BodyGroup')
  $script:CleanRainState = @{
    Drops = $drops; Card = $cardClip; Amount = $amountNum; Target = $numVal; Decimals = $decimals
    FinalText = $numText; Rng = $rng; Glyphs = $glyphs; StartAt = $null; DoneCountUp = $false
  }

  if (-not $Instant) {
    $hero.Opacity = 0; $hero.RenderTransform.Y = 8
    $body.Opacity = 0; $body.RenderTransform.Y = 10
    if ($FreedBytes -gt 0) { $amountNum.Text = if ($decimals -gt 0) { '0.0' } else { '0' } }

    $d.Add_Loaded({
        if (-not $script:CleanRainState) { return }
        $script:CleanRainState.StartAt = [datetime]::UtcNow
        $ease = New-Object Windows.Media.Animation.CubicEase
        $ease.EasingMode = 'EaseOut'

        $sb = New-Object Windows.Media.Animation.Storyboard
        foreach ($spec in @(
          @{ Name = 'HeroGroup'; Prop = 'Opacity'; From = 0.0; To = 1.0; Begin = 0; Dur = 320 },
          @{ Name = 'HeroGroup'; Prop = '(UIElement.RenderTransform).(TranslateTransform.Y)'; From = 8.0; To = 0.0; Begin = 0; Dur = 320 },
          @{ Name = 'BodyGroup'; Prop = 'Opacity'; From = 0.0; To = 1.0; Begin = 180; Dur = 370 },
          @{ Name = 'BodyGroup'; Prop = '(UIElement.RenderTransform).(TranslateTransform.Y)'; From = 10.0; To = 0.0; Begin = 180; Dur = 370 }
        )) {
          $a = New-Object Windows.Media.Animation.DoubleAnimation $spec.From, $spec.To, ([Windows.Duration]([TimeSpan]::FromMilliseconds($spec.Dur)))
          $a.BeginTime = [TimeSpan]::FromMilliseconds($spec.Begin)
          $a.EasingFunction = $ease
          [Windows.Media.Animation.Storyboard]::SetTargetName($a, $spec.Name)
          [Windows.Media.Animation.Storyboard]::SetTargetProperty($a, (New-Object Windows.PropertyPath $spec.Prop))
          [void]$sb.Children.Add($a)
        }
        $sb.Begin($this)

        $script:CleanRainTimer = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Render)
        $script:CleanRainTimer.Interval = [TimeSpan]::FromMilliseconds(40)
        $script:CleanRainTimer.Add_Tick({
            $st = $script:CleanRainState
            if (-not $st) { return }
            $h = [math]::Max(340.0, $st.Card.ActualHeight)
            foreach ($dr in $st.Drops) {
              $dr.Y += $dr.Speed
              if ($dr.Y -gt ($h + 10)) {
                $dr.Y = -130.0
                $nc = for ($j = 0; $j -lt 7; $j++) { $st.Glyphs[$st.Rng.Next($st.Glyphs.Length)] }
                $dr.TB.Text = ($nc -join "`n")
              } elseif ($st.Rng.Next(14) -eq 0) {
                $lines = $dr.TB.Text -split "`n"
                $idx = $st.Rng.Next($lines.Count)
                $lines[$idx] = [string]$st.Glyphs[$st.Rng.Next($st.Glyphs.Length)]
                $dr.TB.Text = ($lines -join "`n")
              }
              [Windows.Controls.Canvas]::SetTop($dr.TB, $dr.Y)
            }
            if (-not $st.DoneCountUp -and $st.Target -gt 0) {
              $ms = ([datetime]::UtcNow - $st.StartAt).TotalMilliseconds
              if ($ms -ge 450) {
                $st.Amount.Text = $st.FinalText
                $st.DoneCountUp = $true
              } elseif ($ms -gt 0) {
                $p = $ms / 450.0
                $eased = 1.0 - [math]::Pow(1.0 - $p, 3)
                $val = $st.Target * $eased
                $fmt = if ($st.Decimals -gt 0) { '0.0' } else { '0' }
                $st.Amount.Text = $val.ToString($fmt, [Globalization.CultureInfo]::InvariantCulture)
              }
            }
          })
        $script:CleanRainTimer.Start()
      })
  }

  $d.Add_Closed({
    if ($script:CleanRainTimer) { $script:CleanRainTimer.Stop(); $script:CleanRainTimer = $null }
    $script:CleanRainState = $null
  })

  $d.Tag = 'done'
  $d.FindName('LogBtn').Add_Click({ $thisWindow = [Windows.Window]::GetWindow($this); $thisWindow.Tag = 'log'; $thisWindow.Close() })
  $d.FindName('DoneBtn').Add_Click({ $thisWindow = [Windows.Window]::GetWindow($this); $thisWindow.Tag = 'done'; $thisWindow.Close() })
  $d.Add_MouseLeftButtonDown({ try { $this.DragMove() } catch {} })
  $d
}

function Show-CleanDoneDialog([long]$FreedBytes, [bool]$IsTest, [string]$Head, [string]$DetailText) {
  if ($script:Quiet) { $script:LastDialog = "$Head | $DetailText"; return }
  $d = New-CleanDoneWindow $FreedBytes $IsTest $DetailText
  if ($win.IsLoaded) { $d.Owner = $win }
  [void]$d.ShowDialog()
  if ($d.Tag -eq 'log') { $ui.Tabs.SelectedIndex = 2 }
}

# ------------------------------------------------------------------ state
$script:Items = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$script:CatFilter = $null
# Three views over the same items: one per safety card. The sidebar category filter applies to all three.
$script:Cols = @(
  @{ Key = 'Safe'; Safety = 'safe'; Hint = 'Rebuilds itself. Ticked for you.' },
  @{ Key = 'Likely'; Safety = 'likely'; Hint = 'Small cost to get back.' },
  @{ Key = 'Review'; Safety = 'review'; Hint = 'Only you know if you need it.' })
foreach ($col in $script:Cols) {
  $col.View = [Windows.Data.ListCollectionView]::new($script:Items)   # ::new, because New-Object unrolls an empty collection into no argument
  $col.List = $ui["List$($col.Key)"]; $col.Sum = $ui["Sum$($col.Key)"]; $col.All = $ui["All$($col.Key)"]; $col.Empty = $ui["Empty$($col.Key)"]
  $col.List.ItemsSource = $col.View
  $col.All.Tag = $col.Safety
}
$script:Cols[0].View.Filter = [Predicate[object]] { param($o) $o.Safety -eq 'safe' -and ((-not $script:CatFilter) -or $o.Category -eq $script:CatFilter) }
$script:Cols[1].View.Filter = [Predicate[object]] { param($o) $o.Safety -eq 'likely' -and ((-not $script:CatFilter) -or $o.Category -eq $script:CatFilter) }
$script:Cols[2].View.Filter = [Predicate[object]] { param($o) $o.Safety -eq 'review' -and ((-not $script:CatFilter) -or $o.Category -eq $script:CatFilter) }
$script:Scanned = $false
$script:DriveCache = @{}
$script:NextCandId = 1
$script:UpdatingDrives = $false
$script:ActiveJobMode = ''

# Registers scanned items into the window (or per-drive cache). Safe items start ticked.
function Add-Results($Candidates) {
  foreach ($c in $Candidates) {
    # Safe items start ticked - but not ones whose size is unknown until they run (they would ask for admin for maybe nothing)
    if ($c.Safety -eq 'safe' -and $c.Action -ne 'Manual' -and $c.Bytes -gt 0) { $c.Selected = $true }
    $script:Items.Add($c)
  }
  $script:Scanned = $true
  $sel = $ui.DriveList.SelectedItem
  if ($sel -and -not $sel.IsAll) {
    $script:DriveCache[$sel.Root] = @{ Scanned = $true; Items = @($script:Items); TopFolders = @(); BigFiles = @(); FilesSeen = 0; Seconds = 0; Denied = 0; ScannedAt = (Get-Date); Summary = "$($script:Items.Count) items" }
  }
  Update-Categories
}

# Per card: "3 items  .  24.8 GB", an empty-state line, and a Select all / Clear link.
function Update-Columns {
  $sel = $ui.DriveList.SelectedItem
  $emptyMsg = if ($script:Scanned) { 'Nothing in this group' }
              elseif ($sel -and $sel.IsAll) { 'Press Scan all to inspect every drive' }
              elseif ($sel) { "Press Scan to inspect $($sel.Root)" }
              else { 'Press Scan to begin' }
  foreach ($col in $script:Cols) {
    $rows = @($col.View)
    $col.Empty.Text = $emptyMsg
    $col.Empty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $col.Sum.Text = if ($rows.Count) { "$($rows.Count) items$($script:Dot)$(Format-Size (($rows | Measure-Object Bytes -Sum).Sum))" } else { $col.Hint }
    $tickable = @($rows | Where-Object { $_.Action -ne 'Manual' })
    $col.All.Content = if ($tickable.Count -and -not ($tickable | Where-Object { -not $_.Selected })) { 'Clear' } else { 'Select all' }
    $col.All.Visibility = if ($tickable.Count) { 'Visible' } else { 'Hidden' }
  }
}
$script:Job = $null

function Write-Log([string]$t) { $line = "{0}   {1}`r`n" -f (Get-Date -Format 'HH:mm:ss'), $t; $ui.LogBox.AppendText($line); $ui.LogBox.ScrollToEnd() }

function Clear-Details {
  $ui.DetailTitle.Text = 'Select an item'
  $ui.DetailMeta.Text = ''
  $ui.DetailReason.Text = 'Click any item to see what it is, why it is safe or not, and exactly which files it covers.'
  $ui.DetailPaths.Text = ''
}

function Get-RealDrives {
  @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object {
      $label = if ($_.VolumeLabel) { $_.VolumeLabel } else { 'Local Disk' }
      $base = "$($_.Name.TrimEnd('\'))  $label"
      [pscustomobject]@{ BaseLabel = $base; Label = $base; Root = $_.Name; IsAll = $false }
    })
}

function Update-Drives {
  $keep = if ($ui.DriveList.SelectedItem) { $ui.DriveList.SelectedItem.Root } else { $env:SystemDrive + '\' }
  $real = @(Get-RealDrives)
  $chips = foreach ($d in $real) {
    $mark = if ($script:DriveCache.ContainsKey($d.Root)) { "  $([char]0x2713)" } else { '' }
    [pscustomobject]@{ BaseLabel = $d.BaseLabel; Label = "$($d.BaseLabel)$mark"; Root = $d.Root; IsAll = $false }
  }
  $allChips = @($chips)
  if ($real.Count -gt 1) {
    $allChips += [pscustomobject]@{ BaseLabel = 'All drives'; Label = 'All drives'; Root = 'ALL'; IsAll = $true }
    $ui.ScanAllBtn.Visibility = 'Visible'
  } else {
    $ui.ScanAllBtn.Visibility = 'Collapsed'
  }
  $script:UpdatingDrives = $true
  try {
    $ui.DriveList.ItemsSource = $allChips
    $ui.DriveList.SelectedItem = ($allChips | Where-Object Root -eq $keep | Select-Object -First 1)
    if (-not $ui.DriveList.SelectedItem -and $allChips.Count) { $ui.DriveList.SelectedIndex = 0 }
  } finally {
    $script:UpdatingDrives = $false
  }
  Switch-DriveView
}

function Update-Usage {
  $sel = $ui.DriveList.SelectedItem
  if (-not $sel) { return }
  if ($sel.IsAll) {
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady })
    if (-not $drives.Count) { return }
    $tot = ($drives | Measure-Object TotalSize -Sum).Sum
    $free = ($drives | Measure-Object AvailableFreeSpace -Sum).Sum
    $used = $tot - $free
    $ui.UsageBar.Value = if ($tot -gt 0) { [math]::Round(100.0 * $used / $tot) } else { 0 }
    $ui.UsageBig.Text = "$(Format-Size $free) available"
    $ui.UsageSmall.Text = "of $(Format-Size $tot)$($script:Dot)$(Format-Size $used) used across $($drives.Count) drives"
    return
  }
  $d = New-Object IO.DriveInfo ($sel.Root)
  if (-not $d.IsReady -or $d.TotalSize -le 0) {
    $ui.UsageBar.Value = 0
    $ui.UsageBig.Text = "$($sel.Root) unavailable"
    $ui.UsageSmall.Text = ''
    return
  }
  $used = $d.TotalSize - $d.AvailableFreeSpace
  $ui.UsageBar.Value = [math]::Round(100.0 * $used / $d.TotalSize)
  $ui.UsageBig.Text = "$(Format-Size $d.AvailableFreeSpace) available"
  $ui.UsageSmall.Text = "of $(Format-Size $d.TotalSize)$($script:Dot)$(Format-Size $used) used"
}

function Switch-DriveView {
  Update-Usage
  $sel = $ui.DriveList.SelectedItem
  $script:Items.Clear()
  $ui.TopGrid.ItemsSource = @()
  $ui.FilesGrid.ItemsSource = @()
  if (-not $sel) {
    $script:Scanned = $false
    Clear-Details; Update-Categories; Update-Selection
    return
  }
  if ($sel.IsAll) {
    $realCount = @(Get-RealDrives).Count
    $cached = @($script:DriveCache.Values)
    if ($cached.Count) {
      $allTop = New-Object System.Collections.Generic.List[object]
      $allBig = New-Object System.Collections.Generic.List[object]
      foreach ($e in $cached) {
        foreach ($c in $e.Items) { $script:Items.Add($c) }
        foreach ($tf in $e.TopFolders) { $allTop.Add($tf) }
        foreach ($bf in $e.BigFiles) { $allBig.Add($bf) }
      }
      $mergedTop = @($allTop | Sort-Object Total -Descending | Select-Object -First 300)
      $mergedBig = @($allBig | Sort-Object Size -Descending | Select-Object -First 150)
      Set-SpaceMap $mergedTop $mergedBig
      $script:Scanned = $true
      $safeSum = ($script:Items | Where-Object Safety -eq 'safe' | Measure-Object Bytes -Sum).Sum
      $ui.ScopeDot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Accent')
      $ui.ScopeText.Text = "Showing combined results ($($cached.Count) of $realCount drives scanned)"
      $ui.ScopeSub.Text = "$($script:Items.Count) items$($script:Dot)$(Format-Size $safeSum) safe"
      $ui.SpaceScopeText.Text = "Showing combined space usage across $($cached.Count) of $realCount drives"
    } else {
      $script:Scanned = $false
      $ui.ScopeDot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Ink3')
      $ui.ScopeText.Text = "All drives ($realCount fixed drives) - not scanned yet"
      $ui.ScopeSub.Text = 'Press Scan all to scan every drive in one pass.'
      $ui.SpaceScopeText.Text = 'No drives scanned yet.'
    }
  } else {
    $root = $sel.Root
    if ($script:DriveCache.ContainsKey($root)) {
      $entry = $script:DriveCache[$root]
      foreach ($c in $entry.Items) { $script:Items.Add($c) }
      Set-SpaceMap $entry.TopFolders $entry.BigFiles
      $script:Scanned = $true
      $ui.ScopeDot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'DotSafe')
      $ui.ScopeText.Text = "Showing results for $($sel.BaseLabel)"
      $ui.ScopeSub.Text = $entry.Summary
      $ui.SpaceScopeText.Text = "Showing space usage for $($sel.BaseLabel)$($script:Dot)$($entry.Summary)"
    } else {
      $script:Scanned = $false
      $ui.ScopeDot.SetResourceReference([Windows.Shapes.Shape]::FillProperty, 'Ink3')
      $ui.ScopeText.Text = "$($sel.BaseLabel) - not scanned yet"
      $ui.ScopeSub.Text = 'Press Scan to inspect this drive. Previously scanned drives stay cached.'
      $ui.SpaceScopeText.Text = "$($sel.BaseLabel) has not been scanned yet."
    }
  }
  if (-not $script:Job) {
    $ui.ScanBtn.Content = if ($sel.IsAll) { 'Scan all' } else { 'Scan' }
  }
  Clear-Details
  Update-Categories
  Update-Selection
}

function Update-Categories {
  $keep = if ($ui.CatList.SelectedItem) { $ui.CatList.SelectedItem.Tag } else { '' }
  $order = 'Caches', 'Leftovers', 'Windows', 'Developer', 'Downloads', 'Duplicates', 'AI models', 'Games', 'Programs', 'Big files', 'Recycle Bin'
  $cats = @([pscustomobject]@{ Name = 'All items'; Detail = $(if ($script:Items.Count) { Format-Size (($script:Items | Measure-Object Bytes -Sum).Sum) } else { '' }); Tag = '' })
  foreach ($g in ($script:Items | Group-Object Category | Sort-Object { $i = [array]::IndexOf($order, $_.Name); if ($i -lt 0) { 99 } else { $i } })) {
    $cats += [pscustomobject]@{ Name = $g.Name; Detail = (Format-Size (($g.Group | Measure-Object Bytes -Sum).Sum)); Tag = $g.Name }
  }
  $ui.CatList.ItemsSource = $cats
  $ui.CatList.SelectedItem = ($cats | Where-Object Tag -eq $keep | Select-Object -First 1)
  if (-not $ui.CatList.SelectedItem) { $ui.CatList.SelectedIndex = 0 }
  Update-Columns
}

function Update-Selection {
  $sel = @($script:Items | Where-Object Selected)
  $bytes = ($sel | Measure-Object Bytes -Sum).Sum
  $adm = @($sel | Where-Object Admin).Count
  if ($sel.Count) {
    $ui.SelText.Text = "$($sel.Count) selected$($script:Dot)$(Format-Size $bytes)"
    $ui.SelSub.Text = if ($adm) { "$adm need administrator permission (Windows asks once)." } else { 'Ready to clean.' }
  } else { $ui.SelText.Text = 'Nothing selected'; $ui.SelSub.Text = 'Tick items in the list to clean them.' }
  $ui.CleanBtn.IsEnabled = ($sel.Count -gt 0 -and -not $script:Job -and -not $script:ActiveJobMode)
  if ($script:Cols) { Update-Columns }
  $ui.CleanBtn.Content = if ($ui.TestRun.IsChecked) { 'Test' } else { 'Clean' }
}

function Set-Busy([bool]$on, [string]$mode = '') {
  $script:ActiveJobMode = if ($on) { $mode } else { '' }
  $ui.Busy.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
  $ui.ScanPanel.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
  if ($on -and $mode -eq 'scan') {
    $ui.ScanBtn.IsEnabled = $true
    $ui.ScanBtn.Content = 'Cancel'
    $ui.ScanBtn.Style = $win.FindResource('Danger')
    $ui.ScanBannerText.Text = 'Scanning... drive switching and cleaning are paused until complete.'
  } elseif ($on -and $mode -eq 'clean') {
    $ui.ScanBtn.IsEnabled = $false
    $ui.ScanBtn.Content = 'Cleaning...'
    $ui.ScanBtn.Style = $win.FindResource('Primary')
    $ui.ScanBannerText.Text = 'Cleaning selected items... controls are paused until complete.'
  } else {
    $ui.ScanBtn.IsEnabled = $true
    $sel = $ui.DriveList.SelectedItem
    $ui.ScanBtn.Content = if ($sel -and $sel.IsAll) { 'Scan all' } else { 'Scan' }
    $ui.ScanBtn.Style = $win.FindResource('Primary')
  }
  foreach ($ctrl in $ui.DriveList, $ui.ScanAllBtn, $ui.NoneBtn, $ui.TestRun, $ui.AllSafe, $ui.AllLikely, $ui.AllReview, $ui.ListSafe, $ui.ListLikely, $ui.ListReview) {
    $ctrl.IsEnabled = -not $on
  }
  Update-Selection
}

function Show-Details($c) {
  if (-not $c) { return }
  $paths = @($c.Paths)
  $drv = if ($paths.Count -and $paths[0] -match '^([A-Za-z]:\\)') { $matches[1] } else { '' }
  $ui.DetailTitle.Text = $c.Title
  $ui.DetailMeta.Text = (@($drv, $c.SafetyText, $(if ($c.Bytes -gt 0) { $c.SizeText } else { 'size is measured when it runs' }), $(if ($c.Admin) { 'needs admin' }), $c.LastUsed) | Where-Object { $_ }) -join $script:Dot
  $ui.DetailReason.Text = $c.Reason
  $ui.DetailPaths.Text = (($paths | Select-Object -First 40) -join "`n") + $(if ($paths.Count -gt 40) { "`n... and $($paths.Count - 40) more" } else { '' })
}

# Runs a script block in a background runspace with the engine loaded; $Sync carries status back to the window.
function Start-Background([scriptblock]$Work, [object[]]$Arguments, [scriptblock]$OnDone, [string]$Mode = 'scan') {
  $sync = [hashtable]::Synchronized(@{ Status = ''; Done = $false; Result = $null; Error = $null })
  $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
  $iss.AuthorizationManager = New-Object System.Management.Automation.AuthorizationManager 'DiskCleaner'
  $rs = [runspacefactory]::CreateRunspace($iss); $rs.ApartmentState = 'STA'; $rs.Open()
  $ps = [PowerShell]::Create(); $ps.Runspace = $rs
  [void]$ps.AddScript({
      param($enginePath, $sync, $work, $arguments)
      try { . $enginePath; $sync.Result = & ([scriptblock]::Create($work)) $sync @arguments }
      catch { $sync.Error = $_.Exception.Message + ' ' + $_.InvocationInfo.PositionMessage }
      finally { $sync.Done = $true }
    }).AddArgument($script:EnginePath).AddArgument($sync).AddArgument($Work.ToString()).AddArgument($Arguments)
  $script:Job = @{ Sync = $sync; PS = $ps; Handle = $ps.BeginInvoke(); OnDone = $OnDone }
  Set-Busy $true $Mode
}

$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(400)
$timer.Add_Tick({
    if ($script:Job) {
      $s = $script:Job.Sync
      $ui.StatusText.Text = if ($s.Status -like 'Scanning*') { '{0}  {1:N0} files' -f $s.Status, [DiskCleaner.Scanner]::FilesSeen } else { $s.Status }
      if ($script:ActiveJobMode -eq 'scan') {
        $ui.ScanBannerText.Text = "$($ui.StatusText.Text)$($script:Dot)Drive switching and cleaning are paused until scan finishes"
      }
      if ($s.Done) {
        $j = $script:Job; $script:Job = $null
        try { $j.PS.EndInvoke($j.Handle) | Out-Null } catch {}
        $j.PS.Runspace.Close(); $j.PS.Dispose()
        Set-Busy $false
        if ($s.Error) { Write-Log "ERROR: $($s.Error)"; $ui.StatusText.Text = 'Something went wrong. See the Log tab.' }
        else { & $j.OnDone $s.Result }
      }
    }
    Update-Selection
  })

function Set-SpaceMap($TopFolders, $BigFiles) {
  $max = [math]::Max([long]1, ($TopFolders | Select-Object -First 1).Total)
  $ui.TopGrid.ItemsSource = @($TopFolders | ForEach-Object { [pscustomobject]@{ Path = $_.Path; Bytes = $_.Total; SizeText = (Format-Size $_.Total); Share = [math]::Round(100.0 * $_.Total / $max); Changed = $(if ($_.Newest.Year -gt 1990) { $_.Newest.ToString('yyyy-MM-dd') } else { '' }) } })
  $ui.FilesGrid.ItemsSource = @($BigFiles | ForEach-Object { [pscustomobject]@{ Path = $_.Path; Bytes = $_.Size; SizeText = (Format-Size $_.Size) } })
}

function Start-ScanDrives([string[]]$Drives) {
  if ($script:Job -or -not $Drives.Count) { return }
  [DiskCleaner.Scanner]::Cancel = $false
  Write-Log "Scanning $($Drives -join ', ')"
  $jobArgs = New-Object System.Collections.ArrayList
  [void]$jobArgs.Add($Drives)
  Start-Background -Mode 'scan' {
    param($sync, $drives)
    $list = @($drives)
    $out = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $list.Count; $i++) {
      if ([DiskCleaner.Scanner]::Cancel) { break }
      $d = $list[$i]
      if ($list.Count -gt 1) { $sync.Status = "Scanning $d (drive $($i + 1) of $($list.Count)) ..." }
      $res = Invoke-Scan $d $sync
      if (-not [DiskCleaner.Scanner]::Cancel) { $out.Add($res) }
    }
    $wasCancelled = [bool][DiskCleaner.Scanner]::Cancel
    [pscustomobject]@{ Results = $out.ToArray(); Cancelled = $wasCancelled }
  } $jobArgs.ToArray() {
    param($res)
    $totalCands = 0; $totalSafe = [long]0
    foreach ($r in $res.Results) {
      foreach ($c in $r.Candidates) {
        $c.Id = $script:NextCandId++
        if ($c.Safety -eq 'safe' -and $c.Action -ne 'Manual' -and $c.Bytes -gt 0) { $c.Selected = $true }
      }
      $summary = "$($r.Candidates.Count) items$($script:Dot)$('{0:N0}' -f $r.Files) files$($script:Dot)$([math]::Round($r.Seconds))s"
      $script:DriveCache[$r.Drive] = @{
        Scanned = $true; Items = @($r.Candidates); TopFolders = @($r.TopFolders); BigFiles = @($r.BigFiles)
        FilesSeen = $r.Files; Seconds = $r.Seconds; Denied = $r.Denied; ScannedAt = (Get-Date); Summary = $summary
      }
      $totalCands += $r.Candidates.Count
      $totalSafe += ($r.Candidates | Where-Object Safety -eq 'safe' | Measure-Object Bytes -Sum).Sum
      Write-Log ('Scan finished for {0}: {1:N0} files in {2:N0} s; {3} folders were not readable (normal without admin rights).' -f $r.Drive, $r.Files, $r.Seconds, $r.Denied)
      foreach ($e in $r.Errors) { Write-Log "Rule problem ($($r.Drive)): $e" }
    }
    if ($res.Cancelled) {
      $ui.StatusText.Text = 'Scan cancelled. Cached drives were kept.'
      Write-Log 'Scan cancelled by user.'
    } else {
      $ui.StatusText.Text = "Found $totalCands items. $(Format-Size $totalSafe) can go right away."
    }
    Update-Drives
  }
}

# ------------------------------------------------------------------ actions
$ui.ScanBtn.Add_Click({
    if ($script:Job) {
      if ($script:ActiveJobMode -eq 'scan') {
        [DiskCleaner.Scanner]::Cancel = $true
        $ui.ScanBtn.IsEnabled = $false
        $ui.ScanBtn.Content = 'Cancelling...'
        $ui.ScanBannerText.Text = 'Cancelling scan...'
      }
      return
    }
    $sel = $ui.DriveList.SelectedItem
    if (-not $sel) { return }
    $targets = if ($sel.IsAll) { @(Get-RealDrives | ForEach-Object Root) } else { @($sel.Root) }
    Start-ScanDrives $targets
  })
$ui.ScanAllBtn.Add_Click({
    if ($script:Job) { return }
    $allChip = @($ui.DriveList.ItemsSource | Where-Object IsAll | Select-Object -First 1)
    if ($allChip) { $ui.DriveList.SelectedItem = $allChip }
    Start-ScanDrives @(Get-RealDrives | ForEach-Object Root)
  })

$ui.CatList.Add_SelectionChanged({
    $script:CatFilter = if ($ui.CatList.SelectedItem) { $ui.CatList.SelectedItem.Tag } else { $null }
    foreach ($col in $script:Cols) { $col.View.Refresh() }
    Update-Columns
  })
# Clicking an item in one card shows its details and clears the highlight in the other two.
foreach ($col in $script:Cols) {
  $col.List.Add_SelectionChanged({
      param($s, $e)
      if (-not $s.SelectedItem) { return }
      foreach ($o in $script:Cols) { if ($o.List -ne $s) { $o.List.SelectedItem = $null } }
      Show-Details $s.SelectedItem
    })
  $col.All.Add_Click({
      param($s, $e)
      $rows = @($script:Cols | Where-Object { $_.Safety -eq $s.Tag } | ForEach-Object { @($_.View) } | Where-Object { $_.Action -ne 'Manual' })
      $on = [bool]($rows | Where-Object { -not $_.Selected })
      foreach ($c in $rows) { $c.Selected = $on }
      Update-Columns
    })
}

# ------------------------------------------------------------------ smooth scrolling
# Lists scroll by pixels (not whole rows) and glide to their target with an ease-out.
$script:ScrollStep = 0.33          # pixels per wheel unit: one notch (120) = about 40 px, a bit less than one row
$script:ScrollEase = 0.16          # share of the remaining distance covered per frame (smaller = softer)
$script:Glide = @{}                # per list: its ScrollViewer and target offset
function Get-ScrollViewer($el) {
  if ($el -is [Windows.Controls.ScrollViewer]) { return $el }
  for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($el); $i++) {
    $r = Get-ScrollViewer ([Windows.Media.VisualTreeHelper]::GetChild($el, $i)); if ($r) { return $r }
  }
  $null
}
function Start-Glide($list, [double]$pixels) {
  $g = $script:Glide[$list.Name]
  if (-not $g) { $sv = Get-ScrollViewer $list; if (-not $sv) { return }; $g = @{ SV = $sv; Target = $sv.VerticalOffset }; $script:Glide[$list.Name] = $g }
  if (-not $script:GlideTimer.IsEnabled) { $g.Target = $g.SV.VerticalOffset }   # the scrollbar may have been dragged meanwhile
  $g.Target = [math]::Max([double]0, [math]::Min($g.SV.ScrollableHeight, $g.Target + $pixels))
  $script:GlideTimer.Start()
}
$script:GlideTimer = New-Object Windows.Threading.DispatcherTimer ([Windows.Threading.DispatcherPriority]::Render)
$script:GlideTimer.Interval = [TimeSpan]::FromMilliseconds(15)
$script:GlideTimer.Add_Tick({
    $busy = $false
    foreach ($g in $script:Glide.Values) {
      $diff = $g.Target - $g.SV.VerticalOffset
      if ([math]::Abs($diff) -lt 0.6) { if ($diff -ne 0) { $g.SV.ScrollToVerticalOffset($g.Target) } }
      else { $g.SV.ScrollToVerticalOffset($g.SV.VerticalOffset + $diff * $script:ScrollEase); $busy = $true }
    }
    if (-not $busy) { $script:GlideTimer.Stop() }
  })
foreach ($list in $ui.ListSafe, $ui.ListLikely, $ui.ListReview, $ui.TopGrid, $ui.FilesGrid) {
  $list.SetValue([Windows.Controls.ScrollViewer]::CanContentScrollProperty, $false)   # pixel scrolling instead of row jumps
  $list.Add_PreviewMouseWheel({ param($s, $e) $e.Handled = $true; Start-Glide $s (-$e.Delta * $script:ScrollStep) })
}

# Ticking an item glides the list down exactly one row and highlights the next item,
# so the next checkbox lands under the mouse: keep clicking the same spot to go down the list.
foreach ($col in $script:Cols) {
  $col.List.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
      param($s, $e)                       # $s = the card's list the checkbox lives in
      $cb = $e.OriginalSource
      if ($cb -isnot [Windows.Controls.CheckBox] -or -not $cb.IsChecked) { return }
      $item = $cb.DataContext
      $rows = @($s.ItemsSource)
      $i = [array]::IndexOf($rows, $item)
      if ($i -lt 0 -or $i -ge $rows.Count - 1) { return }
      $row = $s.ItemContainerGenerator.ContainerFromItem($item)
      $h = if ($row) { $row.ActualHeight } else { 50 }
      $s.SelectedItem = $rows[$i + 1]
      Start-Glide $s $h
    })
}
$ui.NoneBtn.Add_Click({ foreach ($c in $script:Items) { $c.Selected = $false } })
$ui.TestRun.Add_Click({ Update-Selection })
$ui.DarkMode.Add_Click({ Set-AppTheme $(if ($ui.DarkMode.IsChecked) { 'Dark' } else { 'Light' }) -Save })
$ui.DriveList.Add_SelectionChanged({ if (-not $script:UpdatingDrives) { Switch-DriveView } })
$ui.ProtectBtn.Add_Click({ Show-ProtectedDialog })

# Shows what a clean did: frees finished items from the cards and explains anything skipped.
function Show-CleanResult($res) {
  $freed = ($res | Measure-Object FreedBytes -Sum).Sum
  foreach ($r in $res) { Write-Log ('{0,-10} {1}  ->  {2}' -f (Format-Size $r.FreedBytes), $r.Title, $r.Status) }
  $isTest = [bool]($res | Where-Object DryRun)
  $ui.StatusText.Text = if ($isTest) { "Test finished: about $(Format-Size $freed) could be freed." } else { "$(Format-Size $freed) freed." }
  Write-Log $ui.StatusText.Text
  $closeRx = '^Skipped: close (.+) first$'
  $appItems = @($res | Where-Object { $_.Status -match $closeRx })
  $problems = @($res | Where-Object { $_.Status -match '^(Skipped|Blocked|Could not|Error)' -and $_.Status -notmatch $closeRx })
  if (-not $isTest) {
    # Finished items leave the cards and per-drive cache; skipped ones stay ticked, with their reason under the name.
    $doneIds = @($res | Where-Object { $_.Status -notmatch '^(Skipped|Blocked|Could not|Error|Do this yourself|Steam asked)' } | ForEach-Object { [int]$_.Id })
    foreach ($c in @($script:Items | Where-Object { $doneIds -contains $_.Id })) { [void]$script:Items.Remove($c) }
    foreach ($entry in $script:DriveCache.Values) {
      $entry.Items = @($entry.Items | Where-Object { $doneIds -notcontains $_.Id })
    }
    Update-Categories
  }
  Update-Usage
  # Turn process names into the names people know
  $nice = @{ brave = 'Brave'; chrome = 'Chrome'; msedge = 'Edge'; razerwdl = 'Razer Synapse'; RazerAppEngine = 'Razer Synapse'; steam = 'Steam'; olk = 'Outlook'
             EpicGamesLauncher = 'Epic Games Launcher'; copilotapp = 'Copilot'; 'MCHOSE HUB' = 'MCHOSE HUB'; CCleaner = 'CCleaner'; Code = 'VS Code'; 'ms-teams' = 'Teams' }
  $apps = @($appItems | ForEach-Object { [regex]::Match($_.Status, $closeRx).Groups[1].Value -split ', ' } | ForEach-Object { if ($nice[$_]) { $nice[$_] } else { $_ } } | Sort-Object -Unique)
  $appText = if ($apps.Count -gt 1) { ($apps[0..($apps.Count - 2)] -join ', ') + ' and ' + $apps[-1] } else { "$apps" }
  $head = if ($isTest) { "About $(Format-Size $freed) could be freed" } elseif ($freed -gt 0) { "$(Format-Size $freed) freed" } else { 'Nothing was freed this time' }
  $lines = @()
  if ($appItems.Count) { $lines += "$($appItems.Count) item$(if ($appItems.Count -gt 1) { 's' }) belong to apps that are open. Close $appText, then press Clean again." }
  if ($problems.Count) { $lines += "$($problems.Count) item$(if ($problems.Count -gt 1) { 's' }) couldn't be cleaned. The reason is shown under each one." }
  if (-not $lines.Count) { $lines += $(if ($isTest) { 'Nothing was deleted.' } else { 'Everything you selected was cleaned.' }) }
  [void](Show-CleanDoneDialog $freed $isTest $head ($lines -join "`n"))
}

$ui.CleanBtn.Add_Click({
    $sel = @($script:Items | Where-Object Selected)
    if (-not $sel.Count) { return }
    $test = [bool]$ui.TestRun.IsChecked
    $bytes = ($sel | Measure-Object Bytes -Sum).Sum
    $adm = @($sel | Where-Object Admin).Count
    $uni = @($sel | Where-Object { $_.Action -eq 'Uninstall' }).Count
    if ($test) {
      $ok = Show-AppDialog 'Run a test?' "Disk Cleaner will measure what these $($sel.Count) items would free. Nothing is deleted." 'Run test' 'Cancel'
    } else {
      $msg = "This frees about $(Format-Size $bytes) and can't be undone." +
        $(if ($adm) { "`n`n$adm items need administrator permission. Windows will ask once." } else { '' }) +
        $(if ($uni) { "`n`n$uni programs or games will open their own uninstaller." } else { '' }) +
        "`n`nItems that belong to an open app are skipped. Close those apps first for the best result."
      $ok = Show-AppDialog "Delete $($sel.Count) items?" $msg 'Delete' 'Cancel' -Danger
    }
    if (-not $ok) { return }
    Write-Log "$(if ($test) { 'Test run' } else { 'Cleaning' }): $($sel.Count) items"
    $jobArgs = New-Object System.Collections.ArrayList
    [void]$jobArgs.Add($sel); [void]$jobArgs.Add($test)   # the selection must stay ONE argument, not be spread out
    Start-Background -Mode 'clean' { param($sync, $sel, $test) Invoke-Cleanup $sel -DryRun:$test -Sync $sync } $jobArgs.ToArray() { param($res) Show-CleanResult $res }
  })

$ui.ShortcutBtn.Add_Click({
    $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Disk Cleaner.lnk'
    $sc = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    if ($env:DISKCLEANER_EXE -and (Test-Path -LiteralPath $env:DISKCLEANER_EXE)) {
      # Started from Disk Cleaner.exe: point the shortcut at the exe, not at the unpacked scripts.
      $sc.TargetPath = $env:DISKCLEANER_EXE
      $sc.WorkingDirectory = Split-Path $env:DISKCLEANER_EXE
      $sc.IconLocation = "$env:DISKCLEANER_EXE,0"
    } else {
      $sc.TargetPath = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
      $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Join-Path $script:AppDir 'DiskCleaner.ps1')`""
      $sc.WorkingDirectory = $script:AppDir
      $sc.IconLocation = "$env:windir\System32\cleanmgr.exe,0"
    }
    $sc.Description = 'Disk Cleaner'
    $sc.Save()
    Write-Log "Desktop shortcut created: $lnk"
    [void](Show-AppDialog 'Added to your desktop' 'You can now open Disk Cleaner from the "Disk Cleaner" shortcut on your desktop.')
  })

Update-Drives
Write-Log "Ready. Settings and logs: $env:LOCALAPPDATA\DiskCleaner"

# ------------------------------------------------------------------ preview / self-test
function Wait-UI([int]$ms) {
  $end = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $end) {
    $f = New-Object Windows.Threading.DispatcherFrame
    [void]$win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action] { $f.Continue = $false })
    [Windows.Threading.Dispatcher]::PushFrame($f); Start-Sleep -Milliseconds 5
  }
}
if ($InteractionTest) {
  $t = for ($i = 1; $i -le 30; $i++) { New-Candidate 'Caches' "Test item $i" @("C:\x$i") ([long]$i * 100MB) 'safe' 'DeleteContents' }
  $t += New-Candidate 'Games' 'Test game' @('C:\g') 5GB 'review' 'Uninstall'
  $t += New-Candidate 'Leftovers' 'Test leftover' @('C:\l') 1GB 'likely' 'DeleteFolder'
  Add-Results $t
  "auto-tick: safe ticked $(@($t | Where-Object { $_.Safety -eq 'safe' -and $_.Selected }).Count) of 30; probably-safe ticked $(@($t | Where-Object { $_.Safety -eq 'likely' -and $_.Selected }).Count) of 1; your-call ticked $(@($t | Where-Object { $_.Safety -eq 'review' -and $_.Selected }).Count) of 1"
  $script:Items | ForEach-Object { if ($_.Safety -eq 'safe') { $_.Selected = $false } }   # untick so the tick test starts clean
  "cards: Safe=$(@($ui.ListSafe.ItemsSource).Count) Probably=$(@($ui.ListLikely.ItemsSource).Count) YourCall=$(@($ui.ListReview.ItemsSource).Count)"
  $win.WindowStartupLocation = 'Manual'; $win.Left = -32000; $win.ShowInTaskbar = $false; $win.ShowActivated = $false
  $win.Show(); Wait-UI 300
  $sv = Get-ScrollViewer $ui.ListSafe
  # One wheel notch: record the offset over time to prove it glides instead of jumping
  $trace = @(); Start-Glide $ui.ListSafe (-(-120) * $script:ScrollStep)
  for ($k = 0; $k -lt 12; $k++) { Wait-UI 25; $trace += [math]::Round($sv.VerticalOffset, 1) }
  Wait-UI 500
  "wheel notch: glided through $(($trace | Select-Object -Unique).Count) positions to $([math]::Round($sv.VerticalOffset,1)) px (target $([math]::Round(120 * $script:ScrollStep,1)))"
  "  offsets: $($trace -join ', ')"
  # Tick the first visible row's checkbox
  $before = $sv.VerticalOffset
  $row = $ui.ListSafe.ItemContainerGenerator.ContainerFromIndex(3)
  $cb = $null; $q = New-Object System.Collections.Queue; $q.Enqueue($row)
  while ($q.Count -and -not $cb) { $n = $q.Dequeue(); if ($n -is [Windows.Controls.CheckBox]) { $cb = $n } else { for ($j = 0; $j -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($n); $j++) { $q.Enqueue([Windows.Media.VisualTreeHelper]::GetChild($n, $j)) } } }
  $cb.IsChecked = $true
  $cb.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $cb)))
  Wait-UI 800
  "tick row 4: item 4 selected=$($script:Items[3].Selected); highlighted row is now '$($ui.ListSafe.SelectedItem.Title)'; list moved $([math]::Round($sv.VerticalOffset - $before,1)) px (one row = $([math]::Round($row.ActualHeight,1)) px)"
  # Result handling after a clean: done items leave, skipped ones stay, the dialog groups the reasons
  $script:Quiet = $true
  $it = @($script:Items)
  $fakeRes = @(
    [pscustomobject]@{ Id = $it[0].Id; Title = $it[0].Title; FreedBytes = 100MB; Status = 'Done'; DryRun = $false },
    [pscustomobject]@{ Id = $it[1].Id; Title = $it[1].Title; FreedBytes = 0; Status = 'Skipped: close brave first'; DryRun = $false },
    [pscustomobject]@{ Id = $it[2].Id; Title = $it[2].Title; FreedBytes = 0; Status = 'Skipped: close razerwdl, Discord first'; DryRun = $false },
    [pscustomobject]@{ Id = $it[3].Id; Title = $it[3].Title; FreedBytes = 0; Status = 'Could not start the uninstaller: drive missing'; DryRun = $false })
  $n0 = $script:Items.Count
  Show-CleanResult $fakeRes
  "after clean: items $n0 -> $($script:Items.Count); done item removed=$(-not ($script:Items | Where-Object Id -eq $it[0].Id)); skipped kept=$([bool]($script:Items | Where-Object Id -eq $it[1].Id))"
  "dialog: $script:LastDialog"
  # Theme toggle + persistence test (isolated in a temp DataDir so user settings stay intact)
  $origDataDir = $script:DataDir
  $tempDataDir = Join-Path $env:TEMP ("DiskCleaner-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $tempDataDir | Out-Null
  $script:DataDir = $tempDataDir
  try {
    $ui.DarkMode.IsChecked = $false
    $ui.DarkMode.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $ui.DarkMode)))
    Wait-UI 100
    $lightBg = $ui.Root.Background.Color.ToString()
    $lightSaved = (Get-Settings).Theme
    $ui.DarkMode.IsChecked = $true
    $ui.DarkMode.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent, $ui.DarkMode)))
    Wait-UI 100
    $darkBg = $ui.Root.Background.Color.ToString()
    $darkSaved = (Get-Settings).Theme
    $dlgTest = New-Window "<Window $NS Width=`"100`" Height=`"100`"><Window.Resources>__THEME__</Window.Resources><Border x:Name=`"B`" Background=`"{DynamicResource Card}`"/></Window>"
    $dlgCard = $dlgTest.FindName('B').Background.Color.ToString()
    if ($lightBg -ne '#FFF5F5F7' -or $lightSaved -ne 'Light') { throw "Light theme check failed: bg=$lightBg saved=$lightSaved" }
    if ($darkBg -ne '#FF121214' -or $darkSaved -ne 'Dark' -or $dlgCard -ne '#FF1C1C1F') { throw "Dark theme check failed: bg=$darkBg saved=$darkSaved dlgCard=$dlgCard" }
    "theme toggle: light=$lightBg ($lightSaved) -> dark=$darkBg ($darkSaved), dialog card=$dlgCard"
    $pop = New-CleanDoneWindow ([long](48.6 * 1GB)) $false 'Everything you selected was cleaned.' -Instant
    $pTitle = $pop.FindName('PopupTitle').Text
    $pNum = $pop.FindName('AmountNum').Text
    $pUnit = $pop.FindName('AmountUnit').Text
    $pLbl = $pop.FindName('AmountLabel').Text
    $pRain = $pop.FindName('RainCanvas').Children.Count
    $pLogo = $pop.FindName('PopupLogo')
    if ($pTitle -ne 'Disk-Cleaner' -or $pNum -ne '48.6' -or $pUnit -ne 'GB' -or $pLbl -ne 'RECLAIMED' -or $pRain -lt 10 -or -not $pLogo) {
      throw "Clean-done popup check failed: title=$pTitle num=$pNum unit=$pUnit lbl=$pLbl rain=$pRain logo=$([bool]$pLogo)"
    }
    $pop.Close()
    "clean popup: title=$pTitle metric='$pNum $pUnit $pLbl' rainDrops=$pRain logo=$([bool]$pLogo)"
    # Per-drive cache + busy/cancel state + resizable splitter checks
    $d1 = New-Candidate 'Caches' 'C only cache' @('C:\cache') 2GB 'safe' 'DeleteContents'
    $d2 = New-Candidate 'Games' 'D only game' @('D:\game') 8GB 'review' 'Manual'
    $d1.Selected = $true
    $script:DriveCache['C:\'] = @{ Scanned = $true; Items = @($d1); TopFolders = @(); BigFiles = @(); FilesSeen = 10; Seconds = 1; Denied = 0; ScannedAt = (Get-Date); Summary = '1 items . 10 files . 1s' }
    $script:DriveCache['D:\'] = @{ Scanned = $true; Items = @($d2); TopFolders = @(); BigFiles = @(); FilesSeen = 5; Seconds = 1; Denied = 0; ScannedAt = (Get-Date); Summary = '1 items . 5 files . 1s' }
    $script:UpdatingDrives = $true
    $ui.DriveList.ItemsSource = @(
      [pscustomobject]@{ BaseLabel = 'C: Windows'; Label = 'C: Windows'; Root = 'C:\'; IsAll = $false },
      [pscustomobject]@{ BaseLabel = 'D: Data'; Label = 'D: Data'; Root = 'D:\'; IsAll = $false },
      [pscustomobject]@{ BaseLabel = 'All drives'; Label = 'All drives'; Root = 'ALL'; IsAll = $true }
    )
    $ui.DriveList.SelectedIndex = 0
    $script:UpdatingDrives = $false
    Switch-DriveView
    $cCount = $script:Items.Count; $cScope = $ui.ScopeText.Text
    $ui.DriveList.SelectedIndex = 1
    $dCount = $script:Items.Count; $dTitle = $script:Items[0].Title; $dScope = $ui.ScopeText.Text
    $ui.DriveList.SelectedIndex = 2
    $allCount = $script:Items.Count; $allScope = $ui.ScopeText.Text
    $ui.DriveList.SelectedIndex = 0
    $cBackTicked = $script:Items[0].Selected
    Set-Busy $true 'scan'
    $busyScanText = $ui.ScanBtn.Content; $busyPanelVis = $ui.ScanPanel.Visibility; $busyDriveEn = $ui.DriveList.IsEnabled; $busyCleanEn = $ui.CleanBtn.IsEnabled
    Set-Busy $false
    if ($cCount -ne 1 -or $dCount -ne 1 -or $dTitle -ne 'D only game' -or $allCount -ne 2 -or -not $cBackTicked) {
      throw "Drive cache check failed: c=$cCount d=$dCount ($dTitle) all=$allCount cTick=$cBackTicked"
    }
    if ($busyScanText -ne 'Cancel' -or $busyPanelVis -ne 'Visible' -or $busyDriveEn -or $busyCleanEn) {
      throw "Busy lock check failed: btn=$busyScanText panel=$busyPanelVis driveEn=$busyDriveEn cleanEn=$busyCleanEn"
    }
    "drive cache & lock: C='$cScope' ($cCount), D='$dScope' (${dCount}: $dTitle), All='$allScope' ($allCount), cTick=$cBackTicked, busyBtn=$busyScanText, panel=$busyPanelVis"
    $sbCheck = [scriptblock]::Create('$out = New-Object System.Collections.Generic.List[object]; $out.Add([pscustomobject]@{ Drive = "C:\" }); $wasCancelled = [bool][DiskCleaner.Scanner]::Cancel; [pscustomobject]@{ Results = $out.ToArray(); Cancelled = $wasCancelled }')
    $sbRes = & $sbCheck
    if ($sbRes.Results.Count -ne 1 -or $sbRes.Cancelled -ne $false) { throw "Scan result wrapper check failed" }
    "scan wrapper: ok (results=$($sbRes.Results.Count), cancelled=$($sbRes.Cancelled))"
  } finally {
    $script:DataDir = $origDataDir
    Remove-Item -LiteralPath $tempDataDir -Recurse -Force -ErrorAction SilentlyContinue
  }
  $win.Close(); return
}
if ($PopupScreenshot) {
  $d = New-CleanDoneWindow ([long](48.6 * 1GB)) $false 'Everything you selected was cleaned.' -Instant
  $d.WindowStartupLocation = 'Manual'; $d.Left = -32000; $d.Top = 0; $d.ShowInTaskbar = $false; $d.ShowActivated = $false
  $d.Show()
  $d.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
  $root = $d.FindName('PopupShot')
  $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$root.ActualWidth), ([int]$root.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($root)
  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Create($PopupScreenshot); $enc.Save($fs); $fs.Close()
  $d.Close()
  "POPUP PREVIEW saved: $PopupScreenshot"
  return
}
if ($Screenshot) {
  $demo = @(
    (New-Candidate 'Caches' 'Graphics shader caches (NVIDIA / AMD / Intel / DirectX)' @('C:\Users\Alex\AppData\Local\NVIDIA\DXCache') 21.9GB 'safe' 'DeleteContents' -Reason 'Compiled shaders that games and apps rebuild by themselves. The first launch of a game afterwards may stutter for a moment.' -LastUsed 'today'),
    (New-Candidate 'Caches' 'Brave - web/app cache' @('C:\Users\Alex\AppData\Local\BraveSoftware\Brave-Browser\User Data\Default\Cache') 2.9GB 'safe' 'DeleteContents' -LastUsed 'today' -Reason 'Browser-style cache folders the app downloads again as needed.'),
    (New-Candidate 'Leftovers' 'Discord: old version 1.0.9271' @('C:\Users\Alex\AppData\Local\Discord\app-1.0.9271') 478MB 'likely' 'DeleteFolder' -LastUsed '3 days ago' -Reason 'Left over from an update.'),
    (New-Candidate 'Windows' 'Orphaned installer files (60 files)' @('C:\Windows\Installer\137a9435.msp') 14.0GB 'likely' 'InstallerOrphans' -Admin -Reason 'Installers no program uses any more.'),
    (New-Candidate 'Windows' 'Windows Update cleanup' @('C:\Windows\WinSxS') 0 'likely' 'DismCleanup' -Admin -Reason 'Old versions of Windows files replaced by updates.'),
    (New-Candidate 'AI models' 'Model: k2-fsa/OmniVoice' @('C:\x') 5.3GB 'review' 'DeleteFolder' -LastUsed 'today' -Reason 'An AI model.'),
    (New-Candidate 'Games' 'Fortnite (Epic)' @('C:\Program Files\Epic Games\Fortnite') 77.2GB 'review' 'Manual' -LastUsed 'played 15 days ago' -Reason 'Uninstall it in the Epic Games Launcher.'),
    (New-Candidate 'Games' 'Schedule I (Steam)' @('C:\x') 6.3GB 'review' 'Uninstall' -LastUsed 'played 4 months ago' -Reason 'Uninstalls through Steam.'),
    (New-Candidate 'Programs' 'BlueStacks Desktop' @('C:\x') 7.6GB 'review' 'Uninstall' -LastUsed 'opened 7 months ago' -Reason "Runs the program's own uninstaller.")
  )
  foreach ($c in $demo) {
    if ($c.Safety -eq 'safe' -and $c.Action -ne 'Manual' -and $c.Bytes -gt 0) { $c.Selected = $true }
  }
  $demo[3].Selected = $true; $demo[1].Status = 'Done'
  # Space map with folders far above 2 GB, so 64-bit sizes are exercised (this once crashed the app)
  $fake = foreach ($p in @(@('C:\Program Files', 105397245613), @('C:\Users\Alex', 95.8GB), @('C:\Program Files\Epic Games\Fortnite', 77.2GB))) {
    $n = New-Object DiskCleaner.Node; $n.Path = $p[0]; $n.Total = [long]$p[1]; $n.Newest = Get-Date; $n }
  $drvRoot = if ($ui.DriveList.SelectedItem) { $ui.DriveList.SelectedItem.Root } else { 'C:\' }
  $script:DriveCache[$drvRoot] = @{ Scanned = $true; Items = @($demo); TopFolders = @($fake); BigFiles = @(); FilesSeen = 142810; Seconds = 42; Denied = 0; ScannedAt = (Get-Date); Summary = "9 items$($script:Dot)142,810 files$($script:Dot)42s" }
  Update-Drives
  $ui.StatusText.Text = 'Found 9 items. 24.8 GB can go right away.'
  $win.WindowStartupLocation = 'Manual'; $win.Left = -32000; $win.Top = 0; $win.ShowInTaskbar = $false; $win.ShowActivated = $false
  $win.Show()
  $ui.ListSafe.SelectedIndex = 0
  $win.Dispatcher.Invoke([Action] {}, [Windows.Threading.DispatcherPriority]::ApplicationIdle)
  $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$ui.Root.ActualWidth), ([int]$ui.Root.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
  $rtb.Render($ui.Root)
  $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  $fs = [IO.File]::Create($Screenshot); $enc.Save($fs); $fs.Close()
  $win.Close()
  "PREVIEW saved: $Screenshot"
  return
}
if ($SelfTest) { "SELFTEST OK: window built, $(@($ui.Values | Where-Object { $_ }).Count) of $($ui.Count) controls found, drives: $(@($ui.DriveList.ItemsSource).Count), broom icon: $([bool]$win.Icon)"; return }

$timer.Start()
try { [void]$win.ShowDialog() }
catch {
  $f = Join-Path $env:LOCALAPPDATA 'DiskCleaner\crash.txt'
  "$(Get-Date)`r`n$($_ | Out-String)" | Set-Content -LiteralPath $f
  [void][Windows.MessageBox]::Show("Disk Cleaner hit an error and has to close.`n`n$($_.Exception.Message)`n`nDetails: $f", 'Disk Cleaner', 'OK', 'Error')
}
