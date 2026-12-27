# Windows PowerShell 5.1 or PowerShell 7. Only the replay_studio library is used.
[CmdletBinding()]
param(
    [string]$GameDir,
    [string]$ExportDir = (Join-Path $PSScriptRoot 'Replays'),
    [string]$ImportPath,
    [ValidateRange(1,3)][int]$Slot
)
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Find-IsaacFolder {
    $steam = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue).InstallPath
    if (-not $steam) { $steam = Join-Path ${env:ProgramFiles(x86)} 'Steam' }
    $libraries = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf -PathType Leaf) {
        foreach ($line in [IO.File]::ReadLines($vdf)) {
            if ($line -match '"path"\s+"([^"]+)"') { $libraries += $Matches[1].Replace('\\','\') }
        }
    }
    foreach ($folder in $libraries) {
        $game = Join-Path $folder 'steamapps\common\The Binding of Isaac Rebirth'
        if (Test-Path -LiteralPath (Join-Path $game 'isaac-ng.exe') -PathType Leaf) { return $game }
    }
    return (Read-Host 'Enter the folder containing isaac-ng.exe').Trim('"')
}

function Test-ReplayNumber($Value, [long]$Min, [long]$Max) {
    if (($Value -isnot [int] -and $Value -isnot [long]) -or $Value -lt $Min -or $Value -gt $Max) {
        throw 'Invalid numeric replay field.'
    }
}
function Test-ReplayRecord($Run, [int]$Serial) {
    Test-ReplayNumber $Run.id 1 $Serial
    Test-ReplayNumber $Run.frames 1 2147483647
    Test-ReplayNumber $Run.hero 0 65535
    Test-ReplayNumber $Run.difficulty 0 3
    Test-ReplayNumber $Run.parent 0 $Serial
    Test-ReplayNumber $Run.fork 0 $Run.frames
    if ($Run.seed -isnot [string] -or $Run.seed -cnotmatch '\A[A-Z0-9]{4} [A-Z0-9]{4}\z' -or
        $Run.reason -isnot [string] -or $Run.reason -cnotmatch '\A(win|death|switch|manual|exit)\z' -or
        $Run.tape -isnot [string] -or $Run.tape -cnotmatch '\A[0-9a-fA-F:;,=.+-]+;\z' -or
        $Run.marks -isnot [string] -or $Run.marks -match '[^0-9,;-]') { throw 'Invalid replay metadata.' }
}

function Read-ReplayLibrary([string]$File) {
    $book = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($File))
    if ($book.format -cne 'IRP1' -or $book.runs -isnot [array]) { throw "Unknown library format in $File." }
    Test-ReplayNumber $book.serial 0 2147483647
    $ids = @{}
    foreach ($run in $book.runs) {
        Test-ReplayRecord $run $book.serial
        if ($ids.ContainsKey($run.id)) { throw 'Duplicate replay id.' }
        $ids[$run.id] = $true
    }
    return $book
}

function Test-ReplayTimeline($Run) {
    [long]$ticks = 0
    $pattern = [regex]'\A([0-9A-Fa-f]{1,8}):([0-9A-Fa-f]{1,4}):([0-9A-Fa-f]{1,4})((?:,[0-9a-bd]=[+0-9.eE-]+)*)\z'
    foreach ($segment in $Run.tape.Substring(0,$Run.tape.Length-1).Split(';')) {
        $m = $pattern.Match($segment)
        if ($segment.Length -ge 512 -or -not $m.Success) { throw 'Invalid input segment.' }
        $n = [Convert]::ToInt64($m.Groups[1].Value,16)
        if ($n -le 0 -or ([Convert]::ToInt32($m.Groups[2].Value,16) -band 0xd000) -or
            ([Convert]::ToInt32($m.Groups[3].Value,16) -band 0xd000)) { throw 'Invalid action mask or duration.' }
        $ticks += $n
        $seen = @{}
        foreach ($axis in $m.Groups[4].Value.Split(',')) {
            if (-not $axis) { continue }
            $value = [double]::Parse($axis.Substring(2),[Globalization.CultureInfo]::InvariantCulture)
            if ($value -lt 0 -or $value -gt 1 -or $seen[$axis[0]]) { throw 'Invalid axis.' }
            $seen[$axis[0]] = $true
        }
    }
    $points = 0
    if ($Run.marks) {
        foreach ($marker in $Run.marks.Split(';')) {
            if ($marker -notmatch '\A-?[0-9]+(,-?[0-9]+){11}\z') { throw 'Invalid checkpoint.' }
            $points++
        }
    }
    if ($ticks -ne $Run.frames -or $points -ne [Math]::Floor($ticks/30)) { throw 'Timeline length mismatch.' }
}

if (-not $GameDir) { $GameDir = Find-IsaacFolder }
$GameDir = (Get-Item -LiteralPath $GameDir -ErrorAction Stop).FullName
$dataDir = Join-Path $GameDir 'data\replay_studio'
if (-not $ImportPath) {
    $count = 0
    foreach ($i in 1,2,3) {
        if ($Slot -and $i -ne $Slot) { continue }
        $path = Join-Path $dataDir "save$i.dat"
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $book = Read-ReplayLibrary $path
        foreach ($run in $book.runs) {
            $name = 'slot{0}-{1:D4}-{2}-{3}-{4}.isr' -f $i,$run.id,$run.seed.Replace(' ',''),$run.frames,$run.reason
            [void][IO.Directory]::CreateDirectory($ExportDir)
            $dest = Join-Path $ExportDir $name
            $text = ConvertTo-Json -InputObject ([ordered]@{format='IRP1-clip';run=$run}) -Compress -Depth 5
            if (Test-Path -LiteralPath $dest) {
                if ([IO.File]::ReadAllText($dest) -ceq $text) { continue }
                $dest = Join-Path $ExportDir ($name.Replace('.isr','-')+[guid]::NewGuid().ToString('N')+'.isr')
            }
            [IO.File]::WriteAllText($dest,$text,$utf8)
            Write-Host "Exported $dest"
            $count++
        }
    }
    Write-Host "$count new file(s) exported. Existing exports were kept."
    Write-Host "Library: $dataDir"
    return
}

if (Get-Process -Name 'isaac-ng' -ErrorAction SilentlyContinue) { throw 'Close Isaac before importing.' }
if ([IO.Path]::GetExtension($ImportPath) -ine '.isr') { throw 'Choose an .isr clip.' }
$clip = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Get-Item -LiteralPath $ImportPath).FullName))
if ($clip.format -cne 'IRP1-clip') { throw 'Unknown clip format.' }
$run = $clip.run
Test-ReplayRecord $run 2147483647
Test-ReplayTimeline $run
if (-not $Slot) {
    $answer = Read-Host "Import $($run.seed) ($($run.frames) frames). Destination slot 1, 2 or 3 (Enter to cancel)"
    if ($answer -notmatch '^[123]$') { return }
    $Slot = [int]$answer
}
$path = Join-Path $dataDir "save$Slot.dat"
$exists = Test-Path -LiteralPath $path -PathType Leaf
if ($exists) {
    $book = Read-ReplayLibrary $path
} else {
    $book = [pscustomobject]@{format='IRP1';serial=0;runs=@()}
}
foreach ($other in $book.runs) {
    if ($other.seed -ceq $run.seed -and $other.hero -eq $run.hero -and $other.difficulty -eq $run.difficulty -and
        $other.tape -ceq $run.tape -and $other.marks -ceq $run.marks) {
        Write-Host "This clip already exists as #$($other.id)."
        return
    }
}
if ($book.serial -ge 2147483647) { throw 'Library id limit reached.' }
$book.serial++
# Imported clips have their entire input history, independent of the source library's IDs.
$reason = if ($run.reason -ceq 'exit') {'manual'} else {$run.reason}
$record = [ordered]@{id=$book.serial; seed=$run.seed; hero=$run.hero; difficulty=$run.difficulty;
    frames=$run.frames; reason=$reason; parent=0; fork=0; tape=$run.tape; marks=$run.marks}
$book.runs = @($record) + @($book.runs)
[void][IO.Directory]::CreateDirectory($dataDir)
$nonce = [guid]::NewGuid().ToString('N')
$temp = "$path.$nonce.tmp"
[IO.File]::WriteAllText($temp,(ConvertTo-Json -InputObject $book -Depth 6 -Compress),$utf8)
$check = Read-ReplayLibrary $temp
if ($check.runs.Length -ne $book.runs.Length) { throw 'Import verification failed.' }
if ($exists) {
    $backup = "$path.$nonce.bak"
    [IO.File]::Replace($temp,$path,$backup)
    Write-Host "Original library backed up at $backup"
} else {
    [IO.File]::Move($temp,$path)
}
Write-Host "Imported #$($book.serial) into slot $Slot."
