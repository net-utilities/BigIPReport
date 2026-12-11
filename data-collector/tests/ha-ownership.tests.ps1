Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function log {
    param($Level, $Message)
}

$Source = Get-Content "$PSScriptRoot/../bigipreport.ps1" -Raw

$Start = $Source.IndexOf('#Region Shared duplicate suppression functions')
$End = $Source.IndexOf('#Region Filter pools by virtual server ownership')

if ($Start -lt 0 -or $End -le $Start) {
    throw "Unable to locate HA suppression code"
}

$Code = [scriptblock]::Create(
    $Source.Substring($Start, $End - $Start)
)

$TrafficGroup = "/Common/traffic-group-1"
$VIPName = "/Common/test-vip"
$Passed = 0
$Failed = 0

function Test-Ownership {
    param(
        [string]$Name,
        [string[]]$TestOwners,
        [string[]]$ExpectedHidden,
        [bool]$Incomplete = $false
    )

    $Devices = @("A", "B", "C")
    $Global:ReportObjects = @{}
    $Global:Out = @{ VirtualServers = @() }

    $Global:Bigipreportconfig = @{
        Settings = @{
            DeviceGroups = @{
                DeviceGroup = @(
                    @{ Device = $Devices }
                )
            }
        }
    }

    for ($i = 0; $i -lt $Devices.Count; $i++) {
        $Device = $Devices[$i]

        $VIP = @{
            name = $VIPName
            loadbalancer = $Device
            trafficgroup = $TrafficGroup
            isNonOwnerDuplicate = $true
        }

        $OwnerMap = @{}

        if ($TestOwners[$i]) {
            $OwnerMap[$TrafficGroup] = $TestOwners[$i]
        }

        $Global:ReportObjects[$Device] = @{
            LoadBalancer = @{ name = $Device }
            SyncFailoverGroup = "/Common/test-ha"
            SyncFailoverMembers = $Devices
            TrafficGroupOwners = $OwnerMap
            TrafficGroupUnitIds = @{ $TrafficGroup = 1 }
            VirtualServers = @{ $VIPName = $VIP }
        }

        $Global:Out.VirtualServers += $VIP
    }

    $MissingData = $Incomplete

    . $Code

    $Actual = @(
        $Global:Out.VirtualServers |
            Where-Object { $_.isNonOwnerDuplicate } |
            ForEach-Object { $_.loadbalancer } |
            Sort-Object
    )

    if (($Actual -join ",") -ceq
        (($ExpectedHidden | Sort-Object) -join ",")) {
        Write-Host "PASS: $Name" -ForegroundColor Green
        $script:Passed++
    } else {
        Write-Host "FAIL: $Name" -ForegroundColor Red
        Write-Host "Expected: $($ExpectedHidden -join ',')"
        Write-Host "Actual: $($Actual -join ',')"
        $script:Failed++
    }
}

Test-Ownership "Three members agree on A" `
    @("A","A","A") @("B","C")

Test-Ownership "Failover to B" `
    @("B","B","B") @("A","C")

Test-Ownership "Failover to C" `
    @("C","C","C") @("A","B")

Test-Ownership "Third member disagrees" `
    @("A","A","C") @()

Test-Ownership "Third member has missing ownership" `
    @("A","A","") @()

Test-Ownership "Owner outside verified group" `
    @("D","D","D") @()

Test-Ownership "All ownership information missing" `
    @("","","") @()

Test-Ownership "Incomplete collection clears suppression" `
    @("A","A","A") @() $true

Write-Host ""
Write-Host "Passed: $Passed"
Write-Host "Failed: $Failed"

if ($Failed -gt 0) { exit 1 }
