# Run on the Windows host after copying a fresh build-images.sh output directory.
[CmdletBinding(SupportsShouldProcess, PositionalBinding = $false)]
param(
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $Name,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $Directory,
    [Parameter(Mandatory)] [ValidateNotNullOrEmpty()] [string] $SwitchName,
    [Parameter(Mandatory)] [ValidateRange(1, 2048)] [int] $ProcessorCount,
    [Parameter(Mandatory)] [ValidateRange(32, 2147483647)] [int] $MemoryMiB
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$dir = (Resolve-Path -LiteralPath $Directory).ProviderPath
$manifest = Get-Content -LiteralPath (Join-Path $dir 'SHA256SUMS')
foreach ($file in 'system.vhdx', 'data.vhdx') {
    $disk = Join-Path $dir $file
    $hash = (Get-FileHash -LiteralPath $disk -Algorithm SHA256).Hash
    if ($manifest -notcontains "$hash  $file") { throw "Checksum mismatch or missing entry for $file" }
    Write-Host "Verified $file"
}
if (-not $PSCmdlet.ShouldProcess($dir, "Create and start Hyper-V VM $Name on $SwitchName ($ProcessorCount CPUs, $MemoryMiB MiB)")) { return }

# Do not enable Windows features, change gateway networking, or replace an existing VM.
$machines = @(Get-VM)
if ($machines | Where-Object Name -EQ $Name) { throw "VM $Name already exists" }
$switch = Get-VMSwitch | Where-Object Name -EQ $SwitchName
if (-not $switch -or $switch.SwitchType -ne 'Internal') { throw 'Choose an existing internal switch with DHCP and NAT' }
$system = Join-Path $dir 'system.vhdx'
$data = Join-Path $dir 'data.vhdx'
# Attached alone misses the VHDX of a powered-off guest.
$inUse = @($machines | ForEach-Object { Get-VMHardDiskDrive -VM $_ } | Select-Object -ExpandProperty Path)
foreach ($disk in $system, $data) {
    if ($inUse -contains $disk -or (Get-VHD -Path $disk).Attached) { throw "Disk already assigned: $disk" }
}
foreach ($disk in $system, $data) {
    (Get-Item -LiteralPath $disk).IsReadOnly = $false
}

$vm = New-VM -Name $Name -Generation 2 -MemoryStartupBytes ($MemoryMiB * 1MB) -VHDPath $system -SwitchName $SwitchName -Path $dir
Set-VM -VM $vm -ProcessorCount $ProcessorCount -AutomaticCheckpointsEnabled $false -AutomaticStartAction Nothing -AutomaticStopAction ShutDown
Set-VMFirmware -VM $vm -EnableSecureBoot Off
Add-VMHardDiskDrive -VM $vm -Path $data
Set-VM -VM $vm -AutomaticStartAction Start
Start-VM -VM $vm
Write-Host "Once booted: Get-VMNetworkAdapter -VMName $Name | Select-Object -ExpandProperty IPAddresses"
Write-Host 'Check the SSH host fingerprint in VMConnect before login.'
