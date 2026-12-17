#  Hydra Game Unpacker  -  by GhostlyHydra
#
#  Point it at a game. It works out which engine the game uses, downloads the
#  right free open-source tool (first time only), and uses it to pull out maps,
#  characters/models, textures and code - and to pack mods back in where the
#  engine allows it.
#
#  Engines: Unity (Mono + IL2CPP), Unreal 4/5, Godot 3/4, disc images
#  (PS1/PS2/PSP-style ISO, GameCube/Wii via Dolphin), and AFS archives
#  (Sega-style, via AFS Packer + AFSLib by MaikelChan).

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# If anything breaks while starting up, show it instead of closing silently.
trap {
  [void][System.Windows.Forms.MessageBox]::Show("Hydra Game Unpacker hit a problem:`n`n$($_.Exception.Message)`n`nLine $($_.InvocationInfo.ScriptLineNumber)", 'Hydra Game Unpacker', 'OK', 'Error')
  break
}

$AppName  = 'Hydra Game Unpacker'
$Root     = Split-Path -Parent $MyInvocation.MyCommand.Path
$ToolsDir = Join-Path $Root 'tools'
$OutRoot  = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'HydraUnpacker'
New-Item -ItemType Directory -Force $ToolsDir | Out-Null
New-Item -ItemType Directory -Force $OutRoot  | Out-Null

$Mint  = [System.Drawing.Color]::FromArgb(62, 230, 181)
$Coral = [System.Drawing.Color]::FromArgb(255, 107, 107)
$Dark  = [System.Drawing.Color]::FromArgb(27, 31, 36)
$Panel = [System.Drawing.Color]::FromArgb(36, 41, 48)
$TextColor = [System.Drawing.Color]::FromArgb(225, 230, 235)
$Gold  = [System.Drawing.Color]::FromArgb(255, 205, 110)

# ---------------------------------------------------------------------------
#  Code shared by background jobs (downloads + running tools), so the window
#  never freezes while something big is happening.
# ---------------------------------------------------------------------------
$Lib = @'
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Tools = @{
  'AssetRipper'  = @{ Repo = 'AssetRipper/AssetRipper'; Assets = @('win_x64\.zip$');                                Exe = 'AssetRipper*.exe' }
  'dnSpy'        = @{ Repo = 'dnSpyEx/dnSpy';           Assets = @('net-win64\.zip$', 'netframework\.zip$');      Exe = 'dnSpy.exe' }
  'Il2CppDumper' = @{ Repo = 'Perfare/Il2CppDumper';    Assets = @('^Il2CppDumper-win-v', 'win.*\.zip$');         Exe = 'Il2CppDumper.exe' }
  'FModel'       = @{ Repo = '4sval/FModel';            Assets = @('^FModel\.zip$', 'FModel.*\.zip$');            Exe = 'FModel.exe' }
  'repak'        = @{ Repo = 'trumank/repak';           Assets = @('x86_64-pc-windows-msvc\.zip$');               Exe = 'repak.exe' }
  'GDRE'         = @{ Repo = 'GDRETools/gdsdecomp';     Assets = @('windows\.zip$');                              Exe = 'gdre_tools.exe' }
  'BepInEx'      = @{ Repo = 'BepInEx/BepInEx';         Assets = @('BepInEx_win_x64_.*\.zip$', 'BepInEx_x64_.*\.zip$'); Exe = '' }
  'UE4SS'        = @{ Repo = 'UE4SS-RE/RE-UE4SS';       Assets = @('^UE4SS_v[\d\.]+\.zip$');                      Exe = '' }
}

function Get-Tool([string]$Name) {
  $t = $Tools[$Name]
  $dir = Join-Path $ToolsDir $Name
  $marker = Join-Path $dir '.hydra-ready'
  # Allow a tool that was unzipped into the folder by hand.
  if (-not (Test-Path -LiteralPath $marker) -and $t.Exe -and (Test-Path -LiteralPath $dir)) {
    if (Get-ChildItem -LiteralPath $dir -Recurse -Filter $t.Exe -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } | Select-Object -First 1) {
      Set-Content $marker 'manual'
    }
  }
  if (-not (Test-Path -LiteralPath $marker)) {
    "Downloading $Name (first time only)..."
    $headers = @{ 'User-Agent' = 'HydraGameUnpacker' }
    try {
      $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$($t.Repo)/releases/latest" -Headers $headers
    } catch {
      throw "Couldn't reach GitHub to download $Name. Check your internet, or download it from https://github.com/$($t.Repo)/releases and unzip it into $dir"
    }
    $asset = $null
    foreach ($p in $t.Assets) {
      $asset = $rel.assets | Where-Object { $_.name -match $p } | Select-Object -First 1
      if ($asset) { break }
    }
    if (-not $asset) {
      throw "No Windows download found for $Name ($($rel.tag_name)). Download it from https://github.com/$($t.Repo)/releases and unzip it into $dir"
    }
    if (Test-Path -LiteralPath $dir) { Remove-Item $dir -Recurse -Force }
    New-Item -ItemType Directory -Force $dir | Out-Null
    $zip = Join-Path $env:TEMP ('hydra_' + $asset.name)
    "  getting $($asset.name) ($([math]::Round($asset.size / 1MB, 1)) MB)..."
    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -UseBasicParsing -Headers $headers
    Expand-Archive -Path $zip -DestinationPath $dir -Force
    Remove-Item $zip -Force
    Get-ChildItem -LiteralPath $dir -Recurse | Where-Object { -not $_.PSIsContainer } | Unblock-File
    Set-Content $marker $rel.tag_name
    "$Name $($rel.tag_name) is ready."
  }
  $global:ToolDir  = $dir
  $global:ToolPath = $null
  if ($t.Exe) {
    $exe = Get-ChildItem -LiteralPath $dir -Recurse -Filter $t.Exe | Where-Object { -not $_.PSIsContainer } | Select-Object -First 1
    if (-not $exe) { throw "$Name was downloaded but $($t.Exe) wasn't inside. Delete the folder $dir and try again." }
    $global:ToolPath = $exe.FullName
  }
}

# Runs a command-line tool, streams its output to the log, fails on errors.
function Run-Exe([string]$Exe, [string[]]$ArgList) {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  & $Exe @ArgList 2>&1 | ForEach-Object { "  $_" }
  $code = $LASTEXITCODE
  $ErrorActionPreference = $old
  if ($code -ne 0) { throw "$(Split-Path $Exe -Leaf) stopped with error code $code (see the lines above)." }
}

function Q([string]$s) { '"' + $s + '"' }

function Get-InnerMessage($err) {
  $e = $err.Exception
  while ($e.InnerException) { $e = $e.InnerException }
  return $e.Message
}

# AFS Packer + AFSLib (MaikelChan, MIT) - compiled on this PC the first time.
function Get-AFS {
  . (Join-Path (Split-Path $ToolsDir) 'tools-src\AFS\Load-AFS.ps1')
  Import-HydraAFS (Join-Path $ToolsDir 'AFS')
}

# 7-Zip's official stand-alone extractor (needed because Dolphin ships as .7z).
# Sets $global:SevenZip.
function Get-7zr {
  $dir = Join-Path $ToolsDir '7zip'
  $exe = Join-Path $dir '7zr.exe'
  if (-not (Test-Path -LiteralPath $exe)) {
    '  getting the 7-Zip extractor (7zr.exe, 7-zip.org)...'
    New-Item -ItemType Directory -Force $dir | Out-Null
    $headers = @{ 'User-Agent' = 'HydraGameUnpacker' }
    $urls = @()
    try {
      $rel = Invoke-RestMethod -Uri 'https://api.github.com/repos/ip7z/7zip/releases/latest' -Headers $headers
      $asset = $rel.assets | Where-Object { $_.name -eq '7zr.exe' } | Select-Object -First 1
      if ($asset) { $urls += $asset.browser_download_url }
    } catch { }
    $urls += 'https://www.7-zip.org/a/7zr.exe'
    $ok = $false
    foreach ($u in $urls) {
      try { Invoke-WebRequest -Uri $u -OutFile $exe -UseBasicParsing -UserAgent $script:BrowserUA; $ok = $true; break } catch { "  (7-Zip download from $u failed: $($_.Exception.Message))" }
    }
    if (-not $ok) { throw 'Could not download 7zr.exe. Download it from https://www.7-zip.org/download.html into this app''s tools\7zip folder.' }
    Unblock-File -LiteralPath $exe
  }
  $global:SevenZip = $exe
}

# Some download sites refuse requests that don't look like a web browser.
$script:BrowserUA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
# Known-good official build, used if the download page can't be read.
$script:DolphinFallbackUrl = 'https://dl.dolphin-emu.org/releases/2609b/dolphin-2609b-x64.7z'

# Finds DolphinTool.exe (GameCube / Wii disc tool). Downloads the official
# Dolphin build into tools\Dolphin the first time if it isn't installed.
# Sets $global:DolphinTool.
function Get-DolphinTool {
  $own = Join-Path $ToolsDir 'Dolphin'
  $places = @($own, (Join-Path $env:ProgramFiles 'Dolphin'), (Join-Path $env:ProgramFiles 'Dolphin-x64'),
              (Join-Path $env:LOCALAPPDATA 'Programs\Dolphin'))
  foreach ($p in $places) {
    if ($p -and (Test-Path -LiteralPath $p)) {
      $hit = Get-ChildItem -LiteralPath $p -Recurse -Depth 3 -Filter 'DolphinTool.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($hit) { $global:DolphinTool = $hit.FullName; return }
    }
  }

  'Dolphin is not on this PC yet - downloading the official build (first time only)...'
  $url = $null
  try {
    $page = (Invoke-WebRequest -Uri 'https://dolphin-emu.org/download/' -UseBasicParsing -UserAgent $script:BrowserUA).Content
    $links = [regex]::Matches($page, 'https://dl\.dolphin-emu\.org/(?:releases|builds)/[^"''\s<>]+?-x64\.7z') | ForEach-Object { $_.Value } | Select-Object -Unique
    $url = $links | Where-Object { $_ -match '/releases/' } | Select-Object -First 1
    if (-not $url) { $url = $links | Select-Object -First 1 }
  } catch {
    "  (couldn't read dolphin-emu.org/download: $($_.Exception.Message) - using the known release link)"
  }
  if (-not $url) { $url = $script:DolphinFallbackUrl }

  Get-7zr
  $archive = Join-Path $env:TEMP ('hydra_' + (Split-Path $url -Leaf))
  "  getting $(Split-Path $url -Leaf) from dl.dolphin-emu.org..."
  try {
    Invoke-WebRequest -Uri $url -OutFile $archive -UseBasicParsing -UserAgent $script:BrowserUA
  } catch {
    throw "Dolphin's site refused the download ($($_.Exception.Message)). Download Dolphin from https://dolphin-emu.org/download/ (Windows x64), unzip it into this app's tools\Dolphin folder, and press Extract again."
  }
  '  unpacking Dolphin...'
  New-Item -ItemType Directory -Force $own | Out-Null
  & $global:SevenZip x $archive ('-o' + $own) -y | Out-Null
  Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
  Get-ChildItem -LiteralPath $own -Recurse | Where-Object { -not $_.PSIsContainer } | Unblock-File
  $hit = Get-ChildItem -LiteralPath $own -Recurse -Filter 'DolphinTool.exe' | Select-Object -First 1
  if (-not $hit) { throw "Dolphin downloaded but DolphinTool.exe wasn't inside. Delete $own and try again." }
  'Dolphin is ready.'
  $global:DolphinTool = $hit.FullName
}

# Runs DolphinTool and explains the usual Windows error in plain words.
function Invoke-DolphinExtract([string]$Tool, [string]$Image, [string]$Out) {
  New-Item -ItemType Directory -Force $Out | Out-Null
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  & $Tool extract -i $Image -o $Out -q 2>&1 | ForEach-Object { "  $_" }
  $code = $LASTEXITCODE
  $ErrorActionPreference = $old
  if ($code -eq -1073741515) {
    throw 'Dolphin needs the free Microsoft Visual C++ Redistributable (x64). Install it from https://aka.ms/vs/17/release/vc_redist.x64.exe and press Extract again.'
  }
  if ($code -ne 0) { throw "DolphinTool stopped with error code $code." }
}

function Find-AFS([string]$Root) {
  if (Test-Path -LiteralPath $Root -PathType Leaf) {
    if ([AFSPacker.Packer]::IsAfs($Root)) { return ,@(Get-Item -LiteralPath $Root) }
    return ,@()
  }
  return ,@(Get-ChildItem -LiteralPath $Root -Recurse -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } |
    Where-Object { $_.Extension -ne '.json' -and [AFSPacker.Packer]::IsAfs($_.FullName) })
}

# Unpacks every AFS archive under $Root into $OutRoot, keeping the folder layout.
# Each archive becomes a folder with the archive's name plus a matching .json
# (the original file order and settings, needed to rebuild it).
function Expand-AllAFS([string]$Root, [string]$OutRoot) {
  Get-AFS
  $found = Find-AFS $Root
  if ($found.Count -eq 0) { 'No AFS archives were found in these files.'; return }
  "Found $($found.Count) AFS archive(s). Unpacking with AFS Packer..."
  $base = $Root
  if (Test-Path -LiteralPath $Root -PathType Leaf) { $base = Split-Path $Root }
  $base = $base.TrimEnd('\')
  $ok = 0
  foreach ($f in $found) {
    $rel = $f.FullName.Substring($base.Length + 1)
    $dest = Join-Path $OutRoot $rel
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    try {
      [AFSPacker.Packer]::Extract($f.FullName, $dest) | ForEach-Object { "  $_" }
      $ok++
    } catch {
      "  Skipped ${rel}: $(Get-InnerMessage $_)"
    }
  }
  "Unpacked $ok of $($found.Count) archive(s) into: $OutRoot"
}
'@

# ---------------------------------------------------------------------------
#  Window
# ---------------------------------------------------------------------------
$Form = New-Object System.Windows.Forms.Form
$Form.Text = "$AppName  -  by GhostlyHydra"
$Form.Size = New-Object System.Drawing.Size(860, 760)
$Form.MinimumSize = New-Object System.Drawing.Size(760, 620)
$Form.StartPosition = 'CenterScreen'
$Form.BackColor = $Dark
$Form.ForeColor = $TextColor
$Form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$Form.AllowDrop = $true

# Header with optional logo.png (drop your GhostlyHydra logo next to this script)
$Header = New-Object System.Windows.Forms.Panel
$Header.SetBounds(0, 0, 860, 78)
$Header.Anchor = 'Top,Left,Right'
$Header.BackColor = $Panel
$Form.Controls.Add($Header)

$titleX = 18
$logoFile = Join-Path $Root 'logo.png'
if (Test-Path -LiteralPath $logoFile) {
  $Logo = New-Object System.Windows.Forms.PictureBox
  $Logo.SetBounds(14, 9, 60, 60)
  $Logo.SizeMode = 'Zoom'
  $Logo.Image = [System.Drawing.Image]::FromFile($logoFile)
  $Header.Controls.Add($Logo)
  $titleX = 84
}
$Title = New-Object System.Windows.Forms.Label
$Title.Text = 'HYDRA GAME UNPACKER'
$Title.Font = New-Object System.Drawing.Font('Segoe UI', 18, [System.Drawing.FontStyle]::Bold)
$Title.ForeColor = $Mint
$Title.AutoSize = $true
$Title.Location = New-Object System.Drawing.Point($titleX, 8)
$Header.Controls.Add($Title)
$By = New-Object System.Windows.Forms.Label
$By.Text = 'by GhostlyHydra  -  maps, characters, mechanics: out and back in'
$By.ForeColor = $Coral
$By.AutoSize = $true
$By.Location = New-Object System.Drawing.Point(($titleX + 3), 46)
$Header.Controls.Add($By)

function New-Btn([string]$text, [int]$x, [int]$y, [int]$w) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.SetBounds($x, $y, $w, 34)
  $b.FlatStyle = 'Flat'
  $b.FlatAppearance.BorderColor = $Mint
  $b.BackColor = $Panel
  $b.ForeColor = $TextColor
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  $Form.Controls.Add($b)
  return $b
}

$PathLabel = New-Object System.Windows.Forms.Label
$PathLabel.Text = 'Game (folder, .exe, .pck, .pak or disc image) - or drag it onto this window:'
$PathLabel.AutoSize = $true
$PathLabel.Location = New-Object System.Drawing.Point(16, 92)
$Form.Controls.Add($PathLabel)

$PathBox = New-Object System.Windows.Forms.TextBox
$PathBox.SetBounds(16, 116, 520, 28)
$PathBox.Anchor = 'Top,Left,Right'
$PathBox.BackColor = $Panel
$PathBox.ForeColor = $TextColor
$Form.Controls.Add($PathBox)

$BtnFolder = New-Btn 'Pick folder' 546 112 96
$BtnFolder.Anchor = 'Top,Right'
$BtnFile   = New-Btn 'Pick file'   648 112 86
$BtnFile.Anchor = 'Top,Right'
$BtnScan   = New-Btn 'Scan'        740 112 86
$BtnScan.Anchor = 'Top,Right'

$Detected = New-Object System.Windows.Forms.Label
$Detected.Text = 'No game picked yet.'
$Detected.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$Detected.ForeColor = $Gold
$Detected.SetBounds(16, 154, 810, 24)
$Detected.Anchor = 'Top,Left,Right'
$Form.Controls.Add($Detected)

# The one button most people need: does every step and builds a sorted kit.
$BtnAll = New-Btn 'GET MODELS && CODE   (does every step for you)' 16 186 810
$BtnAll.Height = 46
$BtnAll.Anchor = 'Top,Left,Right'
$BtnAll.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold)
$BtnAll.BackColor = $Mint
$BtnAll.ForeColor = $Dark
$BtnAll.FlatAppearance.BorderColor = $Mint

$Advanced = New-Object System.Windows.Forms.Label
$Advanced.Text = 'Step by step (advanced):'
$Advanced.AutoSize = $true
$Advanced.Location = New-Object System.Drawing.Point(16, 240)
$Form.Controls.Add($Advanced)

$BtnExtract = New-Btn '1. Extract maps, models, textures' 16  260 262
$BtnCode    = New-Btn '2. Open code / mechanics'          286 260 220
$BtnRaw     = New-Btn '3. Raw unpack / info'              514 260 170
$BtnOut     = New-Btn 'Open output folder'                692 260 134
$BtnBuild   = New-Btn '4. Build / repack a mod'           16  302 262
$BtnLoader  = New-Btn '5. Install mod loader'             286 302 220
$BtnRestore = New-Btn 'Restore originals'                 514 302 170

$AesLabel = New-Object System.Windows.Forms.Label
$AesLabel.Text = 'AES key (only if the .pak files are locked):'
$AesLabel.AutoSize = $true
$AesLabel.Location = New-Object System.Drawing.Point(16, 348)
$Form.Controls.Add($AesLabel)
$AesBox = New-Object System.Windows.Forms.TextBox
$AesBox.SetBounds(290, 345, 536, 26)
$AesBox.Anchor = 'Top,Left,Right'
$AesBox.BackColor = $Panel
$AesBox.ForeColor = $TextColor
$Form.Controls.Add($AesBox)

$Warn = New-Object System.Windows.Forms.Label
$Warn.Text = 'Use on single-player games you own. Modding online games with anti-cheat can get your account banned. Mods you share or sell should only contain your own work.'
$Warn.ForeColor = $Coral
$Warn.SetBounds(16, 378, 810, 36)
$Warn.Anchor = 'Top,Left,Right'
$Form.Controls.Add($Warn)

$LogBox = New-Object System.Windows.Forms.RichTextBox
$LogBox.SetBounds(16, 418, 810, 288)
$LogBox.Anchor = 'Top,Bottom,Left,Right'
$LogBox.ReadOnly = $true
$LogBox.BackColor = [System.Drawing.Color]::FromArgb(18, 21, 25)
$LogBox.ForeColor = $TextColor
$LogBox.BorderStyle = 'None'
$LogBox.Font = New-Object System.Drawing.Font('Consolas', 9.5)
$Form.Controls.Add($LogBox)

function Log([string]$msg, [string]$color = '') {
  $LogBox.SelectionStart = $LogBox.TextLength
  $LogBox.SelectionLength = 0
  switch ($color) {
    'mint'  { $LogBox.SelectionColor = $Mint }
    'red'   { $LogBox.SelectionColor = $Coral }
    'gold'  { $LogBox.SelectionColor = $Gold }
    default { $LogBox.SelectionColor = $TextColor }
  }
  $LogBox.AppendText($msg + "`r`n")
  $LogBox.ScrollToCaret()
}

function Set-Clip([string]$t) {
  try { [System.Windows.Forms.Clipboard]::SetText($t) } catch { }
}

# ---------------------------------------------------------------------------
#  Background jobs
# ---------------------------------------------------------------------------
$script:Jobs = New-Object System.Collections.ArrayList
$Timer = New-Object System.Windows.Forms.Timer
$Timer.Interval = 400

function Start-HJob([string]$JobTitle, [string]$Body, [object[]]$JobArgs) {
  $sb = [scriptblock]::Create("param(`$ToolsDir, `$A, `$B, `$C, `$D)`n" + $Lib + "`n" + $Body)
  $all = @($ToolsDir)
  if ($JobArgs) { $all += $JobArgs }
  $j = Start-Job -ScriptBlock $sb -ArgumentList $all
  [void]$script:Jobs.Add([pscustomobject]@{ Job = $j; Title = $JobTitle; HadError = $false })
  Log "> $JobTitle..." 'mint'
  $Timer.Start()
}

$Timer.Add_Tick({
 try {
  foreach ($e in @($script:Jobs)) {
    $j = $e.Job
    $finished = ($j.State -eq 'Completed' -or $j.State -eq 'Failed' -or $j.State -eq 'Stopped')
    foreach ($line in @(Receive-Job -Job $j 2>&1)) {
      if ($line -is [System.Management.Automation.ErrorRecord]) {
        $where = ''
        if ($line.InvocationInfo -and $line.InvocationInfo.Line) { $where = '   [at: ' + $line.InvocationInfo.Line.Trim() + ']' }
        Log ('Problem: ' + $line.Exception.Message + $where) 'red'
        $e.HadError = $true
      } elseif ($null -ne $line) {
        Log ([string]$line)
      }
    }
    if ($finished) {
      if ($j.State -eq 'Completed' -and -not $e.HadError) {
        Log ('Done: ' + $e.Title) 'mint'
      } elseif (-not $e.HadError) {
        $reason = $j.ChildJobs[0].JobStateInfo.Reason
        if ($reason) { Log ('Problem: ' + $reason.Message) 'red' } else { Log ('Stopped: ' + $e.Title) 'red' }
      }
      Remove-Job -Job $j -Force
      $script:Jobs.Remove($e)
    }
  }
  if ($script:Jobs.Count -eq 0) { $Timer.Stop() }
 } catch {
  $Timer.Stop()
  Log ('Problem: ' + $_.Exception.Message) 'red'
 }
})

# ---------------------------------------------------------------------------
#  Engine detection
# ---------------------------------------------------------------------------
function Read-Bytes([string]$path, [long]$offset, [int]$count) {
  try {
    $fs = [System.IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try {
      if ($offset -lt 0) { $offset = $fs.Length + $offset }
      if ($offset -lt 0 -or ($offset + $count) -gt $fs.Length) { return ,([byte[]]@()) }
      $fs.Position = $offset
      $buf = New-Object byte[] $count
      [void]$fs.Read($buf, 0, $count)
      return ,$buf
    } finally { $fs.Close() }
  } catch { return ,([byte[]]@()) }
}

function Test-Ascii([string]$path, [long]$offset, [string]$text) {
  $b = Read-Bytes $path $offset $text.Length
  return ($b.Length -eq $text.Length) -and ([System.Text.Encoding]::ASCII.GetString($b) -eq $text)
}

function Test-AfsFile([string]$path) {
  $b = Read-Bytes $path 0 4
  return ($b.Length -eq 4) -and $b[0] -eq 0x41 -and $b[1] -eq 0x46 -and $b[2] -eq 0x53 -and ($b[3] -eq 0 -or $b[3] -eq 0x20)
}

function Set-AfsInfo($g, [string]$root, $file) {
  $g.Engine = 'AFS'; $g.AfsRoot = $root
  # Name the output after the game, not this app's own working folders
  # (e.g. "...\Digimon World 4 (USA)\disc_files" -> "Digimon World 4 (USA)").
  $nameDir = $root
  while ($nameDir -and (Split-Path $nameDir -Leaf) -in 'disc_files', 'afs_extracted', 'rebuilt') { $nameDir = Split-Path $nameDir -Parent }
  if ($nameDir) { $g.Name = Split-Path $nameDir -Leaf }
  if ($file) {
    $g.AfsFile = $file.FullName
    if ($nameDir -eq $root) { $g.Name = $file.BaseName }
    $g.Label = 'AFS archive (Sega-style format used by many PS2 / GameCube / Dreamcast games)'
  } else {
    $g.AfsFile = $null
    $g.Label = 'Folder with AFS archives (Sega-style format used by many PS2 / GameCube / Dreamcast games)'
  }
  return $g
}

function Test-GodotPck([string]$path) { Test-Ascii $path 0 'GDPC' }
function Test-GodotExe([string]$path) { Test-Ascii $path -4 'GDPC' }   # pck embedded at the end of the exe

function Test-XboxDisc([string]$path) {
  foreach ($b in @(0L, 0x18300000L, 0xFD90000L, 0x2080000L, 0x89D80000L)) {
    if (Test-Ascii $path ($b + 0x10000) 'MICROSOFT*XBOX*MEDIA') { return $true }
  }
  return $false
}

function Get-DiscInfo($item, $g) {
  $ext = $item.Extension.ToLower()
  if ($ext -eq '.cue') {
    # Use the data track named inside the .cue sheet
    $bin = $null
    foreach ($line in (Get-Content -LiteralPath $item.FullName -ErrorAction SilentlyContinue)) {
      if ($line -match '^\s*FILE\s+"?([^"]+?)"?\s+\w+\s*$') {
        $cand = Join-Path $item.DirectoryName $Matches[1]
        if (Test-Path -LiteralPath $cand) { $bin = Get-Item -LiteralPath $cand; break }
      }
    }
    if (-not $bin) { $g.Label = 'That .cue sheet points to a .bin file that is not next to it.'; return $g }
    $item = $bin; $ext = '.bin'
  }
  $g.Disc = $item.FullName
  $gc  = (Read-Bytes $item.FullName 0x1C 4) -join ','
  $wii = (Read-Bytes $item.FullName 0x18 4) -join ','
  if ($ext -in '.rvz', '.wbfs', '.ciso', '.gcz', '.wia', '.gcm' -or $gc -eq '194,51,159,61' -or $wii -eq '93,28,158,163') {
    $g.Engine = 'Nintendo'; $g.Label = 'GameCube / Wii disc image'
  } elseif (Test-XboxDisc $item.FullName) {
    $g.Engine = 'Xbox'; $g.Label = 'Xbox disc image (XISO)'
  } elseif (Test-Ascii $item.FullName 0x8001 'CD001') {
    $g.Engine = 'Disc'; $g.Label = 'Disc image (PS2 / PSP / PC-style ISO)'
  } elseif ((Test-Ascii $item.FullName 0x9311 'CD001') -or (Test-Ascii $item.FullName 0x9319 'CD001')) {
    $g.Engine = 'Disc'; $g.Label = 'CD image (.bin - PS1 / Saturn / PC-style)'
  } else {
    $g.Label = 'Disc image in a format this app cannot open yet'
  }
  return $g
}

function Get-GameInfo([string]$p) {
  $p = $p.Trim().Trim('"').TrimEnd('\')
  $g = @{ Engine = 'Unknown'; Label = 'Not recognized - try picking the folder that holds the game''s .exe'; Name = 'game'; Dir = '' }
  if (-not $p -or -not (Test-Path -LiteralPath $p)) { $g.Label = 'That path does not exist.'; return $g }
  $item = Get-Item -LiteralPath $p
  if ($item.PSIsContainer) { $dir = $item.FullName } else { $dir = $item.DirectoryName }
  $g.Dir = $dir
  $g.Name = Split-Path $dir -Leaf

  if (-not $item.PSIsContainer) {
    $ext = $item.Extension.ToLower()
    $g.Name = $item.BaseName
    if ($ext -in '.iso', '.gcm', '.rvz', '.wbfs', '.ciso', '.gcz', '.wia', '.cue', '.xiso') { return (Get-DiscInfo $item $g) }
    if ($ext -in '.bin', '.img') {
      $g2 = Get-DiscInfo $item $g
      if ($g2.Engine -ne 'Unknown') { return $g2 }
    }
    if (Test-AfsFile $item.FullName) { return (Set-AfsInfo $g $dir $item) }
    if ($ext -eq '.pck' -and (Test-GodotPck $item.FullName)) {
      $g.Engine = 'Godot'; $g.Pck = $item.FullName; $g.Label = 'Godot game (.pck file)'; return $g
    }
    if ($ext -eq '.exe' -and (Test-GodotExe $item.FullName)) {
      $g.Engine = 'Godot'; $g.Pck = $item.FullName; $g.Exe = $item.FullName; $g.Label = 'Godot game (data packed inside the .exe)'; return $g
    }
  }
  $pickedPak = (-not $item.PSIsContainer) -and ($item.Extension.ToLower() -in '.pak', '.utoc', '.ucas')

  # Unity: a <Name>_Data folder with Unity's own files in it
  $data = Get-ChildItem -LiteralPath $dir -Directory -Filter '*_Data' -ErrorAction SilentlyContinue |
    Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName 'globalgamemanagers')) -or (Test-Path -LiteralPath (Join-Path $_.FullName 'data.unity3d')) -or (Test-Path -LiteralPath (Join-Path $_.FullName 'mainData')) } |
    Select-Object -First 1
  if ($data) {
    $g.Engine = 'Unity'; $g.DataDir = $data.FullName; $g.Name = $data.Name -replace '_Data$', ''
    $ver = ''
    $up = Join-Path $dir 'UnityPlayer.dll'
    if (Test-Path -LiteralPath $up) { $ver = (Get-Item -LiteralPath $up).VersionInfo.FileVersion }
    if (-not $ver) {
      $gexe = Join-Path $dir ($g.Name + '.exe')
      if (Test-Path -LiteralPath $gexe) { $ver = (Get-Item -LiteralPath $gexe).VersionInfo.FileVersion }
    }
    if ($ver) { $ver = ($ver -split ' ')[0] } else { $ver = 'version unknown' }
    $managed = Join-Path $data.FullName 'Managed\Assembly-CSharp.dll'
    $ga = Join-Path $dir 'GameAssembly.dll'
    $meta = Join-Path $data.FullName 'il2cpp_data\Metadata\global-metadata.dat'
    if (Test-Path -LiteralPath $managed) { $g.Backend = 'Mono'; $g.CodeDll = $managed }
    elseif ((Test-Path -LiteralPath $ga) -and (Test-Path -LiteralPath $meta)) { $g.Backend = 'IL2CPP'; $g.GameAssembly = $ga; $g.Metadata = $meta }
    else { $g.Backend = 'unknown' }
    $codeText = switch ($g.Backend) { 'Mono' { 'code is editable (Mono)' } 'IL2CPP' { 'code is native (IL2CPP)' } default { 'code type unknown' } }
    $g.Label = "Unity game  |  engine $ver  |  $codeText"
    return $g
  }

  # Unreal: <Game>\Content\Paks
  #   (also works when the Shipping .exe in Binaries\Win64 was picked)
  $paks = $null
  if ($pickedPak -or (Split-Path $dir -Leaf) -eq 'Paks') { $paks = Get-Item -LiteralPath $dir }
  else {
    $look = $dir
    $max = 1
    if ($dir -match '\\Binaries(\\|$)') { $max = 4 }
    for ($i = 0; $i -lt $max -and $look -and -not $paks; $i++) {
      $paks = Get-ChildItem -LiteralPath $look -Directory -Recurse -Depth 3 -Filter 'Paks' -ErrorAction SilentlyContinue |
        Where-Object { $_.Parent.Name -eq 'Content' } | Select-Object -First 1
      $look = Split-Path $look -Parent
    }
  }
  if ($paks) {
    $g.Engine = 'Unreal'; $g.Paks = $paks.FullName
    $g.Name = $paks.Parent.Parent.Name
    # Prefer the folder the user picked (e.g. 'BlackMythWukong' instead of the internal 'b1')
    $pickedLeaf = Split-Path $dir -Leaf
    if ($item.PSIsContainer -and $pickedLeaf -notin 'Paks', 'Content', 'Win64', 'Binaries', 'common') { $g.Name = $pickedLeaf }
    $g.IoStore = [bool](Get-ChildItem -LiteralPath $paks.FullName -Filter '*.utoc' -ErrorAction SilentlyContinue | Select-Object -First 1)
    $g.Label = 'Unreal Engine game'
    if ($g.IoStore) { $g.Label += '  |  UE5-style IoStore files' }
  }
  if ($g.Engine -eq 'Unreal') {
    $gameRoot = Split-Path (Split-Path (Split-Path $g.Paks -Parent) -Parent) -Parent
    $ship = Get-ChildItem -LiteralPath $gameRoot -Recurse -Depth 4 -Filter '*-Win64-Shipping.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ship) { $g.BinDir = $ship.DirectoryName }
    return $g
  }

  # Godot: a .pck next to the exe, or a pck baked into the exe
  foreach ($f in (Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })) {
    $fe = $f.Extension.ToLower()
    if ($fe -eq '.pck' -and (Test-GodotPck $f.FullName)) {
      $g.Engine = 'Godot'; $g.Pck = $f.FullName; $g.Name = $f.BaseName; $g.Label = 'Godot game (.pck file)'
      $exe = Join-Path $dir ($f.BaseName + '.exe')
      if (Test-Path -LiteralPath $exe) { $g.Exe = $exe }
      return $g
    }
  }
  foreach ($f in (Get-ChildItem -LiteralPath $dir -Filter '*.exe' -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })) {
    if (Test-GodotExe $f.FullName) {
      $g.Engine = 'Godot'; $g.Pck = $f.FullName; $g.Exe = $f.FullName; $g.Name = $f.BaseName
      $g.Label = 'Godot game (data packed inside the .exe)'; return $g
    }
  }

  # A folder holding a disc image (like "Digimon World 4 (USA)\Digimon World 4 (USA).iso")
  $disc = Get-ChildItem -LiteralPath $dir -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } |
    Where-Object { $_.Extension.ToLower() -in '.iso', '.gcm', '.rvz', '.wbfs', '.ciso', '.gcz', '.wia', '.cue', '.xiso' } |
    Sort-Object Length -Descending | Select-Object -First 1
  if ($disc) {
    $g.Name = $disc.BaseName
    $g = Get-DiscInfo $disc $g
    if ($g.Engine -ne 'Unknown') { return $g }
  }

  # A folder of extracted console files with AFS archives in it (e.g. disc_files)
  $afs = Get-ChildItem -LiteralPath $dir -Recurse -Depth 3 -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer } |
    Where-Object { $_.Extension -ne '.json' -and (Test-AfsFile $_.FullName) } | Select-Object -First 1
  if ($afs) { return (Set-AfsInfo $g $dir $null) }
  return $g
}

$script:Game = $null

function Get-OutDir {
  $safe = ($script:Game.Name -replace '[\\/:*?"<>|]', '_').Trim()
  if (-not $safe) { $safe = 'game' }
  $d = Join-Path $OutRoot $safe
  New-Item -ItemType Directory -Force $d | Out-Null
  return $d
}

function Update-Buttons {
  $e = 'Unknown'
  if ($script:Game) { $e = $script:Game.Engine }
  $known = $e -ne 'Unknown'
  $BtnExtract.Enabled = $known
  $BtnAll.Enabled     = $known
  $BtnCode.Enabled    = $known
  $BtnRaw.Enabled     = ($e -in 'Unreal', 'AFS')
  $BtnBuild.Enabled   = ($e -in 'Unreal', 'Godot', 'Unity', 'AFS', 'Disc', 'Nintendo', 'Xbox')
  $BtnLoader.Enabled  = ($e -in 'Unreal', 'Unity')
  $BtnRestore.Enabled = ($e -in 'Unreal', 'Unity', 'Godot')
  $AesLabel.Visible   = ($e -eq 'Unreal')
  $AesBox.Visible     = ($e -eq 'Unreal')
}

function Scan-Game {
  $script:Game = Get-GameInfo $PathBox.Text
  $Detected.Text = $script:Game.Label
  Update-Buttons
  if ($script:Game.Engine -ne 'Unknown') {
    Log ''
    Log ("Found: " + $script:Game.Label + "  ->  " + $script:Game.Name) 'gold'
    Log ("Everything this app makes goes to: " + (Get-OutDir))
  }
}

# ---------------------------------------------------------------------------
#  1. Extract
# ---------------------------------------------------------------------------
function Do-Everything {
  $g = $script:Game
  $out = Get-OutDir
  $kit = Join-Path $out 'My Fan Game Kit'
  Log ''
  Log "Getting models, textures, sounds and code from $($g.Name)." 'gold'
  Log '  Everything is done for you. When it finishes, your kit folder and a START HERE guide open by themselves.'
  Log '  First time with a new kind of game it downloads the free tools it needs. Big games can take 10+ minutes.'
  $info = @{}
  foreach ($k in $g.Keys) { $info[$k] = $g[$k] }
  Start-HJob "Getting models & code from $($g.Name)" @'
. (Join-Path (Split-Path $ToolsDir) 'tools-src\Kit\Make-Kit.ps1')
Export-Everything $A $B $C
'@ @($info, $out, $kit)
}

function Do-Extract {
  $g = $script:Game; $out = Get-OutDir
  switch ($g.Engine) {
    'Unity' {
      Set-Clip $g.Dir
      Log 'AssetRipper turns a Unity game back into a Unity project: scenes (maps), models, textures, animations, sounds and scripts.' 'gold'
      Log '  1. In AssetRipper, use its Open Folder option and paste the game folder (it is already copied for you).'
      Log '  2. When it finishes loading, export all files and choose the Unity Project format.'
      Log "  3. Save the export into: $out"
      Log '  4. Open that folder as a project in the Unity Hub (same Unity version as the game is best).'
      Start-HJob 'Opening AssetRipper' @'
Get-Tool 'AssetRipper'
Start-Process -FilePath $global:ToolPath -WorkingDirectory (Split-Path $global:ToolPath)
'AssetRipper is starting. Newer versions open as a page in your web browser.'
'@ @()
    }
    'Unreal' {
      Set-Clip $g.Paks
      Log 'FModel opens Unreal .pak / .utoc files and exports models, textures, sounds and maps (.umap files).' 'gold'
      Log '  1. On first launch FModel asks for the game: add it using the Paks folder (already copied) and pick the Unreal version that matches the game.'
      Log '  2. If folders show a lock icon, the game is encrypted - FModel will ask for the AES key. Modding communities post keys for most games.'
      Log '  3. Browse the folders, right-click > export / save models / save textures.'
      Log "  4. Point FModel's output folder at: $out"
      Log '  If FModel will not start, Windows needs the .NET Desktop Runtime it asks for (free from Microsoft).'
      Start-HJob 'Opening FModel' @'
Get-Tool 'FModel'
Start-Process -FilePath $global:ToolPath -WorkingDirectory (Split-Path $global:ToolPath)
'FModel is starting.'
'@ @()
    }
    'Godot' {
      $proj = Join-Path $out 'godot_project'
      Log 'Godot RE Tools rebuilds the full Godot project: scenes (maps), characters, textures and readable scripts.' 'gold'
      Start-HJob 'Recovering the Godot project (can take a few minutes)' @'
Get-Tool 'GDRE'
New-Item -ItemType Directory -Force $B | Out-Null
Run-Exe $global:ToolPath @('--headless', "--recover=$A", "--output=$B")
"Project recovered to: $B"
'Open project.godot in that folder with the Godot editor (same version as the game) to edit maps, characters and scripts.'
'@ @($g.Pck, $proj)
    }
    'Disc' {
      $files = Join-Path $out 'disc_files'
      Start-HJob 'Copying every file off the disc image' @'
New-Item -ItemType Directory -Force $B | Out-Null
$done = $false
try {
  Get-AFS
  "Reading the disc image directly (big discs take a few minutes)..."
  [HydraDisc.Disc]::ExtractIso9660($A, $B) | ForEach-Object { "  $_" }
  $done = $true
} catch {
  "Built-in disc reader couldn't read it ($(Get-InnerMessage $_)) - trying Windows' disc mounting instead..."
}
if (-not $done) {
  $already = (Get-DiskImage -ImagePath $A -ErrorAction SilentlyContinue).Attached
  if ($already) { $img = Get-DiskImage -ImagePath $A } else { $img = Mount-DiskImage -ImagePath $A -PassThru }
  try {
    $letter = $null
    for ($i = 0; $i -lt 10 -and -not $letter; $i++) { Start-Sleep -Milliseconds 500; $letter = ($img | Get-Volume).DriveLetter }
    if (-not $letter) { throw 'Windows mounted the disc but gave it no drive letter.' }
    "Disc mounted as ${letter}: - copying..."
    Copy-Item -Path "${letter}:\*" -Destination $B -Recurse -Force
  } finally {
    if (-not $already) { Dismount-DiskImage -ImagePath $A | Out-Null }
  }
  Get-ChildItem -LiteralPath $B -Recurse | Where-Object { -not $_.PSIsContainer } | ForEach-Object { $_.IsReadOnly = $false }
}
"Disc files copied to: $B"
try {
  Expand-AllAFS $B $C
} catch {
  "AFS Packer could not run: $(Get-InnerMessage $_)"
}
'If nothing above was an AFS archive, this game keeps its models and maps in its own formats. Search "<game name> modding tools" for the unpacker the community made for it.'
'@ @($g.Disc, $files, (Join-Path $out 'afs_extracted'))
    }
    'Xbox' {
      $files = Join-Path $out 'disc_files'
      Start-HJob 'Copying every file off the Xbox disc' @'
Get-AFS
"Reading the Xbox file system (big discs take a few minutes)..."
[HydraDisc.Disc]::ExtractXbox($A, $B) | ForEach-Object { "  $_" }
try {
  Expand-AllAFS $B $C
} catch {
  "AFS Packer could not run: $(Get-InnerMessage $_)"
}
'Xbox games keep models in formats like .xpr (textures) and .xbx / custom files. Search "<game name> modding tools" for game-specific unpackers.'
'@ @($g.Disc, $files, (Join-Path $out 'afs_extracted'))
    }
    'Nintendo' {
      $files = Join-Path $out 'disc_files'
      Log 'GameCube / Wii discs (.iso, .rvz, .wbfs, .gcz, .ciso, .wia) are opened with DolphinTool from the Dolphin emulator.' 'gold'
      Log '  If Dolphin is not on this PC, the app downloads the official build into its tools folder first (about 20 MB).'
      Start-HJob 'Extracting the GameCube / Wii disc' @'
Get-DolphinTool
$tool = $global:DolphinTool
"Extracting with DolphinTool (big discs take a few minutes)..."
Invoke-DolphinExtract $tool $A $B
"Disc files copied to: $B   (GameCube: files\ = game data, sys\ = boot files. Wii: one folder per partition.)"
try {
  Expand-AllAFS $B $C
} catch {
  "AFS Packer could not run: $(Get-InnerMessage $_)"
}
'GameCube / Wii games often pack models in .arc / .rarc / .szs / .bin files. Search "<game name> modding tools" for game-specific unpackers.'
'@ @($g.Disc, $files, (Join-Path $out 'afs_extracted'))
    }
    'AFS' {
      $dest = Join-Path $out 'afs_extracted'
      $what = $g.AfsRoot
      if ($g.AfsFile) { $what = $g.AfsFile }
      Log 'AFS Packer (by MaikelChan) unpacks AFS archives: the files inside are the game''s models, textures, maps, sounds and scripts.' 'gold'
      Log '  Each archive becomes a folder plus a .json file. Keep the .json - "4. Build / repack a mod" needs it to rebuild the archive in the right order.'
      Start-HJob 'Unpacking AFS archives' @'
Expand-AllAFS $A $B
'@ @($what, $dest)
    }
    default { Log 'Pick a game first.' 'red' }
  }
}

# ---------------------------------------------------------------------------
#  2. Code / mechanics
# ---------------------------------------------------------------------------
function Do-Code {
  $g = $script:Game; $out = Get-OutDir
  switch ($g.Engine) {
    'Unity' {
      if ($g.Backend -eq 'Mono') {
        Log 'dnSpy shows the game''s real C# code and lets you change it and save it back (that is the "recompile").' 'gold'
        Log '  1. Expand Assembly-CSharp and look for classes like Player, Enemy, Weapon, GameManager.'
        Log '  2. Right-click a method > Edit Method (C#), change the numbers or logic, press Compile.'
        Log '  3. File > Save Module. Start the game to see the change.'
        Log '  A backup of the original code is made first. "Restore originals" puts it back.'
        Start-HJob 'Opening the game code in dnSpy' @'
$files = @($A)
$fp = Join-Path (Split-Path $A) 'Assembly-CSharp-firstpass.dll'
if (Test-Path -LiteralPath $fp) { $files += $fp }
foreach ($f in $files) {
  if (-not (Test-Path -LiteralPath "$f.hydra-backup")) { Copy-Item -LiteralPath $f -Destination "$f.hydra-backup"; "Backed up $(Split-Path $f -Leaf)" }
}
Get-Tool 'dnSpy'
Start-Process -FilePath $global:ToolPath -ArgumentList (($files | ForEach-Object { Q $_ }) -join ' ')
'dnSpy is starting.'
'@ @($g.CodeDll)
      } elseif ($g.Backend -eq 'IL2CPP') {
        $dump = Join-Path $out 'il2cpp_dump'
        Log 'This game was built with IL2CPP, so its code is native machine code, not C#.' 'gold'
        Log 'Il2CppDumper recovers every class, field and method name (plus memory offsets), which shows how the mechanics are organised.'
        Log 'You can read the structure in dnSpy but not edit method bodies there. Changing mechanics in IL2CPP games is done with BepInEx 6 plugins.'
        Start-HJob 'Dumping IL2CPP code structure' @'
Get-Tool 'Il2CppDumper'
$dumper = $global:ToolPath
$cfg = Join-Path (Split-Path $dumper) 'config.json'
if (Test-Path -LiteralPath $cfg) {
  $j = Get-Content $cfg -Raw | ConvertFrom-Json
  if ($j.PSObject.Properties.Name -contains 'RequireAnyKey') { $j.RequireAnyKey = $false; $j | ConvertTo-Json -Depth 5 | Set-Content $cfg }
}
New-Item -ItemType Directory -Force $C | Out-Null
Run-Exe $dumper @($A, $B, $C)
"Dump saved to: $C  (dump.cs lists everything; DummyDll has stand-in DLLs)"
$dummy = Join-Path $C 'DummyDll\Assembly-CSharp.dll'
if (Test-Path -LiteralPath $dummy) {
  Get-Tool 'dnSpy'
  Start-Process -FilePath $global:ToolPath -ArgumentList (Q $dummy)
  'dnSpy is opening the stand-in code so you can browse it.'
}
'@ @($g.GameAssembly, $g.Metadata, $dump)
      } else {
        Log 'Could not find this Unity game''s code files (Assembly-CSharp.dll or GameAssembly.dll).' 'red'
      }
    }
    'Unreal' {
      Log 'Unreal game logic is compiled C++ plus cooked Blueprints, so it cannot be turned back into an editable project.' 'gold'
      Log 'What works instead:'
      Log '  - "5. Install mod loader" adds UE4SS: Lua script mods, live object dumps, changing values while the game runs.'
      Log '  - Blueprint/asset mods: make them in the Unreal Editor (same version as the game), cook, then use "4. Build / repack a mod".'
      Log '  - "1. Extract" with FModel shows each asset''s properties (damage numbers, speeds, data tables) as readable text.'
    }
    'Godot' {
      $proj = Join-Path $out 'godot_project'
      if (Test-Path -LiteralPath $proj) {
        Log 'The game scripts (.gd files) are in the recovered project and are plain readable text.' 'gold'
        Start-Process explorer.exe (Q $proj)
      } else {
        Log 'Run "1. Extract" first - the scripts come out with the recovered project.' 'gold'
      }
    }
    default {
      Log 'Console games are compiled machine code for that console. Decompiling one is a big per-game project (Ghidra plus community work).' 'gold'
      Log 'Search "<game name> decomp" - many classics already have a community decompilation you can build and mod.'
    }
  }
}

# ---------------------------------------------------------------------------
#  3. Raw unpack (Unreal)
# ---------------------------------------------------------------------------
function Do-Raw {
  $g = $script:Game
  if ($g.Engine -eq 'AFS') {
    $what = $g.AfsRoot
    if ($g.AfsFile) { $what = $g.AfsFile }
    $report = Join-Path (Get-OutDir) 'afs_info.txt'
    Log 'Listing what is inside each AFS archive (names, sizes, dates) - same as AFS Packer -i.' 'gold'
    Start-HJob 'Reading AFS archive info' @'
Get-AFS
$found = Find-AFS $A
if ($found.Count -eq 0) { throw 'No AFS archives found.' }
$lines = New-Object System.Collections.Generic.List[string]
foreach ($f in $found) {
  try { foreach ($l in [AFSPacker.Packer]::Info($f.FullName)) { $lines.Add($l) } }
  catch { $lines.Add(" $($f.Name): could not read - $(Get-InnerMessage $_)") }
  $lines.Add(''); $lines.Add('')
}
[IO.File]::WriteAllLines($B, $lines)
"Info for $($found.Count) archive(s) saved to: $B"
Start-Process notepad.exe (Q $B)
'@ @($what, $report)
    return
  }
  $out = Join-Path (Get-OutDir) 'pak_raw'
  if ($g.IoStore) {
    Log 'Heads up: this game uses IoStore (.utoc/.ucas). repak only opens the classic .pak part - use "1. Extract" (FModel) for the rest.' 'gold'
  }
  Start-HJob 'Unpacking .pak files' @'
Get-Tool 'repak'
$pre = @()
if ($C -and $C.Trim()) { $pre = @('-a', $C.Trim()) }
$paks = Get-ChildItem -LiteralPath $A -Filter '*.pak' | Where-Object { -not $_.PSIsContainer }
if (-not $paks) { throw 'No .pak files found in the Paks folder.' }
foreach ($p in $paks) {
  $o = Join-Path $B $p.BaseName
  New-Item -ItemType Directory -Force $o | Out-Null
  "Unpacking $($p.Name)..."
  Run-Exe $global:ToolPath ($pre + @('unpack', $p.FullName, '-o', $o))
}
"Raw files are in: $B"
'These are cooked .uasset/.umap files. Copy the ones you change into a mod folder (same folder layout) and use "4. Build / repack a mod".'
'@ @($g.Paks, $out, $AesBox.Text)
}

# ---------------------------------------------------------------------------
#  4. Build / repack a mod
# ---------------------------------------------------------------------------
function Pick-Folder([string]$desc) {
  $d = New-Object System.Windows.Forms.FolderBrowserDialog
  $d.Description = $desc
  $start = $PathBox.Text.Trim().Trim('"')
  if ($start -and (Test-Path -LiteralPath $start -PathType Leaf)) { $start = Split-Path $start }
  if (-not $start -or -not (Test-Path -LiteralPath $start)) {
    $steam = Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common'
    if (Test-Path -LiteralPath $steam) { $start = $steam }
  }
  if ($start -and (Test-Path -LiteralPath $start)) { $d.SelectedPath = $start }
  if ($d.ShowDialog($Form) -eq 'OK') { return $d.SelectedPath }
  return $null
}

function Do-Build {
  $g = $script:Game
  if ($g.Engine -in 'AFS', 'Disc', 'Nintendo', 'Xbox') {
    $afsOut = Join-Path (Get-OutDir) 'afs_extracted'
    Log 'Rebuild an AFS archive with AFS Packer:' 'gold'
    Log "  1. Edit or replace files inside an unpacked archive folder (in $afsOut). Keep the same file names."
    Log '  2. Pick that folder. Its .json (next to it) keeps the original order and settings so the game can still read it.'
    Log '  3. The rebuilt archive goes to the "rebuilt" folder, with the same name as the original.'
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = 'Pick an unpacked AFS folder (the one that has a matching .json next to it)'
    if (Test-Path -LiteralPath $afsOut) { $d.SelectedPath = $afsOut }
    if ($d.ShowDialog($Form) -ne 'OK') { return }
    $src = $d.SelectedPath.TrimEnd('\')
    $name = Split-Path $src -Leaf
    if (-not [IO.Path]::HasExtension($name)) { $name += '.afs' }
    if (-not (Test-Path -LiteralPath ($src + '.json'))) {
      Log "No $(Split-Path $src -Leaf).json next to that folder - the archive will use default settings and A-Z order, which most games won't accept." 'red'
    }
    $rebuilt = Join-Path (Get-OutDir) 'rebuilt'
    Start-HJob "Rebuilding $name" @'
Get-AFS
New-Item -ItemType Directory -Force $B | Out-Null
$target = Join-Path $B $C
[AFSPacker.Packer]::Create($A, $target) | ForEach-Object { "  $_" }
"Rebuilt archive: $target"
'To use it: replace the original file in the game''s files with this one (same name and folder).'
'Disc games: put it back into the ISO with an ISO file replacer (PS2 modders often use Apache3 or ImgBurn), then load that ISO in your emulator. Keep a copy of the original ISO.'
'@ @($src, $rebuilt, $name)
    return
  }
  switch ($g.Engine) {
    'Unreal' {
      Log 'Your mod folder must copy the game''s own folder layout, for example:' 'gold'
      Log ("  MyMod\" + $g.Name + "\Content\Characters\Hero\Hero.uasset  (+ its .uexp/.ubulk files)")
      $mod = Pick-Folder "Pick your mod folder (it should contain a '$($g.Name)' folder inside)"
      if (-not $mod) { return }
      $name = (Split-Path $mod -Leaf) -replace '[^\w\-]', '_'
      Start-HJob "Packing mod '$name'" @'
Get-Tool 'repak'
$mods = Join-Path $B '~mods'
New-Item -ItemType Directory -Force $mods | Out-Null
$outPak = Join-Path $mods ($D + '_P.pak')
Run-Exe $global:ToolPath @('pack', $A, $outPak)
"Mod installed: $outPak"
'Start the game - files in ~mods load on top of the originals. Delete that .pak to undo.'
'If the game ignores it, the game may need IoStore mods (UE5) or a different pak version - ask Claude with the game name.'
'@ @($mod, $g.Paks, $null, $name)
    }
    'Godot' {
      $proj = Join-Path (Get-OutDir) 'godot_project'
      Log 'Make a mod folder that copies the project''s layout and holds ONLY the files you changed,' 'gold'
      Log "  e.g. MyMod\scenes\level1.tscn  replaces  res://scenes/level1.tscn   (recovered project: $proj)"
      $mod = Pick-Folder 'Pick your mod folder (laid out like the recovered Godot project)'
      if (-not $mod) { return }
      $patch = @()
      foreach ($f in (Get-ChildItem -LiteralPath $mod -Recurse | Where-Object { -not $_.PSIsContainer })) {
        $rel = $f.FullName.Substring($mod.TrimEnd('\').Length + 1) -replace '\\', '/'
        $patch += ("--patch-file=" + $f.FullName + "=res://" + $rel)
      }
      if (-not $patch) { Log 'That folder is empty.' 'red'; return }
      $outPck = Join-Path (Get-OutDir) 'modded.pck'
      $exe = $g.Exe
      Start-HJob 'Building modded .pck' @'
Get-Tool 'GDRE'
$argList = @('--headless', "--pck-patch=$A") + $C + @("--output=$B")
Run-Exe $global:ToolPath $argList
"Modded pack: $B"
if ($D) {
  $bat = Join-Path (Split-Path $B) 'Play modded.bat'
  Set-Content $bat ('@echo off' + "`r`n" + 'start "" ' + (Q $D) + ' --main-pack ' + (Q $B))
  "Double-click 'Play modded.bat' in the output folder to play with your mod. The original game files are untouched."
} else {
  'Run the game exe with:  --main-pack "<path to modded.pck>"'
}
'@ @($g.Pck, $outPck, $patch, $exe)
    }
    'Unity' {
      if ($g.Backend -eq 'Mono') {
        Log 'Unity mods work two ways:' 'gold'
        Log '  - Mechanics: edit code in dnSpy ("2. Open code") and File > Save Module - that rebuilds the game code in place.'
        Log '  - New content / bigger mods: "5. Install mod loader" (BepInEx), then put mod .dll files in BepInEx\plugins.'
        Log '    Ask Claude to write a BepInEx plugin for you - it can hook into the methods you found in dnSpy.'
      } else {
        Log 'IL2CPP Unity games are modded with BepInEx 6 plugins - ask Claude to set one up with the names from your dump.' 'gold'
      }
    }
  }
}

# ---------------------------------------------------------------------------
#  5. Mod loaders
# ---------------------------------------------------------------------------
function Do-Loader {
  $g = $script:Game
  if ($g.Engine -eq 'Unity' -and $g.Backend -eq 'Mono') {
    Start-HJob 'Installing BepInEx' @'
Get-Tool 'BepInEx'
Get-ChildItem -LiteralPath $global:ToolDir -Force | Where-Object { $_.Name -ne '.hydra-ready' } | Copy-Item -Destination $A -Recurse -Force
'BepInEx installed. Run the game once so it sets itself up; then mods (.dll) go in BepInEx\plugins.'
'To remove it: delete winhttp.dll, doorstop_config.ini and the BepInEx folder from the game folder.'
'@ @($g.Dir)
  } elseif ($g.Engine -eq 'Unity') {
    Log 'IL2CPP games need the BepInEx 6 "bleeding edge" build. Opening its download page - pick the Unity IL2CPP win x64 zip and unzip it into the game folder.' 'gold'
    Start-Process 'https://builds.bepinex.dev/projects/bepinex_be'
  } elseif ($g.Engine -eq 'Unreal') {
    if (-not $g.BinDir) { Log 'Could not find the game''s *-Win64-Shipping.exe, so I don''t know where UE4SS goes.' 'red'; return }
    Start-HJob 'Installing UE4SS' @'
Get-Tool 'UE4SS'
Get-ChildItem -LiteralPath $global:ToolDir -Force | Where-Object { $_.Name -ne '.hydra-ready' } | Copy-Item -Destination $A -Recurse -Force
"UE4SS installed next to the game exe in: $A"
'Lua mods go in the ue4ss\Mods folder. If the game crashes on start, remove it: delete dwmapi.dll and the ue4ss folder there.'
'@ @($g.BinDir)
  }
}

# ---------------------------------------------------------------------------
#  Restore originals
# ---------------------------------------------------------------------------
function Do-Restore {
  $g = $script:Game
  $n = 0
  foreach ($b in (Get-ChildItem -LiteralPath $g.Dir -Recurse -Depth 4 -Filter '*.hydra-backup' -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer })) {
    $orig = $b.FullName.Substring(0, $b.FullName.Length - '.hydra-backup'.Length)
    Copy-Item -LiteralPath $b.FullName -Destination $orig -Force
    Log ("Restored " + (Split-Path $orig -Leaf)) 'mint'
    $n++
  }
  if ($g.Engine -eq 'Unreal' -and $g.Paks) {
    $mods = Join-Path $g.Paks '~mods'
    if (Test-Path -LiteralPath $mods) { Log "Your packed mods are in $mods - delete any .pak there to remove it." 'gold'; Start-Process explorer.exe (Q $mods) }
  }
  if ($g.Engine -eq 'Godot') { Log 'Godot mods never touch the original files - just play the normal game exe.' 'gold' }
  if ($n -eq 0 -and $g.Engine -eq 'Unity') { Log 'No changed code files found - nothing to restore.' }
}

# ---------------------------------------------------------------------------
#  Wiring
# ---------------------------------------------------------------------------
function Q([string]$s) { '"' + $s + '"' }

function Safe([scriptblock]$action) {
  try { & $action } catch { Log ('Problem: ' + $_.Exception.Message) 'red' }
}

$BtnFolder.Add_Click({
  $p = Pick-Folder 'Pick the game folder (the one with the game''s .exe)'
  if ($p) { $PathBox.Text = $p; Safe { Scan-Game } }
})
$BtnFile.Add_Click({
  $d = New-Object System.Windows.Forms.OpenFileDialog
  $d.Filter = 'Game files|*.exe;*.pck;*.pak;*.utoc;*.afs;*.iso;*.cue;*.bin;*.xiso;*.gcm;*.rvz;*.wbfs;*.ciso;*.gcz;*.wia|All files|*.*'
  if ($d.ShowDialog($Form) -eq 'OK') { $PathBox.Text = $d.FileName; Safe { Scan-Game } }
})
$BtnScan.Add_Click({ Safe { Scan-Game } })
$PathBox.Add_KeyDown({ if ($_.KeyCode -eq 'Enter') { $_.SuppressKeyPress = $true; Safe { Scan-Game } } })

$BtnAll.Add_Click({ Safe { Do-Everything } })
$BtnExtract.Add_Click({ Safe { Do-Extract } })
$BtnCode.Add_Click({    Safe { Do-Code } })
$BtnRaw.Add_Click({     Safe { Do-Raw } })
$BtnBuild.Add_Click({   Safe { Do-Build } })
$BtnLoader.Add_Click({  Safe { Do-Loader } })
$BtnRestore.Add_Click({ Safe { Do-Restore } })
$BtnOut.Add_Click({
  $d = $OutRoot
  if ($script:Game -and $script:Game.Engine -ne 'Unknown') { $d = Get-OutDir }
  Start-Process explorer.exe (Q $d)
})

$onDragEnter = {
  if ($_.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { $_.Effect = 'Copy' }
}
$onDragDrop = {
  $files = $_.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
  if ($files) { $PathBox.Text = $files[0]; Safe { Scan-Game } }
}
foreach ($c in @($Form, $LogBox, $PathBox, $Header, $Detected, $Warn)) {
  $c.AllowDrop = $true
  $c.Add_DragEnter($onDragEnter)
  $c.Add_DragDrop($onDragDrop)
}

$Form.Add_FormClosing({
  foreach ($e in @($script:Jobs)) { Stop-Job -Job $e.Job -ErrorAction SilentlyContinue; Remove-Job -Job $e.Job -Force -ErrorAction SilentlyContinue }
})

Update-Buttons
$Form.Add_Shown({
  Log 'Hydra Game Unpacker - by GhostlyHydra' 'mint'
  Log 'Pick or drag in a game. Tools download automatically the first time you need them (free, open source).'
  Log 'Tip: copy the game somewhere else first if you want to experiment without touching your installed copy.'
  $Form.Activate()
})
[void]$Form.ShowDialog()
