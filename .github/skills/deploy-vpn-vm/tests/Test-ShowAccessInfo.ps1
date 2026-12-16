$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot '..\scripts\Show-AccessInfo.ps1'
$outputs = @{
    getClientInfoCommand         = 'az vm run-command invoke -g zz-test-rg -n zz-vm --command-id RunShellScript --scripts "sudo cat /opt/xray/client-info.txt" --query "value[0].message" -o tsv'
    keyVaultName                 = 'kv-fake123'
    privateKeySecretName         = 'vm-ssh-private-key'
    publicKeySecretName          = 'vm-ssh-public-key'
    downloadPrivateKeyPowerShell = 'az keyvault secret show --vault-name kv-fake123 --name vm-ssh-private-key --query value -o tsv | Out-File -FilePath .\zz-vm_id_ed25519'
    sshCommand                   = 'ssh -i ./zz-vm_id_ed25519 azureuser@zz-vm.example.cloudapp.azure.com'
} | ConvertTo-Json -Compress

$text = (& $script -ResourceGroup zz-test-rg -VmName zz-vm -OutputsJson $outputs -SkipAccessCheck) -join "`n"

$expected = @(
    '-g zz-test-rg -n zz-vm',
    'kv-fake123',
    'vm-ssh-private-key',
    'az keyvault secret show --vault-name kv-fake123',
    'ssh -i ./zz-vm_id_ed25519 azureuser@',
    'az keyvault set-policy -n kv-fake123'
)
foreach ($e in $expected) {
    if (-not $text.Contains($e)) { throw "Missing expected output: $e`n---`n$text" }
}
foreach ($stale in 'vpn-test-rg', 'vpn-test2-rg') {
    if ($text.Contains($stale)) { throw "Output contains a stale resource group name: $stale" }
}

'PASS: Show-AccessInfo prints commands with the actual resource group, VM and Key Vault names.'
