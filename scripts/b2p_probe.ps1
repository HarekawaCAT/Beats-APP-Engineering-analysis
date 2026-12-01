# b2p_probe.ps1 - WinRT BLE probe for Beats B2P GATT (read-only)
param(
    [string]$Address = "",
    [int]$ScanSeconds = 8
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime

# force-load WinRT types
[Windows.Devices.Bluetooth.BluetoothLEDevice, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.GenericAttributeProfile.GattDeviceServicesResult, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.GenericAttributeProfile.GattCharacteristicsResult, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.GenericAttributeProfile.GattDeviceService, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.GenericAttributeProfile.GattCharacteristic, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null

$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function AwaitOp($op, $resultType) {
    $asTask = $asTaskGeneric.MakeGenericMethod($resultType)
    $t = $asTask.Invoke($null, @($op))
    $t.Wait(-1) | Out-Null
    $t.Result
}

if (-not $Address) {
    Write-Host "no -Address given. usage:  .\b2p_probe.ps1 -Address F40E01C91967"
    Write-Host "known paired device MACs from registry:"
    Write-Host "   f40e01c91967  = CAT no Solo Pro"
    return
}

$addrU64 = [Convert]::ToUInt64($Address, 16)
Write-Host ("=== connecting to 0x" + $Address.ToUpper() + " ===")
$dev = AwaitOp ([Windows.Devices.Bluetooth.BluetoothLEDevice]::FromBluetoothAddressAsync($addrU64)) ([Windows.Devices.Bluetooth.BluetoothLEDevice])
if (-not $dev) { throw "cannot create BluetoothLEDevice for that address (out of range / not advertising BLE / needs pairing)" }
Write-Host ("  name='" + $dev.Name + "'  status=" + $dev.ConnectionStatus + "  deviceId=" + $dev.DeviceId)

$svcUuid = [Guid]"78dfa50a-fca4-98b8-c24a-9d5e0b651547"
$altUuid = [Guid]"4715650b-5e9d-4ac2-b898-a4fc0aa5df78"
$chrUuid = [Guid]"94110001-6d9b-4225-a4f1-6a4a7f01b0de"

$resType = [Windows.Devices.Bluetooth.GenericAttributeProfile.GattDeviceServicesResult]
$res = AwaitOp ($dev.GetGattServicesAsync()) $resType
Write-Host ("  gatt status: " + $res.Status + "   services: " + $res.Services.Count)

foreach ($s in $res.Services) {
    Write-Host ("  [S] " + $s.Uuid)
    $cres = AwaitOp ($s.GetCharacteristicsAsync()) ([Windows.Devices.Bluetooth.GenericAttributeProfile.GattCharacteristicsResult])
    foreach ($c in $cres.Characteristics) {
        Write-Host ("      [C] " + $c.Uuid + "   props=" + $c.CharacteristicProperties)
    }
}

Write-Host "`n=== B2P target search ==="
foreach ($u in @($svcUuid, $altUuid)) {
    $hit = $res.Services | Where-Object { $_.Uuid -eq $u }
    if ($hit) {
        Write-Host ("  FOUND service " + $u)
        $cres = AwaitOp ($hit.GetCharacteristicsAsync()) ([Windows.Devices.Bluetooth.GenericAttributeProfile.GattCharacteristicsResult])
        $c = $cres.Characteristics | Where-Object { $_.Uuid -eq $chrUuid }
        if ($c) { Write-Host ("  FOUND char 94110001  props=" + $c.CharacteristicProperties) }
        else { Write-Host "  MISSING char 94110001 in that service" }
    } else {
        Write-Host ("  MISSING service " + $u)
    }
}
Write-Host "`nprobe done (nothing written)"
