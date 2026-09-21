$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') {
    throw 'This installer is for GitHub Actions only. Local SDK installation requires explicit approval.'
}

$toolchainPath = Join-Path (Join-Path $env:GITHUB_WORKSPACE 'tool') 'toolchain.json'
$toolchain = Get-Content -LiteralPath $toolchainPath -Raw | ConvertFrom-Json
if ($IsWindows -and -not (Get-Command nuget -CommandType Application -ErrorAction SilentlyContinue)) {
    $nugetDirectory = Join-Path $env:RUNNER_TEMP 'nuget-smartvoicechat'
    New-Item -ItemType Directory -Path $nugetDirectory -Force | Out-Null
    $nuget = Join-Path $nugetDirectory 'nuget.exe'
    Invoke-WebRequest -Uri "https://dist.nuget.org/win-x86-commandline/v$($toolchain.windows.nugetVersion)/nuget.exe" -OutFile $nuget
    $signature = Get-AuthenticodeSignature -LiteralPath $nuget
    if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'Microsoft Corporation') {
        throw 'NuGet publisher signature verification failed.'
    }
    Add-Content -LiteralPath $env:GITHUB_PATH -Value $nugetDirectory
    $env:PATH = $nugetDirectory + [IO.Path]::PathSeparator + $env:PATH
}
$sdk = Join-Path $env:RUNNER_TEMP 'flutter-smartvoicechat'
if (Test-Path -LiteralPath $sdk) {
    throw 'The CI SDK destination already exists; refusing to overwrite it.'
}
$tag = "refs/tags/$($toolchain.flutterVersion)"

git init --quiet $sdk &&
    git -C $sdk config core.longpaths true &&
    git -C $sdk remote add origin https://github.com/flutter/flutter.git &&
    git -C $sdk fetch --quiet --depth 1 origin "${tag}:${tag}" &&
    git -C $sdk checkout --quiet --detach $tag
if ($LASTEXITCODE -ne 0) {
    throw 'The pinned Flutter SDK could not be fetched.'
}
$revision = git -C $sdk rev-parse HEAD
if ($LASTEXITCODE -ne 0 -or $revision -ne $toolchain.flutterRevision) {
    throw 'The downloaded SDK does not match the pinned Flutter revision.'
}

$bin = Join-Path $sdk 'bin'
Add-Content -LiteralPath $env:GITHUB_PATH -Value $bin
$env:PATH = $bin + [IO.Path]::PathSeparator + $env:PATH
flutter --suppress-analytics --version
if ($LASTEXITCODE -ne 0) {
    throw 'Flutter SDK initialization failed.'
}
