
function Set-MSIXActivePSFFramework {
    <#
    .SYNOPSIS
    Sets the active PSF (Package Support Framework) used by all PSF cmdlets.

    .DESCRIPTION
    Discovers all PSF installations under the MSIXPSF folder of the tooling location by searching for
    directories that contain PsfLauncher64.exe or PsfLauncher32.exe. Sets the module-scope
    variable $Script:PsfBasePath so that Add-MSIXPsfFrameworkFiles and related cmdlets
    automatically use the correct files.

    Discovered options include:
      - MicrosoftPSF                       (Microsoft official PSF)
      - TimManganPSF                       (Tim Mangan PSF root with existing files)
      - TimManganPSF\2026-2-22_release     (specific downloaded release build)
      - TimManganPSF\2026-2-22_debug       (specific downloaded debug build)

    Use -List to display all available installations without changing the active one.
    Tab-completion on -Framework enumerates valid options automatically.

    .PARAMETER Framework
    Relative path under the MSIXPSF folder identifying the PSF to activate.
    Examples: "MicrosoftPSF", "TimManganPSF", "TimManganPSF\2026-2-22_release"
    Note: tab-completion of these values works in the console, not in the VSCode editor
    (known PSES limitation, vscode-powershell#2162).

    .PARAMETER List
    Lists all discovered PSF installations with their full paths. Does not change
    the active framework.

    .EXAMPLE
    Set-MSIXActivePSFFramework -Framework MicrosoftPSF

    .EXAMPLE
    Set-MSIXActivePSFFramework -Framework "TimManganPSF\2026-2-22_release"

    .EXAMPLE
    Set-MSIXActivePSFFramework -List

    .NOTES
    https://www.nick-it.de
    Andreas Nick, 2026
    #>
    [CmdletBinding(DefaultParameterSetName = 'Set')]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Set', Position = 0)]
        [ArgumentCompleter({
            param($cmd, $param, $word, $ast, $fakeBound)
            # Access the module-private variable from within the module scope
            $module  = Get-Module MSIXForcelets
            if ($null -eq $module) { return }
            $psfRoot = & $module { $Script:MSIXPSFPath }
            if (-not (Test-Path $psfRoot)) { return }

            $options = [System.Collections.Generic.List[string]]::new()
            foreach ($dir in (Get-ChildItem $psfRoot -Directory -ErrorAction SilentlyContinue)) {
                $dirHasLauncher = (Test-Path (Join-Path $dir.FullName 'PsfLauncher64.exe')) -or
                                  (Test-Path (Join-Path $dir.FullName 'PsfLauncher32.exe'))
                $hasValidSub = $false
                # Specific builds one level deeper (e.g. TimManganPSF\2026.05.01_release)
                foreach ($sub in (Get-ChildItem $dir.FullName -Directory -ErrorAction SilentlyContinue)) {
                    $subHas = (Test-Path (Join-Path $sub.FullName 'PsfLauncher64.exe')) -or
                              (Test-Path (Join-Path $sub.FullName 'PsfLauncher32.exe'))
                    if ($subHas) {
                        $options.Add("$($dir.Name)\$($sub.Name)")
                        $hasValidSub = $true
                    }
                }
                # Also offer the family name (resolves to the latest release) when usable
                if ($dirHasLauncher -or $hasValidSub) {
                    $options.Add($dir.Name)
                }
            }
            # Quote options that contain a backslash so PowerShell handles them correctly
            $options |
                Sort-Object -Unique |
                Where-Object { $_ -like "$word*" } |
                ForEach-Object { if ($_ -match '\\') { "'$_'" } else { $_ } }
        })]
        [string] $Framework,

        [Parameter(Mandatory = $true, ParameterSetName = 'List')]
        [Switch] $List
    )

    $psfRoot = $Script:MSIXPSFPath

    if (-not (Test-Path $psfRoot)) {
        Write-Error "MSIXPSF folder not found: $psfRoot"
        return
    }

    # Discover all valid PSF installations (top-level and one sublevel)
    $discovered = @()
    foreach ($dir in (Get-ChildItem $psfRoot -Directory -ErrorAction SilentlyContinue)) {
        $hasLauncher = (Test-Path (Join-Path $dir.FullName 'PsfLauncher64.exe')) -or
                       (Test-Path (Join-Path $dir.FullName 'PsfLauncher32.exe'))
        if ($hasLauncher) {
            $discovered += [PSCustomObject]@{
                Name = $dir.Name
                Path = $dir.FullName
            }
        }
        foreach ($sub in (Get-ChildItem $dir.FullName -Directory -ErrorAction SilentlyContinue)) {
            $subHas = (Test-Path (Join-Path $sub.FullName 'PsfLauncher64.exe')) -or
                      (Test-Path (Join-Path $sub.FullName 'PsfLauncher32.exe'))
            if ($subHas) {
                $discovered += [PSCustomObject]@{
                    Name = "$($dir.Name)\$($sub.Name)"
                    Path = $sub.FullName
                }
            }
        }
    }

    # -List: display available installations and return
    if ($PSCmdlet.ParameterSetName -eq 'List') {
        if ($discovered.Count -eq 0) {
            Write-Warning "No PSF installations found under $psfRoot"
            return
        }
        $active = $Script:PsfBasePath
        $discovered | ForEach-Object {
            $marker = if ($_.Path -eq $active) { '*' } else { ' ' }
            [PSCustomObject]@{
                Active = $marker
                Name   = $_.Name
                Path   = $_.Path
            }
        } | Format-Table -AutoSize
        return
    }

    # -Framework: find and activate the selected installation
    $selected = $discovered | Where-Object { $_.Name -eq $Framework } | Select-Object -First 1

    # A family name (e.g. 'TimManganPSF' or 'MicrosoftPSF') has no launchers directly -
    # resolve it to its newest non-debug release subfolder.
    if ($null -eq $selected) {
        # Prefer the newest release with complete VC++ runtimes (see the module import).
        $candidates = @($discovered |
            Where-Object { $_.Name -like ($Framework + '\*') -and $_.Name -notlike '*debug*' } |
            Sort-Object { Get-MSIXPSFReleaseVersion $_.Name }, Name -Descending)
        $selected = $candidates | Where-Object { @(Get-MSIXPSFMissingVCRuntime -Path $_.Path).Count -eq 0 } | Select-Object -First 1
        if ($null -eq $selected) { $selected = $candidates | Select-Object -First 1 }
        if ($null -ne $selected) {
            Write-Verbose "Resolved '$Framework' to latest release '$($selected.Name)'."
        }
    }

    if ($null -eq $selected) {
        $availableNames = $discovered | Select-Object -ExpandProperty Name
        Write-Error ("PSF '$Framework' not found. Available options:`n" +
            ($availableNames | ForEach-Object { "  $_" } | Out-String).TrimEnd() +
            "`nUse Set-MSIXActivePSFFramework -List for details.")
        return
    }

    $Script:PSFVersion  = $selected.Name
    $Script:PsfBasePath = $selected.Path

    Write-Host "Active PSF : $($selected.Name)" -ForegroundColor Green
    Write-Host "Path       : $($Script:PsfBasePath)" -ForegroundColor Green

    # Add-MSIXPsfFrameworkFiles refuses a PSF without the VC++ runtime; say so now, not at build time.
    $missingRuntime = @(Get-MSIXPSFMissingVCRuntime -Path $Script:PsfBasePath)
    if ($missingRuntime.Count -gt 0) {
        Write-Warning ("PSF '$($selected.Name)' has no complete VC++ runtime: $($missingRuntime -join ', '). " +
            'Run Update-MSIXTMPSF / Update-MSIXMicrosoftPSF to complete it from this system or from another PSF folder.')
    }
}
