<#
    katalog.ps1 — «Каталог живого open-source» в собственном окне (WPF + WebView2), по духу как WinUtil.

    Лежит рядом с katalog-v2.html. Устанавливать ничего не нужно: при первом запуске скрипт сам
    скачивает WebView2 SDK с nuget.org в %LOCALAPPDATA%\KatalogViewer\webview2 (около 3 МБ).
    Само окно рисует WebView2 Runtime (ставится вместе с Microsoft Edge). Если его нет или
    что-то пошло не так — каталог откроется во внешнем Edge/Chrome в режиме приложения.

    Примеры:
      powershell -ExecutionPolicy Bypass -File .\katalog.ps1
      .\katalog.ps1 -Site https://host/katalog/          # сайт с version.json и файлами
      .\katalog.ps1 -Site https://host/katalog/version.json   # прямая ссылка на манифест
      .\katalog.ps1 -Site D:\Katalog\dist                # локальная или сетевая (UNC) папка-«сайт»
      .\katalog.ps1 -Edge                           # открыть во внешнем Edge/Chrome как приложение
      .\katalog.ps1 -SelfTest                       # проверка запуска без показа окна
#>
[CmdletBinding()]
param(
    [string]$Site = 'https://raw.githubusercontent.com/ignatov2550-maker/katalog/main/',
    [switch]$Edge,
    [switch]$NoUpdate,
    [switch]$SelfTest,
    [switch]$SaveToken,
    [switch]$ClearToken
)

$ErrorActionPreference = 'Stop'

# Windows PowerShell 5.1: если скрипт запустили из PowerShell 7, в PSModulePath попадают пути от 7 —
# из-за этого в 5.1 не находятся встроенные модули (Get-FileHash, Expand-Archive и т. п.)
if ($PSVersionTable.PSEdition -ne 'Core') {
    $sysMods = Join-Path $env:SystemRoot 'system32\WindowsPowerShell\v1.0\Modules'
    $docMods = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Modules'
    $pfMods = Join-Path $env:ProgramFiles 'WindowsPowerShell\Modules'
    $env:PSModulePath = (@($docMods, $pfMods, $sysMods) | Where-Object { Test-Path -LiteralPath $_ }) -join ';'
}

# --- Windows PowerShell 5.1 (STA) ---
$isCore = ($PSVersionTable.PSEdition -eq 'Core')
$isSta = ([Threading.Thread]::CurrentThread.GetApartmentState() -eq [Threading.ApartmentState]::STA)
if ($isCore -or -not $isSta) {
    # WPF + WebView2 (net45) надёжно живут только в Windows PowerShell 5.1 в STA-апартаменте
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argList = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"'))
    if ($Site) { $argList += @('-Site', ('"' + $Site + '"')) }
    if ($Edge) { $argList += '-Edge' }
    if ($NoUpdate) { $argList += '-NoUpdate' }
    if ($SelfTest) { $argList += '-SelfTest' }
    if ($SaveToken) { $argList += '-SaveToken' }
    if ($ClearToken) { $argList += '-ClearToken' }
    $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru -Wait:$SelfTest
    if ($SelfTest) { exit $p.ExitCode }
    exit 0
}

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Html = Join-Path $Root 'katalog-v2.html'

$VerFile = Join-Path $Root 'version.json'
$LogFile = Join-Path $env:TEMP 'katalog-selftest.txt'

# --- токен GitHub (необязательно): включает полную сверку звёзд и дат push при запуске ---
# Порядок поиска: переменные окружения GITHUB_TOKEN / GH_TOKEN, зашифрованный файл
# %LOCALAPPDATA%\KatalogViewer\token.dat (DPAPI, читает только ваш пользователь Windows),
# обычный token.txt рядом, «gh auth token» (если установлен GitHub CLI).
function Get-DpapiToken {
    try {
        $dat = Join-Path $env:LOCALAPPDATA 'KatalogViewer\token.dat'
        if (-not (Test-Path -LiteralPath $dat)) { return '' }
        Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
        $enc = [IO.File]::ReadAllBytes($dat)
        $plain = [System.Security.Cryptography.ProtectedData]::Unprotect($enc, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return ([Text.Encoding]::UTF8.GetString($plain)).Trim()
    } catch { return '' }
}
function Save-DpapiToken([string]$value) {
    $dir = Join-Path $env:LOCALAPPDATA 'KatalogViewer'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Add-Type -AssemblyName System.Security -ErrorAction SilentlyContinue
    $bytes = [Text.Encoding]::UTF8.GetBytes($value.Trim())
    $enc = [System.Security.Cryptography.ProtectedData]::Protect($bytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    [IO.File]::WriteAllBytes((Join-Path $dir 'token.dat'), $enc)
}
function Get-GhToken {
    try { if ($env:GITHUB_TOKEN) { return ([string]$env:GITHUB_TOKEN).Trim() } } catch {}
    try { if ($env:GH_TOKEN) { return ([string]$env:GH_TOKEN).Trim() } } catch {}
    $t = Get-DpapiToken
    if ($t) { return $t }
    try {
        $tf = Join-Path $env:LOCALAPPDATA 'KatalogViewer\token.txt'
        if (Test-Path -LiteralPath $tf) { $t = ((Get-Content -LiteralPath $tf -Raw) -split "`r?`n")[0].Trim(); if ($t) { return $t } }
    } catch {}
    try {
        if (Get-Command gh -ErrorAction SilentlyContinue) {
            $t = (& gh auth token 2>$null | Select-Object -First 1)
            if ($t) { return ([string]$t).Trim() }
        }
    } catch {}
    return ''
}
if ($ClearToken) {
    foreach ($f in @('token.dat', 'token.txt')) {
        $fp = Join-Path $env:LOCALAPPDATA ("KatalogViewer\" + $f)
        if (Test-Path -LiteralPath $fp) { Remove-Item -LiteralPath $fp -Force -ErrorAction SilentlyContinue }
    }
    Write-Output 'Токен удалён из KatalogViewer (token.dat и token.txt).'
    exit 0
}
if ($SaveToken) {
    $sec = Read-Host 'Вставьте токен GitHub (ввод не отображается)' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
    $plain = ([string]$plain).Trim()
    if (-not $plain) { Write-Output 'Пусто — сохранение отменено.'; exit 1 }
    Save-DpapiToken $plain
    $oldTxt = Join-Path $env:LOCALAPPDATA 'KatalogViewer\token.txt'
    if (Test-Path -LiteralPath $oldTxt) { Remove-Item -LiteralPath $oldTxt -Force -ErrorAction SilentlyContinue }
    Write-Output 'Токен сохранён в защищённом виде: DPAPI, расшифровать может только ваш пользователь Windows на этом компьютере.'
    exit 0
}
$GhToken = Get-GhToken

function Say([string]$msg) {
    Write-Output $msg
    try { Add-Content -LiteralPath $LogFile -Value $msg -Encoding UTF8 } catch {}
}
if ($SelfTest) { Remove-Item -LiteralPath $LogFile -Force -ErrorAction SilentlyContinue }

# --- локальная версия и обновление с сайта ---
function Get-LocalVersion {
    if (Test-Path -LiteralPath $VerFile) {
        try { return (Get-Content -LiteralPath $VerFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {}
    }
    return $null
}

function Update-FromSite {
    if ($NoUpdate) { return 'обновление отключено' }
    if (-not $Site) { return 'сайт не указан' }
    $base = $Site.TrimEnd('/')
    $ts = [DateTime]::UtcNow.Ticks

    # источник обновления: http(s)-сайт, прямая ссылка на version.json, file:// или локальная/сетевая папка
    $isLocal = $false
    $localDir = $null
    $localManifest = $null
    $manifestUri = $null
    if ($base -match '^https?://') {
        $manifestUri = if ($base -match '\.json$') { $base } else { "$base/version.json" }
        $fileBase = $manifestUri -replace '/[^/]+$', ''
    } else {
        $lp = $base
        if ($lp -match '^file://') { try { $lp = ([Uri]$lp).LocalPath } catch { $lp = $base } }
        $isLocal = $true
        if (Test-Path -LiteralPath $lp -PathType Leaf) {
            $localManifest = $lp
            $localDir = Split-Path -Parent $lp
        } else {
            $localDir = $lp
            $localManifest = Join-Path $lp 'version.json'
        }
        if (-not (Test-Path -LiteralPath $localManifest)) { return "нет файла манифеста: $localManifest" }
    }

    if ($isLocal) {
        try { $remote = Get-Content -LiteralPath $localManifest -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { return 'не удалось прочитать манифест: ' + $_.Exception.Message }
    } else {
        try { $remote = Invoke-RestMethod -Uri "${manifestUri}?ts=$ts" -TimeoutSec 20 }
        catch { return 'сайт недоступен: ' + $_.Exception.Message }
    }

    $local = Get-LocalVersion
    $isNewer = $false
    if (-not $local -or -not $local.built) { $isNewer = $true }
    elseif ($remote.built) {
        try { $isNewer = ([datetime]$remote.built).ToUniversalTime() -gt ([datetime]$local.built).ToUniversalTime() } catch { $isNewer = $false }
    }
    if (-not $isNewer) { return "версия актуальна: $($local.version)" }

    # файлы из манифеста: витрина + база, с проверкой размера и SHA-256
    $files = @()
    if ($remote.files) { $files = @($remote.files) }
    if (-not $files.Count) { $files = @([pscustomobject]@{ name = 'katalog-v2.html' }) }
    $primaryName = if ($remote.primary) { [string]$remote.primary } else { 'katalog-v2.html' }
    $ordered = @($files | Where-Object { $_.name -eq $primaryName }) + @($files | Where-Object { $_.name -ne $primaryName })

    $staged = @()
    try {
        foreach ($f in $ordered) {
            $rawName = if ($f.name) { [string]$f.name } else { [string]$f.url }
            $name = [IO.Path]::GetFileName($rawName)
            if (-not $name) { throw 'некорректное имя файла в манифесте' }
            $target = Join-Path $Root $name
            $tmp = "$target.new"
            if ($isLocal) {
                $src = Join-Path $localDir $name
                if (-not (Test-Path -LiteralPath $src)) { throw "нет файла $src" }
                Copy-Item -LiteralPath $src -Destination $tmp -Force
            } elseif ($f.url) {
                Invoke-WebRequest -UseBasicParsing -Uri ([string]$f.url) -OutFile $tmp -TimeoutSec 300
            } else {
                Invoke-WebRequest -UseBasicParsing -Uri "$fileBase/${name}?ts=$ts" -OutFile $tmp -TimeoutSec 300
            }
            $size = (Get-Item -LiteralPath $tmp).Length
            if ($f.size -and ($size -ne [int64]$f.size)) { throw "$name : размер $size вместо $($f.size)" }
            if ($f.sha256) {
                $h = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash.ToLower()
                if ($h -ne ([string]$f.sha256).ToLower()) { throw "$name : не совпал SHA-256" }
            }
            $staged += [pscustomobject]@{ Name = $name; Target = $target; Tmp = $tmp; Bak = "$target.bak" }
        }
        # всё скачано и проверено — бэкап и замена
        foreach ($s in $staged) {
            if (Test-Path -LiteralPath $s.Target) { Copy-Item -LiteralPath $s.Target -Destination $s.Bak -Force }
            Move-Item -LiteralPath $s.Tmp -Destination $s.Target -Force
        }
        $ver = [ordered]@{
            schema = 2; channel = $remote.channel; version = $remote.version; built = $remote.built;
            file = 'katalog-v2.html'; primary = 'katalog-v2.html'
        }
        if ($remote.minVersion) { $ver.minVersion = $remote.minVersion }
        if ($remote.notes) { $ver.notes = $remote.notes }
        if ($remote.files) { $ver.files = $remote.files }
        [IO.File]::WriteAllText($VerFile, ($ver | ConvertTo-Json -Depth 6), (New-Object Text.UTF8Encoding($false)))
        return "обновлено до $($remote.version)"
    } catch {
        # откат: вернуть всё, что уже успели заменить, и убрать недокачанные .new
        foreach ($s in $staged) {
            if (Test-Path -LiteralPath $s.Bak) { try { Copy-Item -LiteralPath $s.Bak -Destination $s.Target -Force } catch {} }
            if (Test-Path -LiteralPath $s.Tmp) { Remove-Item -LiteralPath $s.Tmp -Force -ErrorAction SilentlyContinue }
        }
        foreach ($f in $ordered) {
            $rawName = if ($f.name) { [string]$f.name } else { [string]$f.url }
            $tname = [IO.Path]::GetFileName($rawName)
            if ($tname) {
                $leftover = Join-Path $Root "$tname.new"
                if (Test-Path -LiteralPath $leftover) { Remove-Item -LiteralPath $leftover -Force -ErrorAction SilentlyContinue }
            }
        }
        return 'обновление отменено: ' + $_.Exception.Message
    }
}
# --- открыть во внешнем браузере как приложение (запасной путь и кнопка «В браузере») ---
function Open-InBrowserApp {
    $url = ([Uri]$Html).AbsoluteUri
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe')
    )
    foreach ($exe in $candidates) {
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            Start-Process -FilePath $exe -ArgumentList @("--app=$url", '--window-size=1340,900')
            return $true
        }
    }
    Start-Process -FilePath $Html
    return $false
}

function Test-WebViewRuntime {
    $keys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKCU:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
    )
    foreach ($k in $keys) { if (Test-Path $k) { return $true } }
    return $false
}

# --- WebView2 SDK с nuget.org (один раз, в %LOCALAPPDATA%) ---
$CacheDir = Join-Path $env:LOCALAPPDATA 'KatalogViewer\webview2'
$SdkVersions = @('1.0.2903.40', '1.0.4443.33')

function Initialize-WebView2Sdk {
    $core = Join-Path $CacheDir 'Microsoft.Web.WebView2.Core.dll'
    if ((Test-Path -LiteralPath $core) -and (Test-Path -LiteralPath (Join-Path $CacheDir 'Microsoft.Web.WebView2.Wpf.dll'))) { return }
    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $lastErr = ''
    foreach ($v in $SdkVersions) {
        try {
            $zip = Join-Path $env:TEMP "webview2-$v.zip"
            $dir = Join-Path $env:TEMP "webview2-$v"
            $url = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$v/microsoft.web.webview2.$v.nupkg"
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip -TimeoutSec 240
            if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
            Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
            $lib = @('lib\net462', 'lib\net45') | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
            if (-not $lib) { throw 'в пакете нет lib\net462' }
            Copy-Item -Path (Join-Path $lib '*.dll') -Destination $CacheDir -Force
            $arch = if ([Environment]::Is64BitProcess) { 'win-x64' } else { 'win-x86' }
            $loader = Join-Path $dir "runtimes\$arch\native\WebView2Loader.dll"
            if (Test-Path -LiteralPath $loader) { Copy-Item -LiteralPath $loader -Destination $CacheDir -Force }
            Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $core) { return }
        } catch { $lastErr = $_.Exception.Message }
    }
    throw "не удалось скачать WebView2 SDK с nuget.org ($lastErr)"
}

# --- проверяем окружение ---
if (-not (Test-Path -LiteralPath $Html)) {
    Say "Рядом со скриптом нет katalog-v2.html ($Root)"
    if (-not $SelfTest) { [void](Read-Host 'Enter — закрыть') }
    exit 2
}
if ($SelfTest) { Say ('token: ' + $(if ($GhToken) { 'найден (' + $GhToken.Length + ' симв.)' } else { 'не найден' })) }
$siteMsg = Update-FromSite
Say $siteMsg

if ($Edge) {
    [void](Open-InBrowserApp)
    exit 0
}

if (-not (Test-WebViewRuntime)) {
    Say 'WebView2 Runtime не найден — открываю каталог в Edge/Chrome как приложение'
    if (-not $SelfTest) { [void](Open-InBrowserApp) }
    exit 0
}

try {
    Initialize-WebView2Sdk
} catch {
    Say ("WebView2 SDK недоступен ($($_.Exception.Message)) — открываю в Edge/Chrome")
    if (-not $SelfTest) { [void](Open-InBrowserApp) }
    exit 0
}

# --- тихая установка выбранных программ (winget) + ярлыки на рабочем столе ---
function Show-InstallWindow {
    param($Job, [string]$LogFile, [int]$Total)
    $xaml2 = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Установка программ" Width="800" Height="560" MinWidth="560" MinHeight="360"
        WindowStartupLocation="CenterOwner" Background="#EEF1F0">
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#0B7A5C" Padding="14,10">
      <DockPanel>
        <TextBlock Foreground="White" FontWeight="SemiBold" FontSize="15" VerticalAlignment="Center" Text="Тихая установка выбранных программ"/>
        <TextBlock x:Name="Stat" DockPanel.Dock="Right" Foreground="#D9F2EA" FontSize="12" VerticalAlignment="Center" Text=""/>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="#F7F9F8" BorderBrush="#E0E5E2" BorderThickness="0,1,0,0" Padding="12,8">
      <DockPanel LastChildFill="False">
        <TextBlock Foreground="#5D6B65" FontSize="11.5" VerticalAlignment="Center" MaxWidth="480" TextWrapping="Wrap"
                   Text="Установка идёт через winget install --silent. Если система попросит права администратора — подтвердите UAC. Новые ярлыки из меню «Пуск» копируются на рабочий стол."/>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
          <Button x:Name="StopBtn" Content="Остановить" Margin="0,0,8,0" Padding="12,5"/>
          <Button x:Name="CloseBtn" Content="Закрыть" Padding="12,5" IsEnabled="False"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <TextBox x:Name="Log" Margin="12" FontFamily="Consolas" FontSize="12" IsReadOnly="True" TextWrapping="Wrap"
             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Background="White" BorderBrush="#E0E5E2"/>
  </DockPanel>
</Window>
'@
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$xaml2)))
    try { $w.Owner = $win } catch {}
    $logBox = $w.FindName('Log'); $stat = $w.FindName('Stat')
    $closeBtn = $w.FindName('CloseBtn'); $stopBtn = $w.FindName('StopBtn')
    $stat.Text = "0 из $Total"
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(600)
    $timer.Add_Tick({
        try {
            if (Test-Path -LiteralPath $LogFile) {
                $txt = Get-Content -LiteralPath $LogFile -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
                if ($null -ne $txt -and $txt -ne $logBox.Text) { $logBox.Text = $txt; $logBox.ScrollToEnd() }
            }
            $st = $Job.State
            $okCount = ([regex]::Matches([string]$logBox.Text, '(?m)^OK ')).Count
            if ($st -in @('Completed', 'Failed', 'Stopped')) {
                $timer.Stop()
                $closeBtn.IsEnabled = $true
                $stopBtn.IsEnabled = $false
                $stat.Text = "готово: $okCount из $Total"
            } else { $stat.Text = "$okCount из $Total" }
        } catch {}
    })
    $timer.Start()
    $closeBtn.Add_Click({ try { $w.Close() } catch {} })
    $stopBtn.Add_Click({
        try { Stop-Job -Job $Job -ErrorAction SilentlyContinue } catch {}
        try { $timer.Stop() } catch {}
        try { $closeBtn.IsEnabled = $true; $stopBtn.IsEnabled = $false } catch {}
    })
    $w.Add_Closed({ try { $timer.Stop() } catch {} })
    [void]$w.ShowDialog()
    try { Remove-Job -Job $Job -Force -ErrorAction SilentlyContinue } catch {}
}

function Start-CatalogInstall {
    param($Items)
    $names = @($Items | ForEach-Object { [string]$_.name } | Where-Object { $_ })
    if (-not $names.Count) { return }
    $logFile = Join-Path $env:TEMP 'katalog-install.log'
    Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue
    $job = Start-Job -ArgumentList (,$names) -ScriptBlock {
        param($names)
        $log = Join-Path $env:TEMP 'katalog-install.log'
        function Say([string]$m) { Add-Content -LiteralPath $log -Value $m -Encoding UTF8 }
function Find-Id([string]$n) {
          $lines = & winget search --name "$n" --source winget --accept-source-agreements --disable-interactivity 2>$null
          $hdr = $null; $sep = $false; $rows = @()
          foreach ($l in $lines) {
            if (-not $hdr -and $l -match '^\s*Name\s+Id\s+Version') { $hdr = $l; continue }
            if ($l -match '^\s*-{3,}') { $sep = $true; continue }
            if ($sep -and $l.Trim()) { $rows += $l }
          }
          if (-not $rows.Count -or -not $hdr) { return $null }
          $idStart = $hdr.IndexOf('Id'); $verStart = $hdr.IndexOf('Version')
          if ($idStart -lt 0) { return $null }
          $list = @()
          foreach ($r in $rows) {
            if ($r.Length -le $idStart) { continue }
            $id = if ($verStart -gt $idStart -and $r.Length -gt $verStart) { $r.Substring($idStart, $verStart - $idStart).Trim() } else { ($r.Substring($idStart) -split '\s+')[0] }
            $nm = $r.Substring(0, [Math]::Min($idStart, $r.Length)).Trim()
            if ($id) { $list += New-Object psobject -Property @{ Name = $nm; Id = $id } }
          }
          if (-not $list.Count) { return $null }
          $key = ($n -replace '[^\w]', '').ToLower()
          $exact = @($list | Where-Object { $_.Name -and (($_.Name -replace '[^\w]', '').ToLower() -eq $key) })
          if ($exact.Count) { return $exact[0].Id }
          $byId = @($list | Where-Object { $_.Id -match ('(^|\.)' + [regex]::Escape($key) + '$') })
          if ($byId.Count) { return $byId[0].Id }
          return $null
        }
        function Get-LnkSet {
            $roots = @("$env:APPDATA\Microsoft\Windows\Start Menu\Programs", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs")
            $set = @{}
            foreach ($r in $roots) {
                if (Test-Path $r) { Get-ChildItem $r -Recurse -Filter *.lnk -ErrorAction SilentlyContinue | ForEach-Object { $set[$_.FullName] = $true } }
            }
            return $set
        }
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            Say 'ОШИБКА: winget не найден (поставьте «App Installer» из Microsoft Store)'
            return
        }
        Say ("Начало: " + (Get-Date -Format 'HH:mm:ss') + ', программ: ' + $names.Count)
        foreach ($n in $names) {
            Say "== $n"
            $id = Find-Id $n
            if (-not $id) { Say "ПРОПУСК $n"; Say '   не найдено в winget'; continue }
            Say "   winget id: $id"
            $before = Get-LnkSet
            & winget install --id $id --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | ForEach-Object { Say ('   ' + [string]$_) }
            $code = $LASTEXITCODE
            Start-Sleep -Milliseconds 900
            $after = Get-LnkSet
            $new = @($after.Keys | Where-Object { -not $before.ContainsKey($_) })
            $desk = [Environment]::GetFolderPath('Desktop')
            if ($new.Count -gt 0) {
                foreach ($p in $new) {
                    try { Copy-Item -LiteralPath $p -Destination (Join-Path $desk (Split-Path -Leaf $p)) -Force; Say ('   ярлык на рабочем столе: ' + (Split-Path -Leaf $p)) }
                    catch { Say ('   ярлык не скопирован: ' + $_.Exception.Message) }
                }
            } elseif ($code -eq 0) {
                Say '   ярлык в меню «Пуск» не появился — программа может их не создавать'
            }
            if ($code -eq 0) { Say "OK $n" } else { Say "ОШИБКА $n (winget код $code)" }
        }
        Say '— завершено —'
    }
    Show-InstallWindow -Job $job -LogFile $logFile -Total $names.Count
}

# --- WPF-окно ---
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$env:PATH = "$CacheDir;$env:PATH"
[void][Reflection.Assembly]::LoadFrom((Join-Path $CacheDir 'Microsoft.Web.WebView2.Core.dll'))
[void][Reflection.Assembly]::LoadFrom((Join-Path $CacheDir 'Microsoft.Web.WebView2.Wpf.dll'))

$localVer = Get-LocalVersion
$verLabel = if ($localVer -and $localVer.version) { "v$($localVer.version)" } else { '' }

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Каталог живого open-source" Width="1340" Height="900" MinWidth="900" MinHeight="600"
        WindowStartupLocation="CenterScreen" Background="#EEF1F0" UseLayoutRounding="True">
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#0B7A5C" Padding="16,10">
      <DockPanel LastChildFill="True">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock x:Name="Status" Foreground="#D9F2EA" FontSize="12" Margin="0,0,14,0" VerticalAlignment="Center" Text="запуск…"/>
          <Button x:Name="ReloadBtn" Content="⟳ Обновить" Margin="0,0,8,0" Padding="12,5"
                  Background="#0A6A50" Foreground="White" BorderBrush="#0A6A50" ToolTip="Перечитать файл каталога"/>
          <Button x:Name="BrowserBtn" Content="↗ В браузере" Padding="12,5"
                  Background="#0A6A50" Foreground="White" BorderBrush="#0A6A50" ToolTip="Открыть этот же каталог в Edge/Chrome как приложение"/>
        </StackPanel>
        <TextBlock Foreground="White" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"
                   Text="Каталог живого open-source"/>
      </DockPanel>
    </Border>
    <ContentControl x:Name="Host" Focusable="False"/>
  </DockPanel>
</Window>
'@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml]$xaml)))
$status = $win.FindName('Status')
$hostCtl = $win.FindName('Host')
$status.Text = if ($verLabel) { "$verLabel · $siteMsg" } else { $siteMsg }

$state = @{ Inited = $false; Error = ''; Title = ''; NavError = '' }

$udf = Join-Path $env:LOCALAPPDATA 'KatalogViewer\ebwebview'
New-Item -ItemType Directory -Force -Path $udf | Out-Null
$env:WEBVIEW2_USER_DATA_FOLDER = $udf
$envObj = $null
try {
    $envTask = [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::CreateAsync($null, $udf, $null)
    if ($envTask.Wait(30000)) { $envObj = $envTask.Result }
    else { $state.Error = 'CreateAsync: таймаут окружения WebView2' }
} catch { $state.Error = 'CreateAsync: ' + $_.Exception.Message }

$wv = New-Object Microsoft.Web.WebView2.Wpf.WebView2
$hostCtl.Content = $wv

$wv.add_CoreWebView2InitializationCompleted({
    param($sender, $ev)
    if ($SelfTest) { Say ("hwnd-init: success=" + $ev.IsSuccess + " ex=[" + $ev.InitializationException + "]") }
    if (-not $ev.IsSuccess) {
        $ex = $ev.InitializationException
        $state.Error = if ($ex) { (($ex.ToString() -replace '\s+', ' ').Trim()) } else { 'IsSuccess=false, без исключения' }
        try { $status.Text = 'WebView2 не запустился — нажмите «В браузере»' } catch {}
        return
    }
    $core = $wv.CoreWebView2
    try {
        $core.Settings.IsStatusBarEnabled = $false
        $core.Settings.IsSwipeNavigationEnabled = $false
        $core.Settings.IsBuiltInErrorPageEnabled = $true
    } catch {}
    try { $core.SetVirtualHostNameToFolderMapping('katalog.local', $Root, [Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind]::Allow) } catch {}
    $core.add_DownloadStarting({
        param($ds, $de)
        try {
            $leaf = Split-Path -Leaf $de.ResultFilePath
            if ($leaf -match '^(katalog-v2\.html|version\.json)$') { $leaf = "$leaf.download" }
            $de.ResultFilePath = (Join-Path $Root $leaf)
        } catch {}
    })
    $core.add_NewWindowRequested({
        param($ns, $ne)
        try { $ne.Handled = $true; Start-Process $ne.Uri } catch {}
    })
    $core.add_WebMessageReceived({
        param($ws, $we)
        $raw = $we.WebMessageAsJson
        if ($SelfTest) { Say ("page: " + $raw) }
        try {
            $msg = $raw | ConvertFrom-Json
            if ($msg -is [string]) { $msg = $msg | ConvertFrom-Json }
            if ($msg -and $msg.type -eq 'install' -and $msg.items) { Start-CatalogInstall -Items @($msg.items) }
            if ($msg -and $msg.type -eq 'needToken') {
                if ($GhToken) {
                    try {
                        $wv.CoreWebView2.PostWebMessageAsJson((@{ type = 'token'; value = $GhToken } | ConvertTo-Json -Compress))
                        if ($SelfTest) { Say 'token: отправлен странице' }
                    } catch { if ($SelfTest) { Say ('token: ошибка отправки — ' + $_.Exception.Message) } }
                } elseif ($SelfTest) { Say 'token: пуст' }
            }
            if ($msg -and $msg.type -eq 'update') {
                $updRes = Update-FromSite
                try { $status.Text = $updRes } catch {}
                if ($updRes -like 'обновлено*' -and $wv.CoreWebView2) { try { $wv.Reload() } catch {} }
            }
        } catch { if ($SelfTest) { Say ('msg err: ' + $_.Exception.Message) } }
    })
    $core.add_NavigationCompleted({
        param($ns, $ne)
        try {
            if ($ne.IsSuccess) { $status.Text = if ($verLabel) { "$verLabel · готово" } else { 'готово' } }
            else { $state.NavError = [string]$ne.WebErrorStatus; $status.Text = 'страница не загрузилась: ' + $ne.WebErrorStatus }
            $state.Title = $ns.DocumentTitle
        } catch {}
        if ($ne.IsSuccess -and $GhToken) {
            try { $core.PostWebMessageAsJson((@{ type = 'token'; value = $GhToken } | ConvertTo-Json -Compress)) } catch {}
        }
    })
    $state.Inited = $true
    $core.Navigate('https://katalog.local/katalog-v2.html')
})

$win.FindName('ReloadBtn').Add_Click({
    try {
        $res = Update-FromSite
        $status.Text = $res
        if ($wv.CoreWebView2) { $wv.Reload() }
    } catch {}
})
$win.FindName('BrowserBtn').Add_Click({
    [void](Open-InBrowserApp)
})

# прячем консоль, пока открыто окно (как WinUtil)
$consoleHwnd = [IntPtr]::Zero
if (-not $SelfTest) {
    try {
        Add-Type -Namespace KatalogNative -Name Console -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
'@
        $consoleHwnd = [KatalogNative.Console]::GetConsoleWindow()
        if ($consoleHwnd -ne [IntPtr]::Zero) { [KatalogNative.Console]::ShowWindow($consoleHwnd, 0) | Out-Null }
    } catch {}
}

$win.Add_Loaded({
    try {
        if ($SelfTest) { Say ("Loaded: envObj=" + [bool]$envObj + " hwnd=" + $wv.Handle) }
        if ($envObj) { [void]$wv.EnsureCoreWebView2Async($envObj) } else { [void]$wv.EnsureCoreWebView2Async() }
    } catch { $state.Error = 'EnsureCoreWebView2Async: ' + $_.Exception.Message }
})

if ($SelfTest) {
    $win.ShowInTaskbar = $false
    $win.WindowStartupLocation = 'Manual'
    $win.Left = 40
    $win.Top = 40
    $win.Width = 1100
    $win.Height = 700
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromSeconds(12)
    $timer.Add_Tick({
        $timer.Stop()
        Say ("selftest: inited=" + $state.Inited + " title=[" + $state.Title + "] nav=" + $state.NavError + " err=" + $state.Error)
        try { $win.Close() } catch {}
    })
    $timer.Start()
    $probe = New-Object System.Windows.Threading.DispatcherTimer
    $probe.Interval = [TimeSpan]::FromSeconds(8)
    $probe.Add_Tick({
        $probe.Stop()
        try {
            if ($wv.CoreWebView2) {
                $js = "window.chrome.webview.postMessage(JSON.stringify({cards: document.querySelectorAll('.card').length, rows: document.querySelectorAll('.lrow').length, tabs: document.querySelectorAll('[data-col]').length, saved: (function(){ try { return localStorage.getItem('katalog.v2.state') ? 1 : 0 } catch(e) { return 'no-ls' } })(), toast: (document.getElementById('toast') ? document.getElementById('toast').textContent : ''), banner: (function(){var b=document.getElementById('updBanner'); return (b && !b.hidden) ? b.textContent.slice(0,90) : '';})(), hash: location.hash, token: (window.__katalogTokenSet ? 1 : 0)}))"
                [void]$wv.CoreWebView2.ExecuteScriptAsync($js)
            }
        } catch { Say ('probe err: ' + $_.Exception.Message) }
    })
    $probe.Start()
}

$win.ShowDialog() | Out-Null

if ($SelfTest) {
    try { $wv.Dispose() } catch {}
    Start-Sleep -Milliseconds 900
    if (-not $state.Inited) { exit 3 }
    if ($state.NavError) { exit 4 }
    exit 0
}
if ($consoleHwnd -ne [IntPtr]::Zero) {
    try { [KatalogNative.Console]::ShowWindow($consoleHwnd, 5) | Out-Null } catch {}
}
