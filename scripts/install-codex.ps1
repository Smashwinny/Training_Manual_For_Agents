[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter()]
    [string]$CodexHome,

    [Parameter()]
    [switch]$SkipBackup,

    [Parameter()]
    [switch]$AllowNonEmptyOverride
)

$ErrorActionPreference = 'Stop'

function Get-FileSystemPath {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $provider = $null
    $drive = $null
    try {
        $resolvedPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $Path,
            [ref]$provider,
            [ref]$drive
        )
    }
    catch {
        throw "Unable to resolve Codex home '$Path': $($_.Exception.Message)"
    }

    if ($null -eq $provider -or $provider.Name -ne 'FileSystem') {
        $providerName = if ($null -eq $provider) { '<unknown>' } else { $provider.Name }
        throw "Codex home must use the FileSystem provider; '$Path' resolved to '$providerName'."
    }

    return [IO.Path]::GetFullPath($resolvedPath)
}

function Get-UniqueSiblingPath {
    param(
        [Parameter(Mandatory)]
        [string]$Directory,

        [Parameter(Mandatory)]
        [string]$Prefix,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string]$Suffix
    )

    do {
        $uniquePart = [Guid]::NewGuid().ToString('N')
        $candidate = Join-Path $Directory "$Prefix$uniquePart$Suffix"
    } while (Test-Path -LiteralPath $candidate)

    return $candidate
}

function Get-Sha256Hash {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $stream = [IO.File]::OpenRead($Path)
    try {
        $sha256 = [Security.Cryptography.SHA256]::Create()
        try {
            $hashBytes = $sha256.ComputeHash($stream)
        }
        finally {
            $sha256.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }

    return ([BitConverter]::ToString($hashBytes)).Replace('-', '')
}

function Restore-PreviousFile {
    param(
        [Parameter(Mandatory)]
        [string]$DestinationFile,

        [Parameter(Mandatory)]
        [string]$RollbackFile,

        [Parameter(Mandatory)]
        [string]$ExpectedHash
    )

    if (-not (Test-Path -LiteralPath $RollbackFile -PathType Leaf)) {
        throw "Rollback copy is missing: $RollbackFile"
    }

    $rollbackHash = Get-Sha256Hash -Path $RollbackFile
    if ($rollbackHash -ne $ExpectedHash) {
        throw "Rollback copy hash verification failed: $RollbackFile"
    }

    $destinationDirectory = Split-Path -Parent $DestinationFile
    $restoreStage = Get-UniqueSiblingPath -Directory $destinationDirectory -Prefix '.AGENTS.md.restore-' -Suffix '.tmp'
    $failedInstall = Get-UniqueSiblingPath -Directory $destinationDirectory -Prefix '.AGENTS.md.failed-' -Suffix '.tmp'

    try {
        Copy-Item -LiteralPath $RollbackFile -Destination $restoreStage
        $restoreHash = Get-Sha256Hash -Path $restoreStage
        if ($restoreHash -ne $ExpectedHash) {
            throw "Staged rollback hash verification failed: $restoreStage"
        }

        [IO.File]::Replace($restoreStage, $DestinationFile, $failedInstall)
        $restoredHash = Get-Sha256Hash -Path $DestinationFile
        if ($restoredHash -ne $ExpectedHash) {
            throw "Destination hash verification failed after rollback: $DestinationFile"
        }
    }
    finally {
        foreach ($temporaryPath in @($restoreStage, $failedInstall)) {
            if (Test-Path -LiteralPath $temporaryPath) {
                Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$sourceFile = Join-Path $repositoryRoot 'AGENTS.md'

if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf)) {
    throw "Source policy not found: $sourceFile"
}

if ([string]::IsNullOrWhiteSpace($CodexHome)) {
    if (-not [string]::IsNullOrWhiteSpace($env:CODEX_HOME)) {
        $CodexHome = $env:CODEX_HOME
    }
    else {
        $userProfile = [Environment]::GetFolderPath('UserProfile')
        if ([string]::IsNullOrWhiteSpace($userProfile)) {
            throw 'Unable to resolve the user profile. Pass -CodexHome explicitly.'
        }
        $CodexHome = Join-Path $userProfile '.codex'
    }
}

$destinationDirectory = Get-FileSystemPath -Path $CodexHome
$destinationFile = Join-Path $destinationDirectory 'AGENTS.md'
$overrideFile = Join-Path $destinationDirectory 'AGENTS.override.md'

if ((Test-Path -LiteralPath $destinationDirectory) -and
    -not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
    throw "Codex home exists but is not a directory: $destinationDirectory"
}

if ((Test-Path -LiteralPath $destinationFile) -and
    -not (Test-Path -LiteralPath $destinationFile -PathType Leaf)) {
    throw "Destination exists but is not a file: $destinationFile"
}

if (Test-Path -LiteralPath $overrideFile) {
    if (-not (Test-Path -LiteralPath $overrideFile -PathType Leaf)) {
        throw "Codex override path exists but is not a file: $overrideFile"
    }

    $overrideLength = (Get-Item -LiteralPath $overrideFile -Force).Length
    if ($overrideLength -gt 0 -and -not $AllowNonEmptyOverride) {
        throw "Non-empty Codex override found at '$overrideFile'. It can hide AGENTS.md. Review it, then remove it or rerun with -AllowNonEmptyOverride."
    }
    if ($overrideLength -gt 0) {
        Write-Warning "Installing with a non-empty override. Codex may use '$overrideFile' instead of '$destinationFile'."
    }
}

$sourceHash = Get-Sha256Hash -Path $sourceFile
$destinationExists = Test-Path -LiteralPath $destinationFile -PathType Leaf
if ($destinationExists) {
    $destinationHash = Get-Sha256Hash -Path $destinationFile
    if ($sourceHash -eq $destinationHash) {
        Write-Host "Codex employee rules are already current: $destinationFile"
        return
    }
}

if ($PSCmdlet.ShouldProcess($destinationFile, 'Install global Codex employee rules')) {
    New-Item -ItemType Directory -Path $destinationDirectory -Force | Out-Null

    $stageFile = Get-UniqueSiblingPath -Directory $destinationDirectory -Prefix '.AGENTS.md.install-' -Suffix '.tmp'
    $rollbackFile = $null
    $backupFile = $null
    $replacementCompleted = $false
    $removeTemporaryRollback = $false

    try {
        Copy-Item -LiteralPath $sourceFile -Destination $stageFile
        $stagedHash = Get-Sha256Hash -Path $stageFile
        $currentSourceHash = Get-Sha256Hash -Path $sourceFile
        if ($stagedHash -ne $sourceHash -or $currentSourceHash -ne $sourceHash) {
            throw "Source changed or staged hash verification failed before installing $destinationFile"
        }

        if ($destinationExists) {
            if ($SkipBackup) {
                $rollbackFile = Get-UniqueSiblingPath -Directory $destinationDirectory -Prefix '.AGENTS.md.rollback-' -Suffix '.tmp'
            }
            else {
                $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
                $backupFile = Get-UniqueSiblingPath -Directory $destinationDirectory -Prefix "AGENTS.md.backup-$timestamp-" -Suffix ''
                $rollbackFile = $backupFile
            }

            [IO.File]::Replace($stageFile, $destinationFile, $rollbackFile)
            $replacementCompleted = $true

            $rollbackHash = Get-Sha256Hash -Path $rollbackFile
            if ($rollbackHash -ne $destinationHash) {
                throw "Backup hash verification failed after replacing $destinationFile"
            }
        }
        else {
            [IO.File]::Move($stageFile, $destinationFile)
            $replacementCompleted = $true
        }

        $installedHash = Get-Sha256Hash -Path $destinationFile
        if ($installedHash -ne $sourceHash) {
            throw "Hash verification failed after installing $destinationFile"
        }

        if ($SkipBackup -and $null -ne $rollbackFile) {
            $removeTemporaryRollback = $true
        }

        if ($null -ne $backupFile) {
            Write-Host "Existing rules backed up to: $backupFile"
        }
        Write-Host "Installed global Codex employee rules: $destinationFile"
        Write-Host 'Start a new Codex task/session for the new rules to take effect.'
    }
    catch {
        $installError = $_
        if ($replacementCompleted) {
            try {
                if ($destinationExists) {
                    Restore-PreviousFile -DestinationFile $destinationFile -RollbackFile $rollbackFile -ExpectedHash $destinationHash
                    if ($SkipBackup) {
                        $removeTemporaryRollback = $true
                    }
                }
                elseif (Test-Path -LiteralPath $destinationFile -PathType Leaf) {
                    Remove-Item -LiteralPath $destinationFile -Force
                }
            }
            catch {
                $recoveryHint = if ($null -ne $rollbackFile -and (Test-Path -LiteralPath $rollbackFile -PathType Leaf)) {
                    " Original recovery copy remains at: $rollbackFile"
                }
                else {
                    ''
                }
                throw "Installation failed: $($installError.Exception.Message) Automatic rollback also failed: $($_.Exception.Message)$recoveryHint"
            }
        }

        throw $installError
    }
    finally {
        if (Test-Path -LiteralPath $stageFile) {
            Remove-Item -LiteralPath $stageFile -Force -ErrorAction SilentlyContinue
        }
        if ($SkipBackup -and $removeTemporaryRollback -and $null -ne $rollbackFile -and (Test-Path -LiteralPath $rollbackFile)) {
            Remove-Item -LiteralPath $rollbackFile -Force -ErrorAction SilentlyContinue
        }
    }
}
