param([ValidateSet("mock", "live")][string]$LlmMode = "mock")
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$children = @()
$previousMode = $env:LLM_MODE
try {
    foreach ($tool in "lein", "swipl", "node", "npm.cmd") {
        Get-Command $tool | Out-Null
    }
    foreach ($dir in "client", "mcp-server") {
        Push-Location (Join-Path $root $dir)
        try {
            if (!(Test-Path node_modules)) {
                npm.cmd install --no-package-lock
                if ($LASTEXITCODE) { throw "npm install failed in $dir" }
            }
            if ($dir -eq "mcp-server") {
                npm.cmd run build
                if ($LASTEXITCODE) { throw "MCP build failed" }
            }
        } finally { Pop-Location }
    }
    $env:LLM_MODE = $LlmMode
    $children += Start-Process cmd.exe -ArgumentList '/d /c lein run' -WorkingDirectory "$root/server" -PassThru
    $children += Start-Process cmd.exe -ArgumentList '/d /c npm.cmd run dev -- --host 0.0.0.0 --strictPort' -WorkingDirectory "$root/client" -PassThru
    $children += Start-Process swipl -ArgumentList '-q -s main.pl -g run_bot -t halt' -WorkingDirectory "$root/bot" -PassThru
    Write-Host "UI http://localhost:5173 | WS ws://localhost:8080/ws | LLM $LlmMode"
    while ($true) {
        foreach ($child in $children) {
            if ($child.HasExited) { throw "codoc process exited: $($child.Id)" }
        }
        Start-Sleep -Seconds 1
    }
} finally {
    foreach ($child in $children) {
        if (!$child.HasExited) { taskkill.exe /PID $child.Id /T /F | Out-Null }
    }
    $env:LLM_MODE = $previousMode
}
