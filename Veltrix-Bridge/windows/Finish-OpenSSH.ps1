param([Parameter(Mandatory=$true)][string]$PublicKeyFile,[Parameter(Mandatory=$true)][string]$ReportPath)
# Finish the already-installed, user-approved OpenSSH service after recorded rollback. No component installation.
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$encoding=New-Object Text.UTF8Encoding $false
$state=[ordered]@{status='running';phase='preflight';started=[DateTime]::UtcNow.ToString('o');changed=@();error=$null}
function Save-State([string]$phase){$state.phase=$phase;[IO.File]::WriteAllText($ReportPath,($state|ConvertTo-Json -Depth 10),$encoding)}
$backup=$null;$installStarted=$false;$configured=$false;$blockCreated=$false;$hostKeyAcl=$null
$ruleName='Veltrix-Bridge-SSH-Mac-Only';$blockName='Veltrix-Bridge-SSH-Setup-Block'
$sshFolder=Join-Path $env:ProgramData 'ssh';$config=Join-Path $sshFolder 'sshd_config';$authorized=Join-Path $sshFolder 'administrators_authorized_keys'
$reg='HKLM:\SOFTWARE\OpenSSH';$before=$null
try {
 Save-State 'preflight'
 $principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrator approval is required'}
 if($env:USERNAME.ToLower() -ne 'dangzihao'){throw 'Unexpected Windows user'}
 if(-not(Get-NetIPAddress -AddressFamily IPv4|Where-Object {$_.IPAddress -eq '10.211.55.3'})){throw 'Verified private IPv4 address changed'}
 $priorPath=Join-Path $env:LOCALAPPDATA 'VeltrixBridgeSetup\5481d4368beb42488773ad0d87983acc\install-result-after-reboot.json'
 $prior=([IO.File]::ReadAllText($priorPath)|ConvertFrom-Json)
 if($prior.status -ne 'failed' -or @($prior.rollback_errors).Count -ne 0 -or $prior.changed -notcontains 'Windows OpenSSH Server component'){throw 'Prior installation state differs from reviewed evidence'}
 $service=Get-Service sshd -ErrorAction Stop
 if($service.Status -ne 'Stopped' -or $service.StartType -ne 'Disabled'){throw 'SSH state changed; inspect before recovery'}
 if(Get-NetFirewallRule -Name $blockName -ErrorAction SilentlyContinue){throw 'Unexpected active recovery block'}
 $oldAllow=Get-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue
 if($oldAllow){
  $address=$oldAllow|Get-NetFirewallAddressFilter;$port=$oldAllow|Get-NetFirewallPortFilter
  if($oldAllow.Enabled -ne 'False' -or $oldAllow.Action -ne 'Allow' -or $address.LocalAddress -ne '10.211.55.3' -or $address.RemoteAddress -ne '10.211.55.2' -or $port.LocalPort -ne '22'){throw 'Unexpected previous recovery rule'}
  Remove-NetFirewallRule -Name $ruleName
 }
 $public=[IO.File]::ReadAllText($PublicKeyFile).Trim()
 if($public -notmatch '^ssh-ed25519 [A-Za-z0-9+/]+={0,2} veltrix-bridge-mac$'){throw 'Unexpected public-key format'}
 $backup=Join-Path $env:ProgramData ('VeltrixBridge\Backups\'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
 [IO.Directory]::CreateDirectory($backup)|Out-Null
 $oldShell=Get-ItemProperty -Path $reg -Name DefaultShell -ErrorAction SilentlyContinue
 $oldRules=@(Get-NetFirewallRule -Name '*OpenSSH*' -ErrorAction SilentlyContinue)
 if(@($oldRules|Where-Object {$_.Enabled -ne 'False'}).Count){throw 'Unexpected enabled OpenSSH rule'}
 $before=@{config_exists=(Test-Path -LiteralPath $config);keys_exists=(Test-Path -LiteralPath $authorized);default_shell_exists=($null -ne $oldShell);default_shell=$(if($oldShell){$oldShell.DefaultShell}else{$null});service_existed=$false}
 if($before.config_exists){Copy-Item -LiteralPath $config -Destination (Join-Path $backup 'sshd_config');$before.config_sddl=(Get-Acl -LiteralPath $config).Sddl}
 if($before.keys_exists){Copy-Item -LiteralPath $authorized -Destination (Join-Path $backup 'administrators_authorized_keys');$before.keys_sddl=(Get-Acl -LiteralPath $authorized).Sddl}
 [IO.File]::WriteAllText((Join-Path $backup 'before.json'),($before|ConvertTo-Json -Depth 5),$encoding)
 $state.backup=$backup
 New-NetFirewallRule -Name $blockName -DisplayName 'Veltrix Bridge SSH setup temporary block' -Direction Inbound -Action Block -Protocol TCP -LocalPort 22 -Profile Any|Out-Null
 $blockCreated=$true
 Save-State 'checking-windows-component'
 if(-not(Test-Path (Join-Path $env:WINDIR 'System32\OpenSSH\sshd.exe'))){throw 'Installed service binary missing'}
 $state.component_before='Installed';$state.changed+= 'Finish existing component; no reinstall'
 Stop-Service sshd -ErrorAction SilentlyContinue
 Set-Service sshd -StartupType Manual
 Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue|Disable-NetFirewallRule
 Save-State 'configuring-private-access'
 [IO.Directory]::CreateDirectory($sshFolder)|Out-Null
 $existing=if(Test-Path -LiteralPath $authorized){[IO.File]::ReadAllText($authorized)}else{''}
 $keyPart=($public -split ' ')[1]
 if(-not($existing -split "`r?`n"|Where-Object {($_ -split '\s+').Count -ge 2 -and ($_ -split '\s+')[1] -eq $keyPart})){
  $existing=$existing.TrimEnd()+"`r`n"+$public+"`r`n"
  [IO.File]::WriteAllText($authorized,$existing,$encoding)
 }
 $acl=New-Object Security.AccessControl.FileSecurity
 $admins=New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
 $system=New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
 $acl.SetOwner($admins);$acl.SetAccessRuleProtection($true,$false)
 foreach($sid in @($admins,$system)){$acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid,'FullControl','Allow')))}
 Set-Acl -LiteralPath $authorized -AclObject $acl
 $settings=@'
# Veltrix Bridge: existing account, verified Mac private address, key-only access.
Port 22
SyslogFacility LOCAL0
LogLevel VERBOSE
AddressFamily inet
ListenAddress 10.211.55.3
PubkeyAuthentication yes
PasswordAuthentication no
AuthenticationMethods publickey
AllowUsers dangzihao@10.211.55.2
AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
AllowTcpForwarding no
AllowAgentForwarding no
HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key
Subsystem sftp sftp-server.exe
'@
 [IO.File]::WriteAllText($config,$settings+"`r`n",$encoding)
 New-Item -Path $reg -Force|Out-Null
 $shell=Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
 New-ItemProperty -Path $reg -Name DefaultShell -Value $shell -PropertyType String -Force|Out-Null
 $sshd=Join-Path $env:WINDIR 'System32\OpenSSH\sshd.exe';$keygen=Join-Path $env:WINDIR 'System32\OpenSSH\ssh-keygen.exe'
 $hostKey=Join-Path $sshFolder 'ssh_host_ed25519_key'
 if(-not(Test-Path -LiteralPath $hostKey)){throw 'Expected generated host key missing; no replacement key created'}
 $hostKeyAcl=(Get-Acl -LiteralPath $hostKey).Sddl
 [IO.File]::WriteAllText((Join-Path $backup 'host-key-acl.txt'),$hostKeyAcl,$encoding)
 Set-Acl -LiteralPath $hostKey -AclObject $acl
 Set-Acl -LiteralPath $config -AclObject $acl
 $state.changed+= 'Restricted existing host-key and configuration ACL to SYSTEM/Administrators'

 & $sshd -t -f $config
 if($LASTEXITCODE -ne 0){throw 'SSH configuration validation failed'}
 Save-State 'protected-start-diagnosis'
 $debugError=Join-Path $backup 'foreground-error.txt';$debugOut=Join-Path $backup 'foreground-output.txt'
 $debug=Start-Process -FilePath $sshd -ArgumentList ('-D -e -ddd -f "'+$config+'"') -WindowStyle Hidden -RedirectStandardOutput $debugOut -RedirectStandardError $debugError -PassThru
 Start-Sleep -Seconds 3
 $debug.Refresh()
 if($debug.HasExited){$state.foreground_log=[IO.File]::ReadAllText($debugError);throw 'Protected foreground SSH check failed'}
 Stop-Process -Id $debug.Id -ErrorAction Stop
 $debug.WaitForExit(5000)|Out-Null
 $state.foreground_log=[IO.File]::ReadAllText($debugError)
 New-NetFirewallRule -Name $ruleName -DisplayName 'Veltrix Bridge SSH from Mac only' -Direction Inbound -Action Allow -Protocol TCP -LocalAddress 10.211.55.3 -LocalPort 22 -RemoteAddress 10.211.55.2 -Profile Any|Out-Null
 $configured=$true;$state.changed+= 'Private SSH configuration, public key, PowerShell and restricted firewall rule'
 Save-State 'starting-private-ssh'
 Set-Service sshd -StartupType Automatic
 Start-Service sshd
 Remove-NetFirewallRule -Name $blockName;$blockCreated=$false
 $listeners=@(Get-NetTCPConnection -State Listen -LocalPort 22 -ErrorAction Stop)
 if(-not $listeners.Count -or @($listeners|Where-Object {$_.LocalAddress -ne '10.211.55.3'}).Count){throw 'SSH listener address does not match approved private address'}
 $state.host_public_key=[IO.File]::ReadAllText((Join-Path $sshFolder 'ssh_host_ed25519_key.pub')).Trim()
 $state.ssh_listeners=@($listeners|Select-Object LocalAddress,LocalPort)
 $state.firewall=@{rule=$ruleName;remote_address='10.211.55.2';local_address='10.211.55.3';local_port=22}
 $state.service_status=(Get-Service sshd).Status.ToString();$state.service_start=(Get-Service sshd).StartType.ToString()
 $state.status='ready-for-host-verification';$state.finished=[DateTime]::UtcNow.ToString('o');Save-State 'complete'
} catch {
 $state.error=$_.Exception.Message;$state.status='failed';$rollbackErrors=@()
 $logFile=Join-Path $sshFolder 'logs\sshd.log'
 if(Test-Path -LiteralPath $logFile){$state.service_log=@(Get-Content -LiteralPath $logFile -Tail 30 -Encoding UTF8)}
 if($hostKeyAcl){try{$restore=New-Object Security.AccessControl.FileSecurity;$restore.SetSecurityDescriptorSddlForm($hostKeyAcl);Set-Acl -LiteralPath $hostKey -AclObject $restore}catch{$rollbackErrors+=$_.Exception.Message}}
 if($before){
  try{Stop-Service sshd -ErrorAction SilentlyContinue;if(Get-Service sshd -ErrorAction SilentlyContinue){Set-Service sshd -StartupType Disabled}}catch{$rollbackErrors+=$_.Exception.Message}
  try{Get-NetFirewallRule -Name $ruleName,'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue|Disable-NetFirewallRule}catch{$rollbackErrors+=$_.Exception.Message}
  try{
   foreach($pair in @(@($config,'config_exists','sshd_config','config_sddl'),@($authorized,'keys_exists','administrators_authorized_keys','keys_sddl'))){
    if($before[$pair[1]]){Copy-Item -LiteralPath (Join-Path $backup $pair[2]) -Destination $pair[0] -Force;$oldAcl=New-Object Security.AccessControl.FileSecurity;$oldAcl.SetSecurityDescriptorSddlForm($before[$pair[3]]);Set-Acl -LiteralPath $pair[0] -AclObject $oldAcl}
    elseif(Test-Path -LiteralPath $pair[0]){Remove-Item -LiteralPath $pair[0]}
   }
   if($before.default_shell_exists){New-ItemProperty -Path $reg -Name DefaultShell -Value $before.default_shell -PropertyType String -Force|Out-Null}else{Remove-ItemProperty -Path $reg -Name DefaultShell -ErrorAction SilentlyContinue}
  }catch{$rollbackErrors+=$_.Exception.Message}
 }
 if($blockCreated){try{Remove-NetFirewallRule -Name $blockName}catch{$rollbackErrors+=$_.Exception.Message}}
 $state.rollback_errors=$rollbackErrors;$state.finished=[DateTime]::UtcNow.ToString('o');Save-State 'stopped-for-review'
 exit 1
}
