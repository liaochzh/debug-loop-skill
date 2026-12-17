@echo off
setlocal
rem safe_run.cmd - Windows entry for debug-loop safe_run (preferred over calling .ps1 directly).
rem Usage: safe_run.cmd [--profile ui|build|ios|macos] [--net|--no-net]
rem                      [--project-root DIR] [--timeout SECONDS] [--background]
rem                      -- <cmd...>
rem Exit codes are passed through from safe_run.ps1
rem   0 ok / N cmd exit / 2 usage / 117 fail-closed / 124 timeout / 126 policy denied.

set "PS="
where powershell.exe >nul 2>nul
if not errorlevel 1 set "PS=powershell.exe"
if not defined PS (
  if exist "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" (
    set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
  )
)
if not defined PS (
  echo safe_run: powershell.exe not found ^(fail-closed: command not executed^) 1>&2
  exit /b 117
)

set "PS1=%~dp0safe_run.ps1"
if not exist "%PS1%" (
  echo safe_run: safe_run.ps1 missing next to safe_run.cmd ^(fail-closed: command not executed^) 1>&2
  exit /b 117
)

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
exit /b %ERRORLEVEL%
