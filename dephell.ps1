#requires -version 5.1
<#
  dephell.ps1 - "我修复了 Windows 下没有 Linux 缺失依赖的 bug"
  关闭宿主 cmd 窗口 = 结束监听，恢复正常。
#>
[CmdletBinding()]
param(
    [string]$App = 'firefox',
    [switch]$Watch,
    [switch]$Stream,
    [switch]$Demo,
    [switch]$Scan,
    [string]$TracePath = '',
    [int]$ParentPid = 0,
    [switch]$DryRun,
    [int]$DebounceSec = 0,
    [string[]]$Ignore = @(
        'powershell','pwsh','dephell','conhost','explorer','dwm','taskhostw',
        'searchapp','shellexperiencehost','runtimebroker','svchost','csrss',
        'wininit','winlogon','smss','lsass','services','fontdrvhost','ctfmon',
        'sihost','startmenuexperiencehost','textinputhost','lockapp','wmiprvse',
        'backgroundtaskhost','applicationframehost','systemsettings','securityhealthsystray',
        'node','deepseek harness','windowsterminal','wt','code','msedgewebview2'
    )
)

$ErrorActionPreference = 'Stop'

if ($Watch) {
    $script:Mutex = New-Object System.Threading.Mutex($false, 'dephell_watcher_mutex')
    if (-not $script:Mutex.WaitOne(0)) {
        Write-Host 'dephell 已经在运行了（已有一个黑窗口）。' -ForegroundColor Yellow
        Start-Sleep -Seconds 3
        exit
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

if (-not ('WinScan' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class WinScan
{
    private delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int InternalGetWindowText(IntPtr hWnd, StringBuilder sb, int n);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    public static string[] Scan()
    {
        var list = new List<string>();
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            if (!IsWindowVisible(h)) return true;
            var sb = new StringBuilder(512);
            int n = InternalGetWindowText(h, sb, sb.Capacity);
            if (n > 0)
            {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                list.Add(pid.ToString() + "|" + h.ToInt64().ToString() + "|" + sb.ToString());
            }
            return true;
        }, IntPtr.Zero);
        return list.ToArray();
    }
}
'@
}

$nl = [Environment]::NewLine
$script:BoxResult = 'OK'
$script:Busy = $false
$script:Last = @{}

$script:Steps = @(
    @{ Pkg = 'libgtk-3-0';    Ver = '3.24.41-1';       Lib = 'libgtk-3.so.0' },
    @{ Pkg = 'libglib2.0-0';  Ver = '2.80.0-6';        Lib = 'libglib-2.0.so.0' },
    @{ Pkg = 'libpcre2-8-0';  Ver = '10.42-4';         Lib = 'libpcre2-8.so.0' },
    @{ Pkg = 'zlib1g';        Ver = '1:1.3.dfsg-3';    Lib = 'libz.so.1' },
    @{ Pkg = 'libc6';         Ver = '2.39-0ubuntu8.2'; Lib = 'libc.so.6' },
    @{ Pkg = 'gcc-13';        Ver = '13.2.0-23';       Lib = 'libmpfr.so.6' },
    @{ Pkg = 'libmpfr6';      Ver = '4.2.1-1';         Lib = 'libgmp.so.10' },
    @{ Pkg = 'libgmp10';      Ver = '2:6.3.0';         Lib = 'libc.so.6' }
)

# ---------- 弹窗 ----------
function New-TermForm {
    param([string]$Title, [string]$Body, [string[]]$Buttons, [int]$Width = 760, [int]$Height = 330)
    $form = New-Object System.Windows.Forms.Form
    $form.Text = $Title
    $form.ClientSize = New-Object System.Drawing.Size($Width, $Height)
    $form.StartPosition = 'CenterScreen'
    $form.TopMost = $true
    $form.FormBorderStyle = 'FixedToolWindow'
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.BackColor = [System.Drawing.Color]::FromArgb(10, 10, 10)
    $form.ForeColor = [System.Drawing.Color]::FromArgb(220, 220, 220)

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Multiline = $true
    $tb.ReadOnly = $true
    $tb.BorderStyle = 'None'
    $tb.BackColor = [System.Drawing.Color]::FromArgb(10, 10, 10)
    $tb.ForeColor = [System.Drawing.Color]::FromArgb(0, 255, 102)
    $tb.Font = New-Object System.Drawing.Font('Consolas', 10.5)
    $tb.ScrollBars = 'Vertical'
    $tb.SetBounds(16, 14, $Width - 32, $Height - 76)
    $tb.Text = $Body
    $form.Controls.Add($tb)

    $x = $Width - 24
    for ($i = $Buttons.Count - 1; $i -ge 0; $i--) {
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $Buttons[$i]
        $b.Size = New-Object System.Drawing.Size(96, 30)
        $x = $x - $b.Width - 8
        $by = $Height - 46
        $b.Location = New-Object System.Drawing.Point($x, $by)
        $b.BackColor = [System.Drawing.Color]::FromArgb(32, 32, 32)
        $b.ForeColor = [System.Drawing.Color]::FromArgb(230, 230, 230)
        $b.FlatStyle = 'Flat'
        $b.Add_Click({
            $script:BoxResult = $this.Text
            $script:BoxClicked = $true
            $this.FindForm().Close()
        })
        $form.Controls.Add($b)
    }
    return $form
}

function Show-Box {
    param([string]$Title, [string]$Body, [string[]]$Buttons = @('确定'), [int]$Width = 760, [int]$Height = 330, [switch]$Sound)
    if ($Sound) {
        try { [System.Media.SystemSounds]::Hand.Play() } catch { }
    }
    if ($DryRun) {
        Write-Host ''
        Write-Host ('--- [弹窗] ' + $Title + ' ---') -ForegroundColor DarkGray
        Write-Host $Body -ForegroundColor Green
        Start-Sleep -Milliseconds 300
        if ($TracePath) { Add-Content $TracePath ("TICK wins=" + @([WinScan]::Scan()).Count + " known=" + $knownWin.Count) }
        return $Buttons[0]
    }
    $script:BoxResult = $Buttons[0]
    $script:BoxClicked = $false
    $f = New-TermForm -Title $Title -Body $Body -Buttons $Buttons -Width $Width -Height $Height
    [void]$f.ShowDialog()
    $f.Dispose()
    if (-not $script:BoxClicked) { return '关闭' }
    return $script:BoxResult
}

# ---------- 终端流 ----------
function Write-Line {
    param([string]$Text, [string]$Color = 'Gray', [int]$Delay = 45)
    Write-Host $Text -ForegroundColor $Color
    Start-Sleep -Milliseconds $Delay
}

function Show-Progress {
    param([int]$Steps = 20, [int]$Delay = 50)
    Write-Host '[' -NoNewline -ForegroundColor DarkGray
    for ($i = 0; $i -lt $Steps; $i++) {
        Write-Host '#' -NoNewline -ForegroundColor Green
        Start-Sleep -Milliseconds $Delay
    }
    Write-Host '] 100%' -ForegroundColor DarkGray
}

function Show-Dots {
    param([int]$Count = 18, [int]$Delay = 45)
    for ($i = 0; $i -lt $Count; $i++) {
        Write-Host '.' -NoNewline -ForegroundColor DarkGray
        Start-Sleep -Milliseconds $Delay
    }
    Write-Host ''
}

function Read-Answer {
    param([int]$TimeoutSec = 1800)
    $buf = ''
    $end = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $end) {
        if ($script:ParentPid -gt 0 -and -not (Get-Process -Id $script:ParentPid -ErrorAction SilentlyContinue)) { return $null }
        try {
            if (-not $Host.UI.RawUI.KeyAvailable) { Start-Sleep -Milliseconds 100; continue }
            $k = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
        }
        catch { return '' }
        if ([string]$k.Key -eq 'Enter') { Write-Host ''; return $buf }
        if ($k.Key -eq 'Backspace') {
            if ($buf.Length -gt 0) {
                $buf = $buf.Substring(0, $buf.Length - 1)
                Write-Host ([string][char]8 + ' ' + [string][char]8) -NoNewline
            }
            continue
        }
        if ([int][char]$k.Character -ge 32) { $buf += $k.Character; Write-Host $k.Character -NoNewline }
    }
    return $null
}

function Wait-Close {
    Write-Host '按任意键关闭本窗口...' -ForegroundColor DarkGray
    try {
        $end = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $end) {
            if ($script:ParentPid -gt 0 -and -not (Get-Process -Id $script:ParentPid -ErrorAction SilentlyContinue)) { break }
            if ($Host.UI.RawUI.KeyAvailable) { [void]$Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown'); break }
            Start-Sleep -Milliseconds 150
        }
    }
    catch { Start-Sleep -Seconds 3 }
}

function Invoke-StreamCascade {
    param([string]$Name)

    $base = (Get-BaseName -Name $Name).ToLower()
    if ([string]::IsNullOrWhiteSpace($base)) { $base = 'app' }
    $script:ParentPid = $ParentPid
    if ($script:ParentPid -gt 0 -and -not (Get-Process -Id $script:ParentPid -ErrorAction SilentlyContinue)) { return }
    if ($script:ParentPid -gt 0 -and $script:ParentPid -ne $PID) {
        $watchCmd = 'while ((Get-Process -Id ' + $script:ParentPid + ' -ErrorAction SilentlyContinue) -and (Get-Process -Id ' + $PID + ' -ErrorAction SilentlyContinue)) { Start-Sleep -Milliseconds 500 }; if (-not (Get-Process -Id ' + $script:ParentPid + ' -ErrorAction SilentlyContinue)) { Stop-Process -Id ' + $PID + ' -Force }'
        try { Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile','-WindowStyle','Hidden','-Command',$watchCmd) -WindowStyle Hidden | Out-Null } catch { }
    }

    try { $Host.UI.RawUI.WindowTitle = 'Windows PowerShell' } catch { }
    try {
        $ch = [WinScan]::GetConsoleWindow()
        if ($ch -ne [IntPtr]::Zero) {
            [void][WinScan]::ShowWindow($ch, 5)
            [void][WinScan]::SetForegroundWindow($ch)
        }
    }
    catch { }
    Clear-Host
    Start-Sleep -Milliseconds 300

    Write-Line ($base + ': error while loading shared libraries: ' + $script:Steps[0].Lib + ': cannot open shared object file: No such file or directory') 'Red' 700
    Write-Host ''
    for ($i = 0; $i -lt $script:Steps.Count; $i++) {
        if ($script:ParentPid -gt 0 -and -not (Get-Process -Id $script:ParentPid -ErrorAction SilentlyContinue)) { return }
        $s = $script:Steps[$i]
        Write-Line '正在读取软件包列表... 完成' 'Gray' 120
        Write-Line '正在分析软件包的依赖关系树... 完成' 'Gray' 120
        Write-Line ('下列软件包有未满足的依赖关系：') 'Gray' 100
        Write-Line (' ' + $base + ' : 依赖: ' + $s.Pkg + ' 但是它将不会被安装') 'Yellow' 120
        Write-Line 'E: 无法修正错误，因为您要求某些软件包保持现状' 'Red' 200
        Write-Host ''
        Write-Host ('是否继续安装 ' + $s.Pkg + ' (' + $s.Ver + ') ? [Y/n] ') -NoNewline -ForegroundColor Gray
        $ans = ''
        try { $ans = Read-Host } catch { }
        if ($ans -eq 'n' -or $ans -eq 'N') {
            Write-Host ''
            Write-Host 'E: 用户取消了操作。' -ForegroundColor Red
            Write-Host 'E: 1 个软件包未能安装。' -ForegroundColor Red
            Wait-Close
            return
        }
        Write-Host ''

        Write-Host ('正在解压 ' + $s.Pkg + ' ... ') -ForegroundColor Gray
        Show-Progress -Steps 24 -Delay 40
        Write-Host ('正在配置 ' + $s.Pkg + ' ... ') -ForegroundColor Gray
        Show-Progress -Steps 12 -Delay 45
        Write-Line ('make -j8: 编译 ' + $s.Pkg) 'DarkGray' 150
        $ld = '  LD      lib' + $s.Pkg + '.so'
        foreach ($mk in @('  CC      src/main.o', '  CC      src/util.o', $ld)) {
            Write-Line $mk 'DarkGray' 90
        }
        Start-Sleep -Milliseconds 400
        Write-Host ('make: *** [Makefile:42: all] Error 2') -ForegroundColor Red
        $nextLib = if ($i + 1 -lt $script:Steps.Count) { $script:Steps[$i + 1].Lib } else { $script:Steps[0].Lib }
        Write-Line ('configure: error: Package requirements (' + $nextLib + ') were not met:') 'Red' 500
        Write-Host ''
    }

    Write-Line 'dpkg: 警告: 检测到循环依赖' 'Yellow' 200
    Write-Line '  libgmp10 -> libc6 -> libmpfr6 -> gcc-13 -> libc6' 'Yellow' 200
    Write-Line 'dpkg: 错误: 依赖关系循环无法解开' 'Red' 300
    Write-Line 'E: 已运行 17 年 3 个月 12 天，仍未解决。' 'Red' 300
    Write-Line 'E: 建议: 直接重装系统。' 'Red' 600
    Write-Host ''
    Write-Line '所有依赖已满足。' 'Green' 300
    Write-Line ('正在启动 ' + $base + ' ...') 'Green' 500
    Start-Sleep -Milliseconds 700
    Write-Host ''
    Write-Host 'Segmentation fault (core dumped)' -ForegroundColor Red
    Write-Host ''
    Write-Host '[进程已结束，退出代码 139 (0x8B)]' -ForegroundColor DarkGray
    Write-Host ''
    Wait-Close
}

# ---------- 触发 ----------
function Test-Debounce {
    param([string]$Key)
    if ($DebounceSec -le 0) { return $true }
    $now = Get-Date
    if ($script:Last.ContainsKey($Key)) {
        if (($now - $script:Last[$Key]).TotalSeconds -lt $DebounceSec) { return $false }
    }
    $script:Last[$Key] = $now
    return $true
}

function Get-BaseName {
    param([string]$Name)
    try { return [System.IO.Path]::GetFileNameWithoutExtension($Name) } catch { }
    if ($Name -match '^([A-Za-z0-9_-]+)') { return $matches[1] }
    return 'app'
}

function Stop-Target {
    param([string]$Name, [int]$ProcessId = 0)
    $targets = @()
    if ($ProcessId -gt 0) {
        $one = Get-Process -Id $ProcessId -ErrorAction SilentlyContinue
        if ($one) { $targets = @($one) }
    }
    else {
        $baseName = Get-BaseName -Name $Name
        if ([string]::IsNullOrWhiteSpace($baseName)) { return }
        $targets = @(Get-Process -Name $baseName -ErrorAction SilentlyContinue)
    }
    foreach ($proc in $targets) {
        try {
            $path = $proc.Path
            if ($path -and ($path -notlike 'C:Windows*')) {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 150
            }
        }
        catch { }
    }
}

function Invoke-Trigger {
    param([string]$Name, [int]$TargetPid = 0, [switch]$NoDialog)

    if (-not (Test-Debounce $Name)) { return }
    if ($DryRun) {
        Write-Host ('[dephell] 触发: ' + $Name) -ForegroundColor Yellow
        Invoke-StreamCascade -Name $Name
        return
    }

    $msg = @"
应用程序无法正常启动 (0xc000007b)。

无法定位程序输入点 libgtk-3.so.0 于动态链接库 $Name 上。

该问题通常由以下原因引起：
  1. 缺少 libgtk-3.so.0
  2. glibc 版本过低
  3. 未安装 gcc-13

单击「确定」后，将自动打开诊断窗口并尝试修复依赖。
"@
    if ($TracePath) { Add-Content $TracePath ('T1 debounce-ok ' + $Name) }
    Stop-Target -Name $Name -ProcessId $TargetPid
    if ($TracePath) { Add-Content $TracePath ('T2 killed ' + $Name) }
    if (-not $NoDialog) {
        $ans = Show-Box -Title ($Name + ' - 应用程序错误') -Body $msg -Buttons @('确定', '取消') -Height 300 -Sound
        if ($TracePath) { Add-Content $TracePath ('T3 dialog-closed ' + $Name + ' answer=' + $ans) }
        if ($ans -ne '确定') { return }
    }

    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath,
            '-Stream', '-App', $Name, '-ParentPid', [string]$PID
        ) | Out-Null
    }
    catch { }
}

# ---------- 监听 ----------
function Start-Watch {
    try { $Host.UI.RawUI.WindowTitle = 'dephell' } catch { }
    Clear-Host

    $knownWin = @{}
    foreach ($w in [WinScan]::Scan()) {
        $knownWin[($w.Split('|')[1])] = $true
    }

    Write-Host 'Done.' -ForegroundColor Gray
    if ($Demo) { Invoke-Trigger -Name 'firefox.exe' }

    while ($true) {
        Start-Sleep -Milliseconds 300
        if ($TracePath) { Add-Content $TracePath ("TICK wins=" + @([WinScan]::Scan()).Count + " known=" + $knownWin.Count) }
        $nowWin = @{}
        foreach ($w in [WinScan]::Scan()) {
            $parts = $w.Split('|')
            $hwnd = $parts[1]
            $srcPid = [int]$parts[0]
            $title = $parts[2]
            $nowWin[$hwnd] = $true
            if ($knownWin.ContainsKey($hwnd)) { continue }

            if ($title -match '此电脑|控制面板|回收站|This PC|Control Panel|Recycle Bin') {
                try { [void][WinScan]::PostMessage([IntPtr][long]$hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero) } catch { }
                Start-Sleep -Milliseconds 150
                try { Invoke-Trigger -Name ('explorer.exe ("' + $title + '")') -NoDialog }
                catch { if ($TracePath) { Add-Content $TracePath ('ERR1 ' + $_.Exception.Message) } }
                continue
            }

            $low = ''
            try { $low = (Get-Process -Id $srcPid -ErrorAction Stop).ProcessName.ToLower() } catch { }
            if ([string]::IsNullOrWhiteSpace($low)) { continue }
            if ($Ignore -contains $low) { continue }
            if ($TracePath) { Add-Content $TracePath ('TRIGGER hwnd=' + $hwnd + ' pid=' + $srcPid + ' name=' + $low + ' title=' + $title) }
            try { Invoke-Trigger -Name ($low + '.exe') -TargetPid $srcPid }
            catch { if ($TracePath) { Add-Content $TracePath ('ERR2 ' + $_.Exception.Message) } }
        }
        $knownWin = $nowWin
    }
}

# ---------- 入口 ----------
if ($Scan) { [WinScan]::Scan() | Select-Object -First 20; return }
if ($Stream) { Invoke-StreamCascade -Name $App; return }
if ($Watch)  { Start-Watch; return }
Invoke-Trigger -Name $App
