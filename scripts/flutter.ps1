$ErrorActionPreference = 'Stop'

if ($env:FLUTTER_SDK) {
    $flutter = Join-Path $env:FLUTTER_SDK 'bin\flutter.bat'
} else {
    $command = Get-Command flutter.bat -CommandType Application -ErrorAction SilentlyContinue
    if ($command) {
        $flutter = $command.Source
    } else {
        $flutter = Join-Path $env:USERPROFILE 'sdks\flutter-smartvoicechat\bin\flutter.bat'
    }
}

if (-not (Test-Path -LiteralPath $flutter)) {
    throw 'Flutter was not found. Set FLUTTER_SDK to the SDK root or put Flutter on PATH.'
}

$originalPath = $env:PATH
$originalJavaHome = $env:JAVA_HOME
$originalAndroidHome = $env:ANDROID_HOME
try {
    if (-not $env:JAVA_HOME) {
        $localJdk = Join-Path $env:USERPROFILE 'sdks\jdk-smartvoicechat'
        if (Test-Path -LiteralPath (Join-Path $localJdk 'bin\java.exe')) {
            $env:JAVA_HOME = $localJdk
        }
    }
    if (-not $env:ANDROID_HOME) {
        if ($env:ANDROID_SDK_ROOT) {
            $env:ANDROID_HOME = $env:ANDROID_SDK_ROOT
        } else {
            $localAndroid = Join-Path $env:USERPROFILE 'sdks\android-smartvoicechat'
            if (Test-Path -LiteralPath (Join-Path $localAndroid 'platform-tools\adb.exe')) {
                $env:ANDROID_HOME = $localAndroid
            }
        }
    }
    $env:PATH = (Split-Path -Parent $flutter) + [IO.Path]::PathSeparator + $originalPath
    if (-not (Get-Command nuget -CommandType Application -ErrorAction SilentlyContinue)) {
        $localNuget = Join-Path $env:USERPROFILE 'sdks\nuget-smartvoicechat'
        if (Test-Path -LiteralPath (Join-Path $localNuget 'nuget.exe')) {
            $env:PATH = $localNuget + [IO.Path]::PathSeparator + $env:PATH
        }
    }
    & $flutter --suppress-analytics @args
    $exitCode = $LASTEXITCODE
} finally {
    $env:PATH = $originalPath
    $env:JAVA_HOME = $originalJavaHome
    $env:ANDROID_HOME = $originalAndroidHome
}
exit $exitCode
