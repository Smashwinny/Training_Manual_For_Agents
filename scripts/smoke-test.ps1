[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$installer = Join-Path $PSScriptRoot 'install-codex.ps1'
$sourceFile = Join-Path $repositoryRoot 'AGENTS.md'
$temporaryRoot = Join-Path ([IO.Path]::GetTempPath()) ("agent-manual-smoke-{0}" -f [Guid]::NewGuid().ToString('N'))
$utf8NoBom = [Text.UTF8Encoding]::new($false)

function Assert-True {
    param(
        [Parameter(Mandatory)][bool]$Condition,
        [Parameter(Mandatory)][string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Write-TestContent {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Content
    )

    [IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
}

New-Item -ItemType Directory -Path $temporaryRoot | Out-Null
try {
    $unicodeName = -join @([char]0x5458, [char]0x5DE5, [char]0x89C4, [char]0x5219)
    $codexHomeName = "Codex $unicodeName"
    Push-Location -LiteralPath $temporaryRoot
    try {
        & $installer -CodexHome (Join-Path '.' $codexHomeName)
    }
    finally {
        Pop-Location
    }

    $codexHome = Join-Path $temporaryRoot $codexHomeName
    $destinationFile = Join-Path $codexHome 'AGENTS.md'
    Assert-True -Condition (Test-Path -LiteralPath $destinationFile -PathType Leaf) -Message 'Initial installation did not create AGENTS.md in the current PowerShell location.'

    $sourceHash = (Get-FileHash -LiteralPath $sourceFile -Algorithm SHA256).Hash
    $installedHash = (Get-FileHash -LiteralPath $destinationFile -Algorithm SHA256).Hash
    Assert-True -Condition ($installedHash -eq $sourceHash) -Message 'Initial installation hash does not match the source.'

    $legacyHashes = [Collections.Generic.List[string]]::new()
    foreach ($legacyContent in @("legacy-one`n", "legacy-two`n")) {
        Write-TestContent -Path $destinationFile -Content $legacyContent
        $legacyHashes.Add((Get-FileHash -LiteralPath $destinationFile -Algorithm SHA256).Hash)
        & $installer -CodexHome $codexHome
    }

    $backupFiles = @(Get-ChildItem -LiteralPath $codexHome -Filter 'AGENTS.md.backup-*' -File)
    Assert-True -Condition ($backupFiles.Count -eq 2) -Message "Expected two unique persistent backups; found $($backupFiles.Count)."
    $backupHashes = @($backupFiles | ForEach-Object {
            (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
        })
    foreach ($legacyHash in $legacyHashes) {
        Assert-True -Condition ($legacyHash -in $backupHashes) -Message "Backup hash was not preserved: $legacyHash"
    }

    $backupCountBeforeIdempotentRun = $backupFiles.Count
    & $installer -CodexHome $codexHome
    $backupCountAfterIdempotentRun = @(Get-ChildItem -LiteralPath $codexHome -Filter 'AGENTS.md.backup-*' -File).Count
    Assert-True -Condition ($backupCountAfterIdempotentRun -eq $backupCountBeforeIdempotentRun) -Message 'Idempotent installation unexpectedly created a backup.'

    $overrideFile = Join-Path $codexHome 'AGENTS.override.md'
    Write-TestContent -Path $overrideFile -Content "override`n"
    $overrideBlocked = $false
    try {
        & $installer -CodexHome $codexHome
    }
    catch {
        if ($_.Exception.Message -like '*Non-empty Codex override found*') {
            $overrideBlocked = $true
        }
        else {
            throw
        }
    }
    Assert-True -Condition $overrideBlocked -Message 'A non-empty AGENTS.override.md was not blocked by default.'

    & $installer -CodexHome $codexHome -AllowNonEmptyOverride

    Remove-Item -LiteralPath $overrideFile -Force
    Write-TestContent -Path $destinationFile -Content "legacy-without-persistent-backup`n"
    $backupCountBeforeSkip = @(Get-ChildItem -LiteralPath $codexHome -Filter 'AGENTS.md.backup-*' -File).Count
    & $installer -CodexHome $codexHome -SkipBackup
    $backupCountAfterSkip = @(Get-ChildItem -LiteralPath $codexHome -Filter 'AGENTS.md.backup-*' -File).Count
    Assert-True -Condition ($backupCountAfterSkip -eq $backupCountBeforeSkip) -Message 'SkipBackup unexpectedly created a persistent backup.'
    Assert-True -Condition (@(Get-ChildItem -LiteralPath $codexHome -Filter '.AGENTS.md.rollback-*' -File).Count -eq 0) -Message 'SkipBackup left a temporary rollback file behind.'

    $providerRejected = $false
    try {
        & $installer -CodexHome 'Env:\PATH' -WhatIf
    }
    catch {
        $providerRejected = $true
    }
    Assert-True -Condition $providerRejected -Message 'A non-FileSystem CodexHome provider was unexpectedly accepted.'

    $whatIfHome = Join-Path $temporaryRoot 'what-if-home'
    & $installer -CodexHome $whatIfHome -WhatIf
    Assert-True -Condition (-not (Test-Path -LiteralPath $whatIfHome)) -Message 'WhatIf unexpectedly created the destination directory.'

    Write-Host 'Installer smoke tests passed: path/provider handling, hashes, unique backups, SkipBackup rollback cleanup, idempotency, override guard, and WhatIf.' -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $temporaryRoot) {
        Remove-Item -LiteralPath $temporaryRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
