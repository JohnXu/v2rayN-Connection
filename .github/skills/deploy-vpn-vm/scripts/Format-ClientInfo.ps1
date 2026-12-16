<#
.SYNOPSIS
Turns the raw /opt/xray/client-info.txt text into the v2rayN client settings table (Markdown).

.DESCRIPTION
Reads XRAY_* key/value lines (XRAY_SERVER_ADDRESS, XRAY_PORT, XRAY_UUID, XRAY_SNI, XRAY_PUBLIC_KEY, XRAY_SHORT_ID).
Any field still missing is filled from a vless:// link in the text, if there is one.
Fixed REALITY values (flow, encryption, transport, TLS, fingerprint, SpiderX) use the defaults of the deployed server unless the link says otherwise.
Exits with an error listing the missing fields if the required ones cannot be found.

.EXAMPLE
az vm run-command invoke -g <resource-group> -n vpn-<location>-vm --command-id RunShellScript --scripts 'sudo cat /opt/xray/client-info.txt' --query 'value[0].message' -o tsv | .\Format-ClientInfo.ps1 -Alias vpn-<location>-reality
.\Format-ClientInfo.ps1 -Path client-info.txt
#>
param(
    [Parameter(ValueFromPipeline)][string[]]$Text,
    [string]$Path,
    [string]$Alias = 'vpn-reality'
)

begin { $lines = @() }
process { if ($Text) { $lines += $Text } }
end {
    $ErrorActionPreference = 'Stop'
    if ($Path) { $lines += Get-Content -LiteralPath $Path }
    # `powershell -File` does not bind piped text to a parameter, so fall back to reading redirected stdin.
    if ($lines.Count -eq 0 -and [Console]::IsInputRedirected) {
        $lines += [Console]::In.ReadToEnd()
    }
    $raw = ($lines -join "`n")
    if (-not $raw.Trim()) { throw 'No client info text supplied (pipe it in or use -Path).' }

    $kv = @{}
    foreach ($m in [regex]::Matches($raw, '(?m)^\s*(?:export\s+)?(XRAY_[A-Z_]+)\s*[=:]\s*"?([^"\r\n]*?)"?\s*$')) {
        $kv[$m.Groups[1].Value] = $m.Groups[2].Value.Trim()
    }

    $link = [regex]::Match($raw, 'vless://(?<id>[^@\s]+)@(?<host>[^:/?#\s]+):(?<port>\d+)\?(?<q>[^#\s]*)')
    $q = @{}
    if ($link.Success) {
        foreach ($pair in $link.Groups['q'].Value -split '&') {
            $k, $v = $pair -split '=', 2
            if ($k) { $q[$k] = [uri]::UnescapeDataString("$v") }
        }
    }
    function Pick($key, $fromLink) {
        if ($kv.ContainsKey($key) -and $kv[$key]) { return $kv[$key] }
        if ($link.Success) { return $fromLink }
        $null
    }

    $address = Pick 'XRAY_SERVER_ADDRESS' $link.Groups['host'].Value
    $port    = Pick 'XRAY_PORT' $link.Groups['port'].Value
    $uuid    = Pick 'XRAY_UUID' $link.Groups['id'].Value
    $sni     = Pick 'XRAY_SNI' $q['sni']
    $pbk     = Pick 'XRAY_PUBLIC_KEY' $q['pbk']
    $sid     = Pick 'XRAY_SHORT_ID' $q['sid']

    $required = [ordered]@{ XRAY_SERVER_ADDRESS = $address; XRAY_PORT = $port; XRAY_UUID = $uuid; XRAY_SNI = $sni; XRAY_PUBLIC_KEY = $pbk; XRAY_SHORT_ID = $sid }
    $missing = @($required.Keys | Where-Object { -not $required[$_] })
    if ($missing.Count -gt 0) {
        throw "client-info.txt is missing: $($missing -join ', '). Raw text follows:`n$raw"
    }

    $flow = if ($q['flow']) { $q['flow'] } else { 'xtls-rprx-vision' }
    $fp   = if ($q['fp']) { $q['fp'] } else { 'chrome' }
    $spx  = if ($q['spx']) { $q['spx'] } else { '/' }

    @"
| v2rayN field | Value |
|---|---|
| Alias (remarks) | ``$Alias`` (any name) |
| Address | ``$address`` (XRAY_SERVER_ADDRESS) |
| Port | ``$port`` (XRAY_PORT) |
| UUID (id) | ``$uuid`` (XRAY_UUID) |
| Flow | ``$flow`` |
| Encryption | ``none`` |
| Transport protocol | ``raw`` (shown as ``tcp`` in the link) |
| TLS | ``reality`` |
| SNI | ``$sni`` (XRAY_SNI) |
| Fingerprint | ``$fp`` |
| Public Key | ``$pbk`` (XRAY_PUBLIC_KEY) |
| Short Id | ``$sid`` (XRAY_SHORT_ID) |
| Spider X | ``$spx`` |
"@
}
