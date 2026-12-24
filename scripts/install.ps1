# Run on the Windows host after copying a fresh build-images.sh output directory.
[CmdletBinding(SupportsShouldProcess)]
param(
    [string] $Directory = 'D:\agent-workbench',
    [string] $SwitchName = 'Default Switch'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$name = 'agent-workbench'
$dir = (Resolve-Path -LiteralPath $Directory).ProviderPath
$manifest = Get-Content -LiteralPath (Join-Path $dir 'SHA256SUMS')
foreach ($file in 'system.vhdx', 'data.vhdx') {
    $disk = Join-Path $dir $file
    $hash = (Get-FileHash -LiteralPath $disk -Algorithm SHA256).Hash
    if ($manifest -notcontains "$hash  $file") { throw "Checksum mismatch or missing entry for $file" }
    Write-Host "Verified $file"
}
if (-not $PSCmdlet.ShouldProcess($dir, "Create and start Hyper-V VM $name")) { return }

# Do not enable Windows features, change gateway networking, or replace an existing VM.
if (Get-VM | Where-Object Name -EQ $name) { throw "VM $name already exists" }
$switch = Get-VMSwitch | Where-Object Name -EQ $SwitchName
if (-not $switch -or $switch.SwitchType -ne 'Internal') { throw 'Choose an existing internal switch with DHCP and NAT' }
$system = Join-Path $dir 'system.vhdx'
$data = Join-Path $dir 'data.vhdx'
foreach ($disk in $system, $data) {
    if ((Get-VHD -Path $disk).Attached) { throw "Disk already attached: $disk" }
    (Get-Item -LiteralPath $disk).IsReadOnly = $false
}

$vm = New-VM -Name $name -Generation 2 -MemoryStartupBytes 2GB -VHDPath $system -SwitchName $SwitchName -Path $dir
Set-VM -VM $vm -ProcessorCount 2 -AutomaticCheckpointsEnabled $false -AutomaticStartAction Start -AutomaticStopAction ShutDown
Set-VMFirmware -VM $vm -EnableSecureBoot Off
Add-VMHardDiskDrive -VM $vm -Path $data
Start-VM -VM $vm
Write-Host "Once booted: Get-VMNetworkAdapter -VMName $name | Select-Object -ExpandProperty IPAddresses"
Write-Host 'Check the SSH host fingerprint in VMConnect before login.'
