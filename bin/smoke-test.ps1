#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    # PowerShell Core on modern .NET defaults to system TLS 1.2/1.3
}

$bucketDir = Join-Path $PSScriptRoot '..\bucket'
$manifests = @(Get-ChildItem -LiteralPath $bucketDir -Filter '*.json' -File)
if ($manifests.Count -lt 3) {
    throw "Expected at least 3 Scoop manifests in $bucketDir"
}

# Intentionally include a space in the temp path to verify quoting with spaces
$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("paymos scoop smoke " + [System.Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

try {
    $seenShims = @{}
    foreach ($mf in $manifests) {
        $data = Get-Content -Raw -Encoding UTF8 -LiteralPath $mf.FullName | ConvertFrom-Json
        if (-not $data.homepage -or -not $data.homepage.StartsWith('https://paymos.io/')) {
            throw "Unexpected homepage in $($mf.Name): $($data.homepage)"
        }
        if ($data.PSObject.Properties['bin']) {
            foreach ($entry in @($data.bin)) {
                $shimName = if ($entry -is [System.Array] -and $entry.Count -ge 2) {
                    [string]$entry[1]
                } elseif ($entry -is [System.Array]) {
                    [System.IO.Path]::GetFileNameWithoutExtension([string]$entry[0])
                } else {
                    [System.IO.Path]::GetFileNameWithoutExtension([string]$entry)
                }
                $key = $shimName.ToLowerInvariant()
                if ($seenShims.ContainsKey($key)) {
                    throw "Shim collision on '$shimName' between $($seenShims[$key]) and $($mf.Name)"
                }
                $seenShims[$key] = $mf.Name
            }
        }
        $targets = @()
        if ($data.PSObject.Properties['url'] -and $data.PSObject.Properties['hash']) {
            $targets += [pscustomobject]@{ Label = $mf.BaseName; Url = $data.url; Hash = $data.hash }
        } elseif ($data.PSObject.Properties['architecture']) {
            foreach ($archProp in $data.architecture.PSObject.Properties) {
                $targets += [pscustomobject]@{
                    Label = "$($mf.BaseName)-$($archProp.Name)"
                    Url   = $archProp.Value.url
                    Hash  = $archProp.Value.hash
                }
            }
        } else {
            throw "Manifest $($mf.Name) has neither top-level url/hash nor architecture block"
        }
        foreach ($t in $targets) {
            $archivePath = Join-Path $tmpRoot ($t.Label + [System.IO.Path]::GetExtension($t.Url))
            Invoke-WebRequest -Uri $t.Url -OutFile $archivePath -UseBasicParsing
            $actualHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($actualHash -ne $t.Hash.ToLowerInvariant()) {
                throw "SHA-256 mismatch for $($t.Label): expected $($t.Hash), got $actualHash"
            }
            Write-Host "Verified SHA-256 for $($t.Label) v$($data.version): $actualHash"
        }
    }

    # Functional end-to-end test of paymos-mcp extraction + pre_install + Scoop native node.exe shim launch
    $mcpManifest = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $bucketDir 'paymos-mcp.json') | ConvertFrom-Json
    $mcpArchive = Join-Path $tmpRoot 'paymos-mcp.tgz'
    $mcpExtract = Join-Path $tmpRoot 'mcp extract'
    New-Item -ItemType Directory -Path $mcpExtract -Force | Out-Null
    & tar -xzf $mcpArchive -C $mcpExtract
    if ($LASTEXITCODE -ne 0) { throw "tar extraction failed with exit code $LASTEXITCODE" }
    $dir = Join-Path $mcpExtract $mcpManifest.extract_dir
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'dist\index.js'))) {
        throw "Extracted dist\index.js missing in $dir"
    }

    $pkgHashBefore = (Get-FileHash -LiteralPath (Join-Path $dir 'package.json') -Algorithm SHA256).Hash
    $preInstallScript = ($mcpManifest.pre_install -join "`n")
    Invoke-Expression $preInstallScript
    $pkgHashAfter = (Get-FileHash -LiteralPath (Join-Path $dir 'package.json') -Algorithm SHA256).Hash
    if ($pkgHashBefore -ne $pkgHashAfter) {
        throw "pre_install unexpectedly mutated package.json"
    }

    # Verify Scoop bin shim definitions resolve cleanly and spawn node.exe directly (matching Scoop create_shims)
    if (@($mcpManifest.bin).Count -ne 2) {
        throw "Expected 2 bin shim definitions (paymos-mcp and paymos)"
    }
    $shimDef = $mcpManifest.bin[0]
    $shimTarget = (Get-Command $shimDef[0]).Source
    $shimArgs = $shimDef[2].Replace('$dir', $dir)

    # Verify CWD binary hijacking resistance: place a decoy node.cmd in an untrusted CWD
    $decoyCwd = Join-Path $tmpRoot 'untrusted cwd'
    New-Item -ItemType Directory -Path $decoyCwd -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $decoyCwd 'node.cmd'), "@echo HIJACKED`r`n@exit /b 99`r`n", (New-Object System.Text.ASCIIEncoding))

    # Verify direct node.exe shim invocation from untrusted CWD answers valid MCP JSON-RPC initialize
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $prevInputEncoding = $null
    try {
        $prevInputEncoding = [Console]::InputEncoding
        [Console]::InputEncoding = $utf8NoBom
    } catch {
        # Ignore when no console handle is attached
    }
    $initReq = '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"scoop-smoke","version":"1.0.0"}}}'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $shimTarget
    $psi.Arguments = $shimArgs
    $psi.WorkingDirectory = $decoyCwd
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8NoBom
    $psi.StandardErrorEncoding = $utf8NoBom
    $psi.CreateNoWindow = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    try {
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $reqBytes = $utf8NoBom.GetBytes($initReq + "`n")
        $proc.StandardInput.BaseStream.Write($reqBytes, 0, $reqBytes.Length)
        $proc.StandardInput.BaseStream.Flush()
        $lineTask = $proc.StandardOutput.ReadLineAsync()
        if (-not $lineTask.Wait(15000)) {
            $proc.Kill()
            throw "paymos-mcp timed out waiting for JSON-RPC initialize response"
        }
        $firstLine = $lineTask.Result
        $proc.StandardInput.Close()
        if (-not $proc.WaitForExit(15000)) {
            $proc.Kill()
            throw "paymos-mcp timed out on shutdown after 15000ms"
        }
        $stderr = $stderrTask.GetAwaiter().GetResult()
        if ($proc.ExitCode -ne 0) {
            throw "paymos-mcp exited with code $($proc.ExitCode). firstLine=$firstLine stderr=$stderr"
        }
        if ($firstLine -match 'HIJACKED') {
            throw "CWD hijacking check failed: decoy node.cmd executed"
        }
        if (-not $firstLine) {
            throw "paymos-mcp produced empty stdout. stderr=$stderr"
        }
        $rpc = $firstLine | ConvertFrom-Json
        if ($rpc.jsonrpc -ne '2.0' -or $rpc.id -ne 1 -or -not $rpc.result.serverInfo.name) {
            throw "Invalid MCP JSON-RPC initialize response: $firstLine"
        }
        Write-Host "Verified native node.exe shim JSON-RPC initialize (serverInfo=$($rpc.result.serverInfo.name)) and CWD hijack resistance."
    } finally {
        $proc.Dispose()
        if ($prevInputEncoding) {
            try { [Console]::InputEncoding = $prevInputEncoding } catch {}
        }
    }

    # Verify paymos-cpp-sdk extraction contains paymos/paymos.hpp and CMakeLists.txt
    $cppManifest = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $bucketDir 'paymos-cpp-sdk.json') | ConvertFrom-Json
    $cppArchive = Join-Path $tmpRoot 'paymos-cpp-sdk.zip'
    $cppExtract = Join-Path $tmpRoot 'cpp extract'
    Expand-Archive -LiteralPath $cppArchive -DestinationPath $cppExtract -Force
    $cppDir = Join-Path $cppExtract $cppManifest.extract_dir
    if (-not (Test-Path -LiteralPath (Join-Path $cppDir 'include\paymos\paymos.hpp'))) {
        throw "Missing include\paymos\paymos.hpp in $cppDir"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $cppDir 'CMakeLists.txt'))) {
        throw "Missing CMakeLists.txt in $cppDir"
    }
    Write-Host "Verified paymos-cpp-sdk headers and CMakeLists.txt."

    # Verify paymos-cli 64-bit portable binary runs 'version' and offline 'webhook verify'
    $cliArchive = Join-Path $tmpRoot 'paymos-cli-64bit.zip'
    $cliExtract = Join-Path $tmpRoot 'cli extract'
    Expand-Archive -LiteralPath $cliArchive -DestinationPath $cliExtract -Force
    $cliExe = Join-Path $cliExtract 'paymos.exe'
    if (-not (Test-Path -LiteralPath $cliExe)) {
        throw "Missing paymos.exe in $cliExtract"
    }
    $verOut = & $cliExe version 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "paymos.exe version failed with exit code $LASTEXITCODE : $verOut"
    }
    if (($verOut -join "`n") -notmatch '1\.0\.0') {
        throw "Unexpected paymos.exe version output: $verOut"
    }
    $whBodyPath = Join-Path $tmpRoot 'wh.json'
    $whBody = '{"eventId":"evt_scoop_smoke","type":"invoice.paid"}'
    [System.IO.File]::WriteAllText($whBodyPath, $whBody, $utf8NoBom)
    $whSecret = 'whsec_scoop_smoke_secret'
    $whTs = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $hmac = New-Object System.Security.Cryptography.HMACSHA256 (, $utf8NoBom.GetBytes($whSecret))
    try {
        $sigHex = ([BitConverter]::ToString($hmac.ComputeHash($utf8NoBom.GetBytes("$whTs.$whBody")))).Replace('-', '').ToLowerInvariant()
    } finally {
        $hmac.Dispose()
    }
    $sigHeader = "t=$whTs,v1=$sigHex"
    $prevWhSecret = $env:PAYMOS_WEBHOOK_SECRET
    try {
        $env:PAYMOS_WEBHOOK_SECRET = $whSecret
        $verifyOk = & $cliExe webhook verify --signature $sigHeader --payload "@$whBodyPath" 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "paymos.exe webhook verify failed on valid signature (exit $LASTEXITCODE): $verifyOk"
        }
        $badPsi = New-Object System.Diagnostics.ProcessStartInfo
        $badPsi.FileName = $cliExe
        $badPsi.Arguments = "webhook verify --signature `"t=$whTs,v1=0000000000000000000000000000000000000000000000000000000000000000`" --payload `"@$whBodyPath`""
        $badPsi.UseShellExecute = $false
        $badPsi.RedirectStandardOutput = $true
        $badPsi.RedirectStandardError = $true
        $badPsi.CreateNoWindow = $true
        $badProc = [System.Diagnostics.Process]::Start($badPsi)
        try {
            $badStdout = $badProc.StandardOutput.ReadToEnd()
            $badStderr = $badProc.StandardError.ReadToEnd()
            if (-not $badProc.WaitForExit(15000)) {
                $badProc.Kill()
                throw "paymos.exe negative webhook verify timed out"
            }
            if ($badProc.ExitCode -eq 0) {
                throw "paymos.exe webhook verify unexpectedly accepted forged signature: $badStdout $badStderr"
            }
        } finally {
            $badProc.Dispose()
        }
        $global:LASTEXITCODE = 0
    } finally {
        $env:PAYMOS_WEBHOOK_SECRET = $prevWhSecret
    }
    Write-Host "Verified paymos-cli v1.0.0 binary execution and offline webhook verification."
} finally {
    if (Test-Path -LiteralPath $tmpRoot) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
