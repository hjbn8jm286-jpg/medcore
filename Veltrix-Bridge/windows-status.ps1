# Read the current Windows user's installation and local service state.
$ErrorActionPreference = 'Stop'
$os = Get-CimInstance Win32_OperatingSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$computer = Get-CimInstance Win32_ComputerSystem
$disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
$service = Get-Service sshd -ErrorAction SilentlyContinue
$cli = Get-Command codex -ErrorAction SilentlyContinue | Select-Object -First 1
$apps = @(Get-AppxPackage '*Codex*' | Select-Object Name, Version)
[pscustomobject]@{
    hostname = $env:COMPUTERNAME
    user = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    os = $os.Caption
    version = $os.Version
    cpu = $cpu.Name
    logical_cpus = $computer.NumberOfLogicalProcessors
    architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
    free_memory_kib = $os.FreePhysicalMemory
    total_memory_kib = $os.TotalVisibleMemorySize
    disk_c_free_bytes = $disk.FreeSpace
    disk_c_bytes = $disk.Size
    ips = @(Get-NetIPAddress -AddressFamily IPv4 | Select-Object -ExpandProperty IPAddress)
    sshd = $(if ($service) { $service.Status.ToString() } else { 'Service not found' })
    ssh_listeners = @(Get-NetTCPConnection -State Listen -LocalPort 22 -ErrorAction SilentlyContinue | Select-Object -ExpandProperty LocalAddress)
    codex_cli = $(if ($cli) { $cli.Source } else { $null })
    codex_packages = $apps
    codex_processes = @(Get-Process -Name Codex -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
} | ConvertTo-Json -Depth 4
