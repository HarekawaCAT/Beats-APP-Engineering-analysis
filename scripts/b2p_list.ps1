# b2p_list.ps1 - list Bluetooth LE + classic devices known to Windows (async only, no callbacks)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime

[Windows.Devices.Enumeration.DeviceInformation, Windows.Devices.Enumeration, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Enumeration.DeviceInformationCollection, Windows.Devices.Enumeration, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.BluetoothLEDevice, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null
[Windows.Devices.Bluetooth.BluetoothDevice, Windows.Devices.Bluetooth, ContentType=WindowsRuntime] | Out-Null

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

$colType = [Windows.Devices.Enumeration.DeviceInformationCollection]

foreach ($pairState in @($true, $false)) {
    if ($pairState) { $label = "PAIRED" } else { $label = "UNPAIRED" }
    Write-Host "=== $label BLE devices ==="
    try {
        $selector = [Windows.Devices.Bluetooth.BluetoothLEDevice]::GetDeviceSelectorFromPairingState($pairState)
        $col = AwaitOp ([Windows.Devices.Enumeration.DeviceInformation]::FindAllAsync($selector)) $colType
        Write-Host ("  count: " + $col.Count)
        foreach ($d in $col) {
            $m = [regex]::Match($d.Id, '([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}')
            if ($m.Success) { $mac = $m.Groups[1].Value } else { $mac = "" }
            Write-Host ("   - " + $d.Name + "   mac=" + $mac + "   paired=" + $d.Pairing.IsPaired)
        }
    } catch {
        Write-Host ("  failed: " + $_.Exception.Message)
    }
}

Write-Host ""
Write-Host "=== classic paired Bluetooth devices ==="
try {
    $sel2 = [Windows.Devices.Bluetooth.BluetoothDevice]::GetDeviceSelectorFromPairingState($true)
    $col2 = AwaitOp ([Windows.Devices.Enumeration.DeviceInformation]::FindAllAsync($sel2)) $colType
    Write-Host ("  count: " + $col2.Count)
    foreach ($d in $col2) {
        $m = [regex]::Match($d.Id, '([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}')
        if ($m.Success) { $mac = $m.Groups[1].Value } else { $mac = "" }
        Write-Host ("   - " + $d.Name + "   mac=" + $mac)
    }
} catch {
    Write-Host ("  classic enumeration failed: " + $_.Exception.Message)
}
