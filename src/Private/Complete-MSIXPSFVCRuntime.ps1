function Complete-MSIXPSFVCRuntime {
<#
.SYNOPSIS
    Adds missing VC++ runtime DLLs to a PSF folder from this system or from a complete PSF folder in the tooling cache; throws if neither has them.
.DESCRIPTION
    Packaging machines are often kept clean on purpose and have no VC++ Redistributable, so System32 and
    SysWOW64 lack the DLLs. A PSF folder downloaded earlier on another machine usually has them, and they
    do not depend on the PSF version. Without them every package built with this PSF fails on target
    systems without the redistributable, so a gap is an error, not a warning.
.NOTES
    https://www.nick-it.de
    Andreas Nick, 2026
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )

    $target = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\')
    $systemFolders = @{
        amd64 = Join-Path $env:SystemRoot 'System32'
        win32 = Join-Path $env:SystemRoot 'SysWOW64'
    }

    # Where complete PSF folders can be: the current tooling, the version folders of the old layout
    # (up to 1.0.5: MSIXForcelets\<version>\MSIXPSF) and the tooling of other installations
    # (AllUsers / CurrentUser) found through PSModulePath.
    $searchRoots = @($Script:MSIXPSFPath)
    foreach ($modulePath in @($env:PSModulePath -split ';' | Where-Object { $_ })) {
        $moduleRoot = Join-Path $modulePath 'MSIXForcelets'
        if (-not (Test-Path -LiteralPath $moduleRoot)) { continue }
        $searchRoots += Join-Path $moduleRoot 'Tooling\MSIXPSF'
        foreach ($versionFolder in @(Get-ChildItem -LiteralPath $moduleRoot -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -as [version] })) {
            $searchRoots += Join-Path $versionFolder.FullName 'MSIXPSF'
        }
    }
    $searchRoots = @($searchRoots | Where-Object { Test-Path -LiteralPath $_ } |
        ForEach-Object { (Resolve-Path -LiteralPath $_).ProviderPath.TrimEnd('\') } | Select-Object -Unique)

    # PSF folders one and two levels below each root (MicrosoftPSF\<version>, TimManganPSF\<date>_release).
    $cacheFolders = $null
    $unresolved = @()

    foreach ($arch in 'amd64', 'win32') {
        $missing = @(Get-MSIXPSFMissingVCRuntime -Path $target -Architecture $arch)
        if ($missing.Count -eq 0) { continue }

        $archPath = Join-Path $target $arch
        $null = New-Item -ItemType Directory -Path $archPath -Force

        $donor = $null
        foreach ($entry in $missing) {
            $file = Split-Path $entry -Leaf
            $systemFile = Join-Path $systemFolders[$arch] $file
            if (Test-Path -LiteralPath $systemFile) {
                Copy-Item -LiteralPath $systemFile -Destination $archPath -Force
                Write-Verbose "Copied $entry from $($systemFolders[$arch])"
                continue
            }

            if ($null -eq $donor) {
                if ($null -eq $cacheFolders) {
                    $topFolders = @($searchRoots | ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -ErrorAction SilentlyContinue })
                    $cacheFolders = $topFolders + @($topFolders | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue })
                }
                # The newest runtime wins; all files of one architecture come from the same folder.
                $donor = $cacheFolders |
                    Where-Object { $_.FullName.TrimEnd('\') -ne $target -and @(Get-MSIXPSFMissingVCRuntime -Path $_.FullName -Architecture $arch).Count -eq 0 } |
                    Sort-Object {
                        $info = [System.Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $_.FullName "$arch\msvcp140.dll"))
                        New-Object System.Version $info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart
                    } -Descending |
                    Select-Object -First 1
            }
            if ($null -eq $donor) {
                $unresolved += $entry
                continue
            }
            Copy-Item -LiteralPath (Join-Path $donor.FullName $entry) -Destination $archPath -Force
            Write-Verbose "Copied $entry from $($donor.FullName)"
        }
    }

    if ($unresolved.Count -gt 0) {
        $indent = "`n" + (' ' * 15)
        $lines = @(
            'The PSF folder has no Visual C++ runtime, and no source was found to add it.'
            'Packages built with this PSF would not start on systems without the VC++ Redistributable.'
            ''
            "  PSF folder : $target"
        )
        foreach ($arch in 'amd64', 'win32') {
            $files = @($unresolved | Where-Object { $_ -like "$arch\*" } | ForEach-Object { Split-Path $_ -Leaf })
            if ($files.Count -gt 0) {
                $label = if ($arch -eq 'amd64') { 'Missing x64' } else { 'Missing x86' }
                $lines += ('  {0,-11}: {1}\  {2}' -f $label, $arch, ($files -join ', '))
            }
        }
        # Old installations (layout up to 1.0.5) are only searched, never used as the active module - say so.
        $rootLabels = @($searchRoots | ForEach-Object {
                if ($_ -match '\\MSIXForcelets\\(\d+(\.\d+)+)\\MSIXPSF$') { "$_  (older module version $($Matches[1]))" } else { $_ }
            })
        $lines += "  Searched   : this system (System32, SysWOW64)$indent" + ($rootLabels -join $indent)
        $lines += "  Module     : MSIXForcelets $($ExecutionContext.SessionState.Module.Version) (active)"
        $lines += ''
        $lines += 'To fix it, install the Visual C++ Redistributable 2015-2022 (x64 and x86) on this machine'
        $lines += 'and run the command again.'

        $exception = New-Object System.InvalidOperationException ($lines -join "`n")
        $record = New-Object System.Management.Automation.ErrorRecord $exception, 'VCRuntimeMissing',
            ([System.Management.Automation.ErrorCategory]::ObjectNotFound), $target
        $PSCmdlet.ThrowTerminatingError($record)
    }
}
