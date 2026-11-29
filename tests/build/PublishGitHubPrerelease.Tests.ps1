$ErrorActionPreference = 'Stop'
$publisher = Join-Path $PSScriptRoot '..\..\scripts\Publish-GitHubPrerelease.ps1'
$fixtureRoot = Join-Path ([IO.Path]::GetTempPath()) ('DesktopShrinePublishTests-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $fixtureRoot | Out-Null
$installer = Join-Path $fixtureRoot 'DesktopShrine-Setup-2.0.2-alpha-win-x64.exe'
$checksum = "$installer.sha256"
[IO.File]::WriteAllText($installer, 'new installer fixture')
$hash = (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($checksum, "$hash *$([IO.Path]::GetFileName($installer))`n")

# Substitute the external CLI in this test process. No network or credentials.
function global:gh {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)
    $state = $global:PublishFixture
    $global:LASTEXITCODE = 0
    if ($Arguments[0] -eq 'api') {
        $method = 'GET'
        $path = $Arguments[1]
        if ($path -eq '--method') { $method = $Arguments[2]; $path = $Arguments[3] }
        if ($method -eq 'GET') { $state.Release | ConvertTo-Json -Depth 10; return }
        $id = [long]($path.Split('/')[-1])
        $asset = @($state.Release.assets | Where-Object id -eq $id)[0]
        if ($method -eq 'PATCH') {
            $name = ($Arguments[([array]::IndexOf($Arguments, '-f') + 1)] -split '=', 2)[1]
            if ($state.Mode -eq 'rename-failure' -and -not $state.Failed -and
                $id -ge 100 -and $name.EndsWith('.sha256')) {
                $state.Failed = $true
                $global:LASTEXITCODE = 1
                return
            }
            if (@($state.Release.assets | Where-Object { $_.name -eq $name -and $_.id -ne $id }).Count) {
                throw 'Fake GitHub rejected a duplicate asset name.'
            }
            $asset.name = $name
            return
        }
        if ($method -eq 'DELETE') {
            $state.Release.assets = @($state.Release.assets | Where-Object id -ne $id)
            return
        }
    }
    if ($Arguments[0] -eq 'release' -and $Arguments[1] -in @('upload', 'create')) {
        $paths = $Arguments[3..($Arguments.Length - 1)]
        foreach ($path in $paths) {
            if ($path.StartsWith('--')) { break }
            $file = Get-Item -LiteralPath $path
            $digest = 'sha256:' + (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($state.Mode -eq 'staging-failure') { $digest = 'sha256:incorrect' }
            $state.Release.assets += [PSCustomObject]@{
                id = $state.NextId++; name = $file.Name; size = $file.Length
                state = 'uploaded'; digest = $digest
            }
        }
        if ($Arguments[1] -eq 'create') { $state.Release.prerelease = $true }
        return
    }
    if ($Arguments[0] -eq 'release' -and $Arguments[1] -eq 'edit') {
        $state.Release.prerelease = $true
        return
    }
    throw 'Unexpected fake GitHub command.'
}

try {
    foreach ($mode in @('replacement', 'rename-failure', 'staging-failure', 'new-release')) {
        $originals = @(
            [PSCustomObject]@{ id = 1L; name = [IO.Path]::GetFileName($installer); size = 1; state = 'uploaded'; digest = 'original' }
            [PSCustomObject]@{ id = 2L; name = [IO.Path]::GetFileName($checksum); size = 1; state = 'uploaded'; digest = 'original' }
        )
        $global:PublishFixture = @{
            Mode = $mode; Failed = $false; NextId = 100L
            Release = [PSCustomObject]@{
                assets = @(if ($mode -ne 'new-release') { $originals })
                prerelease = $false; draft = $false; html_url = 'fixture://release'
            }
        }
        $failed = $false
        try {
            & $publisher -Tag 'v2.0.2-alpha' -Repository 'fixture/repository' -Commit 'fixture' `
                -InstallerPath $installer -ChecksumPath $checksum -RunId ([Guid]::NewGuid().ToString('N')) `
                -ReplaceExistingAssets:($mode -ne 'new-release')
        }
        catch { $failed = $true }
        $release = $global:PublishFixture.Release
        if ($mode -in @('rename-failure', 'staging-failure')) {
            if (-not $failed) { throw "Expected failure: $mode" }
            if ($release.assets.Count -ne 2) { throw "Failed uploads remain visible: $mode" }
            foreach ($original in $originals) {
                $expectedName = if ($original.id -eq 1) { [IO.Path]::GetFileName($installer) } else { [IO.Path]::GetFileName($checksum) }
                $preserved = @($release.assets | Where-Object { $_.id -eq $original.id -and $_.name -eq $expectedName })
                if ($preserved.Count -ne 1) { throw "Original asset was not restored: $mode" }
            }
        } else {
            if ($failed -or -not $release.prerelease -or $release.assets.Count -ne 2) {
                throw "Publication fixture failed: $mode"
            }
        }
        Write-Host "Passed release publication fixture: $mode"
    }
}
finally {
    Remove-Item -LiteralPath $installer, $checksum -Force
    Remove-Item -LiteralPath $fixtureRoot
    Remove-Item Function:\gh
    Remove-Variable PublishFixture -Scope Global
}
