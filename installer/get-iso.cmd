@echo off
rem Downloads the SuccubiOS live ISO into the folder this file is in: the
rem release's parts, each checked, joined into one ISO, and that checked
rem too. Attached to each release as Get-SuccubiOS-ISO.cmd, so that getting
rem the ISO on Windows is a double click and not three downloads and a
rem `copy /b`. It runs the repo's own prepare-usb.ps1 -IsoOnly, fetched
rem from the commit named below; nothing is installed, and nothing but
rem this folder is written to.
rem
rem @TAG@ and @REF@ are filled in when it's attached to a release
rem (.github/workflows/release-iso.yml): the release's tag, and the commit
rem to take the script from.
title SuccubiOS: downloading the ISO
set "SUCCUBIOS_DIR=%~dp0"
set "SUCCUBIOS_TAG=@TAG@"
set "SUCCUBIOS_REF=@REF@"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference = 'Stop'; [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $script = Join-Path $env:TEMP 'succubios-prepare-usb.ps1'; try { Invoke-WebRequest -UseBasicParsing ('https://raw.githubusercontent.com/hellenast/succubi-os/' + $env:SUCCUBIOS_REF + '/prepare-usb.ps1') -OutFile $script } catch { Write-Host 'Could not reach GitHub: check the internet connection and run this again.' -ForegroundColor Red; exit 1 }; & $script -IsoOnly $env:SUCCUBIOS_DIR.TrimEnd('\') -Release $env:SUCCUBIOS_TAG"
echo.
pause
