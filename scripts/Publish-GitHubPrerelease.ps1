[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Tag,
    [Parameter(Mandatory = $true)][string]$Repository,
    [Parameter(Mandatory = $true)][string]$Commit,
    [Parameter(Mandatory = $true)][string]$InstallerPath,
    [Parameter(Mandatory = $true)][string]$ChecksumPath,
    [Parameter(Mandatory = $true)][string]$RunId,
    [switch]$ReplaceExistingAssets
)
$ErrorActionPreference = 'Stop'

function Invoke-Gh {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
    & gh @Arguments
    if ($LASTEXITCODE -ne 0) { throw "GitHub command failed: $($Arguments[0])" }
}

function Get-Release {
    Invoke-Gh api "repos/$Repository/releases/tags/$Tag" | ConvertFrom-Json
}

function Rename-Asset([long]$Id, [string]$Name) {
    Invoke-Gh api --method PATCH "repos/$Repository/releases/assets/$Id" -f "name=$Name" | Out-Null
}

$files = @($InstallerPath, $ChecksumPath) | ForEach-Object {
    $file = Get-Item -LiteralPath $_
    [PSCustomObject]@{
        Path = $file.FullName
        Name = $file.Name
        Length = $file.Length
        Digest = 'sha256:' + (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        StagedName = "$($file.Name).recovery-$RunId"
        BackupName = "$($file.Name).previous-$RunId"
        OriginalId = 0L
        ReplacementId = 0L
    }
}
$expectedChecksum = $files[0].Digest.Substring(7) + ' *' + $files[0].Name
if ((Get-Content -LiteralPath $ChecksumPath -Raw).Trim() -ne $expectedChecksum) {
    throw 'Installer does not match its checksum; refusing publication.'
}

function Assert-Asset($Release, $File, [string]$Name) {
    $assets = @($Release.assets | Where-Object name -eq $Name)
    if ($assets.Count -ne 1 -or $assets[0].state -ne 'uploaded' -or
        $assets[0].size -ne $File.Length -or $assets[0].digest -ne $File.Digest) {
        throw "Published asset verification failed: $Name"
    }
    return $assets[0]
}

if ($ReplaceExistingAssets) {
    $release = Get-Release
    foreach ($file in $files) {
        $original = @($release.assets | Where-Object name -eq $file.Name)
        if ($original.Count -ne 1) { throw "Recovery requires the original asset: $($file.Name)" }
        $file.OriginalId = $original[0].id
    }
    $stagingDirectory = Join-Path ([IO.Path]::GetTempPath()) "DesktopShrine-release-$RunId"
    New-Item -ItemType Directory -Path $stagingDirectory -Force | Out-Null
    $stagedPaths = foreach ($file in $files) {
        $destination = Join-Path $stagingDirectory $file.StagedName
        Copy-Item -LiteralPath $file.Path -Destination $destination
        $destination
    }
    try {
        Invoke-Gh release upload $Tag @stagedPaths --repo $Repository
        $release = Get-Release
        foreach ($file in $files) {
            $file.ReplacementId = (Assert-Asset $release $file $file.StagedName).id
        }
        foreach ($file in $files) {
            Rename-Asset $file.OriginalId $file.BackupName
            Rename-Asset $file.ReplacementId $file.Name
        }
        Invoke-Gh release edit $Tag --repo $Repository --prerelease --latest=false
        $release = Get-Release
        if (-not $release.prerelease -or $release.draft) { throw 'Expected a published prerelease.' }
        foreach ($file in $files) { [void](Assert-Asset $release $file $file.Name) }
    }
    catch {
        $release = Get-Release
        foreach ($file in $files) {
            if (-not $file.ReplacementId) {
                $staged = @($release.assets | Where-Object name -eq $file.StagedName)
                if ($staged.Count -eq 1) { $file.ReplacementId = $staged[0].id }
            }
            try {
                if ($file.ReplacementId) { Rename-Asset $file.ReplacementId $file.StagedName }
                Rename-Asset $file.OriginalId $file.Name
            }
            catch { Write-Warning "Recovery rollback needs attention for $($file.Name); originals retain their asset IDs." }
        }
        $release = Get-Release
        $restored = @($files | Where-Object {
            $file = $_
            @($release.assets | Where-Object { $_.id -eq $file.OriginalId -and $_.name -eq $file.Name }).Count -eq 1
        }).Count -eq $files.Count
        if ($restored) {
            foreach ($file in $files) {
                if ($file.ReplacementId) {
                    Invoke-Gh api --method DELETE "repos/$Repository/releases/assets/$($file.ReplacementId)" | Out-Null
                }
            }
        }
        throw
    }
    foreach ($file in $files) {
        Invoke-Gh api --method DELETE "repos/$Repository/releases/assets/$($file.OriginalId)" | Out-Null
    }
    Write-Host "Retained existing tag; replacement assets built from commit $Commit."
}
else {
    Invoke-Gh release create $Tag $InstallerPath $ChecksumPath --repo $Repository `
        --target $Commit --title "Desktop Shrine $Tag" --generate-notes --prerelease
    $release = Get-Release
    if (-not $release.prerelease -or $release.draft) { throw 'Expected a published prerelease.' }
    foreach ($file in $files) { [void](Assert-Asset $release $file $file.Name) }
}
Write-Host "Verified prerelease and both asset digests: $($release.html_url)"
