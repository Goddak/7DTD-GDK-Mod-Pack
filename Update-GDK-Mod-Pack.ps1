#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$GamePath = '', [switch]$Force, [switch]$Check,
    [switch]$Version, [switch]$Help, [switch]$NoPause,
    # Test-only: a directory/file feed or http://127.0.0.1:<port> base. Never a remote API override.
    [string]$ApiBase = '', [string]$TestTempRoot = '', [string]$TestLogPath = '',
    [ValidateSet('None','AfterBackup','AfterInstall')][string]$TestFailure = 'None',
    [switch]$TestGameRunning, [ValidateRange(1,32)][int]$TestFailureMod = 2
)
# OWNER CONFIGURATION: change only this repository value before distributing the updater.
$Repository = 'Goddak/7DTD-GDK-Mod-Pack'
$UpdaterVersion = '1.2.0'
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$script:ExitCode = 0
$script:LogPath = Join-Path $PSScriptRoot 'Update-GDK-Mod-Pack.log'
$script:FeedRoot = ''
$script:TestOrigin = $null
$script:IsTest = -not [string]::IsNullOrWhiteSpace($ApiBase)
$script:FailureCode = 3
$script:PackFolders = @()
$script:Step = 'startup'; $script:Resource = $PSScriptRoot
$script:FailureStep = ''; $script:FailureResource = ''; $script:FileVerificationError = $null
$script:MaxZip = 64MB
$script:MaxFile = 8MB
$script:MaxExpanded = 128MB
$script:Utf8 = [System.Text.UTF8Encoding]::new($false)

function Say([string]$Message, [string]$Colour = 'Cyan') {
    Write-Host $Message -ForegroundColor $Colour
    [IO.File]::AppendAllText($script:LogPath, ([DateTime]::UtcNow.ToString('s') + 'Z ' + $Message + [Environment]::NewLine), $script:Utf8)
}
function Set-Step([string]$Name,[string]$Resource='') { $script:Step = $Name; $script:Resource = $Resource }
function Write-Diagnostic($Record,[string]$Step=$script:Step,[string]$Resource=$script:Resource) {
    if (-not $script:FailureStep) { $script:FailureStep = $Step; $script:FailureResource = $Resource }
    $cause = $Record.Exception
    while ($null -ne $cause.InnerException) { $cause = $cause.InnerException }
    Write-Host ('Underlying cause: ' + $cause.GetType().FullName + ': ' + $cause.Message) -ForegroundColor Red
    Write-Host ('Step: ' + $Step + '; file/folder: ' + $Resource) -ForegroundColor Yellow
    Write-Host ('Log: ' + $script:LogPath) -ForegroundColor Yellow
    $detail = [DateTime]::UtcNow.ToString('s') + 'Z FAILURE step=' + $Step + '; resource=' + $Resource + [Environment]::NewLine + $Record.Exception.ToString() + [Environment]::NewLine + 'PowerShell stack: ' + $Record.ScriptStackTrace + [Environment]::NewLine + ($Record | Format-List * -Force | Out-String) + [Environment]::NewLine
    try { [IO.File]::AppendAllText($script:LogPath,$detail,$script:Utf8) } catch { Write-Host ('Cannot write diagnostic log: ' + $_.Exception.Message) -ForegroundColor Red }
}
function Fail([int]$Code,[string]$Message,[Exception]$Cause=$null) {
    $script:FailureCode = $Code
    throw [InvalidOperationException]::new($Message,$Cause)
}
function Full([string]$Path) { return [IO.Path]::GetFullPath($Path) }
function Assert-NotLive([string]$Path) {
    $p = (Full $Path).Replace('\','/')
    if ($p -match '/\.local/share/7dtd-tools/(server|events-test)(/|$)') { Fail 4 'Refused a protected server/data path. This tool updates clients only.' }
}
function Assert-Plain([string]$Path) {
    Assert-NotLive $Path
    $p = Full $Path
    while ($p) {
        if (Test-Path -LiteralPath $p) {
            $item = Get-Item -LiteralPath $p -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 4 'Refused a junction/symlink. Select the physical game folder.' }
        }
        $parent = [IO.Directory]::GetParent($p)
        if ($null -eq $parent) { break }
        $p = $parent.FullName
    }
}
function Assert-PlainTree([string]$Path) {
    Assert-Plain $Path
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $stack = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $stack.Push(([IO.DirectoryInfo]::new($Path)))
    while ($stack.Count -gt 0) {
        foreach ($item in $stack.Pop().GetFileSystemInfos()) {
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { Fail 4 'A mod/backup contains a junction or symlink; no change was made.' }
            if ($item -is [IO.DirectoryInfo]) { $stack.Push($item) }
        }
    }
}
function Assert-Stopped {
    if ($TestGameRunning -or @(Get-Process -Name '7DaysToDie','7DaysToDie.exe' -ErrorAction SilentlyContinue).Count -gt 0) {
        Fail 2 '7 Days To Die is running. Close the game completely, then run the updater again.'
    }
}
function Read-VersionXml([string]$Path, [int]$Code = 4) {
    if ((Get-Item -LiteralPath $Path).Length -gt 64KB) { Fail $Code 'ModInfo.xml is too large.' }
    $settings = New-Object Xml.XmlReaderSettings
    $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $reader = [Xml.XmlReader]::Create($Path, $settings)
    try {
        $doc = New-Object Xml.XmlDocument
        $doc.XmlResolver = $null
        $doc.Load($reader)
        $nodes = $doc.SelectNodes('/xml/Version')
        if ($nodes.Count -ne 1) { throw 'Version missing' }
        return (Parse-Version ($nodes[0].GetAttribute('value')))
    } catch { Fail $Code 'ModInfo.xml is invalid or contains prohibited XML.' $_.Exception } finally { $reader.Dispose() }
}
function Parse-Version([string]$Text) {
    if ($Text -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') { Fail 3 'Expected a version in X.Y.Z format.' }
    try { return [version]$Text } catch { Fail 3 'Version numbers are out of range.' }
}
function Add-Candidate($Set, [string]$Path) {
    if ($Path -and $Path -notmatch '^\\\\' -and (Test-Path -LiteralPath (Join-Path $Path '7DaysToDie.exe') -PathType Leaf)) {
        [void]$Set.Add((Full $Path))
    }
}
function Find-Game {
    if ($GamePath) {
        if ($GamePath -match '^\\\\') { Fail 4 'Network game folders are unsupported.' }
        Assert-Plain $GamePath
        if (-not (Test-Path -LiteralPath (Join-Path $GamePath '7DaysToDie.exe') -PathType Leaf)) { Fail 4 'GamePath must contain 7DaysToDie.exe.' }
        return Full $GamePath
    }
    $roots = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($key in @('HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam')) {
        try {
            $reg = Get-ItemProperty -LiteralPath $key -ErrorAction Stop
            foreach ($name in @('SteamPath','InstallPath')) {
                $property = $reg.PSObject.Properties[$name]
                if ($null -ne $property -and $property.Value) { [void]$roots.Add([string]$property.Value) }
            }
        } catch { }
    }
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
        if ($base) { [void]$roots.Add((Join-Path $base 'Steam')) }
    }
    foreach ($path in @('C:\Steam','C:\SteamLibrary','D:\SteamLibrary','E:\SteamLibrary')) { [void]$roots.Add($path) }
    $libraries = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($steam in $roots) {
        if ($steam -match '^\\\\') { continue }
        [void]$libraries.Add($steam)
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf -PathType Leaf) {
            $text = [IO.File]::ReadAllText($vdf)
            foreach ($pattern in @('"path"\s*"((?:\\.|[^"\\])*)"','"[0-9]+"\s*"((?:\\.|[^"\\])*)"')) {
                foreach ($match in [regex]::Matches($text, $pattern)) { [void]$libraries.Add($match.Groups[1].Value.Replace('\\','\')) }
            }
        }
    }
    $candidates = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($library in $libraries) { Add-Candidate $candidates (Join-Path $library 'steamapps\common\7 Days To Die') }
    $all = @($candidates | Sort-Object)
    $installed = @($all | Where-Object {
        $candidate = $_
        @( $script:PackFolders | Where-Object { Test-Path -LiteralPath (Join-Path $candidate ('Mods\' + $_)) -PathType Container } ).Count -gt 0
    })
    if ($installed.Count -eq 1) { return $installed[0] }
    if ($installed.Count -gt 1) { $all = $installed }
    if ($all.Count -eq 1) { return $all[0] }
    if ($all.Count -eq 0) { Fail 4 'Game not found. Run with -GamePath "path to 7 Days To Die".' }
    Write-Host 'Choose the game installation:' -ForegroundColor Yellow
    for ($i = 0; $i -lt $all.Count; $i++) { Write-Host ('{0}. {1}' -f ($i + 1), $all[$i]) }
    $answer = Read-Host 'Number'
    $number = 0
    if (-not [int]::TryParse($answer, [ref]$number) -or $number -lt 1 -or $number -gt $all.Count) { Fail 4 'No valid installation selected.' }
    return $all[$number - 1]
}
function Resolve-Source([string]$Source) {
    if ($script:FeedRoot) {
        if ($Source -match '^file:') {
            $uri = [uri]$Source
            if ($uri.Host) { Fail 3 'Network file feeds are forbidden.' }
            $path = Full $uri.LocalPath
        } elseif ($Source -match '^[a-zA-Z][a-zA-Z0-9+.-]*:') { Fail 3 'Directory test feeds cannot reference network assets.' }
        else { $path = Full (Join-Path $script:FeedRoot $Source) }
        $prefix = $script:FeedRoot.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        if (-not $path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { Fail 3 'Test feed asset escapes its directory.' }
        Assert-Plain $path
        return $path
    }
    $uri = $null
    if (-not [uri]::TryCreate($Source, [UriKind]::Absolute, [ref]$uri) -or $uri.UserInfo) { Fail 3 'Invalid asset URL.' }
    if ($script:IsTest) {
        if ($uri.Scheme -ne 'http' -or $uri.Host -ne '127.0.0.1' -or $uri.Authority -cne $script:TestOrigin.Authority) { Fail 3 'Test requests must stay on the same 127.0.0.1 feed.' }
    } else {
        if ($uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.Host -notin @('api.github.com','github.com','objects.githubusercontent.com','release-assets.githubusercontent.com')) { Fail 3 'Release assets must use public GitHub HTTPS URLs.' }
    }
    return $uri.AbsoluteUri
}
function Fetch([string]$Source, [string]$Destination, [long]$Limit) {
    $resolved = Resolve-Source $Source
    if ($script:FeedRoot) {
        $file = Get-Item -LiteralPath $resolved
        if ($file.PSIsContainer -or $file.Length -gt $Limit) { Fail 3 'Feed asset exceeds its size limit.' }
        [IO.File]::Copy($resolved, $Destination, $false)
        return
    }
    for ($redirect = 0; $redirect -le 5; $redirect++) {
        $request = [Net.HttpWebRequest]::CreateHttp($resolved)
        $request.AllowAutoRedirect = $false
        $request.UserAgent = 'GDK-Mod-Pack-Updater/1.2.0'
        $request.Accept = 'application/vnd.github+json, application/octet-stream'
        $request.Timeout = 30000; $request.ReadWriteTimeout = 30000
        $response = $null
        try { $response = $request.GetResponse() } catch { Fail 3 'Release request failed. Check the public repository/release, connection or API rate limit.' }
        try {
            if ([int]$response.StatusCode -in @(301,302,303,307,308)) {
                $next = [Uri]::new([Uri]$resolved, [string]$response.Headers['Location'])
                $resolved = Resolve-Source $next.AbsoluteUri
                continue
            }
            if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -gt $Limit) { Fail 3 'Unexpected or oversized release response.' }
            $inputStream = $response.GetResponseStream()
            $outputStream = [IO.File]::Open($Destination, [IO.FileMode]::CreateNew)
            try {
                $buffer = New-Object byte[] 65536
                [long]$total = 0
                while (($read = $inputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $total += $read
                    if ($total -gt $Limit) { Fail 3 'Download exceeded its size limit.' }
                    $outputStream.Write($buffer, 0, $read)
                }
            } finally { $outputStream.Dispose(); $inputStream.Dispose() }
            return
        } finally { $response.Close() }
    }
    Fail 3 'Too many release redirects.'
}
function Assert-Folder([string]$Folder) {
    if ($Folder -cnotmatch '^[A-Za-z][A-Za-z0-9_-]{0,63}$' -or $Folder -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])$') { Fail 3 'Invalid mod folder in pack metadata.' }
}
function Assert-Relative([string]$Path) {
    if (-not $Path -or $Path.Length -gt 240 -or $Path.StartsWith('/') -or $Path.Contains('\') -or $Path -match '[\x00-\x1f<>:"|?*]') { Fail 3 'Invalid pack file path.' }
    foreach ($part in $Path.Split('/')) {
        if (-not $part -or $part -in @('.','..') -or $part.EndsWith('.') -or $part.EndsWith(' ') -or $part -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|$)') { Fail 3 'Invalid Windows pack file path.' }
    }
}
function Test-AllowedFile([string]$Folder,[string]$Path) {
    if ($Folder -ceq 'ServerEvents') {
        return $Path -cin @('ServerEvents.dll','ModInfo.xml','ChallengeConfig.xml','Events.xml','Winners.xml','README.md','Config/XUi_InGame/xui.xml','Config/XUi_InGame/windows.xml','Config/buffs.xml') -or $Path -cmatch '^UI/badge[1-9][0-9]{0,3}\.xev$'
    }
    return [IO.Path]::GetExtension($Path).ToLowerInvariant() -in @('.dll','.xml','.md','.txt','.json','.csv','.xev','.png','.jpg','.jpeg','.webp','.ogg','.wav','.unity3d','.bundle') -and [IO.Path]::GetFileName($Path) -notmatch '^(Assembly-CSharp|UnityEngine[.A-Za-z0-9_-]*|0Harmony|mscorlib|System[.A-Za-z0-9_-]*|netstandard)\.dll$'
}
function Read-Mods($Mods) {
    $items = @($Mods)
    if ($items.Count -lt 1 -or $items.Count -gt 32) { Fail 3 'Release pack must list 1 to 32 mods.' }
    $folders = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    [long]$expanded = 0; $count = 0
    foreach ($mod in $items) {
        Assert-Folder ([string]$mod.folder); [void](Parse-Version ([string]$mod.version))
        if ($mod.name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9 _().-]{0,79}$' -or -not $folders.Add([string]$mod.folder)) { Fail 3 'Release mod name/folder is invalid or duplicated.' }
        $files = @($mod.files)
        if ($files.Count -lt 1 -or $files.Count -gt 500) { Fail 3 'Release file count is invalid.' }
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($file in $files) {
            Assert-Relative ([string]$file.path)
            if (-not $seen.Add([string]$file.path) -or -not (Test-AllowedFile $mod.folder $file.path) -or $file.sha256 -notmatch '^[a-fA-F0-9]{64}$') { Fail 3 'Release file name/hash is invalid or duplicated.' }
            if (($file.size -isnot [int] -and $file.size -isnot [long]) -or $file.size -lt 0 -or $file.size -gt $script:MaxFile) { Fail 3 'Release file size is invalid.' }
            $expanded += $file.size; $count++
        }
        $required = @('ModInfo.xml')
        if ($mod.folder -ceq 'ServerEvents') { $required = @('ServerEvents.dll','ModInfo.xml','ChallengeConfig.xml','Events.xml','Winners.xml','README.md','Config/XUi_InGame/xui.xml','Config/XUi_InGame/windows.xml','Config/buffs.xml','UI/badge1.xev','UI/badge2.xev','UI/badge3.xev') }
        foreach ($requiredFile in $required) { if ($requiredFile -cnotin @($files | ForEach-Object { $_.path })) { Fail 3 'Release file manifest omits a required file.' } }
        foreach ($file in $files) {
            $parent = [IO.Path]::GetDirectoryName([string]$file.path).Replace('\','/')
            while ($parent) {
                if ($seen.Contains($parent)) { Fail 3 'Release file/directory path conflict.' }
                $parent = [IO.Path]::GetDirectoryName($parent).Replace('\','/')
            }
        }
    }
    if ($count -gt 2000 -or $expanded -gt $script:MaxExpanded) { Fail 3 'Release pack file/expansion limit exceeded.' }
    return $items
}
function Read-Pack($Release,$Manifest) {
    [void](Parse-Version ([string]$Manifest.packVersion))
    $expected = '7DTD-GDK-Mod-Pack-V' + $Manifest.packVersion + '-V3.5.0-B16.zip'
    if ($Manifest.schema -ne 3 -or $Manifest.gameVersion -cne 'V3.5.0 B16' -or $Release.tag_name -cne ('v' + $Manifest.packVersion) -or $Manifest.asset -cne $expected -or $Manifest.sha256 -notmatch '^[a-fA-F0-9]{64}$') { Fail 3 'Release pack manifest/tag/game/asset is invalid.' }
    if (($Manifest.size -isnot [int] -and $Manifest.size -isnot [long]) -or $Manifest.size -le 0 -or $Manifest.size -gt $script:MaxZip) { Fail 3 'Release pack ZIP size is invalid.' }
    if (@($Release.assets | Where-Object { $_.name -ceq $expected }).Count -ne 1) { Fail 3 'Release must contain exactly one matching pack ZIP.' }
    return @(Read-Mods $Manifest.mods)
}
function Assert-InnerManifest($Inner,$Outer) {
    if ($Inner.schema -ne 3 -or $Inner.packVersion -cne $Outer.packVersion -or $Inner.gameVersion -cne $Outer.gameVersion) { Fail 5 'ZIP internal pack manifest header mismatch.' }
    $mods = @(Read-Mods $Inner.mods); $outerMods = @($Outer.mods)
    if ($mods.Count -ne $outerMods.Count) { Fail 5 'ZIP internal mod list mismatch.' }
    for ($i = 0; $i -lt $mods.Count; $i++) {
        $a = $mods[$i]; $b = $outerMods[$i]
        if ($a.folder -cne $b.folder -or $a.name -cne $b.name -or $a.version -cne $b.version -or @($a.files).Count -ne @($b.files).Count) { Fail 5 'ZIP internal mod identity mismatch.' }
        for ($j = 0; $j -lt @($a.files).Count; $j++) {
            $x = @($a.files)[$j]; $y = @($b.files)[$j]
            if ($x.path -cne $y.path -or $x.size -ne $y.size -or $x.sha256 -ine $y.sha256) { Fail 5 'ZIP internal file identity mismatch.' }
        }
    }
}
function Validate-Zip([string]$ZipPath,$Manifest) {
    $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        if ($archive.Entries.Count -gt 2500) { Fail 5 'ZIP has too many entries.' }
        $seen = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::OrdinalIgnoreCase)
        $expected = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
        $folders = @($Manifest.mods | ForEach-Object { $_.folder })
        foreach ($mod in $Manifest.mods) { foreach ($file in $mod.files) { $expected.Add(($mod.folder + '/' + $file.path),$file) } }
        $found = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
        [long]$expanded = 0
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace('\','/')
            Set-Step 'validate ZIP entry' ($ZipPath + ' :: ' + $entry.FullName)
            Assert-Relative ($name.TrimEnd('/'))
            $key = $name.TrimEnd('/'); $directory = $name.EndsWith('/')
            if ($seen.ContainsKey($key)) { Fail 5 'Duplicate/case-colliding ZIP entry.' }
            $seen.Add($key,$directory)
            $mode = ([long]$entry.ExternalAttributes -shr 16) -band 61440
            if (($mode -ne 0 -and $mode -notin @(16384,32768)) -or (($entry.ExternalAttributes -band 1024) -ne 0)) { Fail 5 'ZIP links/special files are forbidden.' }
            if ($directory) {
                if ($name.Split('/')[0] -cnotin $folders -or $entry.Length -ne 0) { Fail 5 'ZIP has an unlisted mod directory.' }
                continue
            }
            if ($name -ceq 'gdk-pack-manifest.json') {
                if ($entry.Length -gt 1MB) { Fail 5 'ZIP internal manifest is too large.' }
            } elseif (-not $expected.ContainsKey($name) -or $entry.Length -ne $expected[$name].size) { Fail 5 'ZIP contains an unlisted file or wrong file size.' }
            else { [void]$found.Add($name) }
            $expanded += $entry.Length
            if ($entry.Length -gt $script:MaxFile -or $expanded -gt ($script:MaxExpanded + 1MB) -or ($entry.Length -gt 4096 -and $entry.Length -gt ([Math]::Max(4096,$entry.CompressedLength) * 200))) { Fail 5 'ZIP expansion/compression limit exceeded.' }
        }
        if ($found.Count -ne $expected.Count -or -not $seen.ContainsKey('gdk-pack-manifest.json')) { Fail 5 'ZIP is missing required pack files.' }
        foreach ($key in $seen.Keys) {
            $parent = [IO.Path]::GetDirectoryName($key).Replace('\','/')
            while ($parent) {
                if ($seen.ContainsKey($parent) -and -not $seen[$parent]) { Fail 5 'ZIP file/directory path conflict.' }
                $parent = [IO.Path]::GetDirectoryName($parent).Replace('\','/')
            }
        }
        $innerEntry = $archive.GetEntry('gdk-pack-manifest.json')
        $stream = $innerEntry.Open(); $memory = [IO.MemoryStream]::new()
        try {
            $buffer = New-Object byte[] 65536
            while (($read = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                if ($memory.Length + $read -gt 1MB) { Fail 5 'ZIP internal manifest exceeded size limit.' }
                $memory.Write($buffer,0,$read)
            }
            $inner = $script:Utf8.GetString($memory.ToArray()) | ConvertFrom-Json
            Assert-InnerManifest $inner $Manifest
        } finally { $stream.Dispose(); $memory.Dispose() }
    } catch { Write-Diagnostic $_; Fail 5 'ZIP validation failed; no installed mod was changed.' $_.Exception } finally { $archive.Dispose() }
}
function Test-ModFiles([string]$Path,$Mod) {
    $script:FileVerificationError = $null
    Set-Step 'read mod version/files' $Path
    Assert-PlainTree $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
    try {
        if ((Read-VersionXml (Join-Path $Path 'ModInfo.xml')) -ne (Parse-Version ([string]$Mod.version))) { return $false }
        foreach ($file in $Mod.files) {
            $target = Join-Path $Path ([string]$file.path)
            Set-Step 'verify payload/installed file hash' $target
            if (-not (Test-Path -LiteralPath $target -PathType Leaf) -or (Get-Item -LiteralPath $target).Length -ne $file.size -or (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -ine $file.sha256) { return $false }
        }
        return $true
    } catch { $script:FileVerificationError = $_; return $false }
}
function Extract-Validated([string]$ZipPath, [string]$Output) {
    $archive = [IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        [void][IO.Directory]::CreateDirectory($Output)
        foreach ($entry in $archive.Entries) {
            $name = $entry.FullName.Replace('\','/')
            Assert-Relative ($name.TrimEnd('/'))
            $root = (Full $Output).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
            $dest = Full (Join-Path $root ($name.Replace('/',[IO.Path]::DirectorySeparatorChar)))
            if (-not $dest.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)) { Fail 5 'ZIP extraction path escaped its root.' }
            Set-Step 'extract ZIP entry' ($ZipPath + ' :: ' + $entry.FullName + ' -> ' + $dest)
            if ($name.EndsWith('/')) { [void][IO.Directory]::CreateDirectory($dest); continue }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            $src = $entry.Open(); $dst = [IO.File]::Open($dest, [IO.FileMode]::CreateNew)
            try {
                $buffer = New-Object byte[] 65536; [long]$size = 0
                while (($count = $src.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $size += $count
                    if ($size -gt $entry.Length -or $size -gt $script:MaxFile) { Fail 5 'Extracted file exceeded declared size.' }
                    $dst.Write($buffer, 0, $count)
                }
                if ($size -ne $entry.Length) { Fail 5 'Truncated ZIP entry.' }
            } finally { $dst.Dispose(); $src.Dispose() }
        }
    } finally { $archive.Dispose() }
}
function Read-Tracking([string]$Mods) {
    $path = Join-Path $Mods '.GDK-Mod-Pack.json'
    Assert-Plain $path
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    try {
        if ((Get-Item -LiteralPath $path).Length -gt 64KB) { throw 'oversized' }
        $record = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        if ($record.schema -notin @(1,2) -or @($record.knownFolders).Count -gt 256) { throw 'invalid tracking' }
        foreach ($folder in @($record.knownFolders)) { Assert-Folder ([string]$folder) }
        return @($record.knownFolders)
    } catch { Fail 4 'Installed pack tracking is invalid. Preserve it for review; no mods were changed.' $_.Exception }
}
function Install-Pack($Plans, [string]$Game, $KnownFolders, $Manifest) {
    Set-Step 'prepare pack transaction' $Game
    Assert-Stopped
    $mods = Join-Path $Game 'Mods'; Assert-Plain $mods
    foreach ($plan in $Plans) { Assert-PlainTree (Join-Path $mods $plan.Mod.folder) }
    [void][IO.Directory]::CreateDirectory($mods)
    $lockPath = Join-Path $mods '.GDK-Mod-Pack.update.lock'
    Set-Step 'acquire transaction lock' $lockPath
    try { $lock = [IO.File]::Open($lockPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) }
    catch { Write-Diagnostic $_; Fail 6 'Another update or stale .GDK-Mod-Pack.update.lock exists. Inspect it before removing it.' $_.Exception }
    $actions = New-Object 'System.Collections.Generic.List[object]'
    $tracking = Join-Path $mods '.GDK-Mod-Pack.json'
    $trackingStage = Join-Path $mods ('.GDK-Mod-Pack.receipt-' + [Guid]::NewGuid().ToString('N'))
    $oldTracking = $null; $trackingWritten = $false
    try {
        Set-Step 'read/build pack receipt' $tracking
        Assert-Plain $tracking
        # Re-read inside the lock to avoid losing tracking from a concurrent completed run.
        $allFolders = @(@(Read-Tracking $mods) + @($KnownFolders) | Sort-Object -Unique)
        $receipt = @{schema=2;packVersion=$Manifest.packVersion;gameVersion=$Manifest.gameVersion;mods=@($Manifest.mods | ForEach-Object { @{folder=$_.folder;version=$_.version} });knownFolders=$allFolders} | ConvertTo-Json -Depth 4
        Set-Step 'write staged pack receipt' $trackingStage
        [IO.File]::WriteAllText($trackingStage, $receipt, $script:Utf8)
        if (Test-Path -LiteralPath $tracking) { $oldTracking = [IO.File]::ReadAllBytes($tracking) }
        foreach ($plan in $Plans) {
            $folder = [string]$plan.Mod.folder
            $action = [pscustomobject]@{Folder=$folder;Target=(Join-Path $mods $folder);Stage=(Join-Path $mods ('.GDK-Mod-Pack.stage-' + [Guid]::NewGuid().ToString('N')));Backup='';NewMoved=$false}
            $actions.Add($action)
            Set-Step 'copy mod to staging' ($plan.Payload + ' -> ' + $action.Stage)
            Copy-Item -LiteralPath $plan.Payload -Destination $action.Stage -Recurse
            Set-Step 'check staged mod tree' $action.Stage
            Assert-PlainTree $action.Stage
        }
        $index = 0
        foreach ($action in $actions) {
            $index++; Assert-Stopped; Assert-PlainTree $action.Target
            if (Test-Path -LiteralPath $action.Target) {
                $action.Backup = Join-Path $mods ($action.Folder + '.old-' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8))
                Set-Step 'rename old mod to backup' ($action.Target + ' -> ' + $action.Backup)
                [IO.Directory]::Move($action.Target, $action.Backup)
            }
            if ($index -eq $TestFailureMod -and $TestFailure -eq 'AfterBackup') { throw 'Simulated swap failure.' }
            Set-Step 'move staged mod into place' ($action.Stage + ' -> ' + $action.Target)
            [IO.Directory]::Move($action.Stage, $action.Target); $action.NewMoved = $true
            if ($index -eq $TestFailureMod -and $TestFailure -eq 'AfterInstall') { throw 'Simulated post-move failure.' }
        }
        Assert-Stopped
        # PS5.1 coerces ordinary $null to an empty string for this .NET string argument.
        # NullString passes a true null backup filename to .NET Framework.
        Set-Step 'commit pack receipt' ($trackingStage + ' -> ' + $tracking)
        if ($null -ne $oldTracking) { [IO.File]::Replace($trackingStage, $tracking, [NullString]::Value) }
        else { [IO.File]::Move($trackingStage, $tracking) }
        $trackingWritten = $true
    } catch {
        $installError = $_
        Write-Diagnostic $installError
        $rollbackFailed = $false
        for ($i = $actions.Count - 1; $i -ge 0; $i--) {
            $action = $actions[$i]
            try {
                Set-Step 'rollback mod' ($action.Target + ' <- ' + $action.Backup)
                if ($action.NewMoved) { Assert-PlainTree $action.Target; Remove-Item -LiteralPath $action.Target -Recurse -Force }
                if ($action.Backup -and (Test-Path -LiteralPath $action.Backup)) { [IO.Directory]::Move($action.Backup, $action.Target) }
            } catch { Write-Diagnostic $_; $rollbackFailed = $true }
        }
        if ($trackingWritten) {
            try {
                if ($null -eq $oldTracking) { Remove-Item -LiteralPath $tracking -Force }
                else { [IO.File]::WriteAllBytes($tracking, $oldTracking) }
            } catch { Write-Diagnostic $_; $rollbackFailed = $true }
        }
        if ($rollbackFailed) { Fail 7 'Rollback needs attention. Original mod folders remain in their named .old-* backups; do not delete them.' $installError.Exception }
        Fail 6 'Installation failed; all changed pack mods were rolled back. No pack update was committed.' $installError.Exception
    } finally {
        Set-Step 'cleanup transaction staging/lock' $mods
        foreach ($action in $actions) { if (Test-Path -LiteralPath $action.Stage) { Remove-Item -LiteralPath $action.Stage -Recurse -Force } }
        if (Test-Path -LiteralPath $trackingStage) { Remove-Item -LiteralPath $trackingStage -Force }
        $lock.Dispose(); Remove-Item -LiteralPath $lockPath -Force
    }
    foreach ($action in $actions) {
        try {
            $pattern = '^' + [regex]::Escape($action.Folder) + '\.old-[0-9]{8}T[0-9]{9}Z-[0-9a-f]{8}$'
            $backups = @(Get-ChildItem -LiteralPath $mods -Directory | Where-Object { $_.Name -cmatch $pattern } | Sort-Object Name -Descending)
            $keep = if ($action.Backup) { $action.Backup } elseif ($backups.Count) { $backups[0].FullName } else { '' }
            foreach ($old in $backups) { if ($old.FullName -ne $keep) { Assert-PlainTree $old.FullName; Remove-Item -LiteralPath $old.FullName -Recurse -Force } }
        } catch { Say ($action.Folder + ': installed; older backup could not be removed. Extra backup retained.') 'Yellow' }
    }
}
function Main {
    if ($script:IsTest) {
        if ($ApiBase -match '^http://') {
            $script:TestOrigin = [uri]$ApiBase
            if ($script:TestOrigin.Host -ne '127.0.0.1' -or $script:TestOrigin.UserInfo -or $script:TestOrigin.Query -or $script:TestOrigin.Fragment) { Fail 3 'ApiBase test HTTP feeds must use 127.0.0.1.' }
        } else {
            if ($ApiBase -match '^file:') {
                $u = [uri]$ApiBase
                if ($u.Host) { Fail 3 'Network file feeds are forbidden.' }
                $script:FeedRoot = Full $u.LocalPath
            } else { $script:FeedRoot = Full $ApiBase }
            Assert-Plain $script:FeedRoot
            if (-not (Test-Path -LiteralPath $script:FeedRoot -PathType Container)) { Fail 3 'Local feed directory not found.' }
        }
    } elseif ($TestTempRoot -or $TestLogPath -or $TestGameRunning -or $TestFailure -ne 'None' -or $TestFailureMod -ne 2) { Fail 3 'Test switches require a local ApiBase.' }
    elseif ($Repository -eq 'OWNER/REPO' -or $Repository -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { Fail 3 'The updater repository is not configured. Ask the release owner for a configured copy.' }
    Assert-Stopped
    $tempBase = if ($TestTempRoot) { Full $TestTempRoot } else { [IO.Path]::GetTempPath() }
    Assert-Plain $tempBase; [void][IO.Directory]::CreateDirectory($tempBase)
    $temp = Join-Path $tempBase ('GDK-Mod-Pack-updater-' + [Guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temp)
    try {
        Set-Step 'read release metadata' $temp
        $api = if ($script:FeedRoot) { 'latest.json' } elseif ($script:IsTest) { $ApiBase.TrimEnd('/') + '/repos/' + $Repository + '/releases/latest' } else { 'https://api.github.com/repos/' + $Repository + '/releases/latest' }
        Say 'Reading latest stable GDK Mod Pack release...'
        Fetch $api (Join-Path $temp 'latest.json') 512KB
        $release = [IO.File]::ReadAllText((Join-Path $temp 'latest.json')) | ConvertFrom-Json
        if ($release.draft -or $release.prerelease) { Fail 3 'Only a published stable release is supported.' }
        $manifestAssets = @($release.assets | Where-Object { $_.name -ceq '7DTD-GDK-Mod-Pack-latest.json' })
        if ($manifestAssets.Count -ne 1) { Fail 3 'Release must contain one 7DTD-GDK-Mod-Pack-latest.json.' }
        Fetch $manifestAssets[0].browser_download_url (Join-Path $temp 'manifest.json') 1MB
        $manifest = [IO.File]::ReadAllText((Join-Path $temp 'manifest.json')) | ConvertFrom-Json
        $packMods = @(Read-Pack $release $manifest)
        $script:PackFolders = @($packMods | ForEach-Object { [string]$_.folder })
        Say ('Pack ' + $manifest.packVersion + '; target ' + $manifest.gameVersion)
        $game = Find-Game; Assert-Plain $game
        $modsPath = Join-Path $game 'Mods'; Assert-Plain $modsPath
        $known = @(Read-Tracking $modsPath)
        foreach ($folder in $known) {
            if ($folder -notin $script:PackFolders -and (Test-Path -LiteralPath (Join-Path $modsPath $folder))) { Say ($folder + ': no longer part of the pack; left installed.') 'Yellow' }
        }
        $plans = New-Object 'System.Collections.Generic.List[object]'
        foreach ($mod in $packMods) {
            $current = Join-Path $modsPath $mod.folder; Assert-PlainTree $current
            $installed = $null
            if (Test-Path -LiteralPath $current) { try { $installed = Read-VersionXml (Join-Path $current 'ModInfo.xml') } catch { Say ($mod.folder + ': invalid installed version; repair will keep a backup.') 'Yellow' } }
            if (-not $Force -and (Test-ModFiles $current $mod)) { Say ($mod.folder + ': up to date (' + $mod.version + '; package files verified).') 'Green'; continue }
            $plans.Add([pscustomobject]@{Mod=$mod;Installed=$installed;Payload=''})
            Say ($mod.folder + ': install/update/repair needed -> ' + $mod.version)
        }
        if ($Check) {
            if ($plans.Count -gt 0) { $script:ExitCode = 10 }
            Say 'Check only: no game files changed and no pack ZIP downloaded.'; return
        }
        if ($plans.Count -gt 0) {
            $asset = @($release.assets | Where-Object { $_.name -ceq $manifest.asset })[0]
            $zip = Join-Path $temp 'pack.zip'
            Say 'Downloading one pack ZIP and verifying SHA256...'
            Set-Step 'download pack ZIP' $zip
            Fetch $asset.browser_download_url $zip $script:MaxZip
            Set-Step 'verify pack ZIP size/hash' $zip
            if ((Get-Item -LiteralPath $zip).Length -ne $manifest.size) { Fail 5 'ZIP size does not match manifest; no installed mods were changed.' }
            $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($hash -ine $manifest.sha256) { Fail 5 'SHA256 verification FAILED. No installed mods were changed.' }
            $script:FailureCode = 5
            Set-Step 'validate pack ZIP' $zip
            Validate-Zip $zip $manifest
            $extract = Join-Path $temp 'extracted'; Extract-Validated $zip $extract
            foreach ($mod in $packMods) {
                if (-not (Test-ModFiles (Join-Path $extract $mod.folder) $mod)) {
                    if ($null -ne $script:FileVerificationError) { Write-Diagnostic $script:FileVerificationError }
                    Fail 5 'ZIP payload files/ModInfo do not match the manifest.'
                }
            }
            foreach ($plan in $plans) { $plan.Payload = Join-Path $extract $plan.Mod.folder }
        }
        Install-Pack $plans $game @($known + $script:PackFolders | Sort-Object -Unique) $manifest
        foreach ($plan in $plans) {
            if ($null -eq $plan.Installed) { Say ($plan.Mod.folder + ': installed ' + $plan.Mod.version) 'Green' }
            else { Say ($plan.Mod.folder + ': updated ' + $plan.Installed + ' -> ' + $plan.Mod.version) 'Green' }
        }
        Say 'GDK Mod Pack is ready. Keep the game closed until this updater exits.' 'Green'
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force } }
}

if ($Version) { Write-Output ('GDK Mod Pack updater ' + $UpdaterVersion); exit 0 }
if ($Help) {
    Write-Output 'Update-GDK-Mod-Pack.ps1 [-GamePath <game folder>] [-Check] [-Force] [-NoPause] [-Version] [-Help]'
    Write-Output 'Close the game first. -Check changes no game files (exit10 if update available). -Force reinstalls all listed mods. Version differences or damaged files are otherwise repaired automatically.'
    Write-Output 'Local tests: -ApiBase <directory|file URI|http://127.0.0.1:port> -TestTempRoot <folder> -TestLogPath <file> -TestFailure AfterBackup|AfterInstall -TestFailureMod <1..32> -TestGameRunning'
    exit 0
}
try {
    if ($TestLogPath) {
        if (-not $script:IsTest) { Fail 3 'TestLogPath requires a local test feed.' }
        Assert-Plain $TestLogPath; $script:LogPath = Full $TestLogPath
    }
    Assert-Plain $script:LogPath
    if ((Test-Path -LiteralPath $script:LogPath) -and (Get-Item -LiteralPath $script:LogPath).Length -gt 1MB) { Move-Item -LiteralPath $script:LogPath -Destination ($script:LogPath + '.previous') -Force }
    [IO.File]::AppendAllText($script:LogPath, '', $script:Utf8)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Main
} catch {
    $script:ExitCode = $script:FailureCode
    if ($script:FailureStep) { Write-Diagnostic $_ $script:FailureStep $script:FailureResource }
    else { Write-Diagnostic $_ }
    Write-Host $_.Exception.Message -ForegroundColor Red
}
try { Say ('Exit code: ' + $script:ExitCode) 'Gray' } catch { }
if (-not $NoPause) { [void](Read-Host 'Press Enter to close') }
exit $script:ExitCode
