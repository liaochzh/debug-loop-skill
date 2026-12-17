#Requires -Version 5.1
# safe_run.ps1 - native Windows safe-run entry for debug-loop (no bash / Git Bash).
#
# Usage:
#   safe_run.ps1 [--profile ui|build|ios|macos] [--net|--no-net]
#                [--project-root DIR] [--timeout SECONDS] [--background]
#                -- <cmd...>
#
# Semantics (Windows emulation of safe_run.sh; no Seatbelt available):
#   - Command whitelist: only known debug/build/read-only commands are allowed;
#     unknown heads are blocked (exit 126). No wildcard `*` allow.
#   - Dangerous commands are blocked (rm -rf / Remove-Item -Recurse -Force /
#     format / shutdown / registry writes / sudo / etc.) with a clear stderr line.
#   - Medium-risk commands print a [safe_run] WARN line (e.g. git push, installs).
#   - Sensitive paths (.env family except .debug.env, .ssh/.aws/.gnupg/.netrc,
#     auth.json, .local/share/opencode) are blocked when present in arguments.
#   - --net defaults to on for --profile build, off otherwise. In off mode known
#     network clients and network git subcommands are blocked (best effort; this
#     is a wrapper policy, not an OS sandbox - see references/permission-discipline.md).
#   - --project-root must be under the allowed roots ($HOME/projects, $HOME/Projects,
#     %TEMP%). If omitted and cwd is outside allowed roots, the work/log root
#     narrows to %TEMP%/opencode.
#   - --timeout N kills the child process tree after N seconds (exit 124).
#   - --background starts a detached PowerShell job runner and returns immediately:
#     job files land in <root>/build/debug/safe_run/<job_id>.{log,pid,exit,cmd,runner.ps1}
#     (output dir created under the resolved project root; fallback %TEMP%/opencode).
#   - Exports SAFE_RUN_PROFILE and SAFE_RUN_NET to the child, mirroring safe_run.sh.
#
# Exit codes:
#   0    command succeeded
#   N    command exit code passed through unchanged
#   2    usage error (bad option / missing command / invalid --project-root)
#   117  fail-closed (cannot prepare wrappers/job dir or start PowerShell child)
#   124  timeout (child tree killed)
#   126  blocked by whitelist / dangerous-command / protected-path / net-off policy
#
# Limitations (honest): Windows has no per-process Seatbelt-like sandbox, so
# write-surface confinement and per-port network filtering are NOT kernel-enforced.
# The whitelist + dangerous-pattern + sensitive-path + net-off checks are the
# enforceable boundary of this wrapper. Scripts executed by the wrapper inherit
# full user privileges, same as the invoking shell.

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

function Write-Err([string]$msg) {
  [Console]::Error.WriteLine($msg)
}

function Exit-Usage([string]$msg) {
  Write-Err ("safe_run: " + $msg)
  exit 2
}

function Exit-Sandbox([string]$msg) {
  Write-Err ("safe_run: " + $msg + " (fail-closed: command not executed)")
  exit 117
}

function Exit-Denied([string]$msg) {
  Write-Err ("safe_run: BLOCKED " + $msg + " (policy denied)")
  exit 126
}

function Get-NormalizedPath([string]$p) {
  if ([string]::IsNullOrWhiteSpace($p)) { return $null }
  try {
    $full = [System.IO.Path]::GetFullPath($p)
  } catch {
    return $null
  }
  $full = $full -replace '\\', '/'
  if ($full -match '^[A-Za-z]:/$') {
    return ($full.Substring(0, 1).ToUpperInvariant() + ':/')
  }
  if ($full.Length -gt 1) { $full = $full.TrimEnd('/') }
  return $full
}

function Test-InAllowRoots([string]$realPath, [string[]]$roots) {
  $p = $realPath.TrimEnd('/')
  foreach ($base in $roots) {
    $b = ([string]$base).TrimEnd('/')
    if ($p.Equals($b, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($p.StartsWith(($b + '/'), [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return $false
}

function Test-ScriptPathAllowed([string]$scriptPath, [string[]]$roots, [string[]]$skillRoots) {
  if ([string]::IsNullOrWhiteSpace($scriptPath)) { return $false }
  $p = $scriptPath
  if (-not [System.IO.Path]::IsPathRooted($p)) {
    $p = Join-Path (Get-Location).Path $p
  }
  $n = Get-NormalizedPath $p
  if (-not $n) { return $false }
  return (Test-InAllowRoots $n $roots) -or (Test-InAllowRoots $n $skillRoots)
}

function ConvertTo-PsLiteral([string]$s) {
  return "'" + ($s -replace "'", "''") + "'"
}

function Get-GitSubcommand([object[]]$c) {
  if ($c.Count -lt 2) { return '' }
  $withVal = @('-c', '-C', '--git-dir', '--work-tree', '--namespace', '--super-prefix', '--config-env')
  $j = 1
  while ($j -lt $c.Count) {
    $t = [string]$c[$j]
    if ($t -eq '--') {
      $j++
      if ($j -lt $c.Count) { return ([string]$c[$j]).ToLowerInvariant() }
      return ''
    }
    if ($t.StartsWith('-')) {
      if ($withVal -contains $t) { $j += 2; continue }
      $j++
      continue
    }
    return $t.ToLowerInvariant()
  }
  return ''
}

function Test-PowerShellAllowed([object[]]$c, [string[]]$roots, [string[]]$skillRoots) {
  if ($c.Count -lt 3) { return $false }
  $file = $null
  $j = 1
  while ($j -lt $c.Count) {
    $x = ([string]$c[$j]).ToLowerInvariant()
    if ($x -eq '-file' -or $x -eq '-f') {
      if ($j + 1 -ge $c.Count) { return $false }
      $file = [string]$c[$j + 1]
      break
    }
    if ($x -eq '-command' -or $x -eq '-c' -or $x -eq '-encodedcommand' -or $x -eq '-ec' -or $x -eq '-enc' -or $x -eq '-e') {
      return $false
    }
    if ($x.StartsWith('-command') -or $x.StartsWith('-encodedcommand')) { return $false }
    $j++
  }
  if (-not $file) { return $false }
  if (-not $file.ToLowerInvariant().EndsWith('.ps1')) { return $false }
  return (Test-ScriptPathAllowed $file $roots $skillRoots)
}

$RawArgs = @($args)

# ---------------- parse CLI (compatible with safe_run.sh) ----------------
$ProfileKind = 'ui'
$NetMode = 'auto'
$Root = ''
$TimeoutSec = 0
$Background = $false
$Idx = 0

while ($Idx -lt $RawArgs.Count) {
  $a = [string]$RawArgs[$Idx]
  if ($a -eq '--profile') {
    if ($Idx + 1 -ge $RawArgs.Count) { Exit-Usage '--profile requires a value' }
    $v = [string]$RawArgs[$Idx + 1]
    if ([string]::IsNullOrEmpty($v)) { Exit-Usage '--profile value cannot be empty' }
    if ($v.StartsWith('-')) { Exit-Usage ("--profile value cannot start with '-' (got: " + $v + ")") }
    $ProfileKind = $v
    $Idx += 2
  } elseif ($a -eq '--net') {
    $NetMode = 'on'
    $Idx++
  } elseif ($a -eq '--no-net') {
    $NetMode = 'off'
    $Idx++
  } elseif ($a -eq '--project-root') {
    if ($Idx + 1 -ge $RawArgs.Count) { Exit-Usage '--project-root requires a value' }
    $v = [string]$RawArgs[$Idx + 1]
    if ([string]::IsNullOrEmpty($v)) { Exit-Usage '--project-root value cannot be empty' }
    if ($v.StartsWith('-')) { Exit-Usage ("--project-root value cannot start with '-' (got: " + $v + ")") }
    $Root = $v
    $Idx += 2
  } elseif ($a -eq '--timeout') {
    if ($Idx + 1 -ge $RawArgs.Count) { Exit-Usage '--timeout requires a value' }
    $v = [string]$RawArgs[$Idx + 1]
    if ([string]::IsNullOrEmpty($v)) { Exit-Usage '--timeout value cannot be empty' }
    if ($v.StartsWith('-')) { Exit-Usage ("--timeout value cannot start with '-' (got: " + $v + ")") }
    $n = 0
    if (-not [int]::TryParse($v, [ref]$n) -or $n -lt 1) {
      Exit-Usage ("--timeout requires a positive integer (got: " + $v + ")")
    }
    $TimeoutSec = $n
    $Idx += 2
  } elseif ($a -eq '--background') {
    $Background = $true
    $Idx++
  } elseif ($a -eq '--') {
    $Idx++
    break
  } elseif ($a -eq '-h' -or $a -eq '--help') {
    Write-Output 'Usage: safe_run.ps1 [--profile ui|build|ios|macos] [--net|--no-net] [--project-root DIR] [--timeout SECONDS] [--background] -- <cmd...>'
    exit 0
  } elseif ($a -match '^--[^=]+=') {
    Exit-Usage ("unsupported '--opt=value' form, use a space (got: " + $a + ")")
  } else {
    break
  }
}

$Cmd = @()
if ($Idx -lt $RawArgs.Count) {
  $Cmd = @($RawArgs[$Idx..($RawArgs.Count - 1)])
}
if ($Cmd.Count -eq 0) {
  Write-Err 'safe_run: missing command (usage: safe_run.ps1 [--profile P] -- <cmd...>)'
  exit 2
}

if (@('ui', 'build', 'ios', 'macos') -notcontains $ProfileKind) {
  Exit-Usage ("unknown profile '" + $ProfileKind + "'")
}

# ---------------- environment / paths ----------------
$HomeDirRaw = $env:USERPROFILE
if ([string]::IsNullOrWhiteSpace($HomeDirRaw)) { $HomeDirRaw = [Environment]::GetFolderPath('UserProfile') }
if ([string]::IsNullOrWhiteSpace($HomeDirRaw)) { Exit-Sandbox 'cannot determine USERPROFILE' }
$HomeDir = Get-NormalizedPath $HomeDirRaw
if (-not $HomeDir) { Exit-Sandbox 'cannot normalize USERPROFILE' }

$TempRaw = $env:TEMP
if ([string]::IsNullOrWhiteSpace($TempRaw)) { $TempRaw = $env:TMP }
if ([string]::IsNullOrWhiteSpace($TempRaw)) { $TempRaw = [System.IO.Path]::GetTempPath() }
$TempRoot = Get-NormalizedPath $TempRaw
if (-not $TempRoot) { Exit-Sandbox 'cannot normalize TEMP directory' }
$TmpBase = ($TempRoot.TrimEnd('/') + '/opencode')
try {
  New-Item -ItemType Directory -Force -Path $TmpBase | Out-Null
} catch {
  Exit-Sandbox ("cannot create temp base " + $TmpBase)
}

$AllowRoots = @(
  (Get-NormalizedPath (Join-Path $HomeDir 'projects')),
  (Get-NormalizedPath (Join-Path $HomeDir 'Projects')),
  $TempRoot
) | Where-Object { $_ }
$SkillExecRoots = @(
  (Get-NormalizedPath (Join-Path $HomeDir '.config/opencode/skills')),
  (Get-NormalizedPath (Join-Path $HomeDir '.config/opencode/scripts'))
) | Where-Object { $_ }

$ExplicitRoot = $false
if ([string]::IsNullOrWhiteSpace($Root)) {
  $Root = (Get-Location).Path
} else {
  $ExplicitRoot = $true
}
$RootReal = Get-NormalizedPath $Root
if (-not $RootReal -or -not (Test-Path -LiteralPath $RootReal -PathType Container)) {
  Exit-Usage ("project root does not exist or is not a directory: " + $Root)
}
$DenyRoot = $false
if ($RootReal -eq '/' -or $RootReal -match '^[A-Za-z]:/$' -or $RootReal.Equals($HomeDir, [System.StringComparison]::OrdinalIgnoreCase)) {
  $DenyRoot = $true
}
if ($ExplicitRoot) {
  foreach ($base in $AllowRoots) {
    if ($RootReal.Equals($base, [System.StringComparison]::OrdinalIgnoreCase)) { $DenyRoot = $true; break }
  }
}
if ($DenyRoot -or (-not (Test-InAllowRoots $RootReal $AllowRoots))) {
  if ($ExplicitRoot) {
    Write-Err ("safe_run: project root '" + $RootReal + "' is not in the allowed list.")
    Write-Err ("           allowed roots: " + ($AllowRoots -join ', '))
    Write-Err "           update ALLOW_ROOTS in safe_run.ps1 to add a new root (never use HOME itself)."
    exit 2
  }
  Write-Err ("safe_run: current directory '" + $RootReal + "' is not in the allowed list => log root narrowed to " + $TmpBase + ";")
  Write-Err '           pass --project-root <project dir> to write under the project.'
  $RootReal = $TmpBase
}
$Root = $RootReal

if ($NetMode -eq 'auto') {
  if ($ProfileKind -eq 'build') { $NetMode = 'on' } else { $NetMode = 'off' }
}

# ---------------- policy checks (whitelist / dangerous / sensitive / net) ----------------
$Joined = ($Cmd | ForEach-Object { [string]$_ }) -join ' '
$JoinedLower = $Joined.ToLowerInvariant()
$HeadRaw = [string]$Cmd[0]
$HeadFile = [System.IO.Path]::GetFileName($HeadRaw)
$HeadLower = $HeadFile.ToLowerInvariant()
$HeadBase = $HeadLower
if ($HeadBase.EndsWith('.exe')) { $HeadBase = $HeadBase.Substring(0, $HeadBase.Length - 4) }

$DangerHeads = @(
  'rm', 'rmdir', 'rd', 'del', 'erase', 'remove-item', 'ri',
  'format', 'diskpart', 'mkfs', 'fdisk', 'sudo',
  'shutdown', 'reboot', 'restart-computer', 'stop-computer',
  'reg', 'sc', 'takeown', 'icacls', 'cacls', 'taskkill', 'stop-process', 'kill', 'killall',
  'wmic', 'schtasks', 'netsh', 'net', 'attrib', 'chmod', 'chown', 'bcdedit', 'bootrec'
)
if ($DangerHeads -contains $HeadBase) {
  Exit-Denied ("dangerous command head '" + $HeadRaw + "'")
}

$DangerRules = @(
  @('\brm\s+-[a-z]*[rf][a-z]*\b', 'rm recursive/force'),
  @('\b(rm|del|erase|rd|rmdir)\b.*(/[a-z]*[sqf][a-z]*|\b--recursive\b|\b--force\b)', 'recursive/force delete arguments'),
  @('\bremove-item\b.*\-(recurse|r|force|f)\b', 'Remove-Item recursive/force'),
  @('\b(format|diskpart|mkfs|fdisk|bcdedit|bootrec)\b', 'disk/boot modification'),
  @('\b(shutdown|restart-computer|stop-computer|reboot)\b', 'system power operation'),
  @('\breg\s+(add|delete|import|restore|save|load|unload)\b', 'registry modification'),
  @('\b(takeown|icacls|cacls)\b', 'ACL/ownership modification'),
  @('\bsudo\b', 'privilege escalation'),
  @('\b(invoke-expression|iex|set-executionpolicy)\b', 'dynamic code / execution policy change'),
  @('\b(curl|wget|invoke-webrequest|iwr|invoke-restmethod|irm)\b.*\|\s*(iex|powershell|pwsh|cmd|bash|sh)\b', 'remote content piped to shell')
)
foreach ($rule in $DangerRules) {
  if ($JoinedLower -match $rule[0]) {
    Exit-Denied ("dangerous command pattern (" + $rule[1] + "): " + $Joined)
  }
}

foreach ($argObj in $Cmd) {
  $al = ([string]$argObj).ToLowerInvariant() -replace '\\', '/'
  if ($al -match '(^|/)\.env($|/|\.)' -and -not ($al -match '\.debug\.env')) {
    Exit-Denied ("sensitive path (.env family): " + $argObj)
  }
  if ($al -match '(^|/)(\.ssh|\.aws|\.gnupg)(/|$)' -or
      $al -match '(^|/)\.netrc$' -or
      $al -match '(^|/)auth\.json$' -or
      $al -match '(^|/)\.local/share/opencode(/|$)') {
    Exit-Denied ("sensitive credential path: " + $argObj)
  }
}

$GitSub = ''
if ($HeadBase -eq 'git') { $GitSub = Get-GitSubcommand $Cmd }
$NetHeads = @(
  'curl', 'wget', 'ssh', 'scp', 'sftp', 'ftp', 'telnet', 'nc', 'ncat',
  'invoke-webrequest', 'iwr', 'invoke-restmethod', 'irm', 'test-netconnection', 'start-bitstransfer'
)
if ($NetMode -eq 'off') {
  if ($NetHeads -contains $HeadBase) {
    Exit-Denied ("network command '" + $HeadRaw + "' while net mode is off (use --net or --profile build)")
  }
  if ($HeadBase -eq 'git' -and @('push', 'pull', 'fetch', 'clone', 'ls-remote', 'submodule') -contains $GitSub) {
    Exit-Denied ("network git subcommand '" + $GitSub + "' while net mode is off (use --net or --profile build)")
  }
} else {
  if ($NetHeads -contains $HeadBase) {
    Write-Err ("[safe_run] WARN: network command allowed because net mode is on: " + $Joined)
  }
  if ($HeadBase -eq 'git' -and @('push', 'pull', 'fetch', 'clone', 'submodule') -contains $GitSub) {
    Write-Err ("[safe_run] WARN: network git subcommand allowed because net mode is on: git " + $GitSub)
  }
}
if (@('npm', 'npx', 'yarn', 'pnpm') -contains $HeadBase -and $JoinedLower -match '\binstall\b|\badd\b|\bci\b') {
  Write-Err ("[safe_run] WARN: package install command: " + $Joined)
}
if (@('pip', 'pip3') -contains $HeadBase -and $JoinedLower -match '\binstall\b') {
  Write-Err ("[safe_run] WARN: package install command: " + $Joined)
}
if ($HeadBase -eq 'adb' -and $JoinedLower -match '\buninstall\b') {
  Write-Err ("[safe_run] WARN: adb uninstall command: " + $Joined)
}

$AllowedHeads = @(
  'echo', 'write-output', 'write-host', 'printf',
  'git', 'adb', 'fastboot', 'maestro', 'flutter', 'dart', 'gradle', 'gradlew', 'gradlew.bat',
  'java', 'javac', 'kotlinc', 'node', 'npm', 'npx', 'yarn', 'pnpm',
  'python', 'python3', 'py', 'pip', 'pip3', 'uv', 'pytest',
  'where', 'where.exe', 'which', 'ls', 'dir', 'get-childitem', 'gci',
  'cat', 'type', 'get-content', 'gc', 'head', 'tail', 'select-string', 'sls',
  'findstr', 'find', 'rg', 'grep', 'sort', 'sort-object', 'measure-object', 'select-object',
  'get-item', 'gi', 'test-path', 'resolve-path', 'get-location', 'gl', 'pwd',
  'get-process', 'gps', 'get-service', 'gsv', 'get-command', 'gcm', 'get-date',
  'ipconfig', 'tasklist', 'whoami', 'hostname', 'sleep', 'start-sleep',
  'format-table', 'ft', 'out-string', 'convertto-json', 'convertfrom-json', 'jq'
)
if ($NetMode -eq 'on') { $AllowedHeads += $NetHeads }

$IsScriptHead = $HeadRaw.ToLowerInvariant().EndsWith('.ps1')
$HeadAllowed = $false
if ($IsScriptHead) {
  $HeadAllowed = Test-ScriptPathAllowed $HeadRaw $AllowRoots $SkillExecRoots
} elseif ($HeadBase -eq 'powershell' -or $HeadBase -eq 'powershell.exe' -or $HeadBase -eq 'pwsh' -or $HeadBase -eq 'pwsh.exe') {
  $HeadAllowed = Test-PowerShellAllowed $Cmd $AllowRoots $SkillExecRoots
} elseif ($AllowedHeads -contains $HeadBase) {
  $HeadAllowed = $true
}
if (-not $HeadAllowed) {
  if ($IsScriptHead) {
    Exit-Denied ("PowerShell script path outside allowed roots: " + $HeadRaw)
  }
  Exit-Denied ("command not in safe_run whitelist: " + $HeadRaw)
}

# Direct .ps1 command: execute via a fresh powershell.exe so exit codes are clean.
if ($IsScriptHead) {
  $psRest = @()
  if ($Cmd.Count -gt 1) { $psRest = @($Cmd[1..($Cmd.Count - 1)]) }
  $Cmd = @('powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $HeadRaw) + $psRest
}

# ---------------- locate PowerShell host (fail-closed) ----------------
$PSExe = 'powershell.exe'
$psHomeExe = Join-Path $PSHOME 'powershell.exe'
if (Test-Path -LiteralPath $psHomeExe -PathType Leaf) {
  $PSExe = $psHomeExe
} else {
  $cmdFound = Get-Command 'powershell.exe' -ErrorAction SilentlyContinue
  if ($cmdFound) { $PSExe = $cmdFound.Source } else { Exit-Sandbox 'powershell.exe not found' }
}

$env:SAFE_RUN_PROFILE = $ProfileKind
$env:SAFE_RUN_NET = $NetMode

# ---------------- background mode ----------------
if ($Background) {
  $OutDir = (($Root.TrimEnd('/')) + '/build/debug/safe_run')
  try {
    New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
  } catch {
    Exit-Sandbox ("cannot create output directory " + $OutDir)
  }
  $Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $Rand = [Guid]::NewGuid().ToString('N').Substring(0, 6)
  $JobId = $Stamp + '-' + $PID + '-' + $Rand
  $LogFile = $OutDir + '/' + $JobId + '.log'
  $PidFile = $OutDir + '/' + $JobId + '.pid'
  $ExitFile = $OutDir + '/' + $JobId + '.exit'
  $CmdFile = $OutDir + '/' + $JobId + '.cmd'
  $RunnerPath = $OutDir + '/' + $JobId + '.runner.ps1'

  try {
    Set-Content -LiteralPath $CmdFile -Value $Joined -Encoding UTF8
  } catch {
    Exit-Sandbox ("cannot write job command file " + $CmdFile)
  }

  $Fwd = @('--profile', $ProfileKind, '--project-root', $Root)
  if ($NetMode -eq 'on') { $Fwd += '--net' } else { $Fwd += '--no-net' }
  if ($TimeoutSec -gt 0) { $Fwd += @('--timeout', [string]$TimeoutSec) }
  $Fwd += '--'
  foreach ($c in $Cmd) { $Fwd += [string]$c }
  $FwdLits = @()
  foreach ($f in $Fwd) { $FwdLits += (ConvertTo-PsLiteral ([string]$f)) }

  $RunnerLines = @(
    "`$ErrorActionPreference = 'Continue'",
  "`$ProgressPreference = 'SilentlyContinue'",
    ("`$logFile = " + (ConvertTo-PsLiteral $LogFile)),
    ("`$exitFile = " + (ConvertTo-PsLiteral $ExitFile)),
    ("`$fwd = @(" + ($FwdLits -join ', ') + ")"),
    ("& " + (ConvertTo-PsLiteral $PSExe) + " -NoProfile -ExecutionPolicy Bypass -File " + (ConvertTo-PsLiteral $PSCommandPath) + " @fwd *>&1 | Out-File -LiteralPath `$logFile -Encoding UTF8"),
    "`$ok = `$?",
    "`$code = `$LASTEXITCODE",
    "if (`$null -eq `$code) { if (`$ok) { `$code = 0 } else { `$code = 1 } }",
    "Add-Content -LiteralPath `$logFile -Value ('[safe_run] exit=' + `$code) -Encoding UTF8",
    "Set-Content -LiteralPath `$exitFile -Value `$code -Encoding ASCII",
    "exit `$code"
  )
  try {
    Set-Content -LiteralPath $RunnerPath -Value ($RunnerLines -join "`r`n") -Encoding ASCII
  } catch {
    Exit-Sandbox ("cannot write job runner " + $RunnerPath)
  }

  $RunnerCmd = '"' + $PSExe + '" -NoProfile -ExecutionPolicy Bypass -File "' + $RunnerPath + '"'
  # Detach via WMI Win32_Process.Create: a plain Start-Process child is killed when
  # the calling shell/session exits (e.g. non-interactive ssh / tool call), while a
  # WMI-created process is hosted by WmiPrvSE and survives the caller.
  $BgPid = 0
  try {
    $startup = New-CimInstance -ClassName Win32_ProcessStartup -Property @{
      ShowWindow = [uint16]0
    } -ClientOnly
    $wmiRes = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{
      CommandLine = $RunnerCmd
      CurrentDirectory = (Get-Location).Path
      ProcessStartupInformation = $startup
    }
    if ($null -ne $wmiRes -and [int]$wmiRes.ReturnValue -eq 0) { $BgPid = [int]$wmiRes.ProcessId }
  } catch {
    Exit-Sandbox ("cannot start background job runner: " + $_.Exception.Message)
  }
  if ($BgPid -le 0) { Exit-Sandbox 'background process did not start' }
  try {
    Set-Content -LiteralPath $PidFile -Value $BgPid -Encoding ASCII
  } catch {
    try { Stop-Process -Id $BgPid -Force -ErrorAction SilentlyContinue } catch {}
    Exit-Sandbox ("cannot write pid file " + $PidFile)
  }
  Write-Output '[safe_run] background job started'
  Write-Output ('job_id=' + $JobId)
  Write-Output ('pid=' + $BgPid)
  Write-Output ('log=' + $LogFile)
  Write-Output ('exit_file=' + $ExitFile)
  Write-Output ('cmd_file=' + $CmdFile)
  exit 0
}

# ---------------- foreground execution ----------------
$Lits = @()
foreach ($c in $Cmd) { $Lits += (ConvertTo-PsLiteral ([string]$c)) }
$WrapperLines = @(
  "`$ErrorActionPreference = 'Continue'",
  "`$ProgressPreference = 'SilentlyContinue'",
  ("`$c = @(" + ($Lits -join ', ') + ")"),
  "if (`$c.Length -le 1) { & `$c[0] } else { `$rest = @(`$c[1..(`$c.Length - 1)]); & `$c[0] @rest }",
  "`$ok = `$?",
  "`$code = `$LASTEXITCODE",
  "if (`$null -eq `$code) { if (`$ok) { `$code = 0 } else { `$code = 1 } }",
  "exit `$code"
)
$Encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($WrapperLines -join "`r`n")))

try {
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $PSExe
  $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -EncodedCommand ' + $Encoded
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $false
  $proc = [System.Diagnostics.Process]::Start($psi)
} catch {
  Exit-Sandbox ("cannot start PowerShell child: " + $_.Exception.Message)
}
if ($null -eq $proc) { Exit-Sandbox 'PowerShell child did not start' }

if ($TimeoutSec -gt 0) {
  $finished = $proc.WaitForExit($TimeoutSec * 1000)
  if (-not $finished) {
    try {
      & taskkill.exe /PID $proc.Id /T /F 2>$null | Out-Null
    } catch {}
    try { [void]$proc.WaitForExit(3000) } catch {}
    Write-Err ("safe_run: TIMEOUT after " + $TimeoutSec + "s (process tree killed)")
    exit 124
  }
} else {
  $proc.WaitForExit()
}
exit $proc.ExitCode
