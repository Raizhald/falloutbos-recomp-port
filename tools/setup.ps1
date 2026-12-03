# Quick start for falloutbos-recomp: from a plain download to a playable build.
# Run by Setup.cmd. Every step below is the same command README's
# "Step by step" documents, so the two routes cannot drift apart.
#
# - Checks prerequisites and ASKS before installing anything (winget).
# - Asks for your own disc image, finding it first when it can.
# - Skips steps already done, so a rerun after a failure resumes.
# - On failure, one sentence on what to do; details in setup.log.
#
# Nothing here downloads or bundles game data: you supply the disc.

$ErrorActionPreference = 'Stop'
$Root    = Split-Path -Parent $PSScriptRoot
$Log     = Join-Path $Root 'setup.log'
$Toolkit = Join-Path $Root 'deps\xboxrecomp'
# The toolkit with this port's runtime (GPU renderer, widescreen, mouse...).
$ToolkitUrl = 'https://github.com/Raizhald/xboxrecomp-port'
$ToolkitRef = 'main'
Set-Location $Root
"=== setup $(Get-Date -Format s) ===" | Out-File $Log -Append -Encoding utf8

function Say($m)  { Write-Host $m; $m | Out-File $Log -Append -Encoding utf8 }
function Fail($m) { Write-Host ""; Write-Host "Setup stopped: $m" -ForegroundColor Red
                    Write-Host "Details are in $Log"; Read-Host "Press Enter to close"; exit 1 }
function Ask($q)  { (Read-Host "$q [y/N]") -match '^[Yy]' }
function Run($what, [scriptblock]$cmd) {
    Say "--> $what"
    # Windows PowerShell turns a native program's stderr into an error record
    # once it is redirected, and under 'Stop' that ends the script -- on git's
    # "Cloning into ..." progress line. The exit code is the real verdict.
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $global:LASTEXITCODE = 0
    # Out-File, not >>: Windows PowerShell's >> appends UTF-16 to this UTF-8 log.
    & $cmd 2>&1 | ForEach-Object { "$_" } | Out-File $Log -Append -Encoding utf8
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -ne 0) { Fail "$what failed." }
}
function Have($exe) { [bool](Get-Command $exe -ErrorAction SilentlyContinue) }
function Install($id, $why, $size) {
    if (-not (Have 'winget')) { Fail "$why is missing and winget is not available; install it by hand (see README)." }
    if (-not (Ask "$why is not installed. Install $id with winget (about $size)?")) { Fail "$why is required." }
    Run "installing $id" { winget install --id $id -e --accept-package-agreements --accept-source-agreements }
    Say "Installed. If the next check still fails, close this window and run Setup.cmd again (PATH changes need a new window)."
}

# ---- 1. prerequisites --------------------------------------------------------
Say "Checking prerequisites..."
if (-not (Have 'py')) { Install 'Python.Python.3.12' 'Python 3' '30 MB' }
if (-not (Have 'py')) { Fail "Python is installed but 'py' is not on PATH yet; open a new window and run Setup.cmd again." }
# A native program's stderr under 'Stop' ends the script (see Run), and a
# missing module prints a traceback there: check with 'Continue'.
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& py -3 -c "import capstone" 2>$null | Out-Null
$haveCapstone = ($LASTEXITCODE -eq 0)
$ErrorActionPreference = $prev
if (-not $haveCapstone) {
    if (-not (Ask "The Python package 'capstone' (disassembler, about 3 MB) is missing. Install it with pip?")) { Fail "capstone is required." }
    Run 'pip install capstone' { py -3 -m pip install --user capstone }
}
if (-not (Have 'git')) { Install 'Git.Git' 'Git (also provides bash)' '60 MB' }
if (-not (Have 'cmake')) { Install 'Kitware.CMake' 'CMake' '40 MB' }
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
function Find-VC {
    if (-not (Test-Path $vswhere)) { return $null }
    & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationVersion
}
$vcVersion = Find-VC
if (-not $vcVersion) {
    if (-not (Ask "The Visual Studio 2022 C++ build tools are not installed. Install them with winget (about 6 GB)?")) { Fail "a C compiler is required." }
    Run 'installing VS 2022 Build Tools' { winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-package-agreements --accept-source-agreements --override "--quiet --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended" }
    $vcVersion = Find-VC
    if (-not $vcVersion) { Fail "the C++ build tools were installed but not found; restart the PC and run Setup.cmd again." }
}

# Pick the CMake generator for that Visual Studio explicitly. Left to itself,
# CMake falls back to "NMake Makefiles" when it does not know the installed
# Visual Studio (an older CMake and a newer VS), and NMake then fails with
# "does not support platform specification" / "CMAKE_C_COMPILER not set".
$vsMajor = [int](([string]$vcVersion).Split('.')[0])
$vsGenerators = @{
    16 = @('Visual Studio 16 2019', [version]'3.14')
    17 = @('Visual Studio 17 2022', [version]'3.21')
    18 = @('Visual Studio 18 2026', [version]'4.2')
}
if (-not $vsGenerators.ContainsKey($vsMajor)) { Fail "Visual Studio $vcVersion is not known to this setup; please report it in an Issue on GitHub." }
$Generator  = $vsGenerators[$vsMajor][0]
$needCmake  = $vsGenerators[$vsMajor][1]
function Get-CMakeVersion {
    $line = (& cmake --version 2>$null | Select-Object -First 1)
    if ("$line" -match '(\d+)\.(\d+)(\.(\d+))?') { [version]"$($Matches[1]).$($Matches[2]).$([int]$Matches[4])" } else { [version]'0.0' }
}
if (-not (Have 'cmake')) { Fail "CMake is installed but not on PATH yet; open a new window and run Setup.cmd again." }
$cmakeVersion = Get-CMakeVersion
if ($cmakeVersion -lt $needCmake) {
    if (-not (Ask "Your CMake $cmakeVersion is too old for $Generator (needs $needCmake or newer). Update it with winget?")) { Fail "CMake $needCmake or newer is required; get it from https://cmake.org/download/." }
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & winget upgrade --id Kitware.CMake -e --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { "$_" } | Out-File $Log -Append -Encoding utf8
    if ($LASTEXITCODE -ne 0) {
        & winget install --id Kitware.CMake -e --force --accept-package-agreements --accept-source-agreements 2>&1 | ForEach-Object { "$_" } | Out-File $Log -Append -Encoding utf8
    }
    $ErrorActionPreference = $prev
    $cmakeVersion = Get-CMakeVersion
    if ($cmakeVersion -lt $needCmake) {
        Fail "CMake is still $cmakeVersion. Close this window and run Setup.cmd again; if it stays old, uninstall the old CMake (or remove it from PATH) and install the newest from https://cmake.org/download/."
    }
}
Say "Compiler: Visual Studio $vcVersion, CMake $cmakeVersion, generator '$Generator'."
$bash = Join-Path (Split-Path (Split-Path (Get-Command git).Source)) 'bin\bash.exe'
if (-not (Test-Path $bash)) { Fail "Git's bash.exe was not found next to git; reinstall Git for Windows." }

# ---- 2. toolkit ----------------------------------------------------------------
if (-not (Test-Path (Join-Path $Toolkit '.git'))) {
    Run "fetching the xboxrecomp toolkit" { git clone --branch $ToolkitRef $ToolkitUrl $Toolkit }
} else { Say "Toolkit already present: $Toolkit" }

# ---- 3. your disc --------------------------------------------------------------
if (-not (Test-Path (Join-Path $Root 'game\default.xbe'))) {
    # One level down too: a downloaded disc usually unpacks into its own folder.
    $iso = Get-ChildItem -Path $Root, "$env:USERPROFILE\Downloads" -Filter '*.iso' -Recurse -Depth 1 -ErrorAction SilentlyContinue |
           Where-Object { $_.Name -match 'Fallout' -and $_.Name -match 'Brotherhood' } | Select-Object -First 1
    if ($iso -and (Ask "Use this disc image: $($iso.FullName)?")) { $path = $iso.FullName }
    else { $path = (Read-Host "Path to your Fallout: Brotherhood of Steel (USA) .iso, or to a folder with its files (default.xbe)").Trim('"') }
    if (-not (Test-Path $path)) { Fail "nothing at '$path'." }
    if ((Test-Path $path -PathType Container)) {
        # An already unpacked disc: copy it in.
        if (-not (Test-Path (Join-Path $path 'default.xbe'))) { Fail "'$path' has no default.xbe; point to the folder the disc was unpacked into." }
        Run 'copying your game files into game\' { robocopy $path (Join-Path $Root 'game') /E /NFL /NDL /NJH /NJS | Out-Null; $global:LASTEXITCODE = [int]($LASTEXITCODE -ge 8) }
    } else {
        Run 'unpacking your disc into game\' { Push-Location $Toolkit; py -3 -m tools.xiso unpack $path -o (Join-Path $Root 'game'); $c = $LASTEXITCODE; Pop-Location; $global:LASTEXITCODE = $c }
    }
} else { Say "Disc already unpacked into game\" }

# ---- 3b. the right game? ------------------------------------------------------
# The port is built for one release: the USA disc. Another region or version
# has different code, so the recompiled game would not run.
$xbeHash = (Get-FileHash -Algorithm SHA256 (Join-Path $Root 'game\default.xbe')).Hash.ToLower()
if ($xbeHash -ne '9295b6e0cc70024392c34f2df8795e5d28c9592b9cda45853549029dd833919c') {
    Say "Warning: game\default.xbe is not the USA release this port is made for (SHA-256 $xbeHash)."
    if (-not (Ask "Continue anyway? It will most likely not work.")) {
        Fail "the disc is not Fallout: Brotherhood of Steel (USA). Delete the game folder and run Setup.cmd again with the USA disc image."
    }
} else { Say "Disc checked: Fallout: Brotherhood of Steel (USA)." }

# ---- 4. generate the C ---------------------------------------------------------
if (-not (Test-Path (Join-Path $Root 'src\game\recomp\gen\recomp_funcs.h'))) {
    $env:RECOMP = $Toolkit
    Run 'generating C from your disc (about 3 minutes)' { & $bash ./regen.sh --disasm }
} else { Say "Generated C already present (delete src\game\recomp\gen to redo)" }

# ---- 5. build ------------------------------------------------------------------
if (-not (Test-Path (Join-Path $Root 'bin\fbos.exe'))) {
    # A generator set in the environment would override ours, and a build
    # folder configured with another generator (e.g. a failed NMake attempt)
    # cannot be reused: CMake refuses to switch generators in place.
    Remove-Item Env:CMAKE_GENERATOR, Env:CMAKE_GENERATOR_PLATFORM, Env:CMAKE_GENERATOR_TOOLSET -ErrorAction SilentlyContinue
    $cache = Join-Path $Root 'build-msvc\CMakeCache.txt'
    if ((Test-Path $cache) -and -not (Select-String -Path $cache -SimpleMatch "CMAKE_GENERATOR:INTERNAL=$Generator" -Quiet)) {
        Say "Removing build-msvc\ left over from a build with another generator."
        Remove-Item -Recurse -Force (Join-Path $Root 'build-msvc')
    }
    Run 'configuring the build' { cmake -S . -B build-msvc -G $Generator -A x64 "-DXBOXRECOMP_DIR=$Toolkit" }
    Run 'building (several minutes; your machine will be busy)' { cmake --build build-msvc --config Release }
} else { Say "Already built: bin\fbos.exe" }

# ---- 6. shortcuts -------------------------------------------------------------
$desk = [Environment]::GetFolderPath('Desktop')
if (-not (Test-Path (Join-Path $desk 'Fallout Brotherhood of Steel.lnk')) -and
    (Ask "Put 'Fallout Brotherhood of Steel' and its Settings on the desktop?")) {
    $sh = New-Object -ComObject WScript.Shell
    foreach ($l in @(@('Fallout Brotherhood of Steel', 'Play.cmd'), @('Fallout Brotherhood of Steel - Settings', 'Settings.cmd'))) {
        $lnk = $sh.CreateShortcut((Join-Path $desk "$($l[0]).lnk"))
        $lnk.TargetPath = Join-Path $Root $l[1]
        $lnk.WorkingDirectory = $Root
        $lnk.IconLocation = "$env:SystemRoot\System32\shell32.dll,137"
        $lnk.Save()
    }
    Say "Shortcuts are on the desktop."
}

Say ""
Say "Done. Start the game with Play.cmd (Settings.cmd for resolution, widescreen, controls)."
if (Ask "Start the game now?") { Start-Process -FilePath (Join-Path $Root 'Play.cmd') -WorkingDirectory $Root }
