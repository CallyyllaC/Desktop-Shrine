# Windows installation and dependencies

Desktop Shrine is packaged as a 64-bit Windows background application. It runs
inside the signed-in desktop session so that desktop audio capture, Windows Now
Playing, Steam detection, and USB hardware all remain available. It is not
installed as a Windows service because services run in Session 0 and cannot
reliably use those user-session APIs.

## End-user requirements

- Windows 10 version 1809 or newer, or Windows 11, on x64 hardware.
- No separate .NET 10 runtime. The release is published self-contained and
  carries its own .NET and ASP.NET Core runtime files.
- BlinkStick does not need separate BlinkStick software. Desktop Shrine talks
  to it as a Windows HID device through the bundled HidSharp package.
- Legacy GOverlay LCDSysInfo hardware needs the official GOverlay software and
  the Desktop Shrine bridge plugin. Setup can optionally download and launch
  the official legacy GOverlay 1.6.9 installer, then deploys the bridge after
  GOverlay is present.
- GOverlay uses the Windows .NET Framework 4.x runtime. Supported Windows 10
  and Windows 11 installations already include a compatible 4.x runtime; this
  is unrelated to the self-contained .NET 10 runtime used by Desktop Shrine.
- Steam is optional and is only needed when the Steam Now Playing input is in
  use.

All NuGet libraries used by the host and plugins are included in the published
application. Users do not install NAudio, LibreHardwareMonitor, HidSharp, or
System.Drawing.Common separately.

## Setup choices

Setup asks whether Desktop Shrine should start when the current user signs in.
It also asks whether the host should run as administrator; this defaults to yes
because LibreHardwareMonitor can return incomplete sensor data without elevated
hardware access.

When administrator mode is selected, setup creates an elevated scheduled task
triggered at user logon. When user mode is selected, it creates a normal
per-user startup entry. Both modes stay in the interactive desktop session and
show no console window. The development-only Console Display plugin is not
included in release packages.

Writable configuration is stored in:

```text
%LOCALAPPDATA%\DesktopShrine\configuration
```

Application binaries and plugins are installed beneath Program Files. Removing
Desktop Shrine removes its GOverlay bridge but deliberately leaves the official
GOverlay application installed, since it may be used independently.

Detailed GOverlay LCD command tracing is disabled by default. For diagnostics,
set `DESKTOP_SHRINE_GOVERLAY_TRACE_PATH` to an explicit log file path before
starting GOverlay. The bridge resets that file when the next entry would exceed
5 MiB, keeping diagnostic disk usage bounded even across restarts. Clear the
environment variable and restart GOverlay to disable tracing again.

After an upgrade, Desktop Shrine automatically deletes obsolete `goverlay-lcd-command-trace*.log`
files from Desktop Shrine's current, legacy, and migration-backup log folders
for the current user on startup. Locked files are retried on a later launch after
GOverlay stops; redirected log directories are preserved. An
explicitly configured trace path is preserved. Other logs,
configuration files, and cached artwork are retained.

Double-left-click the Desktop Shrine tray icon to open the 2.0 Alpha settings window.
Right-click it for the configurable Quick Access panel. Folder shortcuts in the
Application page use the same canonical `%LOCALAPPDATA%\DesktopShrine` paths as
the host and open the installation, configuration, log, and plugin locations.

## Legacy GOverlay compatibility and preservation

Desktop Shrine can optionally download the legacy GOverlay installer directly
from the official GOverlay website. This option is provided solely for
compatibility with discontinued GOverlay display hardware.

GOverlay is third-party software and is not included in the Desktop Shrine
distribution. Desktop Shrine does not host, modify, or redistribute the
GOverlay installer. Availability depends on the official GOverlay download
remaining accessible.

All GOverlay names, software, trademarks, and associated rights remain the
property of their respective owner. No ownership, endorsement, or affiliation
is claimed.

The Desktop Shrine GOverlay bridge and plugin are separate integration
components developed as part of this repository under Awoo Licence v2.0.
They allow Desktop Shrine to communicate with the third-party
GOverlay application; they are not the GOverlay application or installer. See
the complete [`THIRD-PARTY-NOTICES.md`](../THIRD-PARTY-NOTICES.md).

## Building the installer

Run:

```bat
build-installer.cmd
```

The build machine needs:

- the .NET 10 SDK;
- Inno Setup 6 (the batch file offers to install it with `winget` when absent);
- an existing legacy GOverlay installation containing `Interfaces.dll`, used
  only to compile the bridge against the official SDK;
- internet access for the first NuGet restore.

The repository-root `global.json` requires a stable .NET 10 SDK, starting at
`10.0.100`, and uses `latestFeature` roll-forward to select the latest installed
10.0 feature band and patch. Installing .NET 11 does not change this selection.
Run development `dotnet build` and `dotnet test` commands from the repository
root or a subdirectory. GitHub Actions installs from the same `global.json`.
The installer script runs every `dotnet` command from the repository root and
restores the caller's working directory, so its absolute path can also be
invoked from outside the checkout.

For a failed release, manually dispatch **Release Windows installer** against
the corrected `master` commit without changing `VERSION`. If the release was
already published separately, the optional `replace_existing_assets` input
replaces its installer and checksum and marks it as a prerelease, while keeping
the existing tag and release notes. Leave that input off for normal releases.
The workflow verifies the local checksum and both published asset digests.
For replacement, it verifies staged uploads before renaming the existing assets,
and retains the originals until the replacements pass verification.
Disable `publish_release` to validate the full pipeline and preserve its build
artifacts without changing an existing tag, release, or release assets.

The script runs the Release test suite, publishes a self-contained `win-x64`
host, publishes all production plugins except Console Display, builds the
legacy GOverlay bridge, and compiles the final installer into:

```text
artifacts\installer\output
```

The output directory contains the setup executable and a matching
`.exe.sha256` file. The hash file records the setup executable's SHA-256 digest
for release verification.

The generated setup executable is unsigned unless a code-signing step is added
for your certificate. Windows may therefore show an Unknown publisher or
SmartScreen prompt when the installer is shared with another computer.

To choose a four-part installer version or skip tests during a packaging-only
iteration, call the PowerShell entry point directly:

```powershell
.\scripts\Build-WindowsInstaller.ps1 -Version 2.0.0 -ReleaseChannel Alpha
.\scripts\Build-WindowsInstaller.ps1 -SkipTests
```
