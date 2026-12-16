$ErrorActionPreference = 'Stop'
$formatter = Join-Path $PSScriptRoot '..\scripts\Format-ClientInfo.ps1'
$sample = @'
XRAY_SERVER_ADDRESS=203.0.113.10
XRAY_PORT=443
XRAY_UUID=11111111-2222-3333-4444-555555555555
XRAY_SNI=www.example.com
XRAY_PUBLIC_KEY=test-public-key
XRAY_SHORT_ID=0123456789abcdef
'@

$output = $sample | powershell -NoProfile -File $formatter -Alias test-reality 2>&1
if ($LASTEXITCODE -ne 0) { throw "Formatter rejected redirected stdin:`n$($output -join "`n")" }
$text = $output -join "`n"
foreach ($expected in '| Address | `203.0.113.10`', '| UUID (id) | `11111111-2222-3333-4444-555555555555`', '| Alias (remarks) | `test-reality`') {
    if (-not $text.Contains($expected)) { throw "Missing expected output: $expected" }
}

'PASS: Format-ClientInfo reads redirected stdin and renders the v2rayN table.'
