function Get-MSIXPSFMissingVCRuntime {
<#
.SYNOPSIS
    Lists the VC++ runtime DLLs missing from a PSF folder, as 'amd64\msvcp140.dll' / 'win32\msvcp140.dll'.
.NOTES
    Neither the Microsoft nor the Tim Mangan PSF ships these DLLs; Add-MSIXPsfFrameworkFiles copies them
    from amd64\ and win32\ of the active PSF folder into every package.
    https://www.nick-it.de
    Andreas Nick, 2026
#>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path,

        [ValidateSet('amd64', 'win32')]
        [string[]] $Architecture = @('amd64', 'win32')
    )

    # vcruntime140_1.dll exists only for x64.
    $required = @{
        amd64 = @('msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')
        win32 = @('msvcp140.dll', 'msvcp140_1.dll', 'msvcp140_2.dll', 'vcruntime140.dll')
    }
    foreach ($arch in $Architecture) {
        foreach ($file in $required[$arch]) {
            if (-not (Test-Path -LiteralPath (Join-Path $Path "$arch\$file"))) {
                "$arch\$file"
            }
        }
    }
}
