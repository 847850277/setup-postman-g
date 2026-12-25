$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

if ($env:RUNNER_OS -cne 'Windows' -or $env:RUNNER_ARCH -cne 'X64') {
    throw "Unsupported runner $env:RUNNER_OS/$env:RUNNER_ARCH. Windows requires x64."
}

$releases = 'https://github.com/847850277/postman-gpui/releases'
$asset = 'postman-g-windows-x86_64.zip'
$version = $env:POSTMAN_G_VERSION
if ($version -ceq 'latest') {
    $response = Invoke-WebRequest -Uri "$releases/latest" -Method Head -TimeoutSec 30
    $url = $response.BaseResponse.RequestMessage.RequestUri.AbsoluteUri
    $prefix = "$releases/tag/"
    if (-not $url.StartsWith($prefix, [StringComparison]::Ordinal)) {
        throw 'Latest did not resolve to a postman-g release.'
    }
    $version = $url.Substring($prefix.Length)
}
if ($version -cnotmatch '\Av[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?\z') {
    throw 'Invalid release tag. Expected latest, vX.Y.Z or vX.Y.Z-prerelease.'
}

$base = "$releases/download/$version"
$work = [IO.Path]::Combine($env:RUNNER_TEMP, 'postman-g-' + [guid]::NewGuid())
$archive = [IO.Path]::Combine($work, $asset)
$manifest = [IO.Path]::Combine($work, 'SHA256SUMS')
$bin = [IO.Path]::Combine($work, 'bin')
$target = [IO.Path]::Combine($bin, 'postman-g.exe')
$installed = $false
[void][IO.Directory]::CreateDirectory($work)
try {
    Write-Host "Downloading $asset from release $version..."
    Invoke-WebRequest -Uri "$base/$asset" -OutFile $archive -TimeoutSec 120 -MaximumRetryCount 2
    Invoke-WebRequest -Uri "$base/SHA256SUMS" -OutFile $manifest -TimeoutSec 120 -MaximumRetryCount 2

    # Close the manifest before validating so even an early throw allows cleanup.
    $expected = $null
    foreach ($line in [IO.File]::ReadAllLines($manifest)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        if ($line -cnotmatch '\A([0-9a-fA-F]{64})[ \t]+\*?(?:\./)?(\S+)\z') {
            throw 'Malformed SHA256SUMS entry.'
        }
        if ($Matches[2] -ceq $asset) {
            if ($expected) { throw "Duplicate SHA256SUMS entry for $asset." }
            $expected = $Matches[1]
        }
    }
    if (-not $expected) { throw "Missing SHA256SUMS entry for $asset." }

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($archive)
        try {
            $actual = [BitConverter]::ToString($sha256.ComputeHash($stream)).Replace('-', '')
        } finally {
            $stream.Dispose()
        }
    } finally {
        $sha256.Dispose()
    }
    if ($actual -ine $expected) { throw "SHA256 mismatch for $asset." }
    Write-Host "Verified SHA256 for $asset."

    # Reject extra entries, paths, links and special files. Never use the ZIP name as a destination.
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        if ($zip.Entries.Count -ne 1) { throw 'Expected exactly one file in the ZIP.' }
        $entry = $zip.Entries[0]
        $fileType = ($entry.ExternalAttributes -shr 16) -band 0xf000
        $forbidden = [IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Directory
        if ($entry.FullName -cne 'postman-g.exe' -or $entry.Length -eq 0 -or
            $fileType -notin 0, 0x8000 -or ($entry.ExternalAttributes -band $forbidden)) {
            throw 'Expected a regular postman-g.exe at the root of the ZIP.'
        }
        [void][IO.Directory]::CreateDirectory($bin)
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target)
    } finally {
        $zip.Dispose()
    }
    [IO.File]::Delete($archive)
    [IO.File]::Delete($manifest)

    $nl = [Environment]::NewLine
    [IO.File]::AppendAllText($env:GITHUB_PATH, "$bin$nl")
    [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "version=$version${nl}path=$target$nl")
    $installed = $true
    Write-Host "Installed postman-g $version at $target"
} finally {
    if (-not $installed) {
        [IO.Directory]::Delete($work, $true)
    }
}
