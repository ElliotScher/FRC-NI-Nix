{
  lib,
  runCommand,
  writeText,
  xorriso,
  libxml2,
}:
/**
  A small ISO that makes Windows Setup install and provision itself.

  Windows Setup picks up `autounattend.xml` from the root of any CD/USB drive.
  The answer file wipes disk 0 (the VM's own disk), installs `edition`, creates a
  local auto-logon account, skips OOBE, and on first logon runs `provision.ps1`
  from the same disc. That script installs winget packages (Phoenix Tuner X by
  default) and, if the NI Game Tools ISO is attached, the official Game Tools,
  then powers the VM off, which tells the host the install is finished.
*/
{
  computerName ? "FRC-DS",
  username ? "frc",
  password ? "frc",
  # Microsoft's published generic key: installs Pro, does not activate.
  productKey ? "VK7JG-NPHTM-C97JM-9MPGT-3V66T",
  edition ? "Windows 11 Pro",
  # [{ id = "9NVV4PWDW27Z"; source = "msstore"; }] -- 9NVV4PWDW27Z is Phoenix Tuner X
  wingetPackages ? [ ],
  installGameTools ? true,
  timeZone ? "Eastern Standard Time",
}:
let
  esc = lib.escapeXML;

  autounattend = writeText "autounattend.xml" ''
    <?xml version="1.0" encoding="utf-8"?>
    <unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
      <settings pass="windowsPE">
        <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
          <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
          <InputLocale>en-US</InputLocale>
          <SystemLocale>en-US</SystemLocale>
          <UILanguage>en-US</UILanguage>
          <UserLocale>en-US</UserLocale>
        </component>
        <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
          <RunSynchronous>
            <!-- The VM has a TPM but no Secure Boot; skip Windows 11's hardware checks. -->
            <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
            <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
            <RunSynchronousCommand wcm:action="add"><Order>3</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
            <RunSynchronousCommand wcm:action="add"><Order>4</Order><Path>reg add HKLM\SYSTEM\Setup\LabConfig /v BypassCPUCheck /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
          </RunSynchronous>
          <DiskConfiguration>
            <Disk wcm:action="add">
              <DiskID>0</DiskID>
              <WillWipeDisk>true</WillWipeDisk>
              <CreatePartitions>
                <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>300</Size></CreatePartition>
                <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition>
                <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
              </CreatePartitions>
              <ModifyPartitions>
                <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
                <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
                <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
              </ModifyPartitions>
            </Disk>
          </DiskConfiguration>
          <ImageInstall>
            <OSImage>
              <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>
              <InstallFrom>
                <MetaData wcm:action="add"><Key>/IMAGE/NAME</Key><Value>${esc edition}</Value></MetaData>
              </InstallFrom>
            </OSImage>
          </ImageInstall>
          <UserData>
            <ProductKey><Key>${esc productKey}</Key><WillShowUI>Never</WillShowUI></ProductKey>
            <AcceptEula>true</AcceptEula>
          </UserData>
        </component>
      </settings>
      <settings pass="specialize">
        <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
          <ComputerName>${esc computerName}</ComputerName>
          <TimeZone>${esc timeZone}</TimeZone>
        </component>
      </settings>
      <settings pass="oobeSystem">
        <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
          <InputLocale>en-US</InputLocale>
          <SystemLocale>en-US</SystemLocale>
          <UILanguage>en-US</UILanguage>
          <UserLocale>en-US</UserLocale>
        </component>
        <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
          <OOBE>
            <HideEULAPage>true</HideEULAPage>
            <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
            <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
            <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
            <ProtectYourPC>3</ProtectYourPC>
          </OOBE>
          <UserAccounts>
            <LocalAccounts>
              <LocalAccount wcm:action="add">
                <Name>${esc username}</Name>
                <Group>Administrators</Group>
                <Password><Value>${esc password}</Value><PlainText>true</PlainText></Password>
              </LocalAccount>
            </LocalAccounts>
          </UserAccounts>
          <AutoLogon>
            <Enabled>true</Enabled>
            <Username>${esc username}</Username>
            <Password><Value>${esc password}</Value><PlainText>true</PlainText></Password>
            <LogonCount>9999999</LogonCount>
          </AutoLogon>
          <FirstLogonCommands>
            <SynchronousCommand wcm:action="add">
              <Order>1</Order>
              <Description>Provision the FRC VM (winget packages, NI Game Tools)</Description>
              <CommandLine>cmd /c for %d in (D E F G H I J K) do @if exist %d:\frc-provision.ps1 powershell -NoProfile -ExecutionPolicy Bypass -File %d:\frc-provision.ps1</CommandLine>
            </SynchronousCommand>
          </FirstLogonCommands>
        </component>
      </settings>
    </unattend>
  '';

  wingetLines = lib.concatMapStrings (p: ''
    Install-Winget -Id '${p.id}' -Source '${p.source or "winget"}'
  '') wingetPackages;

  provision = writeText "frc-provision.ps1" ''
    # Runs once, at the first logon after Windows Setup (see autounattend.xml).
    $ErrorActionPreference = 'Continue'
    Start-Transcript -Path C:\frc-provision.log -Append

    function Wait-Network {
      for ($i = 0; $i -lt 60; $i++) {
        if (Test-NetConnection -ComputerName www.microsoft.com -Port 443 -InformationLevel Quiet) { return }
        Start-Sleep -Seconds 10
      }
      Write-Warning 'No internet connection; winget installs will fail.'
    }

    function Get-Winget {
      for ($i = 0; $i -lt 60; $i++) {
        $w = Get-Command winget -ErrorAction SilentlyContinue
        if ($w) { return $w.Source }
        # App Installer is provisioned but sometimes not yet registered for a brand-new user.
        Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 10
      }
      return $null
    }

    function Install-Winget([string]$Id, [string]$Source) {
      for ($try = 1; $try -le 3; $try++) {
        Write-Host "winget install $Id ($Source), attempt $try"
        & $script:winget install --id $Id --source $Source --exact --silent `
          --accept-package-agreements --accept-source-agreements --disable-interactivity
        # 0 = ok, 0x8A150061 = already installed, 0x8A15002B = no applicable upgrade
        if ($LASTEXITCODE -in 0, -1978335135, -1978335189) { return }
        Start-Sleep -Seconds 30
      }
      Write-Warning "winget install $Id failed (exit $LASTEXITCODE)"
    }

    ${lib.optionalString (wingetPackages != [ ]) ''
      Wait-Network
      $script:winget = Get-Winget
      if ($script:winget) {
        & $script:winget source update --disable-interactivity
      ${wingetLines}
      } else { Write-Warning 'winget not available' }
    ''}

    ${lib.optionalString installGameTools ''
      # NI FRC Game Tools from the attached offline ISO (same flags as NI's silent install).
      $gt = Get-PSDrive -PSProvider FileSystem | Where-Object {
        (Test-Path "$($_.Root)Install.exe") -and (Test-Path "$($_.Root)feeds")
      } | Select-Object -First 1
      if ($gt) {
        Write-Host "Installing NI FRC Game Tools from $($gt.Root)"
        $p = Start-Process -FilePath "$($gt.Root)Install.exe" -Wait -PassThru `
          -ArgumentList '--passive','--accept-eulas','--prevent-reboot','--prevent-activation'
        Write-Host "Game Tools installer exit code: $($p.ExitCode)"
      } else { Write-Warning 'NI Game Tools ISO not attached; skipping.' }

      # Let the official Driver Station receive robot status and FMS packets.
      New-NetFirewallRule -DisplayName 'FRC Driver Station (UDP)' -Direction Inbound `
        -Protocol UDP -LocalPort 1150,1160 -Action Allow -Profile Any | Out-Null
      New-NetFirewallRule -DisplayName 'FRC Driver Station (TCP)' -Direction Inbound `
        -Protocol TCP -LocalPort 1750 -Action Allow -Profile Any | Out-Null
    ''}

    Set-Content -Path C:\frc-provisioned.txt -Value (Get-Date -Format o)
    Stop-Transcript
    # Power off (not reboot): the host treats the VM shutting down as "install
    # finished". Pending changes (NI Game Tools) apply on the next boot.
    Stop-Computer -Force
  '';
in
runCommand "frc-windows-provision.iso"
  {
    nativeBuildInputs = [
      xorriso
      libxml2
    ];
    passthru = { inherit autounattend provision; };
  }
  ''
    xmllint --noout ${autounattend}
    mkdir root
    cp ${autounattend} root/autounattend.xml
    cp ${provision} root/frc-provision.ps1
    xorriso -as mkisofs -quiet -J -r -V FRC_PROVISION -o $out root
  ''
