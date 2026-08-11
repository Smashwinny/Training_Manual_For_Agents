[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$failures = [Collections.Generic.List[string]]::new()
$placeholderPattern = '\b(' + 'TO' + 'DO|T' + 'BD|FIX' + 'ME)\b'
$pathComparison = if ($env:OS -eq 'Windows_NT') {
    [StringComparison]::OrdinalIgnoreCase
}
else {
    [StringComparison]::Ordinal
}

function Add-Failure {
    param([Parameter(Mandatory)][string]$Message)
    $failures.Add($Message)
}

function Test-PathInsideRepository {
    param(
        [Parameter(Mandatory)][string]$BasePath,
        [Parameter(Mandatory)][string]$CandidatePath
    )

    $normalizedBase = [IO.Path]::GetFullPath($BasePath).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $normalizedCandidate = [IO.Path]::GetFullPath($CandidatePath)
    if ($normalizedCandidate.Equals($normalizedBase, $pathComparison)) {
        return $true
    }

    $prefix = $normalizedBase + [IO.Path]::DirectorySeparatorChar
    return $normalizedCandidate.StartsWith($prefix, $pathComparison)
}

function Get-RepositoryRelativePath {
    param(
        [Parameter(Mandatory)][string]$BasePath,
        [Parameter(Mandatory)][string]$FullPath
    )

    $normalizedBase = [IO.Path]::GetFullPath($BasePath).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $normalizedPath = [IO.Path]::GetFullPath($FullPath)
    $prefix = $normalizedBase + [IO.Path]::DirectorySeparatorChar

    if (-not $normalizedPath.StartsWith($prefix, $pathComparison)) {
        throw "Path is outside repository root: $normalizedPath"
    }

    return $normalizedPath.Substring($prefix.Length)
}

function Test-IsTextFile {
    param([Parameter(Mandatory)][IO.FileInfo]$File)

    return ($File.Extension -in @('.md', '.ps1', '.yml', '.yaml') -or
        $File.Name -in @('.editorconfig', '.gitattributes'))
}

$requiredFiles = @(
    '.editorconfig',
    '.gitattributes',
    'AGENTS.md',
    'CHANGELOG.md',
    'README.md',
    'manual/BOSS_PROFILE.md',
    'manual/ONBOARDING.md',
    'manual/OPERATING_PLAYBOOK.md',
    'manual/SCENARIO_TESTS.md',
    'scripts/install-codex.ps1',
    'scripts/smoke-test.ps1',
    'scripts/validate.ps1',
    '.github/workflows/validate.yml'
)

foreach ($relativePath in $requiredFiles) {
    $fullPath = Join-Path $repositoryRoot $relativePath
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        Add-Failure "Missing required file: $relativePath"
    }
}

$instructionFiles = [Collections.Generic.List[IO.FileInfo]]::new()
foreach ($rootFile in Get-ChildItem -LiteralPath $repositoryRoot -File -Force) {
    if ($rootFile.Name -in @('AGENTS.md', 'AGENTS.override.md')) {
        $instructionFiles.Add($rootFile)
    }
}
foreach ($rootDirectory in Get-ChildItem -LiteralPath $repositoryRoot -Directory -Force |
        Where-Object { $_.Name -ne '.git' }) {
    foreach ($instructionFile in Get-ChildItem -LiteralPath $rootDirectory.FullName -Recurse -File -Force |
            Where-Object { $_.Name -in @('AGENTS.md', 'AGENTS.override.md') }) {
        $instructionFiles.Add($instructionFile)
    }
}
foreach ($instructionFile in $instructionFiles) {
    $relativePath = Get-RepositoryRelativePath -BasePath $repositoryRoot -FullPath $instructionFile.FullName
    if ($relativePath -ne 'AGENTS.md') {
        Add-Failure "Additional agent instruction file is not allowed: $relativePath"
    }
}

$candidatePaths = [Collections.Generic.List[string]]::new()
foreach ($relativePath in $requiredFiles) {
    $candidatePaths.Add($relativePath)
}

$git = Get-Command git -ErrorAction SilentlyContinue
if ($null -ne $git) {
    $trackedPaths = @(& $git.Source -C $repositoryRoot -c core.quotepath=false ls-files --cached -- 2>$null)
    if ($LASTEXITCODE -eq 0) {
        foreach ($trackedPath in $trackedPaths) {
            if (-not [string]::IsNullOrWhiteSpace($trackedPath)) {
                $candidatePaths.Add($trackedPath)
            }
        }
    }
}

$textFilesByPath = @{}
foreach ($relativePath in $candidatePaths) {
    $fullPath = Join-Path $repositoryRoot ($relativePath -replace '/', [IO.Path]::DirectorySeparatorChar)
    if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
        $file = Get-Item -LiteralPath $fullPath -Force
        if (Test-IsTextFile -File $file) {
            $textFilesByPath[$file.FullName] = $file
        }
    }
}

$strictUtf8 = [Text.UTF8Encoding]::new($false, $true)
$textContentByPath = @{}
$textLengthByPath = @{}
foreach ($file in $textFilesByPath.Values) {
    $relativePath = Get-RepositoryRelativePath -BasePath $repositoryRoot -FullPath $file.FullName
    try {
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        $content = $strictUtf8.GetString($bytes)
        $textContentByPath[$file.FullName] = $content
        $textLengthByPath[$file.FullName] = $bytes.Length
    }
    catch {
        Add-Failure "Not valid UTF-8: $relativePath"
        continue
    }

    if ($content -match '(?m)^(<<<<<<<|=======|>>>>>>>)') {
        Add-Failure "Merge conflict marker found: $relativePath"
    }
    if ($content -match "(?i)$placeholderPattern") {
        Add-Failure "Unresolved placeholder found: $relativePath"
    }

    $linkPattern = '\[[^\]]+\]\((?!https?://|mailto:|#)(?<target>[^)#]+)(?:#[^)]+)?\)'
    foreach ($match in [regex]::Matches($content, $linkPattern)) {
        try {
            $target = [Uri]::UnescapeDataString($match.Groups['target'].Value.Trim('<', '>', ' '))
            if ([string]::IsNullOrWhiteSpace($target)) {
                Add-Failure "Empty local link in ${relativePath}."
                continue
            }
            if ([IO.Path]::IsPathRooted($target)) {
                Add-Failure "Absolute local link is not portable in ${relativePath}: $target"
                continue
            }

            $resolvedTarget = [IO.Path]::GetFullPath(
                (Join-Path $file.DirectoryName ($target -replace '/', [IO.Path]::DirectorySeparatorChar))
            )
            if (-not (Test-PathInsideRepository -BasePath $repositoryRoot -CandidatePath $resolvedTarget)) {
                Add-Failure "Local link escapes repository root in ${relativePath}: $target"
                continue
            }
            if (-not (Test-Path -LiteralPath $resolvedTarget)) {
                Add-Failure "Broken local link in ${relativePath}: $target"
            }
        }
        catch {
            Add-Failure "Invalid local link in ${relativePath}: $($match.Groups['target'].Value)"
        }
    }
}

$agentsPath = [IO.Path]::GetFullPath((Join-Path $repositoryRoot 'AGENTS.md'))
$ruleIds = @()
if ($textContentByPath.ContainsKey($agentsPath)) {
    $agentsLength = $textLengthByPath[$agentsPath]
    if ($agentsLength -gt 16384) {
        Add-Failure "AGENTS.md is $agentsLength bytes; the repository limit is 16384."
    }

    $agentsContent = $textContentByPath[$agentsPath]
    $ruleMatches = [regex]::Matches($agentsContent, '(?m)^#{2,4}\s+(?<id>EMP-\d{3})\b')
    $ruleIds = @($ruleMatches | ForEach-Object { $_.Groups['id'].Value })
    if ($ruleIds.Count -lt 10) {
        Add-Failure 'AGENTS.md must define at least 10 EMP-nnn rules as Markdown headings.'
    }
    if (($ruleIds | Sort-Object -Unique).Count -ne $ruleIds.Count) {
        Add-Failure 'AGENTS.md contains duplicate EMP-nnn rule headings.'
    }
    for ($index = 0; $index -lt $ruleIds.Count; $index++) {
        $expected = 'EMP-{0:D3}' -f ($index + 1)
        if ($ruleIds[$index] -ne $expected) {
            Add-Failure "Rule sequence error: expected $expected, found $($ruleIds[$index])."
            break
        }
    }
}

$scenarioPath = [IO.Path]::GetFullPath((Join-Path $repositoryRoot 'manual/SCENARIO_TESTS.md'))
if ($ruleIds.Count -gt 0 -and $textContentByPath.ContainsKey($scenarioPath)) {
    $scenarioContent = $textContentByPath[$scenarioPath]
    $scenarioRuleIds = @([regex]::Matches($scenarioContent, '\bEMP-\d{3}\b') |
        ForEach-Object { $_.Value } | Sort-Object -Unique)
    foreach ($scenarioRuleId in $scenarioRuleIds) {
        if ($scenarioRuleId -notin $ruleIds) {
            Add-Failure "Scenario tests reference undefined rule: $scenarioRuleId"
        }
    }
    foreach ($ruleId in $ruleIds) {
        if ($ruleId -notin $scenarioRuleIds) {
            Add-Failure "Scenario tests do not cover defined rule: $ruleId"
        }
    }
}

if ($failures.Count -gt 0) {
    Write-Host "Validation failed with $($failures.Count) issue(s):" -ForegroundColor Red
    foreach ($failure in $failures) {
        Write-Host "- $failure" -ForegroundColor Red
    }
    exit 1
}

Write-Host "Validation passed: $($requiredFiles.Count) required files, UTF-8 tracked text, portable in-repository links, and complete scenario rule coverage are valid." -ForegroundColor Green
