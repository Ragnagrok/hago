# Installs Hago in Windows, or its newest version over the one there is:
#
#   irm https://hago.ragnagrok.com/install.ps1 | iex
#
# It goes in ~\.hago, or in HAGO_HOME: bin\hago.exe, and go\ with a Go of its own if
# there is none in the PATH, or one older than 1.27; and bin is added to the user's PATH.
# HAGO_VERSION=v0.1.0 installs that version.
& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  $home_ = if ($env:HAGO_HOME) { $env:HAGO_HOME } else { Join-Path $HOME '.hago' }
  $from = if ($env:HAGO_FROM) { $env:HAGO_FROM } else { 'https://github.com/Ragnagrok/hago/releases' }
  $at = if ($env:HAGO_VERSION) { "$from/download/$env:HAGO_VERSION" } else { "$from/latest/download" }
  $work = Join-Path $home_ "new.$PID"
  $bin = Join-Path $home_ 'bin'
  New-Item -ItemType Directory -Force $work, $bin | Out-Null
  try {
    $file = 'hago-windows-amd64.zip'
    Write-Host "Downloading $file"
    Invoke-WebRequest -UseBasicParsing "$at/$file" -OutFile "$work\$file"
    Invoke-WebRequest -UseBasicParsing "$at/checksums.txt" -OutFile "$work\checksums.txt"
    $line = Get-Content "$work\checksums.txt" | Where-Object { $_.EndsWith(" $file") }
    if (-not $line -or (Get-FileHash "$work\$file").Hash -ne $line.Split(' ')[0]) { throw "$file is not what the release says it is" }
    Expand-Archive "$work\$file" $work
    Move-Item -Force "$work\hago.exe" "$bin\hago.exe"

    $good = $false
    if (Get-Command go -ErrorAction SilentlyContinue) {
      $good = ((go env GOVERSION) -match '^go1\.(\d+)') -and ([int]$Matches[1] -ge 27)
    }
    $own = Join-Path $home_ 'go'
    if ($good) {
      if (Test-Path "$own\of-hago") { Remove-Item -Recurse -Force $own }
    } elseif (-not (Test-Path "$own\bin\go.exe")) {
      $go = (Invoke-RestMethod 'https://go.dev/VERSION?m=text').Split("`n")[0].Trim()
      $file = "$go.windows-amd64.zip"
      Write-Host "Downloading $go, as there is no Go 1.27 or later in the PATH"
      Invoke-WebRequest -UseBasicParsing "https://dl.google.com/go/$file" -OutFile "$work\$file"
      Invoke-WebRequest -UseBasicParsing "https://dl.google.com/go/$file.sha256" -OutFile "$work\go.sha256"
      if ((Get-FileHash "$work\$file").Hash -ne (Get-Content "$work\go.sha256").Trim().Split(' ')[0]) { throw "$file is not what go.dev says it is" }
      Expand-Archive "$work\$file" $work
      if (Test-Path $own) { throw "$own is in the way of a Go for hago: install Go 1.27, or choose another HAGO_HOME" }
      New-Item -ItemType File "$work\go\of-hago" | Out-Null
      Move-Item "$work\go" $own
    }

    & "$bin\hago.exe" version
    $path = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not (";$path;".Contains(";$bin;"))) {
      [Environment]::SetEnvironmentVariable('Path', "$bin;$path", 'User')
      $env:Path = "$bin;$env:Path"
      Write-Host "$bin was added to your PATH: open a new terminal to have it"
    }
  } finally {
    Remove-Item -Recurse -Force $work
  }
}
