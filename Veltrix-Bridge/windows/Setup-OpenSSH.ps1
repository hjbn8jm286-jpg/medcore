param([Parameter(Mandatory=$true)][string]$PublicKeyFile,[Parameter(Mandatory=$true)][string]$ReportPath)
# User-approved Windows SSH setup. Never changes VM networking, shared folders or Codex.
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$encoding=New-Object Text.UTF8Encoding $false
$state=[ordered]@{status='running';phase='preflight';started=[DateTime]::UtcNow.ToString('o');changed=@();error=$null}
function Save-State([string]$phase){$state.phase=$phase;[IO.File]::WriteAllText($ReportPath,($state|ConvertTo-Json -Depth 10),$encoding)}
$backup=$null;$installStarted=$false;$configured=$false;$blockCreated=$false
$ruleName='Veltrix-Bridge-SSH-Mac-Only';$blockName='Veltrix-Bridge-SSH-Setup-Block'
$sshFolder=Join-Path $env:ProgramData 'ssh';$config=Join-Path $sshFolder 'sshd_config';$authorized=Join-Path $sshFolder 'administrators_authorized_keys'
$reg='HKLM:\SOFTWARE\OpenSSH';$before=$null
try {
 Save-State 'preflight'
 $principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
 if(-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Administrator approval is required'}
 if($env:USERNAME.ToLower() -ne 'dangzihao'){throw 'Unexpected Windows user'}
 if(-not(Get-NetIPAddress -AddressFamily IPv4|Where-Object {$_.IPAddress -eq '10.211.55.3'})){throw 'Verified private IPv4 address changed'}
 if(Get-Service sshd -ErrorAction SilentlyContinue){throw 'An SSH service appeared after discovery; inspect before changing it'}
 if(Get-NetFirewallRule -Name $ruleName,$blockName -ErrorAction SilentlyContinue){throw 'Setup firewall names already exist; inspect previous run'}
 $public=[IO.File]::ReadAllText($PublicKeyFile).Trim()
 if($public -notmatch '^ssh-ed25519 [A-Za-z0-9+/]+={0,2} veltrix-bridge-mac$'){throw 'Unexpected public-key format'}
 $backup=Join-Path $env:ProgramData ('VeltrixBridge\Backups\'+(Get-Date -Format yyyyMMdd-HHmmss)+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
 [IO.Directory]::CreateDirectory($backup)|Out-Null
 $oldShell=Get-ItemProperty -Path $reg -Name DefaultShell -ErrorAction SilentlyContinue
 $oldRules=@(Get-NetFirewallRule -Name '*OpenSSH*' -ErrorAction SilentlyContinue)
 if($oldRules.Count){throw 'Unexpected pre-existing OpenSSH firewall rules require review'}
 $before=@{config_exists=(Test-Path -LiteralPath $config);keys_exists=(Test-Path -LiteralPath $authorized);default_shell_exists=($null -ne $oldShell);default_shell=$(if($oldShell){$oldShell.DefaultShell}else{$null});service_existed=$false}
 if($before.config_exists){Copy-Item -LiteralPath $config -Destination (Join-Path $backup 'sshd_config');$before.config_sddl=(Get-Acl -LiteralPath $config).Sddl}
 if($before.keys_exists){Copy-Item -LiteralPath $authorized -Destination (Join-Path $backup 'administrators_authorized_keys');$before.keys_sddl=(Get-Acl -LiteralPath $authorized).Sddl}
 [IO.File]::WriteAllText((Join-Path $backup 'before.json'),($before|ConvertTo-Json -Depth 5),$encoding)
 $state.backup=$backup
 New-NetFirewallRule -Name $blockName -DisplayName 'Veltrix Bridge SSH setup temporary block' -Direction Inbound -Action Block -Protocol TCP -LocalPort 22 -Profile Any|Out-Null
 $blockCreated=$true
 Save-State 'checking-windows-component'
 $component=Get-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'
 $state.component_before=$component.State.ToString()
 if($component.State -ne 'Installed'){
  $installStarted=$true;Save-State 'installing-windows-openssh'
  $installed=Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'
  $state.changed+= 'Windows OpenSSH Server component'
  if($installed.RestartNeeded){throw 'Windows requests a restart; no restart was performed'}
 }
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
 & $keygen -A
 if($LASTEXITCODE -ne 0){throw 'Host-key generation failed'}
 & $sshd -t -f $config
 if($LASTEXITCODE -ne 0){throw 'SSH configuration validation failed'}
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
